import Foundation
import LabelPlusEngine

/// Manages per-source-file `.bak` automatic backup files inside `<dir>/backup/<source_filename>/`
/// so multiple translation files in the same folder never overwrite, prune, or cross-recover each other.
enum BackupManager {
    static let backupFolderName = "backup"
    static let backupExtension = "bak"
    static let proofreadBackupJsonSuffix = ".proofread.json.bak"
    static let proofreadBackupLpSuffix = ".txt.bak"
    static let maxRetainedBackups = 20

    struct ProofreadBackupPair: Equatable {
        let timestampName: String
        let jsonURL: URL
        let lpURL: URL?
        let modDate: Date
    }

    static func isProofreadBackupURL(_ url: URL) -> Bool {
        url.lastPathComponent.lowercased().hasSuffix(proofreadBackupJsonSuffix)
    }

    static func backupRootDirectory(for fileURL: URL) -> URL {
        fileURL.deletingLastPathComponent().appendingPathComponent(backupFolderName, isDirectory: true)
    }

    static func sourceBucketName(for fileURL: URL) -> String {
        let raw = fileURL.lastPathComponent
        let sanitized = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitized.isEmpty ? "default" : sanitized
    }

    /// Per-source-file isolated backup directory: `<dir>/backup/<source_filename>/`.
    static func backupDirectory(for fileURL: URL) -> URL {
        backupRootDirectory(for: fileURL)
            .appendingPathComponent(sourceBucketName(for: fileURL), isDirectory: true)
    }

    /// Resolves the original project directory from a `.bak` path (supports both `backup/<source>/x.bak` and legacy `backup/x.bak`).
    static func inferredProjectDirectory(forBackupURL bakURL: URL) -> URL {
        let parent = bakURL.deletingLastPathComponent()
        if parent.lastPathComponent == backupFolderName {
            return parent.deletingLastPathComponent()
        }
        let grandParent = parent.deletingLastPathComponent()
        if grandParent.lastPathComponent == backupFolderName {
            return grandParent.deletingLastPathComponent()
        }
        return parent
    }

    /// Infers the original source filename (e.g. `第01话.txt`) when the backup lives in `backup/<source_filename>/*.bak`.
    static func inferredSourceFilename(forBackupURL bakURL: URL) -> String? {
        let parent = bakURL.deletingLastPathComponent()
        let grandParent = parent.deletingLastPathComponent()
        guard grandParent.lastPathComponent == backupFolderName else {
            return nil
        }
        let bucket = parent.lastPathComponent
        return bucket.isEmpty || bucket == "default" ? nil : bucket
    }

    /// Infers the original save format from a backup's parent bucket directory (`backup/<source_filename>/*.bak`),
    /// falling back to `fallback` when unavailable.
    static func inferredSourceFormat(forBackupURL bakURL: URL, fallback: DocumentFormat) -> DocumentFormat {
        guard let sourceName = inferredSourceFilename(forBackupURL: bakURL) else {
            return fallback
        }
        let ext = (sourceName as NSString).pathExtension.lowercased()
        switch ext {
        case "txt":
            return .lpText
        case "json":
            return .meoJson
        default:
            return fallback
        }
    }

    static func createBackup(
        session: DocumentSession,
        for fileURL: URL,
        date: Date = Date()
    ) throws -> URL {
        let dir = backupDirectory(for: fileURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yy-MM-dd#HH-mm-ss"
        let baseName = formatter.string(from: date)
        let targetURL = dir.appendingPathComponent("\(baseName).\(backupExtension)")

        try session.writeBackupFile(path: targetURL.path)
        pruneOldBackups(in: dir, keep: maxRetainedBackups)
        return targetURL
    }

    /// Creates an atomic paired backup (`<ts>.proofread.json.bak` + `<ts>.txt.bak`) for a v2 proofread project.
    static func createProofreadBackupPair(
        session: DocumentSession,
        for projectURL: URL,
        date: Date = Date()
    ) throws -> ProofreadBackupPair {
        let dir = backupDirectory(for: projectURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yy-MM-dd#HH-mm-ss"
        let baseName = formatter.string(from: date)
        let jsonURL = dir.appendingPathComponent("\(baseName)\(proofreadBackupJsonSuffix)")
        let lpURL = dir.appendingPathComponent("\(baseName)\(proofreadBackupLpSuffix)")

        try session.writeProofreadBackupPair(jsonPath: jsonURL.path, lpPath: lpURL.path)
        pruneOldProofreadBackups(in: dir, keep: maxRetainedBackups)
        let modDate = (try? jsonURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? date
        return ProofreadBackupPair(timestampName: baseName, jsonURL: jsonURL, lpURL: lpURL, modDate: modDate)
    }

    /// Finds the newest valid proofread backup pair belonging to `projectURL` that is newer than
    /// `projectURL` on disk and semantically differs from `currentSnapshot`. Works even if only
    /// `.proofread.json.bak` exists (in which case `lpURL` is `nil` and LP is rebuilt from JSON).
    static func findNewerDifferentProofreadBackup(
        for projectURL: URL,
        currentSnapshot: ProjectSnapshot
    ) -> ProofreadBackupPair? {
        let dir = backupDirectory(for: projectURL)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let projectModDate = (try? projectURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date.distantPast

        let candidates: [(url: URL, baseName: String, modDate: Date)] = entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.lowercased().hasSuffix(proofreadBackupJsonSuffix) else { return nil }
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate else {
                return nil
            }
            let baseName = String(name.dropLast(proofreadBackupJsonSuffix.count))
            return (url, baseName, modDate)
        }
        .sorted { $0.modDate > $1.modDate }

        let currentFP = proofreadProjectFingerprint(currentSnapshot)

        for candidate in candidates {
            guard candidate.modDate > projectModDate else { break }
            guard let backupSession = try? DocumentSession.fromProofreadFile(path: candidate.url.path) else {
                continue
            }
            if proofreadProjectFingerprint(backupSession.snapshot()) == currentFP {
                return nil
            }
            let companionLP = dir.appendingPathComponent("\(candidate.baseName)\(proofreadBackupLpSuffix)")
            let validLP: URL? = fm.fileExists(atPath: companionLP.path) ? companionLP : nil
            return ProofreadBackupPair(
                timestampName: candidate.baseName,
                jsonURL: candidate.url,
                lpURL: validLP,
                modDate: candidate.modDate
            )
        }
        return nil
    }

    /// Checks whether a `.bak` file belonging specifically to `fileURL` is newer than `fileURL`
    /// and contains meaningful differences (text, coordinates, categories/colors, or comment) from `currentSnapshot`.
    static func findNewerDifferentBackup(
        for fileURL: URL,
        currentSnapshot: ProjectSnapshot
    ) -> URL? {
        let dir = backupDirectory(for: fileURL)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let fileModDate = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date.distantPast

        let backups: [(url: URL, modDate: Date)] = entries.compactMap { url in
            guard url.pathExtension.lowercased() == backupExtension else { return nil }
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate else {
                return nil
            }
            return (url, modDate)
        }

        guard let latest = backups.max(by: { $0.modDate < $1.modDate }),
              latest.modDate > fileModDate else {
            return nil
        }

        // Ignore corrupted backups or backups semantically identical to the opened file
        guard let backupSession = try? DocumentSession.fromFile(path: latest.url.path) else {
            return nil
        }
        let compareColors = currentSnapshot.sourceFormat != .lpText
        if projectFingerprint(currentSnapshot, includeCategoryColors: compareColors)
            == projectFingerprint(backupSession.snapshot(), includeCategoryColors: compareColors) {
            return nil
        }
        return latest.url
    }

    private struct LabelFingerprint: Equatable {
        let xQuantized: Int
        let yQuantized: Int
        let categoryIndex: UInt32
        let text: String
    }

    private struct PageFingerprint: Equatable {
        let name: String
        let labels: [LabelFingerprint]
    }

    private struct CategoryFingerprint: Equatable {
        let name: String
        let colorHex: String?
    }

    private struct ProjectFingerprint: Equatable {
        let comment: String
        let categories: [CategoryFingerprint]
        let pages: [PageFingerprint]
    }

    private static func projectFingerprint(
        _ snapshot: ProjectSnapshot,
        includeCategoryColors: Bool
    ) -> ProjectFingerprint {
        let normalizedComment = snapshot.comment
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let categories = snapshot.categories.map { cat in
            CategoryFingerprint(
                name: cat.name,
                colorHex: includeCategoryColors ? cat.colorHex.uppercased() : nil
            )
        }
        let pages = snapshot.pages.map { page in
            PageFingerprint(
                name: page.name,
                labels: page.labels.map { label in
                    LabelFingerprint(
                        xQuantized: Int(round(label.x * 10_000.0)),
                        yQuantized: Int(round(label.y * 10_000.0)),
                        categoryIndex: label.categoryIndex,
                        text: label.effectiveText
                            .replacingOccurrences(of: "\r\n", with: "\n")
                            .replacingOccurrences(of: "\r", with: "\n")
                    )
                }
            )
        }
        return ProjectFingerprint(comment: normalizedComment, categories: categories, pages: pages)
    }

    private struct ProofreadLabelFingerprint: Equatable {
        let xQuantized: Int
        let yQuantized: Int
        let categoryIndex: UInt32
        let text: String
        let confirmed: Bool
        let deleted: Bool
        let originIndex: UInt32?
        let originText: String?
    }

    private struct ProofreadPageFingerprint: Equatable {
        let name: String
        let labels: [ProofreadLabelFingerprint]
    }

    private struct ProofreadProjectFingerprint: Equatable {
        let comment: String
        let categories: [String]
        let pages: [ProofreadPageFingerprint]
    }

    private static func proofreadProjectFingerprint(_ snapshot: ProjectSnapshot) -> ProofreadProjectFingerprint {
        let normalizedComment = snapshot.comment
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let categories = snapshot.categories.map(\.name)
        let pages = snapshot.pages.map { page in
            ProofreadPageFingerprint(
                name: page.name,
                labels: page.labels.map { label in
                    ProofreadLabelFingerprint(
                        xQuantized: Int(round(label.x * 10_000.0)),
                        yQuantized: Int(round(label.y * 10_000.0)),
                        categoryIndex: label.categoryIndex,
                        text: label.effectiveText
                            .replacingOccurrences(of: "\r\n", with: "\n")
                            .replacingOccurrences(of: "\r", with: "\n"),
                        confirmed: label.proofreadConfirmed,
                        deleted: label.isDeleted,
                        originIndex: label.originIndex,
                        originText: label.originText?
                            .replacingOccurrences(of: "\r\n", with: "\n")
                            .replacingOccurrences(of: "\r", with: "\n")
                    )
                }
            )
        }
        return ProofreadProjectFingerprint(comment: normalizedComment, categories: categories, pages: pages)
    }

    static func pruneOldProofreadBackups(in directory: URL, keep: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let sortedJson = entries
            .filter { $0.lastPathComponent.lowercased().hasSuffix(proofreadBackupJsonSuffix) }
            .sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lDate > rDate
            }
        if sortedJson.count > keep {
            for oldJson in sortedJson.dropFirst(keep) {
                let baseName = String(oldJson.lastPathComponent.dropLast(proofreadBackupJsonSuffix.count))
                let oldLp = directory.appendingPathComponent("\(baseName)\(proofreadBackupLpSuffix)")
                try? fm.removeItem(at: oldJson)
                try? fm.removeItem(at: oldLp)
            }
        }
    }

    static func pruneOldBackups(in directory: URL, keep: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let sorted = entries
            .filter { $0.pathExtension.lowercased() == backupExtension }
            .sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lDate > rDate
            }
        if sorted.count > keep {
            for oldURL in sorted.dropFirst(keep) {
                try? fm.removeItem(at: oldURL)
            }
        }
    }
}
