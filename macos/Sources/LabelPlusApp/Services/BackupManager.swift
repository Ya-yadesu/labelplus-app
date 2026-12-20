import Foundation
import LabelPlusEngine

/// Thin macOS facade delegating `.bak` backup layout, creation, pruning, and semantic diffing to `LabelPlusEngine`.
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

    private static func formatTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yy-MM-dd#HH-mm-ss"
        return formatter.string(from: date)
    }

    static func isProofreadBackupURL(_ url: URL) -> Bool {
        LabelPlusEngine.isProofreadBackupPath(path: url.path)
    }

    static func backupRootDirectory(for fileURL: URL) -> URL {
        URL(fileURLWithPath: LabelPlusEngine.backupRootDirectory(filePath: fileURL.path), isDirectory: true)
    }

    static func sourceBucketName(for fileURL: URL) -> String {
        LabelPlusEngine.backupSourceBucketName(filePath: fileURL.path)
    }

    static func backupDirectory(for fileURL: URL) -> URL {
        URL(fileURLWithPath: LabelPlusEngine.backupDirectory(filePath: fileURL.path), isDirectory: true)
    }

    static func inferredProjectDirectory(forBackupURL bakURL: URL) -> URL {
        URL(
            fileURLWithPath: LabelPlusEngine.inferredProjectDirectoryForBackup(backupPath: bakURL.path),
            isDirectory: true
        )
    }

    static func inferredSourceFilename(forBackupURL bakURL: URL) -> String? {
        LabelPlusEngine.inferredSourceFilenameForBackup(backupPath: bakURL.path)
    }

    static func inferredSourceFormat(forBackupURL bakURL: URL, fallback: DocumentFormat) -> DocumentFormat {
        LabelPlusEngine.inferredSourceFormatForBackup(backupPath: bakURL.path, fallback: fallback)
    }

    static func createBackup(
        session: DocumentSession,
        for fileURL: URL,
        date: Date = Date()
    ) throws -> URL {
        let path = try LabelPlusEngine.createStandardBackup(
            session: session,
            filePath: fileURL.path,
            timestampName: formatTimestamp(date),
            maxRetained: UInt32(maxRetainedBackups)
        )
        return URL(fileURLWithPath: path)
    }

    static func createProofreadBackupPair(
        session: DocumentSession,
        for projectURL: URL,
        date: Date = Date()
    ) throws -> ProofreadBackupPair {
        let info = try LabelPlusEngine.createProofreadBackupPair(
            session: session,
            projectPath: projectURL.path,
            timestampName: formatTimestamp(date),
            maxRetained: UInt32(maxRetainedBackups)
        )
        return ProofreadBackupPair(
            timestampName: info.timestampName,
            jsonURL: URL(fileURLWithPath: info.jsonPath),
            lpURL: info.lpPath.map(URL.init(fileURLWithPath:)),
            modDate: info.modTimestampSecs > 0
                ? Date(timeIntervalSince1970: info.modTimestampSecs)
                : date
        )
    }

    static func findNewerDifferentProofreadBackup(
        for projectURL: URL,
        currentSnapshot: ProjectSnapshot
    ) -> ProofreadBackupPair? {
        guard let info = LabelPlusEngine.findNewerDifferentProofreadBackup(
            projectPath: projectURL.path,
            currentSnapshot: currentSnapshot
        ) else {
            return nil
        }
        return ProofreadBackupPair(
            timestampName: info.timestampName,
            jsonURL: URL(fileURLWithPath: info.jsonPath),
            lpURL: info.lpPath.map(URL.init(fileURLWithPath:)),
            modDate: Date(timeIntervalSince1970: info.modTimestampSecs)
        )
    }

    static func findNewerDifferentBackup(
        for fileURL: URL,
        currentSnapshot: ProjectSnapshot
    ) -> URL? {
        LabelPlusEngine.findNewerDifferentBackup(
            filePath: fileURL.path,
            currentSnapshot: currentSnapshot
        ).map(URL.init(fileURLWithPath:))
    }

    static func pruneOldProofreadBackups(in directory: URL, keep: Int) {
        LabelPlusEngine.pruneOldProofreadBackups(
            directoryPath: directory.path,
            keep: UInt32(max(0, keep))
        )
    }

    static func pruneOldBackups(in directory: URL, keep: Int) {
        LabelPlusEngine.pruneOldBackups(
            directoryPath: directory.path,
            keep: UInt32(max(0, keep))
        )
    }
}
