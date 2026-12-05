import Combine
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class PerformanceAndPolishTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore(
        debounce: TimeInterval = 0
    ) throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.perf.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: debounce
        )
        return (store, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    // MARK: - #14 Eliminate Duplicate Sync + Async Snapshot Fetches

    @MainActor
    func testSingleEditFetchesSnapshotOnceAndSkipsAsyncDuplicate() async throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.4, y: 0.5, translation: "初始")
        try await Task.sleep(nanoseconds: 30_000_000)

        let fetchBefore = vm.snapshotFetchCount
        let skipsBefore = vm.listenerDuplicateSkipCount

        vm.updateSelectedTranslation("编辑后文本")
        XCTAssertEqual(vm.snapshotFetchCount, fetchBefore + 1)

        // Allow async EngineEventBridge Task to execute on MainActor
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertEqual(vm.snapshotFetchCount, fetchBefore + 1, "Async event bridge must skip duplicate FFI snapshot fetch")
        XCTAssertGreaterThan(vm.listenerDuplicateSkipCount, skipsBefore)

        // Deleting a label increments `sessionGeneration` on the same DocumentSession;
        // listener must remain bound (`self.session === boundSession`) rather than silently dying.
        vm.addLabel(x: 0.6, y: 0.6, translation: "第二条")
        let genBeforeDelete = vm.sessionGeneration
        vm.removeLabel(at: 0)
        XCTAssertGreaterThan(vm.sessionGeneration, genBeforeDelete)
        try await Task.sleep(nanoseconds: 30_000_000)

        let skipsAfterDelete = vm.listenerDuplicateSkipCount
        vm.updateSelectedTranslation("删后继续编辑")
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertGreaterThan(
            vm.listenerDuplicateSkipCount,
            skipsAfterDelete,
            "Listener must stay active on the same session after sessionGeneration increments"
        )
    }

    // MARK: - #24 Ultra-Tall Webtoon Tiled Rendering Threshold

    func testTiledRenderingThresholdTriggersForUltraTallWebtoons() {
        // Normal manga page at 100% stays on instant SwiftUI path
        XCTAssertFalse(
            CachedPageImage.shouldUseTiledRendering(
                pixelSize: CGSize(width: 1200, height: 1800),
                scaledSize: CGSize(width: 1200, height: 1800)
            )
        )
        // Ultra-tall webtoon strip exceeding Metal's Retina-safe dimension switches to CATiledLayer
        XCTAssertTrue(
            CachedPageImage.shouldUseTiledRendering(
                pixelSize: CGSize(width: 800, height: 24000),
                scaledSize: CGSize(width: 400, height: 12000)
            )
        )
        // Medium image zoomed heavily past threshold also switches cleanly to CATiledLayer
        XCTAssertTrue(
            CachedPageImage.shouldUseTiledRendering(
                pixelSize: CGSize(width: 3000, height: 4000),
                scaledSize: CGSize(width: 9000, height: 12000)
            )
        )
    }

    // MARK: - #25 Settings Write Debounce & Selective Workspace Forwarding

    @MainActor
    func testSettingsPersistenceDebounceAndSelectiveWorkspaceForwarding() async throws {
        let (store, suiteName) = try makeIsolatedStore(debounce: 0.08)
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        var vmChangeCount = 0
        let cancellable = vm.objectWillChange.sink { _ in
            vmChangeCount += 1
        }
        defer { cancellable.cancel() }

        // Burst of edits to non-workspace-chrome settings must coalesce writes and NOT redraw workspace
        for i in 0..<5 {
            store.ligatureRules.append(LigatureRuleItem(trigger: "k\(i)", replacement: "v\(i)"))
            store.quickInputItems.append(QuickInputItem(text: "q\(i)"))
        }
        XCTAssertEqual(store.settingsDiskWriteCount, 0, "Debounced writes should not hit disk synchronously on each keystroke")
        XCTAssertEqual(vmChangeCount, 0, "Editing ligature/quick-input rules must not invalidate WorkspaceViewModel")

        try await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertEqual(store.settingsDiskWriteCount, 1, "Rapid burst should coalesce into a single UserDefaults write")

        // Workspace-visible setting MUST notify WorkspaceViewModel
        store.showStatsBar.toggle()
        XCTAssertEqual(vmChangeCount, 1)

        // App resign-active notification must immediately flush pending debounced writes
        XCTAssertEqual(store.settingsDiskWriteCount, 1)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertEqual(store.settingsDiskWriteCount, 2)
    }

    // MARK: - #31 Reading Progress Dedup, Zero Redraw & Cross-Page Coalescing

    @MainActor
    func testReadingProgressDedupZeroRedrawAndCrossPageCoalescing() throws {
        let (store, suiteName) = try makeIsolatedStore(debounce: 0)
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let docURL = tempDir.appendingPathComponent("ch01.txt")
        let vm = WorkspaceViewModel(settingsStore: store)
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.2, y: 0.2, translation: "p1-1")
        vm.addLabel(x: 0.4, y: 0.4, translation: "p1-2")
        vm.addPage(name: "02.jpg")
        vm.addLabel(x: 0.3, y: 0.3, translation: "p2-1")
        vm.addLabel(x: 0.6, y: 0.6, translation: "p2-2")
        vm.selectPage(0)
        XCTAssertTrue(vm.saveDocument(to: docURL, format: .lpText))

        var storeObjectWillChangeCount = 0
        let cancellable = store.objectWillChange.sink { _ in
            storeObjectWillChangeCount += 1
        }
        defer { cancellable.cancel() }

        let writesBefore = store.progressDiskWriteCount

        // Changing label updates progress without firing AppSettingsStore.objectWillChange
        vm.selectLabel(1)
        XCTAssertEqual(storeObjectWillChangeCount, 0)
        XCTAssertEqual(store.progressDiskWriteCount, writesBefore + 1)

        // Selecting the exact same label again short-circuits with ZERO disk writes
        vm.selectLabel(1)
        XCTAssertEqual(store.progressDiskWriteCount, writesBefore + 1)

        // Cross-page backward jump from (page 0, label 0) -> (page 1, label 1) persists in ONE write, not two
        vm.selectLabel(0)
        let writesBeforeCrossPage = store.progressDiskWriteCount
        vm.selectPreviousLabel(crossPage: true)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 1)
        XCTAssertEqual(store.progressDiskWriteCount, writesBeforeCrossPage + 1)
        XCTAssertEqual(storeObjectWillChangeCount, 0)

        // Reload fresh store from UserDefaults and confirm persisted progress survives restart
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        let restored = reloaded.recentProgress(for: docURL)
        XCTAssertEqual(restored?.pageIndex, 1)
        XCTAssertEqual(restored?.labelIndex, 1)
    }

    // MARK: - #26 Ligature Prefix-Shadowing Detection

    func testLigaturePrefixShadowingDetection() {
        XCTAssertTrue(
            LigatureEngine.detectPrefixShadowing(in: LigatureRuleItem.defaultItems).isEmpty,
            "Default ligature rules should have no prefix shadowing"
        )

        let shadowedRules = [
            LigatureRuleItem(trigger: "c", replacement: "©"),
            LigatureRuleItem(trigger: "cc", replacement: "◎"),
            LigatureRuleItem(trigger: "st", replacement: "☆"),
            LigatureRuleItem(trigger: "star", replacement: "⭐"),
            LigatureRuleItem(trigger: "music", replacement: "♪"),
        ]
        let warnings = LigatureEngine.detectPrefixShadowing(in: shadowedRules)
        XCTAssertEqual(
            warnings,
            [
                LigatureShadowWarning(shadowedTrigger: "cc", shadowingTrigger: "c"),
                LigatureShadowWarning(shadowedTrigger: "star", shadowingTrigger: "st"),
            ]
        )

        // Exact duplicate triggers are also detected
        XCTAssertTrue(LigatureEngine.detectDuplicateTriggers(in: LigatureRuleItem.defaultItems).isEmpty)
        let dupRules = [
            LigatureRuleItem(trigger: "cc", replacement: "◎"),
            LigatureRuleItem(trigger: "cc", replacement: "○"),
            LigatureRuleItem(trigger: "star", replacement: "⭐"),
        ]
        XCTAssertEqual(LigatureEngine.detectDuplicateTriggers(in: dupRules), ["cc"])
    }
}
