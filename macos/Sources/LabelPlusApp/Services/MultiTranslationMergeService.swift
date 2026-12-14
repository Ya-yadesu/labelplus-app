import Foundation
import LabelPlusEngine

/// Represents one loaded translation source file (`.txt` or MEO `.json`) participating in a multi-file merge.
struct LoadedTranslationSource: Identifiable {
    let id: UUID
    let url: URL
    let fileName: String
    let snapshot: ProjectSnapshot

    init(id: UUID = UUID(), url: URL, snapshot: ProjectSnapshot) {
        self.id = id
        self.url = url
        self.fileName = url.lastPathComponent
        self.snapshot = snapshot
    }

    var nonEmptyPageCount: Int {
        snapshot.pages.filter { !$0.labels.isEmpty }.count
    }

    var totalLabelCount: Int {
        snapshot.pages.reduce(0) { $0 + $1.labels.count }
    }
}

/// One candidate translation for a specific image coming from one loaded translation file.
struct ImageTranslationCandidate: Identifiable, Equatable {
    let sourceID: UUID
    let sourceFileName: String
    let pageNameInSource: String
    let labelCount: Int
    let firstLinePreview: String

    var id: UUID { sourceID }
}

/// Per-image alignment slot showing whether an image on disk matched one, multiple, or zero translation files.
struct ImageMergeSlot: Identifiable, Equatable {
    let imageName: String
    let isOnDisk: Bool
    let candidates: [ImageTranslationCandidate]
    var selectedSourceID: UUID?

    var id: String { imageName }

    var isMatched: Bool {
        selectedSourceID != nil
    }

    var hasConflict: Bool {
        candidates.filter { $0.labelCount > 0 }.count > 1
            || (candidates.count > 1 && candidates.allSatisfy { $0.labelCount == 0 })
    }

    var selectedCandidate: ImageTranslationCandidate? {
        guard let selectedSourceID else { return nil }
        return candidates.first(where: { $0.sourceID == selectedSourceID })
    }
}

/// Complete merge alignment plan between a project image directory and multiple translation files.
struct MultiTranslationMergePlan {
    let imagesDirectory: URL
    let sources: [LoadedTranslationSource]
    var diskSlots: [ImageMergeSlot]
    var extraSlots: [ImageMergeSlot]

    var totalDiskImages: Int { diskSlots.count }
    var matchedDiskImages: Int { diskSlots.filter(\.isMatched).count }
    var unmatchedDiskImages: Int { diskSlots.filter { !$0.isMatched }.count }
    var conflictDiskImages: Int { diskSlots.filter(\.hasConflict).count }
}

enum MultiTranslationMergeError: LocalizedError {
    case noPagesToMerge
    case unsupportedProofreadProject(String)

    var errorDescription: String? {
        switch self {
        case .noPagesToMerge:
            return "没有可合并的页面，请先选择包含图片的目录或加载翻译文件。"
        case .unsupportedProofreadProject(let name):
            return "「\(name)」是 v2 校对工程文件，多文件合并仅支持普通翻译稿（.txt / MEO .json）。"
        }
    }
}

/// Loads, aligns, and merges multiple translator `.txt` / `.json` files against a single project image directory.
enum MultiTranslationMergeService {
    static func loadSource(from url: URL) throws -> LoadedTranslationSource {
        if isProofreadProjectFile(path: url.path) {
            throw MultiTranslationMergeError.unsupportedProofreadProject(url.lastPathComponent)
        }
        let session = try DocumentSession.fromFile(path: url.path)
        return LoadedTranslationSource(url: url, snapshot: session.snapshot())
    }

    /// Normalizes a page name for matching (handles Windows backslash paths like `sub\001.jpg`).
    static func normalizedMatchKey(for rawName: String) -> String {
        let unified = rawName.replacingOccurrences(of: "\\", with: "/")
        return (unified as NSString).lastPathComponent.lowercased()
    }

    /// Builds an alignment plan mapping each image in `imagesDirectory` to matching pages across `sources`.
    static func buildPlan(
        imagesDirectory: URL,
        sources: [LoadedTranslationSource],
        existingSelections: [String: UUID?] = [:]
    ) -> MultiTranslationMergePlan {
        let diskImages = ProjectImageScanner.scanImageFilenames(in: imagesDirectory)
        let diskKeys = Set(diskImages.map { normalizedMatchKey(for: $0) })

        // Index pages by normalized key for O(1) lookup across all sources.
        var candidatesByKey: [String: [ImageTranslationCandidate]] = [:]
        var extraNamesByKey: [String: String] = [:]

        for source in sources {
            for page in source.snapshot.pages {
                let key = normalizedMatchKey(for: page.name)
                let preview = page.labels
                    .first(where: { !$0.effectiveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
                    .effectiveText
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ↵ ") ?? ""
                let candidate = ImageTranslationCandidate(
                    sourceID: source.id,
                    sourceFileName: source.fileName,
                    pageNameInSource: page.name,
                    labelCount: page.labels.count,
                    firstLinePreview: String(preview.prefix(48))
                )
                candidatesByKey[key, default: []].append(candidate)
                if !diskKeys.contains(key), extraNamesByKey[key] == nil {
                    extraNamesByKey[key] = page.name
                }
            }
        }

        func resolveDefaultSelection(
            imageName: String,
            candidates: [ImageTranslationCandidate]
        ) -> UUID? {
            if let existingEntry = existingSelections[imageName] {
                if let keptID = existingEntry, candidates.contains(where: { $0.sourceID == keptID }) {
                    return keptID
                }
                if existingEntry == nil {
                    return nil
                }
            }
            // Prefer the first source that actually has labels for this page; fall back to first match.
            if let nonEmpty = candidates.first(where: { $0.labelCount > 0 }) {
                return nonEmpty.sourceID
            }
            return candidates.first?.sourceID
        }

        let diskSlots: [ImageMergeSlot] = diskImages.map { imageName in
            let key = normalizedMatchKey(for: imageName)
            let cands = candidatesByKey[key] ?? []
            return ImageMergeSlot(
                imageName: imageName,
                isOnDisk: true,
                candidates: cands,
                selectedSourceID: resolveDefaultSelection(imageName: imageName, candidates: cands)
            )
        }

        let sortedExtraNames = ProjectImageScanner.naturalSort(Array(extraNamesByKey.values))
        let extraSlots: [ImageMergeSlot] = sortedExtraNames.map { pageName in
            let key = normalizedMatchKey(for: pageName)
            let cands = candidatesByKey[key] ?? []
            return ImageMergeSlot(
                imageName: pageName,
                isOnDisk: false,
                candidates: cands,
                selectedSourceID: resolveDefaultSelection(imageName: pageName, candidates: cands)
            )
        }

        return MultiTranslationMergePlan(
            imagesDirectory: imagesDirectory,
            sources: sources,
            diskSlots: diskSlots,
            extraSlots: extraSlots
        )
    }

    /// Merges the selected slots into a brand-new `DocumentSession`, unifying categories by name
    /// and remapping every label's `categoryIndex` seamlessly.
    static func buildMergedSession(
        plan: MultiTranslationMergePlan,
        includeUnmatchedDiskImages: Bool = true,
        includeExtraNonDiskPages: Bool = false,
        presets: [CategoryPreset],
        defaultFormat: DocumentFormat = .lpText
    ) throws -> DocumentSession {
        let sourceByID = Dictionary(uniqueKeysWithValues: plan.sources.map { ($0.id, $0) })

        var targetSlots: [ImageMergeSlot] = plan.diskSlots.filter {
            includeUnmatchedDiskImages || $0.selectedSourceID != nil
        }
        if includeExtraNonDiskPages {
            targetSlots.append(contentsOf: plan.extraSlots.filter { $0.selectedSourceID != nil })
        }

        guard !targetSlots.isEmpty else {
            throw MultiTranslationMergeError.noPagesToMerge
        }

        // 1. Unify categories across all sources (preserving order & matching preset colors).
        var unifiedPresets: [CategoryPreset] = []
        var catIndexByName: [String: UInt32] = [:]
        let presetColorByName: [String: String] = Dictionary(
            uniqueKeysWithValues: presets.map { ($0.name.trimmingCharacters(in: .whitespacesAndNewlines), $0.colorHex) }
        )

        for source in plan.sources {
            for cat in source.snapshot.categories {
                let name = cat.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, catIndexByName[name] == nil else { continue }
                let idx = UInt32(unifiedPresets.count)
                catIndexByName[name] = idx
                let colorHex = presetColorByName[name] ?? cat.colorHex
                unifiedPresets.append(CategoryPreset(name: name, colorHex: colorHex))
            }
        }
        if unifiedPresets.isEmpty {
            unifiedPresets = presets
            for (idx, preset) in presets.enumerated() {
                catIndexByName[preset.name.trimmingCharacters(in: .whitespacesAndNewlines)] = UInt32(idx)
            }
        }

        let pageNames = targetSlots.map(\.imageName)
        let session = try DocumentSession.withPresetsAndPages(
            presets: unifiedPresets,
            pageNames: pageNames,
            defaultFormat: defaultFormat
        )

        // 2. Merge unique non-empty project comments
        var seenComments = Set<String>()
        var mergedComments: [String] = []
        for source in plan.sources {
            let trimmed = source.snapshot.comment.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seenComments.insert(trimmed).inserted {
                mergedComments.append(trimmed)
            }
        }
        if !mergedComments.isEmpty {
            try session.setComment(comment: mergedComments.joined(separator: "\n"))
        }

        // 3. Populate labels for each page from its selected source file
        for (pageIdx, slot) in targetSlots.enumerated() {
            guard let sourceID = slot.selectedSourceID,
                  let source = sourceByID[sourceID],
                  let candidate = slot.selectedCandidate else {
                continue
            }
            guard let sourcePage = source.snapshot.pages.first(where: { $0.name == candidate.pageNameInSource }) else {
                continue
            }
            let sourceCatNameByIndex: [UInt32: String] = Dictionary(
                uniqueKeysWithValues: source.snapshot.categories.map {
                    ($0.index, $0.name.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            )
            for label in sourcePage.labels where !label.isDeleted {
                let targetCat: UInt32
                if let srcName = sourceCatNameByIndex[label.categoryIndex],
                   let mapped = catIndexByName[srcName] {
                    targetCat = mapped
                } else {
                    targetCat = 0
                }
                _ = try session.addLabel(
                    pageIndex: UInt32(pageIdx),
                    x: min(max(label.x, 0.0), 1.0),
                    y: min(max(label.y, 0.0), 1.0),
                    categoryIndex: targetCat,
                    translation: label.effectiveText
                )
            }
        }

        session.markRecovered(targetFormat: defaultFormat)
        return session
    }
}
