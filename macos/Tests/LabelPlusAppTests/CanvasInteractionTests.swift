import CoreGraphics
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class CanvasInteractionTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.canvas.\(UUID().uuidString)"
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

    func testCursorAnchoredZoomKeepsAnchorPixelStationary() {
        let baseSize = CGSize(width: 1000, height: 1500)
        let viewport = CGSize(width: 500, height: 600)
        let oldScale = 1.0
        let newScale = 2.0
        let initialOrigin = CGPoint(x: 200, y: 300)
        let anchorInViewport = CGPoint(x: 180, y: 240)

        let oldMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: baseSize,
            scale: oldScale,
            viewportSize: viewport
        )
        let newMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: baseSize,
            scale: newScale,
            viewportSize: viewport
        )

        // Normalized image coordinate under cursor BEFORE zooming
        let docBeforeX = initialOrigin.x + anchorInViewport.x
        let docBeforeY = initialOrigin.y + anchorInViewport.y
        let uBefore = (docBeforeX - oldMetrics.imageOrigin.x) / oldMetrics.scaledSize.width
        let vBefore = (docBeforeY - oldMetrics.imageOrigin.y) / oldMetrics.scaledSize.height

        let newOrigin = CanvasViewportMath.zoomAnchoredOrigin(
            oldScale: oldScale,
            newScale: newScale,
            oldBaseSize: baseSize,
            newBaseSize: baseSize,
            viewportSize: viewport,
            currentClipOrigin: initialOrigin,
            anchorInViewport: anchorInViewport
        )

        // Normalized image coordinate under the same cursor position AFTER zooming must match exactly
        let docAfterX = newOrigin.x + anchorInViewport.x
        let docAfterY = newOrigin.y + anchorInViewport.y
        let uAfter = (docAfterX - newMetrics.imageOrigin.x) / newMetrics.scaledSize.width
        let vAfter = (docAfterY - newMetrics.imageOrigin.y) / newMetrics.scaledSize.height

        XCTAssertEqual(uAfter, uBefore, accuracy: 1e-6)
        XCTAssertEqual(vAfter, vBefore, accuracy: 1e-6)
    }

    func testCenteredClipOriginCentersLabelAndClampsAtEdges() {
        let baseSize = CGSize(width: 1000, height: 2000)
        let viewport = CGSize(width: 400, height: 500)
        let scale = 1.0
        let metrics = CanvasViewportMath.layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewport
        )

        // Center interior point (0.5, 0.5)
        let midOrigin = CanvasViewportMath.centeredClipOrigin(
            normalizedX: 0.5,
            normalizedY: 0.5,
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewport
        )
        let expectedMidX = metrics.imageOrigin.x + 500.0 - 200.0
        let expectedMidY = metrics.imageOrigin.y + 1000.0 - 250.0
        XCTAssertEqual(midOrigin.x, expectedMidX, accuracy: 1e-6)
        XCTAssertEqual(midOrigin.y, expectedMidY, accuracy: 1e-6)

        // Top-left corner (0.01, 0.01) clamps cleanly to (0, 0)
        let topLeftOrigin = CanvasViewportMath.centeredClipOrigin(
            normalizedX: 0.01,
            normalizedY: 0.01,
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewport
        )
        XCTAssertEqual(topLeftOrigin, .zero)

        // Bottom-right corner (0.99, 0.99) clamps to max scroll bounds
        let bottomRightOrigin = CanvasViewportMath.centeredClipOrigin(
            normalizedX: 0.99,
            normalizedY: 0.99,
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewport
        )
        XCTAssertEqual(bottomRightOrigin.x, metrics.documentSize.width - viewport.width, accuracy: 1e-6)
        XCTAssertEqual(bottomRightOrigin.y, metrics.documentSize.height - viewport.height, accuracy: 1e-6)
    }

    func testHitTestPrefersTopmostPinAndMissesEmptyCanvas() {
        let labels = [
            LabelSnapshot(
                index: 0,
                runtimeId: 1,
                x: 0.5,
                y: 0.5,
                categoryIndex: 0,
                translation: "First",
                proofreadText: "",
                proofreadConfirmed: false,
                effectiveText: "First",
                layer: .translation,
                originIndex: nil,
                originX: nil,
                originY: nil,
                originCategoryIndex: nil,
                originText: nil,
                isDeleted: false
            ),
            LabelSnapshot(
                index: 1,
                runtimeId: 2,
                x: 0.505,
                y: 0.505,
                categoryIndex: 0,
                translation: "Topmost",
                proofreadText: "",
                proofreadConfirmed: false,
                effectiveText: "Topmost",
                layer: .translation,
                originIndex: nil,
                originX: nil,
                originY: nil,
                originCategoryIndex: nil,
                originText: nil,
                isDeleted: false
            ),
        ]
        let metrics = CanvasViewportMath.layoutMetrics(
            baseSize: CGSize(width: 1000, height: 1000),
            scale: 1.0,
            viewportSize: CGSize(width: 800, height: 800)
        )

        let overlapPoint = CGPoint(
            x: metrics.imageOrigin.x + 503,
            y: metrics.imageOrigin.y + 503
        )
        XCTAssertEqual(
            CanvasViewportMath.hitTestLabelIndex(
                atDocumentPoint: overlapPoint,
                labels: labels,
                metrics: metrics,
                effectivePinRadius: 20
            ),
            1
        )

        let emptyPoint = CGPoint(
            x: metrics.imageOrigin.x + 100,
            y: metrics.imageOrigin.y + 100
        )
        XCTAssertNil(
            CanvasViewportMath.hitTestLabelIndex(
                atDocumentPoint: emptyPoint,
                labels: labels,
                metrics: metrics,
                effectivePinRadius: 20
            )
        )
    }

    @MainActor
    func testAutoCenterSettingPersistenceAndOneShotRequestDispatch() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        // Default is enabled
        XCTAssertTrue(store.autoCenterLabel)
        store.autoCenterLabel = false
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(
            userDefaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)),
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        XCTAssertFalse(reloaded.autoCenterLabel)

        reloaded.autoCenterLabel = true
        let vm = WorkspaceViewModel(settingsStore: reloaded)
        vm.createNewDocumentFromFolder(
            directoryURL: FileManager.default.temporaryDirectory,
            selectedImageNames: ["001.jpg"]
        )
        vm.addLabel(x: 0.2, y: 0.3, translation: "A")
        vm.addLabel(x: 0.8, y: 0.7, translation: "B")

        // Selecting directly from canvas (`centerCanvas: false`) must NOT emit a center request
        let tokenBefore = vm.canvasCenterRequest?.token
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        XCTAssertEqual(vm.canvasCenterRequest?.token, tokenBefore)

        // Selecting from list or keyboard (`centerCanvas: true`) emits a one-shot center request
        vm.selectLabel(1, focusEditor: false, centerCanvas: true)
        let req1 = try XCTUnwrap(vm.canvasCenterRequest)
        XCTAssertEqual(req1.x, 0.8, accuracy: 1e-6)
        XCTAssertEqual(req1.y, 0.7, accuracy: 1e-6)
        XCTAssertTrue(req1.animated)

        // Disabling setting suppresses subsequent requests
        reloaded.autoCenterLabel = false
        vm.selectLabel(0, focusEditor: false, centerCanvas: true)
        XCTAssertEqual(vm.canvasCenterRequest?.token, req1.token)
    }

    @MainActor
    func testOpenFileRestoresCachedImageURLAndDefersAutoCenterUntilImageLoads() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-open-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let img1 = tempDir.appendingPathComponent("001.jpg")
        let img2 = tempDir.appendingPathComponent("002.jpg")
        try Data("fake1".utf8).write(to: img1)
        try Data("fake2".utf8).write(to: img2)

        // Save a 2-page LP file with a label on page 2
        let docURL = tempDir.appendingPathComponent("chapter.txt")
        let seedSession = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try seedSession.addLabel(pageIndex: 0, x: 0.1, y: 0.1, categoryIndex: 0, translation: "P1")
        _ = try seedSession.addLabel(pageIndex: 1, x: 0.75, y: 0.65, categoryIndex: 0, translation: "P2 target")
        try seedSession.saveToFile(path: docURL.path, format: .lpText)

        // Persist prior reading progress on page index 1, label index 0
        store.recordRecentFile(url: docURL, pageIndex: 1, labelIndex: 0)
        store.updateRecentProgress(url: docURL, pageIndex: 1, labelIndex: 0)
        store.autoCenterLabel = true

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: docURL, skipUnsavedCheck: true, promptForBackup: false)

        // Fix #1: cachedCurrentImageURL must match restored page 2 (002.jpg), NOT page 1 (001.jpg)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.cachedCurrentImageURL?.lastPathComponent, "002.jpg")

        // Fix #2: because 002.jpg exists on disk and imageLoader hasn't decoded it yet,
        // canvasCenterRequest must be deferred instead of prematurely centering on 720x1000 placeholder
        XCTAssertNil(vm.canvasCenterRequest)

        // Also test cross-page jump deferring until image finishes loading
        vm.selectPage(0)
        XCTAssertEqual(vm.cachedCurrentImageURL?.lastPathComponent, "001.jpg")
        let tokenBeforeCross = vm.canvasCenterRequest?.token
        vm.selectNextLabel(crossPage: true) // crosses from page 0 label 0 -> page 1 label 0
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.cachedCurrentImageURL?.lastPathComponent, "002.jpg")
        XCTAssertEqual(vm.canvasCenterRequest?.token, tokenBeforeCross)
    }

    @MainActor
    func testConfirmAdvancesAcrossImagesAndStopsAtDocumentEnd() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        let vm = WorkspaceViewModel(settingsStore: store)
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.2, y: 0.2, translation: "A")
        vm.addLabel(x: 0.4, y: 0.4, translation: "B")
        vm.selectPage(0)

        vm.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm.currentLabel?.translation, "B")
        vm.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm.currentLabel?.translation, "B")

        vm.addPage(name: "02.jpg")
        vm.addPage(name: "03.jpg")
        vm.addLabel(x: 0.6, y: 0.6, translation: "C")
        vm.selectPage(0)
        vm.selectLabel(1)

        vm.selectNextLabel()
        XCTAssertEqual(vm.currentLabel?.translation, "A")
        vm.selectPreviousLabel()
        XCTAssertEqual(vm.currentLabel?.translation, "B")

        vm.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertNil(vm.selectedLabelIndex)
        vm.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm.selectedPageIndex, 2)
        XCTAssertEqual(vm.currentLabel?.translation, "C")
        vm.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm.selectedPageIndex, 2)
        XCTAssertEqual(vm.currentLabel?.translation, "C")
    }

    func testScrollGestureResolverLocksTrackpadPanAgainstMomentumModifierZoom() {
        var resolver = CanvasScrollGestureResolver()

        // Trackpad 2-finger pan starts without modifiers
        XCTAssertEqual(
            resolver.resolve(phase: .began, momentumPhase: [], modifierPressed: false, useWheelToScale: false),
            .pan
        )
        XCTAssertEqual(
            resolver.resolve(phase: .changed, momentumPhase: [], modifierPressed: false, useWheelToScale: false),
            .pan
        )
        XCTAssertEqual(
            resolver.resolve(phase: .ended, momentumPhase: [], modifierPressed: false, useWheelToScale: false),
            .pan
        )

        // User presses ⌘S during momentum glide -> MUST remain .pan, never mutate into runaway zoom!
        XCTAssertEqual(
            resolver.resolve(phase: [], momentumPhase: .changed, modifierPressed: true, useWheelToScale: false),
            .pan
        )
        XCTAssertEqual(
            resolver.resolve(phase: [], momentumPhase: .ended, modifierPressed: true, useWheelToScale: false),
            .pan
        )

        // Trackpad ⌘ + scroll starts as zoom; momentum tail after lifting fingers is ignored (no runaway zoom)
        XCTAssertEqual(
            resolver.resolve(phase: .began, momentumPhase: [], modifierPressed: true, useWheelToScale: false),
            .zoom
        )
        XCTAssertEqual(
            resolver.resolve(phase: .ended, momentumPhase: [], modifierPressed: true, useWheelToScale: false),
            .zoom
        )
        XCTAssertEqual(
            resolver.resolve(phase: [], momentumPhase: .changed, modifierPressed: false, useWheelToScale: false),
            .ignore
        )

        // Discrete mouse wheel tick (empty phases) responds directly to modifier/setting
        XCTAssertEqual(
            resolver.resolve(phase: [], momentumPhase: [], modifierPressed: true, useWheelToScale: false),
            .zoom
        )
        XCTAssertEqual(
            resolver.resolve(phase: [], momentumPhase: [], modifierPressed: false, useWheelToScale: true),
            .zoom
        )
    }
}
