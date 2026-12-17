import AppKit
import Combine
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class WorkspaceStateIsolationTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.state_isolation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        return (store, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    // MARK: - HUD & Status Message Isolation

    @MainActor
    func testHUDStateAndStatusMessageDoNotFireWorkspaceViewModelObjectWillChange() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var vmBroadcastCount = 0
        var hudBroadcastCount = 0
        var cancellables: Set<AnyCancellable> = []

        vm.objectWillChange.sink { vmBroadcastCount += 1 }.store(in: &cancellables)
        vm.hudState.objectWillChange.sink { hudBroadcastCount += 1 }.store(in: &cancellables)

        vm.hudState.elapsedSeconds += 1
        vm.hudState.lastBackupDate = Date()
        vm.hudState.cursorCoords = (x: 0.42, y: 0.68)
        vm.statusMessage = "已保存测试文档"

        XCTAssertEqual(vmBroadcastCount, 0, "HUD & statusMessage updates must not broadcast WorkspaceViewModel.objectWillChange")
        XCTAssertEqual(hudBroadcastCount, 4)
        XCTAssertEqual(vm.statusMessage, "已保存测试文档")
        XCTAssertEqual(vm.hudState.statusMessage, "已保存测试文档")
    }

    // MARK: - Update Check State Isolation

    @MainActor
    func testUpdateCheckStateDoesNotFireWorkspaceViewModelObjectWillChange() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var vmBroadcastCount = 0
        var updateBroadcastCount = 0
        var cancellables: Set<AnyCancellable> = []

        vm.objectWillChange.sink { vmBroadcastCount += 1 }.store(in: &cancellables)
        vm.updateState.objectWillChange.sink { updateBroadcastCount += 1 }.store(in: &cancellables)

        vm.isCheckingUpdates = true
        XCTAssertTrue(vm.updateState.isCheckingUpdates)
        vm.isCheckingUpdates = false
        XCTAssertFalse(vm.updateState.isCheckingUpdates)

        XCTAssertEqual(vmBroadcastCount, 0, "isCheckingUpdates must not broadcast WorkspaceViewModel.objectWillChange")
        XCTAssertEqual(updateBroadcastCount, 2)
    }

    // MARK: - Existing Sub-States Remain Isolated

    @MainActor
    func testSearchStateAndSheetRouterRemainIsolatedFromWorkspaceViewModel() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var vmBroadcastCount = 0
        var searchBroadcastCount = 0
        var sheetBroadcastCount = 0
        var cancellables: Set<AnyCancellable> = []

        vm.objectWillChange.sink { vmBroadcastCount += 1 }.store(in: &cancellables)
        vm.searchState.objectWillChange.sink { searchBroadcastCount += 1 }.store(in: &cancellables)
        vm.sheetRouter.objectWillChange.sink { sheetBroadcastCount += 1 }.store(in: &cancellables)

        vm.searchState.isShowing = true
        vm.searchState.searchQuery = "测试"
        vm.lastErrorMessage = "模拟错误"
        vm.isShowingFormatChecker = true

        XCTAssertEqual(vmBroadcastCount, 0)
        XCTAssertEqual(searchBroadcastCount, 2)
        XCTAssertEqual(sheetBroadcastCount, 2)
    }

    // MARK: - Settings Export Preview Context Isolation

    @MainActor
    func testExportPreviewContextSyncsFileAndDirectoryWithoutReactingToHUDOrUpdateChanges() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var previewBroadcastCount = 0
        var cancellables: Set<AnyCancellable> = []

        vm.exportPreviewState.objectWillChange.sink { previewBroadcastCount += 1 }.store(in: &cancellables)

        // Unrelated high-frequency or UI-only changes must not notify Settings export preview
        vm.statusMessage = "状态更新"
        vm.hudState.elapsedSeconds += 5
        vm.isCheckingUpdates = true
        vm.canvasScale = 1.25
        XCTAssertEqual(previewBroadcastCount, 0)

        // Updating file / images directory syncs cleanly into exportPreviewState
        let dirURL = URL(fileURLWithPath: "/tmp/Manga/Ch09", isDirectory: true)
        let fileURL = dirURL.appendingPathComponent("ch09.txt")
        vm.currentFileURL = fileURL
        vm.imagesDirectoryURL = dirURL

        XCTAssertEqual(vm.exportPreviewState.currentFileURL, fileURL)
        XCTAssertEqual(vm.exportPreviewState.imagesDirectoryURL, dirURL)
        XCTAssertEqual(previewBroadcastCount, 2)
    }

    // MARK: - Settings Actions Boundary

    @MainActor
    func testSettingsActionsApplyPresetColorsWithoutObservingWorkspaceViewModel() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var presetSyncInvoked = false
        let actions = SettingsActions(
            checkForUpdates: {
                vm.isCheckingUpdates = true
                vm.isCheckingUpdates = false
            },
            applyPresetColors: {
                vm.applyPresetColorsToCurrentSession()
                presetSyncInvoked = true
            }
        )

        actions.applyPresetColors()
        XCTAssertTrue(presetSyncInvoked)
    }

    // MARK: - Canvas Viewport State Isolation

    @MainActor
    func testCanvasViewportStateDoesNotFireWorkspaceViewModelObjectWillChange() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var vmBroadcastCount = 0
        var viewportBroadcastCount = 0
        var hudBroadcastCount = 0
        var previewBroadcastCount = 0
        var cancellables: Set<AnyCancellable> = []

        vm.objectWillChange.sink { vmBroadcastCount += 1 }.store(in: &cancellables)
        vm.viewportState.objectWillChange.sink { viewportBroadcastCount += 1 }.store(in: &cancellables)
        vm.hudState.objectWillChange.sink { hudBroadcastCount += 1 }.store(in: &cancellables)
        vm.exportPreviewState.objectWillChange.sink { previewBroadcastCount += 1 }.store(in: &cancellables)

        vm.canvasScale = 1.35
        vm.canvasViewportSize = CGSize(width: 1120, height: 760)
        vm.canvasCenterRequest = CanvasCenterRequest(x: 0.4, y: 0.6, animated: false, token: 1)

        XCTAssertEqual(vmBroadcastCount, 0, "Canvas viewport changes must not broadcast WorkspaceViewModel.objectWillChange")
        XCTAssertEqual(hudBroadcastCount, 0)
        XCTAssertEqual(previewBroadcastCount, 0)
        XCTAssertEqual(viewportBroadcastCount, 3)
        XCTAssertEqual(vm.viewportState.scale, 1.35, accuracy: 0.0001)
        XCTAssertEqual(vm.viewportState.viewportSize, CGSize(width: 1120, height: 760))
        XCTAssertEqual(vm.viewportState.centerRequest?.token, 1)
    }

    // MARK: - Workspace History Store Isolation

    @MainActor
    func testWorkspaceHistoryMutationsDoNotFireAppSettingsStoreObjectWillChangeOrRewriteSettings() throws {
        let suiteName = "com.labelplus.history_isolation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaults(suiteName) }

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )

        var settingsBroadcastCount = 0
        var historyBroadcastCount = 0
        var cancellables: Set<AnyCancellable> = []

        store.objectWillChange.sink { settingsBroadcastCount += 1 }.store(in: &cancellables)
        store.historyStore.objectWillChange.sink { historyBroadcastCount += 1 }.store(in: &cancellables)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-history-iso-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileA = dir.appendingPathComponent("ch01.txt")
        let projectA = dir.appendingPathComponent("ch01.proofread.json")
        let customImgDir = dir.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: customImgDir, withIntermediateDirectories: true)

        store.recordRecentFile(url: fileA, pageIndex: 0, labelIndex: 0)
        let afterRecordBroadcasts = historyBroadcastCount
        XCTAssertGreaterThan(afterRecordBroadcasts, 0)

        // Progress updates and path bindings must not broadcast either AppSettingsStore or WorkspaceHistoryStore
        store.updateRecentProgress(url: fileA, pageIndex: 2, labelIndex: 4)
        store.recordProofreadCompanionLP(projectURL: projectA, lpURL: fileA)
        store.recordImagesDirectory(customImgDir, for: fileA)
        XCTAssertEqual(historyBroadcastCount, afterRecordBroadcasts)

        store.removeRecentFile(path: fileA.standardizedFileURL.path)
        store.clearRecentFiles()

        XCTAssertEqual(
            settingsBroadcastCount,
            0,
            "History & path-binding writes must never fire AppSettingsStore.objectWillChange"
        )
        XCTAssertEqual(
            store.settingsDiskWriteCount,
            0,
            "History & path-binding writes must never rewrite the full settings payload"
        )
    }

    @MainActor
    func testWorkspaceHistoryStoreMigratesLegacyRecentFilesAndPersistsBindings() throws {
        let suiteName = "com.labelplus.history_migration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-history-mig-\(UUID().uuidString)", isDirectory: true)
        let customImgDir = dir.appendingPathComponent("pages", isDirectory: true)
        try FileManager.default.createDirectory(at: customImgDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacyFile = dir.appendingPathComponent("legacy.txt")
        let legacyJSON = """
        {
            "recentFiles": [
                {
                    "path": "\(legacyFile.standardizedFileURL.path)",
                    "lastPageIndex": 3,
                    "lastLabelIndex": 7,
                    "lastOpenedAt": 1700000000
                }
            ]
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "settings")

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )
        XCTAssertEqual(store.historyStore.recentFiles.map(\.path), [legacyFile.standardizedFileURL.path])
        XCTAssertEqual(store.recentProgress(for: legacyFile)?.pageIndex, 3)
        XCTAssertEqual(store.recentProgress(for: legacyFile)?.labelIndex, 7)

        let projectURL = dir.appendingPathComponent("legacy.proofread.json")
        store.recordProofreadCompanionLP(projectURL: projectURL, lpURL: legacyFile)
        store.recordImagesDirectory(customImgDir, for: legacyFile)
        // Triggering a settings write (which clears legacy payload.recentFiles) must not lose migrated entries
        store.showStatsBar.toggle()
        store.updateRecentProgress(url: legacyFile, pageIndex: 4, labelIndex: 2)
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        XCTAssertEqual(reloaded.historyStore.recentFiles.map(\.path), [legacyFile.standardizedFileURL.path])
        XCTAssertEqual(reloaded.recentProgress(for: legacyFile)?.pageIndex, 4)
        XCTAssertEqual(reloaded.recentProgress(for: legacyFile)?.labelIndex, 2)
        XCTAssertEqual(
            reloaded.savedProofreadCompanionLP(for: projectURL)?.standardizedFileURL,
            legacyFile.standardizedFileURL
        )
        XCTAssertEqual(
            reloaded.savedImagesDirectory(for: legacyFile)?.standardizedFileURL,
            customImgDir.standardizedFileURL
        )
    }
}
