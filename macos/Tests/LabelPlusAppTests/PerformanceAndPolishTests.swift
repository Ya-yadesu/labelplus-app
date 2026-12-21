import AppKit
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
            store.ligatureRules.append(LigatureRuleItem(trigger: "", replacement: "q\(i)", showInQuickInput: true))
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
            LigatureRuleItem(trigger: "star", replacement: "☆"),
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
            LigatureRuleItem(trigger: "star", replacement: "☆"),
        ]
        XCTAssertEqual(LigatureEngine.detectDuplicateTriggers(in: dupRules), ["cc"])
    }

    // MARK: - Sub-State Isolation (SearchReplaceState & WorkspaceSheetRouter)

    @MainActor
    func testSearchStateAndSheetRouterChangesDoNotInvalidateWorkspaceViewModel() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.2, y: 0.2, translation: "Hello world, hello!")

        var vmChangeCount = 0
        let cancellable = vm.objectWillChange.sink { _ in
            vmChangeCount += 1
        }
        defer { cancellable.cancel() }

        // Search state updates must NOT trigger WorkspaceViewModel.objectWillChange
        vm.openSearchReplaceBar()
        vm.searchQuery = "hello"
        vm.replaceQuery = "hi"
        vm.searchIgnoreCase = false
        vm.searchUseRegex = true
        vm.refreshSearchMatches(autoJumpToFirst: false)
        XCTAssertEqual(vm.searchMatches.count, 1)

        // Sheet router updates must NOT trigger WorkspaceViewModel.objectWillChange
        vm.isShowingEnterProofreadSheet = true
        vm.isShowingPictureRemapSheet = true
        vm.isShowingMultiMergeSheet = true
        vm.isShowingFormatChecker = true
        vm.lastErrorMessage = "测试错误提示"
        vm.lastErrorMessage = nil
        vm.isShowingEnterProofreadSheet = false

        XCTAssertEqual(
            vmChangeCount,
            0,
            "Mutating SearchReplaceState or WorkspaceSheetRouter must not invalidate WorkspaceViewModel"
        )
    }

    // MARK: - Sliding-Window Page Image Preloading & In-Flight Coalescing

    @MainActor
    func testPageImageLoaderNeighborIndicesPrefetchAndInFlightCoalescing() async throws {
        // 1. Proximity-ordered neighbor indices (+1, -1, +2, -2, +3, -3)
        XCTAssertEqual(
            PageImageLoader.neighborIndices(around: 4, totalCount: 10, radius: 3),
            [5, 3, 6, 2, 7, 1]
        )
        XCTAssertEqual(
            PageImageLoader.neighborIndices(around: 0, totalCount: 5, radius: 3),
            [1, 2, 3]
        )
        XCTAssertEqual(
            PageImageLoader.neighborIndices(around: 4, totalCount: 5, radius: 3),
            [3, 2, 1]
        )
        XCTAssertTrue(PageImageLoader.neighborIndices(around: 0, totalCount: 1, radius: 3).isEmpty)

        // 2. Real temp files + instrumented decoder verifying prefetch caching & in-flight coalescing
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-prefetch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var urls: [URL] = []
        for i in 1...6 {
            let url = tempDir.appendingPathComponent("00\(i).jpg")
            try Data("img-\(i)".utf8).write(to: url)
            urls.append(url)
        }

        final class DecodeCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var counts: [String: Int] = [:]

            func record(_ path: String) {
                lock.lock()
                counts[path, default: 0] += 1
                lock.unlock()
            }

            func count(for path: String) -> Int {
                lock.lock()
                defer { lock.unlock() }
                return counts[path, default: 0]
            }
        }

        let counter = DecodeCounter()
        let loader = PageImageLoader(maxConcurrentPrefetches: 2) { url in
            counter.record(url.path)
            Thread.sleep(forTimeInterval: 0.03)
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 8,
                pixelsHigh: 8,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
            guard let cg = rep?.cgImage else { return nil }
            let size = CGSize(width: 8, height: 8)
            return CachedPageImage(image: NSImage(cgImage: cg, size: size), cgImage: cg, pixelSize: size, byteCost: 256)
        }

        // Load page 0 and prefetch neighbors [1, 2, 3]
        loader.load(url: urls[0])
        loader.prefetch(urls: [urls[1], urls[2], urls[3]])

        // Wait for background prefetches to complete
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(loader.isCached(url: urls[0]))
        XCTAssertTrue(loader.isCached(url: urls[1]))
        XCTAssertTrue(loader.isCached(url: urls[2]))
        XCTAssertTrue(loader.isCached(url: urls[3]))

        // Switching to prefetched page 1 must hit cache synchronously with zero loading state
        loader.load(url: urls[1])
        XCTAssertFalse(loader.isLoading)
        XCTAssertNotNil(loader.loadedImage)
        XCTAssertEqual(counter.count(for: urls[1].path), 1, "Prefetched image must not decode twice")

        // In-flight coalescing: start prefetching page 4, then immediately load page 4 -> only 1 decode!
        loader.prefetch(urls: [urls[4]])
        try await Task.sleep(nanoseconds: 5_000_000)
        loader.load(url: urls[4])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(loader.isLoading)
        XCTAssertNotNil(loader.loadedImage)
        XCTAssertEqual(counter.count(for: urls[4].path), 1, "Foreground load must coalesce with in-flight prefetch")

        // WorkspaceViewModel helper builds proximity-ordered neighbor URLs
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        let vm = WorkspaceViewModel(settingsStore: store)
        vm.createNewDocumentFromFolder(
            directoryURL: tempDir,
            selectedImageNames: (1...6).map { "00\($0).jpg" }
        )
        vm.selectPage(2) // 003.jpg
        let neighborNames = vm.prefetchNeighborImageURLs(radius: 2).map(\.lastPathComponent)
        XCTAssertEqual(neighborNames, ["004.jpg", "002.jpg", "005.jpg", "001.jpg"])

        // 3. Synchronous cache-hit swap on WorkspaceViewModel.selectPage (no 1-frame 720x1000 flash!)
        let pngDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-sync-swap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pngDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pngDir) }

        func writeTestPNG(to url: URL, width: Int, height: Int) throws {
            let rep = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: url)
        }

        try writeTestPNG(to: pngDir.appendingPathComponent("p1.png"), width: 48, height: 64)
        try writeTestPNG(to: pngDir.appendingPathComponent("p2.png"), width: 64, height: 96)

        let vmSync = WorkspaceViewModel(settingsStore: store)
        vmSync.createNewDocumentFromFolder(directoryURL: pngDir, selectedImageNames: ["p1.png", "p2.png"])
        // Allow initial page 0 load + page 1 background prefetch to complete
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(vmSync.isCurrentPageImageReady)
        XCTAssertEqual(vmSync.imageLoader.loadedImage?.pixelSize, CGSize(width: 48, height: 64))

        // Switching to prefetched p2.png MUST populate imageLoader synchronously BEFORE returning
        vmSync.selectPage(1)
        XCTAssertTrue(vmSync.isCurrentPageImageReady, "Prefetched page must be ready synchronously on Frame 1")
        XCTAssertFalse(vmSync.imageLoader.isLoading)
        XCTAssertEqual(vmSync.imageLoader.currentURL?.lastPathComponent, "p2.png")
        XCTAssertEqual(vmSync.imageLoader.loadedImage?.pixelSize, CGSize(width: 64, height: 96))
    }
}
