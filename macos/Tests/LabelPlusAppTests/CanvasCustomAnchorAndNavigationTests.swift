import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class CanvasCustomAnchorAndNavigationTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, UserDefaults, String) {
        let suiteName = "com.labelplus.phase0.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        return (store, defaults, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    // MARK: - 1. Asymmetric Overscroll Stage, Corner Anchoring, Zoom & Resize Stability

    func testOverscrollStageAndAnchoredClipOriginPlaceAllFourCornersExactlyAtArbitraryAnchors() {
        let baseSize = CGSize(width: 900, height: 1400)
        let viewport = CGSize(width: 1000, height: 760)
        let scale = 0.85

        let anchors: [CanvasViewportAnchor] = [
            CanvasViewportAnchor(x: 0.25, y: 0.30),
            CanvasViewportAnchor(x: 0.75, y: 0.65),
            CanvasViewportAnchor(x: 0.50, y: 0.50),
            CanvasViewportAnchor(x: 0.15, y: 0.85),
        ]
        let corners: [(Double, Double)] = [
            (0.02, 0.02),
            (0.98, 0.02),
            (0.98, 0.98),
            (0.02, 0.98),
        ]

        for anchor in anchors {
            let insets = CanvasViewportMath.stageInsets(
                viewportSize: viewport,
                anchor: anchor,
                overscrollEnabled: true
            )
            let metrics = CanvasViewportMath.layoutMetrics(
                baseSize: baseSize,
                scale: scale,
                viewportSize: viewport,
                stageInsets: insets
            )

            for (nx, ny) in corners {
                let origin = CanvasViewportMath.anchoredClipOrigin(
                    normalizedX: nx,
                    normalizedY: ny,
                    anchorInViewport: anchor,
                    baseSize: baseSize,
                    scale: scale,
                    viewportSize: viewport,
                    stageInsets: insets
                )
                let screenX = metrics.imageOrigin.x + CGFloat(nx) * metrics.scaledSize.width - origin.x
                let screenY = metrics.imageOrigin.y + CGFloat(ny) * metrics.scaledSize.height - origin.y
                XCTAssertEqual(screenX, viewport.width * CGFloat(anchor.x), accuracy: 0.001)
                XCTAssertEqual(screenY, viewport.height * CGFloat(anchor.y), accuracy: 0.001)
            }
        }
    }

    func testZoomAndViewportResizePreserveImagePointUnderAsymmetricOverscrollStage() {
        let baseSize = CGSize(width: 800, height: 1200)
        let oldVP = CGSize(width: 960, height: 720)
        let newVP = CGSize(width: 680, height: 720)
        let anchor = CanvasViewportAnchor(x: 0.32, y: 0.42)

        let oldInsets = CanvasViewportMath.stageInsets(
            viewportSize: oldVP,
            anchor: anchor,
            overscrollEnabled: true
        )
        let initialOrigin = CanvasViewportMath.anchoredClipOrigin(
            normalizedX: 0.40,
            normalizedY: 0.60,
            anchorInViewport: anchor,
            baseSize: baseSize,
            scale: 1.0,
            viewportSize: oldVP,
            stageInsets: oldInsets
        )

        // 1. Zooming around arbitrary cursor point keeps the underlying image coordinate stationary
        let cursorInVP = CGPoint(x: 310, y: 280)
        let oldMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: baseSize,
            scale: 1.0,
            viewportSize: oldVP,
            stageInsets: oldInsets
        )
        let uBefore = (initialOrigin.x + cursorInVP.x - oldMetrics.imageOrigin.x) / oldMetrics.scaledSize.width
        let vBefore = (initialOrigin.y + cursorInVP.y - oldMetrics.imageOrigin.y) / oldMetrics.scaledSize.height

        let zoomedOrigin = CanvasViewportMath.zoomAnchoredOrigin(
            oldScale: 1.0,
            newScale: 1.6,
            oldBaseSize: baseSize,
            viewportSize: oldVP,
            currentClipOrigin: initialOrigin,
            anchorInViewport: cursorInVP,
            oldStageInsets: oldInsets,
            newStageInsets: oldInsets
        )
        let zoomedMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: baseSize,
            scale: 1.6,
            viewportSize: oldVP,
            stageInsets: oldInsets
        )
        let uAfter = (zoomedOrigin.x + cursorInVP.x - zoomedMetrics.imageOrigin.x) / zoomedMetrics.scaledSize.width
        let vAfter = (zoomedOrigin.y + cursorInVP.y - zoomedMetrics.imageOrigin.y) / zoomedMetrics.scaledSize.height
        XCTAssertEqual(uAfter, uBefore, accuracy: 0.0005)
        XCTAssertEqual(vAfter, vBefore, accuracy: 0.0005)

        // 2. Resizing viewport (e.g. toggling sidebar) keeps the image pixel at viewport center stationary
        let newInsets = CanvasViewportMath.stageInsets(
            viewportSize: newVP,
            anchor: anchor,
            overscrollEnabled: true
        )
        let centerBeforeU = (initialOrigin.x + oldVP.width * 0.5 - oldMetrics.imageOrigin.x) / oldMetrics.scaledSize.width
        let centerBeforeV = (initialOrigin.y + oldVP.height * 0.5 - oldMetrics.imageOrigin.y) / oldMetrics.scaledSize.height

        let resizedOrigin = CanvasViewportMath.viewportResizeAnchoredOrigin(
            oldViewportSize: oldVP,
            newViewportSize: newVP,
            baseSize: baseSize,
            scale: 1.0,
            currentClipOrigin: initialOrigin,
            oldStageInsets: oldInsets,
            newStageInsets: newInsets
        )
        let resizedMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: baseSize,
            scale: 1.0,
            viewportSize: newVP,
            stageInsets: newInsets
        )
        let centerAfterU = (resizedOrigin.x + newVP.width * 0.5 - resizedMetrics.imageOrigin.x) / resizedMetrics.scaledSize.width
        let centerAfterV = (resizedOrigin.y + newVP.height * 0.5 - resizedMetrics.imageOrigin.y) / resizedMetrics.scaledSize.height
        XCTAssertEqual(centerAfterU, centerBeforeU, accuracy: 0.0005)
        XCTAssertEqual(centerAfterV, centerBeforeV, accuracy: 0.0005)
    }

    // MARK: - 2. Custom Anchor Persistence, Clamping & Picker Lifecycle

    @MainActor
    func testCustomAnchorSettingsPersistenceClampingAndPickerWorkflow() throws {
        let (store, defaults, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        XCTAssertTrue(store.overscrollStageEnabled)
        XCTAssertEqual(store.classicCanvasAnchor, .center)
        XCTAssertEqual(store.focusCanvasAnchor, .center)

        // Clamping to [0.15, 0.85]^2
        store.classicCanvasAnchor = CanvasViewportAnchor(x: 0.01, y: 0.99)
        XCTAssertEqual(store.classicCanvasAnchor, CanvasViewportAnchor(x: 0.15, y: 0.85))
        store.focusCanvasAnchor = CanvasViewportAnchor(x: 0.35, y: 0.40)
        store.overscrollStageEnabled = false
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        XCTAssertFalse(reloaded.overscrollStageEnabled)
        XCTAssertEqual(reloaded.classicCanvasAnchor, CanvasViewportAnchor(x: 0.15, y: 0.85))
        XCTAssertEqual(reloaded.focusCanvasAnchor, CanvasViewportAnchor(x: 0.35, y: 0.40))

        // Picker lifecycle on blank workspace (no open document)
        let vm = WorkspaceViewModel(settingsStore: reloaded)
        reloaded.autoCenterLabel = false
        var endedCount = 0
        vm.onAnchorPickingEnded = { endedCount += 1 }

        vm.beginCanvasAnchorPicking()
        XCTAssertTrue(vm.viewportState.isPickingAnchor)

        // Cancel leaves persisted anchor unchanged and invokes restore hook
        vm.cancelCanvasAnchorPicking()
        XCTAssertFalse(vm.viewportState.isPickingAnchor)
        XCTAssertEqual(endedCount, 1)
        XCTAssertEqual(reloaded.classicCanvasAnchor, CanvasViewportAnchor(x: 0.15, y: 0.85))

        // Commit on blank workspace updates anchor, enables autoCenterLabel, and ends picking
        vm.beginCanvasAnchorPicking()
        vm.commitPickedCanvasAnchor(CanvasViewportAnchor(x: 0.62, y: 0.34))
        XCTAssertFalse(vm.viewportState.isPickingAnchor)
        XCTAssertEqual(endedCount, 2)
        XCTAssertEqual(reloaded.classicCanvasAnchor.x, 0.62, accuracy: 0.0001)
        XCTAssertEqual(reloaded.classicCanvasAnchor.y, 0.34, accuracy: 0.0001)
        XCTAssertTrue(reloaded.autoCenterLabel)

        // Commit with an active label triggers immediate live centering preview
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.25, y: 0.75, translation: "预览定位")
        let tokenBefore = vm.canvasCenterRequest?.token
        vm.beginCanvasAnchorPicking()
        vm.commitPickedCanvasAnchor(CanvasViewportAnchor(x: 0.70, y: 0.28))
        XCTAssertNotEqual(vm.canvasCenterRequest?.token, tokenBefore)
        XCTAssertEqual(vm.canvasCenterRequest?.x ?? -1, 0.25, accuracy: 0.0001)
        XCTAssertEqual(vm.canvasCenterRequest?.y ?? -1, 0.75, accuracy: 0.0001)
    }

    // MARK: - 3. Unified LabelNavigationQueue (Empty Pages, Soft-Deleted Pages & Four Filters)

    @MainActor
    func testLabelNavigationQueueSkipsEmptyPagesSoftDeletedLabelsAndRespectsFilters() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-nav-queue-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Page 0: 2 labels; Page 1: empty; Page 2: 1 label (will be soft-deleted); Page 3: 2 labels
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg", "02.jpg", "03.jpg", "04.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "P0-L0")
        _ = try seed.addLabel(pageIndex: 0, x: 0.4, y: 0.4, categoryIndex: 0, translation: "P0-L1")
        _ = try seed.addLabel(pageIndex: 2, x: 0.3, y: 0.3, categoryIndex: 0, translation: "P2-DEL")
        _ = try seed.addLabel(pageIndex: 3, x: 0.6, y: 0.6, categoryIndex: 0, translation: "P3-L0")
        _ = try seed.addLabel(pageIndex: 3, x: 0.8, y: 0.8, categoryIndex: 0, translation: "P3-L1")

        let vm = WorkspaceViewModel(settingsStore: store)
        let proofLPURL = dir.appendingPathComponent("chapter_校对.txt")
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: nil
            )
        )

        // Soft-delete the only label on Page 2 -> Page 2 becomes all-deleted
        vm.selectPage(2)
        vm.removeLabel(at: 0)
        // Modify P0-L1 text and confirm P0-L0
        vm.selectPage(0, selectingLabel: 1)
        vm.updateSelectedTranslation("P0-L1-已改")
        vm.toggleReviewCompleted(runtimeID: vm.snapshot.pages[0].labels[0].runtimeId)
        // Add a new label on Page 3
        vm.selectPage(3)
        vm.addLabel(x: 0.9, y: 0.9, translation: "P3-NEW")

        let active = LabelNavigationQueue.activePositions(in: vm.snapshot)
        XCTAssertEqual(active.map { "\($0.pageIndex):\($0.labelIndex)" }, ["0:0", "0:1", "3:0", "3:1", "3:2"])

        // Stepping forward across empty Page 1 and all-deleted Page 2 lands directly on Page 3 Label 0
        vm.selectPage(0, selectingLabel: 1)
        vm.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm.selectedPageIndex, 3)
        XCTAssertEqual(vm.selectedLabelIndex, 0)

        // Stepping backward from Page 3 Label 0 skips all-deleted Page 2 and empty Page 1 back to Page 0 Label 1
        vm.selectPreviousLabel(crossPage: true)
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 1)

        // Verify all 4 proofread filters in LabelNavigationQueue
        let changedQueue = LabelNavigationQueue.filteredProofreadPositions(
            in: vm.snapshot,
            diffByPageName: vm.diffCacheByPageName,
            filter: .changedOnly
        )
        XCTAssertEqual(changedQueue.map { "\($0.pageIndex):\($0.labelIndex)" }, ["0:1", "3:2"])

        let completedQueue = LabelNavigationQueue.filteredProofreadPositions(
            in: vm.snapshot,
            diffByPageName: vm.diffCacheByPageName,
            filter: .completed
        )
        XCTAssertEqual(completedQueue.map { "\($0.pageIndex):\($0.labelIndex)" }, ["0:0"])

        let unreviewedQueue = LabelNavigationQueue.filteredProofreadPositions(
            in: vm.snapshot,
            diffByPageName: vm.diffCacheByPageName,
            filter: .unreviewed
        )
        XCTAssertEqual(unreviewedQueue.map { "\($0.pageIndex):\($0.labelIndex)" }, ["0:1", "3:0", "3:1", "3:2"])

        // Boundary behavior without wrap-around
        XCTAssertEqual(
            LabelNavigationQueue.step(
                in: changedQueue,
                from: 3,
                currentLabelIndex: 2,
                direction: .forward,
                wrapAround: false
            ),
            .reachedBoundary
        )
        XCTAssertEqual(
            LabelNavigationQueue.step(
                in: changedQueue,
                from: 0,
                currentLabelIndex: 1,
                direction: .backward,
                wrapAround: false
            ),
            .reachedBoundary
        )
    }

    // MARK: - 4. Quick Category Switch (`⌘ + 1~9`)

    @MainActor
    func testCommandNumberQuickCategorySwitchUpdatesSelectedLabelAndIsUndoable() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.3, y: 0.3, categoryIndex: 0, translation: "测试分组切换")
        XCTAssertEqual(vm.currentLabel?.categoryIndex, 0)

        XCTAssertTrue(vm.applyCategoryToSelectedLabelOrActive(byNumber: 2))
        XCTAssertEqual(vm.activeCategoryIndex, 1)
        XCTAssertEqual(vm.currentLabel?.categoryIndex, 1)

        // Out-of-range group number returns false without mutating
        XCTAssertFalse(vm.applyCategoryToSelectedLabelOrActive(byNumber: 9))
        XCTAssertEqual(vm.currentLabel?.categoryIndex, 1)

        // Undo reverts category back to 0
        vm.undo()
        XCTAssertEqual(vm.currentLabel?.categoryIndex, 0)
    }

    // MARK: - 5. Overscroll Initial Page Centering, NaN/Inf Guards & Secondary-Click Delete Matrix (3A)

    @MainActor
    func testOverscrollInitialPageClipOriginNaNGuardsAndSecondaryClickDeleteMatrix() throws {
        // 1. Overscroll initialPageClipOrigin centers page horizontally & aligns near top instead of (0, 0) bottom-right push
        let vp = CGSize(width: 1000, height: 800)
        let baseSize = CGSize(width: 720, height: 1000)
        let insets = CanvasViewportMath.stageInsets(viewportSize: vp, anchor: .center, overscrollEnabled: true)
        let origin = CanvasViewportMath.initialPageClipOrigin(
            baseSize: baseSize,
            scale: 1.0,
            viewportSize: vp,
            stageInsets: insets
        )
        let metrics = CanvasViewportMath.layoutMetrics(baseSize: baseSize, scale: 1.0, viewportSize: vp, stageInsets: insets)
        // Image horizontal center should align with viewport horizontal center
        let visibleImageCenterX = metrics.imageOrigin.x + metrics.scaledSize.width * 0.5 - origin.x
        XCTAssertEqual(visibleImageCenterX, vp.width * 0.5, accuracy: 0.5)
        // Top of tall image should sit at default topMargin below viewport top (never pushed down by 400pt overscroll inset)
        let visibleImageTopY = metrics.imageOrigin.y - origin.y
        XCTAssertEqual(visibleImageTopY, CanvasViewportMath.defaultCanvasPadding, accuracy: 0.5)

        // Short page that fits vertically is centered vertically as well
        let shortOrigin = CanvasViewportMath.initialPageClipOrigin(
            baseSize: CGSize(width: 400, height: 500),
            scale: 1.0,
            viewportSize: vp,
            stageInsets: insets
        )
        let shortMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: CGSize(width: 400, height: 500),
            scale: 1.0,
            viewportSize: vp,
            stageInsets: insets
        )
        let visibleShortCenterY = shortMetrics.imageOrigin.y + shortMetrics.scaledSize.height * 0.5 - shortOrigin.y
        XCTAssertEqual(visibleShortCenterY, vp.height * 0.5, accuracy: 0.5)

        // 2. NaN / infinite values clamp cleanly without stack overflow or NaN propagation
        XCTAssertEqual(CanvasViewportAnchor(x: .nan, y: .infinity).clamped, .center)
        XCTAssertEqual(CanvasViewportAnchor(x: -.infinity, y: .nan).clamped, .center)
        XCTAssertEqual(CanvasViewportMath.clampScale(.nan), 0.8, accuracy: 0.0001)
        XCTAssertEqual(CanvasViewportMath.clampScale(.infinity), 0.8, accuracy: 0.0001)
        XCTAssertEqual(CanvasViewportMath.clampScale(-.infinity), 0.8, accuracy: 0.0001)

        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        store.classicCanvasAnchor = CanvasViewportAnchor(x: .nan, y: .infinity)
        XCTAssertEqual(store.classicCanvasAnchor, .center)
        store.focusCanvasAnchor = CanvasViewportAnchor(x: .nan, y: -.infinity)
        XCTAssertEqual(store.focusCanvasAnchor, .center)

        // 3. Secondary-click direct delete matrix across all modes
        typealias Coord = InteractiveCanvasRepresentable.Coordinator
        // ⌘ + right click ALWAYS direct-deletes in every mode
        XCTAssertTrue(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: true, workMode: .input, reviewMode: .translation, isFocusProofreadActive: false))
        XCTAssertTrue(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: true, workMode: .label, reviewMode: .proofreadDual, isFocusProofreadActive: false))
        XCTAssertTrue(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: true, workMode: .input, reviewMode: .proofreadDual, isFocusProofreadActive: true))
        // Plain right click: ONLY direct-deletes in translation/single-hidden classic label mode
        XCTAssertTrue(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: false, workMode: .label, reviewMode: .translation, isFocusProofreadActive: false))
        XCTAssertFalse(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: false, workMode: .input, reviewMode: .translation, isFocusProofreadActive: false))
        XCTAssertFalse(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: false, workMode: .label, reviewMode: .proofreadDual, isFocusProofreadActive: false))
        XCTAssertFalse(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: false, workMode: .label, reviewMode: .proofreadDual, isFocusProofreadActive: true))
        XCTAssertFalse(Coord.shouldDirectDeleteOnSecondaryClick(cmdPressed: false, workMode: .label, reviewMode: .proofreadSingleHidden, isFocusProofreadActive: true))

        // 4. LabelNavigationQueue.step empty-queue and nil-anchor boundaries (3D)
        let emptyQueue: [LabelNavigationQueue.Position] = []
        XCTAssertEqual(
            LabelNavigationQueue.step(in: emptyQueue, from: nil, currentLabelIndex: nil, direction: .forward, wrapAround: true),
            .reachedBoundary
        )
        XCTAssertEqual(
            LabelNavigationQueue.step(in: emptyQueue, from: 0, currentLabelIndex: 0, direction: .backward, wrapAround: false),
            .reachedBoundary
        )
        let singleQueue = [LabelNavigationQueue.Position(pageIndex: 2, labelIndex: 1, runtimeId: 42)]
        XCTAssertEqual(
            LabelNavigationQueue.step(in: singleQueue, from: nil, currentLabelIndex: nil, direction: .forward, wrapAround: false),
            .target(singleQueue[0])
        )
        XCTAssertEqual(
            LabelNavigationQueue.step(in: singleQueue, from: nil, currentLabelIndex: nil, direction: .backward, wrapAround: false),
            .target(singleQueue[0])
        )
        XCTAssertEqual(
            LabelNavigationQueue.step(in: singleQueue, from: 2, currentLabelIndex: 1, direction: .forward, wrapAround: false),
            .reachedBoundary
        )
    }

    // MARK: - 6. One-Time \star Migration & Swap-Preserving Shortcut Self-Healing (3D)

    @MainActor
    func testStarLigatureOneTimeMigrationAndSwapPreservingShortcutSelfHealing() throws {
        let suiteName = "com.labelplus.migration3d.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaults(suiteName) }

        // 1. Legacy payload (without `didMigrateStarLigature`) with `\star -> ⭐`, orphan `("", "⭐")`,
        //    valid Q<->W swap, AND one colliding custom shortcut (⌘S reserved for Save).
        let legacyRules: [LigatureRuleItem] = [
            LigatureRuleItem(trigger: "star", replacement: "⭐", showInQuickInput: true),
            LigatureRuleItem(trigger: "", replacement: "⭐", showInQuickInput: true),
            LigatureRuleItem(trigger: "heart", replacement: "♡", showInQuickInput: true),
        ]
        let legacyShortcuts: [String: KeyBinding] = [
            ShortcutActionID.picPrevCanvas.rawValue: KeyBinding(key: .character("w")),
            ShortcutActionID.picNextCanvas.rawValue: KeyBinding(key: .character("q")),
            ShortcutActionID.labelMarkToggle.rawValue: KeyBinding(key: .character("s"), command: true),
        ]
        struct LegacySeedPayload: Encodable {
            let ligatureRules: [LigatureRuleItem]
            let shortcuts: [String: KeyBinding]
        }
        let encoded = try JSONEncoder().encode(
            LegacySeedPayload(ligatureRules: legacyRules, shortcuts: legacyShortcuts)
        )
        defaults.set(encoded, forKey: "settings")

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )

        // `\star` migrated to `☆` and orphan `("", "⭐")` removed
        XCTAssertEqual(store.ligatureRules.first(where: { $0.trigger == "star" })?.replacement, "☆")
        XCTAssertFalse(store.ligatureRules.contains(where: { $0.trigger.isEmpty && $0.replacement == "⭐" }))

        // Valid unrelated 2-key swap (Q ↔ W) MUST survive startup self-healing while colliding ⌘S reverts
        XCTAssertEqual(store.binding(for: .picPrevCanvas), KeyBinding(key: .character("w")))
        XCTAssertEqual(store.binding(for: .picNextCanvas), KeyBinding(key: .character("q")))
        XCTAssertEqual(store.binding(for: .labelMarkToggle), ShortcutActionID.labelMarkToggle.defaultBinding)
        XCTAssertTrue(ShortcutConflictDetector.detectConflicts(in: store.shortcuts).isEmpty)

        // After migration persists, if user explicitly edits `\star` back to `⭐`, reload MUST respect it
        if let idx = store.ligatureRules.firstIndex(where: { $0.trigger == "star" }) {
            store.ligatureRules[idx].replacement = "⭐"
        }
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )
        XCTAssertEqual(reloaded.ligatureRules.first(where: { $0.trigger == "star" })?.replacement, "⭐")
    }
}
