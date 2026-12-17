import Foundation

struct RecentFileEntry: Identifiable, Codable, Equatable {
    var path: String
    var lastPageIndex: Int
    var lastLabelIndex: Int
    var lastOpenedAt: TimeInterval

    var id: String { path }

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var displayName: String {
        url.lastPathComponent
    }
}

struct RecentFileProgress: Codable, Equatable {
    var lastPageIndex: Int
    var lastLabelIndex: Int
}

/// Isolated store for workspace-history and per-file path bindings:
/// recent files, per-file reading progress, custom proofread companion LP paths,
/// and custom images directory bindings.
///
/// Keeping these writes separate from `AppSettingsStore` ensures frequent file opens,
/// label/page progress updates, and path bindings never broadcast `AppSettingsStore.objectWillChange`
/// or rewrite the full preferences payload.
@MainActor
final class WorkspaceHistoryStore: ObservableObject {
    nonisolated static let maxRecentFilesCount = 20

    @Published private(set) var recentFiles: [RecentFileEntry] = []

    private let userDefaults: UserDefaults
    private let storageKeyPrefix: String
    private let persistDebounceInterval: TimeInterval
    private var recentProgressByPath: [String: RecentFileProgress] = [:]
    private var proofreadCompanionLPByProjectPath: [String: String] = [:]
    private var imagesDirectoryByFilePath: [String: String] = [:]
    private var hasPendingRecentFilesPersist = false
    private var hasPendingProgressPersist = false
    private var recentFilesPersistWorkItem: DispatchWorkItem?
    private var progressPersistWorkItem: DispatchWorkItem?

    private(set) var recentFilesDiskWriteCount: Int = 0
    private(set) var progressDiskWriteCount: Int = 0

    private var recentFilesStorageKey: String {
        "\(storageKeyPrefix).recentFiles"
    }

    private var progressStorageKey: String {
        "\(storageKeyPrefix).recentProgress"
    }

    private var proofreadCompanionStorageKey: String {
        "\(storageKeyPrefix).proofreadCompanions"
    }

    private var imagesDirectoryStorageKey: String {
        "\(storageKeyPrefix).imagesDirectories"
    }

    init(
        userDefaults: UserDefaults = .standard,
        storageKeyPrefix: String = AppSettingsStore.defaultStorageKey,
        persistDebounceInterval: TimeInterval = 0.25,
        legacyRecentFiles: [RecentFileEntry] = []
    ) {
        self.userDefaults = userDefaults
        self.storageKeyPrefix = storageKeyPrefix
        self.persistDebounceInterval = max(0, persistDebounceInterval)

        let loadedRecentFiles: [RecentFileEntry]
        if let data = userDefaults.data(forKey: "\(storageKeyPrefix).recentFiles"),
           let decoded = try? JSONDecoder().decode([RecentFileEntry].self, from: data) {
            loadedRecentFiles = decoded
        } else {
            loadedRecentFiles = legacyRecentFiles
            if !legacyRecentFiles.isEmpty,
               let encoded = try? JSONEncoder().encode(legacyRecentFiles) {
                userDefaults.set(encoded, forKey: "\(storageKeyPrefix).recentFiles")
            }
        }
        self.recentFiles = loadedRecentFiles

        // Seed per-file reading progress from recent entries, then overlay the dedicated
        // lightweight progress store so frequent label clicks never rewrite the full list.
        var progressMap: [String: RecentFileProgress] = [:]
        for entry in loadedRecentFiles {
            progressMap[entry.path] = RecentFileProgress(
                lastPageIndex: entry.lastPageIndex,
                lastLabelIndex: entry.lastLabelIndex
            )
        }
        if let progressData = userDefaults.data(forKey: "\(storageKeyPrefix).recentProgress"),
           let decodedProgress = try? JSONDecoder().decode([String: RecentFileProgress].self, from: progressData) {
            for (path, progress) in decodedProgress {
                progressMap[path] = progress
            }
        }
        self.recentProgressByPath = progressMap

        if let compData = userDefaults.data(forKey: "\(storageKeyPrefix).proofreadCompanions"),
           let decodedComp = try? JSONDecoder().decode([String: String].self, from: compData) {
            self.proofreadCompanionLPByProjectPath = decodedComp
        }

        if let imgDirData = userDefaults.data(forKey: "\(storageKeyPrefix).imagesDirectories"),
           let decodedImgDirs = try? JSONDecoder().decode([String: String].self, from: imgDirData) {
            self.imagesDirectoryByFilePath = decodedImgDirs
        }
    }

    deinit {
        recentFilesPersistWorkItem?.cancel()
        progressPersistWorkItem?.cancel()
    }

    // MARK: - Recent Files & Work Progress

    func recordRecentFile(url: URL, pageIndex: Int = 0, labelIndex: Int = 0) {
        let path = url.standardizedFileURL.path
        let existingProgress = recentProgressByPath[path] ?? recentFiles.first(where: { $0.path == path }).map {
            RecentFileProgress(lastPageIndex: $0.lastPageIndex, lastLabelIndex: $0.lastLabelIndex)
        }
        let resolvedProgress = existingProgress ?? RecentFileProgress(
            lastPageIndex: pageIndex,
            lastLabelIndex: labelIndex
        )
        recentProgressByPath[path] = resolvedProgress

        recentFiles.removeAll { $0.path == path }
        let entry = RecentFileEntry(
            path: path,
            lastPageIndex: resolvedProgress.lastPageIndex,
            lastLabelIndex: resolvedProgress.lastLabelIndex,
            lastOpenedAt: Date().timeIntervalSince1970
        )
        recentFiles.insert(entry, at: 0)
        if recentFiles.count > Self.maxRecentFilesCount {
            recentFiles = Array(recentFiles.prefix(Self.maxRecentFilesCount))
        }
        let validPaths = Set(recentFiles.map(\.path))
        recentProgressByPath = recentProgressByPath.filter { validPaths.contains($0.key) }
        scheduleRecentFilesPersist()
        scheduleProgressPersist()
    }

    func updateRecentProgress(url: URL, pageIndex: Int, labelIndex: Int?) {
        let path = url.standardizedFileURL.path
        guard recentFiles.contains(where: { $0.path == path }) else { return }
        let next = RecentFileProgress(lastPageIndex: pageIndex, lastLabelIndex: labelIndex ?? -1)
        // Short-circuit when page & label haven't changed (avoids redundant disk writes & view invalidations).
        if recentProgressByPath[path] == next {
            return
        }
        recentProgressByPath[path] = next
        scheduleProgressPersist()
    }

    func recentProgress(for url: URL) -> (pageIndex: Int, labelIndex: Int)? {
        let path = url.standardizedFileURL.path
        guard recentFiles.contains(where: { $0.path == path }) else { return nil }
        if let progress = recentProgressByPath[path] {
            return (progress.lastPageIndex, progress.lastLabelIndex)
        }
        guard let entry = recentFiles.first(where: { $0.path == path }) else { return nil }
        return (entry.lastPageIndex, entry.lastLabelIndex)
    }

    func removeRecentFile(path: String) {
        let countBefore = recentFiles.count
        recentFiles.removeAll { $0.path == path }
        if recentFiles.count != countBefore {
            scheduleRecentFilesPersist()
        }
        if recentProgressByPath.removeValue(forKey: path) != nil {
            scheduleProgressPersist()
        }
    }

    func clearRecentFiles() {
        if !recentFiles.isEmpty {
            recentFiles.removeAll()
            scheduleRecentFilesPersist()
        }
        if !recentProgressByPath.isEmpty {
            recentProgressByPath.removeAll()
            scheduleProgressPersist()
        }
    }

    // MARK: - Custom Proofread Companion LP Path Bindings

    func recordProofreadCompanionLP(projectURL: URL, lpURL: URL) {
        let key = projectURL.standardizedFileURL.path
        let val = lpURL.standardizedFileURL.path
        guard proofreadCompanionLPByProjectPath[key] != val else { return }
        proofreadCompanionLPByProjectPath[key] = val
        if let encoded = try? JSONEncoder().encode(proofreadCompanionLPByProjectPath) {
            userDefaults.set(encoded, forKey: proofreadCompanionStorageKey)
        }
    }

    func savedProofreadCompanionLP(for projectURL: URL) -> URL? {
        let key = projectURL.standardizedFileURL.path
        guard let raw = proofreadCompanionLPByProjectPath[key], !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: raw)
    }

    func resolvedProofreadCompanionLP(for projectURL: URL) -> URL {
        if let custom = savedProofreadCompanionLP(for: projectURL) {
            return custom
        }
        return Self.defaultProofreadCompanionLP(for: projectURL)
    }

    nonisolated static func defaultProofreadCompanionLP(for projectURL: URL) -> URL {
        let name = projectURL.lastPathComponent
        let dir = projectURL.deletingLastPathComponent()
        if name.lowercased().hasSuffix(".proofread.json"), name.count > ".proofread.json".count {
            let stem = String(name.dropLast(".proofread.json".count))
            return dir.appendingPathComponent("\(stem).txt")
        }
        let stem = projectURL.deletingPathExtension().lastPathComponent
        return dir.appendingPathComponent("\(stem).txt")
    }

    // MARK: - Custom Images Directory Bindings

    func recordImagesDirectory(_ directoryURL: URL?, for fileURL: URL) {
        let key = fileURL.standardizedFileURL.path
        let defaultDirPath = fileURL.deletingLastPathComponent().standardizedFileURL.path
        let targetPath = directoryURL?.standardizedFileURL.path
        if let targetPath, !targetPath.isEmpty, targetPath != defaultDirPath {
            guard imagesDirectoryByFilePath[key] != targetPath else { return }
            imagesDirectoryByFilePath[key] = targetPath
        } else {
            guard imagesDirectoryByFilePath.removeValue(forKey: key) != nil else { return }
        }
        if let encoded = try? JSONEncoder().encode(imagesDirectoryByFilePath) {
            userDefaults.set(encoded, forKey: imagesDirectoryStorageKey)
        }
    }

    func savedImagesDirectory(for fileURL: URL) -> URL? {
        let key = fileURL.standardizedFileURL.path
        guard let raw = imagesDirectoryByFilePath[key], !raw.isEmpty else {
            return nil
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: raw, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }

    // MARK: - Persistence

    func flushPendingPersistence() {
        recentFilesPersistWorkItem?.cancel()
        recentFilesPersistWorkItem = nil
        if hasPendingRecentFilesPersist {
            writeRecentFilesNow()
        }

        progressPersistWorkItem?.cancel()
        progressPersistWorkItem = nil
        if hasPendingProgressPersist {
            writeRecentProgressNow()
        }
    }

    private func scheduleRecentFilesPersist() {
        hasPendingRecentFilesPersist = true
        guard persistDebounceInterval > 0 else {
            writeRecentFilesNow()
            return
        }
        recentFilesPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.writeRecentFilesNow()
            }
        }
        recentFilesPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + persistDebounceInterval, execute: workItem)
    }

    private func scheduleProgressPersist() {
        hasPendingProgressPersist = true
        guard persistDebounceInterval > 0 else {
            writeRecentProgressNow()
            return
        }
        progressPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.writeRecentProgressNow()
            }
        }
        progressPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + persistDebounceInterval, execute: workItem)
    }

    private func writeRecentFilesNow() {
        hasPendingRecentFilesPersist = false
        recentFilesPersistWorkItem = nil

        let synced = recentFiles.map { entry -> RecentFileEntry in
            var copy = entry
            if let progress = recentProgressByPath[entry.path] {
                copy.lastPageIndex = progress.lastPageIndex
                copy.lastLabelIndex = progress.lastLabelIndex
            }
            return copy
        }
        if let encoded = try? JSONEncoder().encode(synced) {
            userDefaults.set(encoded, forKey: recentFilesStorageKey)
            recentFilesDiskWriteCount += 1
        }
    }

    private func writeRecentProgressNow() {
        hasPendingProgressPersist = false
        progressPersistWorkItem = nil

        if let encoded = try? JSONEncoder().encode(recentProgressByPath) {
            userDefaults.set(encoded, forKey: progressStorageKey)
            progressDiskWriteCount += 1
        }
    }
}
