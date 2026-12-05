import Foundation
import LabelPlusEngine

enum ReviewSessionMode: String, Equatable {
    /// Normal single-file translation workflow (startup default).
    case translation
    /// Dual-file review/proofread workflow: read-only reference translation + editable proofread file.
    case proofreadDual
    /// Third state: temporarily returned to single-pane editing of the proofread file while hiding
    /// the read-only translation reference (keeps proofread progress & allows instant switch back).
    case proofreadSingleHidden

    var isInProofreadSession: Bool {
        self != .translation
    }

    var showsDualReviewUI: Bool {
        self == .proofreadDual
    }
}

enum ReviewFilterMode: String, CaseIterable, Identifiable {
    case all = "全部"
    case changedOnly = "仅看差异"
    case unreviewed = "未完成"
    case completed = "已完成"

    var id: String { rawValue }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .all: return L10n.t("review.filter.all", language: language)
        case .changedOnly: return L10n.t("review.filter.changed", language: language)
        case .unreviewed: return L10n.t("review.filter.unreviewed", language: language)
        case .completed: return L10n.t("review.filter.completed", language: language)
        }
    }
}

struct CompletedLabelFingerprint: Codable, Equatable {
    let labelIndex: Int
    let x: Double
    let y: Double
    let textHash: String
    let textLength: Int?

    init(labelIndex: Int, x: Double, y: Double, textHash: String, textLength: Int? = nil) {
        self.labelIndex = labelIndex
        self.x = x
        self.y = y
        self.textHash = textHash
        self.textLength = textLength
    }
}

struct PersistedReviewProgress: Codable, Equatable {
    var version: Int = 1
    var referenceFilePath: String?
    var updatedAt: TimeInterval
    var completedByPage: [String: [CompletedLabelFingerprint]]
}

/// Persists dual-file proofread completion progress inside `backup/review_progress/<proofread_filename>.review.json`
/// so `.txt` / `.json` translation files remain 100% clean and compatible with legacy LabelPlus.
enum ReviewProgressStore {
    static let subfolderName = "review_progress"
    private static let emptyTextHash = "cbf29ce484222325" // FNV-1a 64-bit of ""
    private static let minDistinctiveTextLength = 4

    static func progressDirectory(for proofreadFileURL: URL) -> URL {
        BackupManager.backupRootDirectory(for: proofreadFileURL)
            .appendingPathComponent(subfolderName, isDirectory: true)
    }

    static func progressFileURL(for proofreadFileURL: URL) -> URL {
        let safeKey = BackupManager.sourceBucketName(for: proofreadFileURL)
        return progressDirectory(for: proofreadFileURL)
            .appendingPathComponent("\(safeKey).review.json", isDirectory: false)
    }

    /// Returns the previously paired read-only reference translation URL for `proofreadFileURL`,
    /// if persisted in `.review.json`, still present on disk, and distinct from `proofreadFileURL`.
    static func peekSavedReferenceURL(for proofreadFileURL: URL) -> URL? {
        let target = progressFileURL(for: proofreadFileURL)
        guard let data = try? Data(contentsOf: target),
              let payload = try? JSONDecoder().decode(PersistedReviewProgress.self, from: data),
              let refPath = payload.referenceFilePath,
              !refPath.isEmpty else {
            return nil
        }
        let refURL = URL(fileURLWithPath: refPath).standardizedFileURL
        guard refURL != proofreadFileURL.standardizedFileURL,
              FileManager.default.fileExists(atPath: refURL.path) else {
            return nil
        }
        return refURL
    }

    /// Generates a non-colliding default sibling URL such as `chapter_校对.txt` (or `_校对2.txt` if occupied).
    static func suggestedProofreadCopyURL(for translationFileURL: URL) -> URL {
        let dir = translationFileURL.deletingLastPathComponent()
        let ext = translationFileURL.pathExtension
        let stem = translationFileURL.deletingPathExtension().lastPathComponent
        let baseStem = stem.hasSuffix("_校对") ? stem : "\(stem)_校对"

        let fm = FileManager.default
        let firstCandidate = makeFileURL(in: dir, stem: baseStem, ext: ext)
        if !fm.fileExists(atPath: firstCandidate.path) {
            return firstCandidate
        }
        for idx in 2...999 {
            let candidate = makeFileURL(in: dir, stem: "\(baseStem)\(idx)", ext: ext)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return makeFileURL(in: dir, stem: "\(baseStem)_\(Int(Date().timeIntervalSince1970))", ext: ext)
    }

    private static func makeFileURL(in directory: URL, stem: String, ext: String) -> URL {
        let filename = ext.isEmpty ? stem : "\(stem).\(ext)"
        return directory.appendingPathComponent(filename, isDirectory: false)
    }

    static func saveProgress(
        snapshot: ProjectSnapshot,
        completedRuntimeIDs: Set<UInt64>,
        proofreadFileURL: URL,
        referenceFileURL: URL?
    ) {
        var byPage: [String: [CompletedLabelFingerprint]] = [:]
        for page in snapshot.pages {
            var entries: [CompletedLabelFingerprint] = []
            for (idx, label) in page.labels.enumerated() where completedRuntimeIDs.contains(label.runtimeId) {
                let normalized = normalizedText(label.effectiveText)
                entries.append(
                    CompletedLabelFingerprint(
                        labelIndex: idx,
                        x: label.x,
                        y: label.y,
                        textHash: lightweightFingerprint(normalized),
                        textLength: normalized.count
                    )
                )
            }
            if !entries.isEmpty {
                byPage[page.name] = entries
            }
        }

        let payload = PersistedReviewProgress(
            version: 1,
            referenceFilePath: referenceFileURL?.standardizedFileURL.path,
            updatedAt: Date().timeIntervalSince1970,
            completedByPage: byPage
        )

        let dir = progressDirectory(for: proofreadFileURL)
        let target = progressFileURL(for: proofreadFileURL)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            try data.write(to: target, options: .atomic)
        } catch {
            // Non-fatal metadata write failure should never block editing
        }
    }

    static func loadCompletedRuntimeIDs(
        for snapshot: ProjectSnapshot,
        proofreadFileURL: URL
    ) -> (completedIDs: Set<UInt64>, savedReferencePath: String?) {
        let target = progressFileURL(for: proofreadFileURL)
        guard let data = try? Data(contentsOf: target),
              let payload = try? JSONDecoder().decode(PersistedReviewProgress.self, from: data) else {
            return ([], nil)
        }

        var matchedIDs: Set<UInt64> = []
        for page in snapshot.pages {
            guard let fingerprints = payload.completedByPage[page.name], !fingerprints.isEmpty else {
                continue
            }
            var usedIndices: Set<Int> = []
            for fp in fingerprints {
                let fpTextLen = fp.textLength ?? (fp.textHash == emptyTextHash ? 0 : minDistinctiveTextLength)
                let isDistinctiveText = fpTextLen >= minDistinctiveTextLength && fp.textHash != emptyTextHash

                // 1. Exact index with spatial verification (or distinctive text match within nearby bubble radius)
                if fp.labelIndex >= 0,
                   fp.labelIndex < page.labels.count,
                   !usedIndices.contains(fp.labelIndex) {
                    let lbl = page.labels[fp.labelIndex]
                    let dist = hypot(lbl.x - fp.x, lbl.y - fp.y)
                    let textMatches = lightweightFingerprint(normalizedText(lbl.effectiveText)) == fp.textHash
                    if dist <= 0.04 || (isDistinctiveText && textMatches && dist <= 0.12) {
                        matchedIDs.insert(lbl.runtimeId)
                        usedIndices.insert(fp.labelIndex)
                        continue
                    }
                }

                // 2. Scan ALL remaining unused labels to pick the best valid candidate without letting
                // empty strings or short common tokens ("嗯"/"？") false-match across opposite corners.
                var bestCandidate: (index: Int, score: Double)?
                for idx in page.labels.indices where !usedIndices.contains(idx) {
                    let lbl = page.labels[idx]
                    let dist = hypot(lbl.x - fp.x, lbl.y - fp.y)
                    let textMatches = lightweightFingerprint(normalizedText(lbl.effectiveText)) == fp.textHash
                    let isValidSpatial = dist <= 0.04
                    let isValidMovedText = isDistinctiveText && textMatches && dist <= 0.25
                    guard isValidSpatial || isValidMovedText else { continue }

                    let score = dist - (textMatches ? 0.02 : 0.0)
                    if bestCandidate == nil || score < bestCandidate!.score {
                        bestCandidate = (idx, score)
                    }
                }

                if let matched = bestCandidate {
                    matchedIDs.insert(page.labels[matched.index].runtimeId)
                    usedIndices.insert(matched.index)
                }
            }
        }

        return (matchedIDs, payload.referenceFilePath)
    }

    private static func normalizedText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func lightweightFingerprint(_ normalized: String) -> String {
        var hash: UInt64 = 14695981039346656037 // FNV-1a 64-bit
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }
}
