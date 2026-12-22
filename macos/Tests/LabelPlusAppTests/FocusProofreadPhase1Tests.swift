import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class FocusProofreadPhase1Tests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, UserDefaults, String) {
        let suiteName = "com.labelplus.focus.phase1.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )
        return (store, defaults, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    // MARK: - 1. Presentation State Matrix & Persistence

    @MainActor
    func testPresentationStateMatrixPreservesFocusPreferenceAcrossTranslationAndProofreadSessions() throws {
        let (store, defaults, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-focus-matrix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertEqual(store.preferredProofreadPresentation, .classic)
        XCTAssertTrue(store.focusAutoConfirmOnNext)

        // Create a v2 proofread project and switch to Focus mode
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.3, y: 0.4, categoryIndex: 0, translation: "第一句台词")
        let plainURL = dir.appendingPathComponent("plain.txt")
        try seed.saveToFile(path: plainURL.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        let proofLPURL = dir.appendingPathComponent("chapter_校对.txt")
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: plainURL
            )
        )
        let projectURL = try XCTUnwrap(vm.currentFileURL)

        vm.setProofreadPresentation(.focus)
        XCTAssertEqual(vm.activeProofreadPresentation, .focus)
        XCTAssertTrue(vm.isFocusProofreadActive)

        // Switching reviewMode to .proofreadSingleHidden stays in Focus mode (only collapses reference pane)
        vm.switchProofreadViewToSingleColumn()
        XCTAssertEqual(vm.reviewMode, .proofreadSingleHidden)
        XCTAssertTrue(vm.isFocusProofreadActive)
        vm.resumeDualProofreadMode()
        XCTAssertTrue(vm.isFocusProofreadActive)

        // Opening a plain .txt translation file always displays Classic workspace,
        // while keeping preferredProofreadPresentation == .focus intact
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
        vm.openFile(url: plainURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertEqual(vm.reviewMode, .translation)
        XCTAssertEqual(vm.activeProofreadPresentation, .classic)
        XCTAssertFalse(vm.isFocusProofreadActive)
        XCTAssertEqual(store.preferredProofreadPresentation, .focus)

        // Reopening the .proofread.json automatically restores Focus mode!
        vm.openFile(url: projectURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.reviewMode.isInProofreadSession)
        XCTAssertEqual(vm.activeProofreadPresentation, .focus)
        XCTAssertTrue(vm.isFocusProofreadActive)

        // Verify persistence across AppSettingsStore reload
        store.focusAutoConfirmOnNext = false
        store.labelListStyle = .stacked
        store.flushPendingPersistence()
        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        XCTAssertEqual(reloaded.preferredProofreadPresentation, .focus)
        XCTAssertFalse(reloaded.focusAutoConfirmOnNext)
        XCTAssertEqual(reloaded.labelListStyle, .stacked)
        XCTAssertEqual(LabelTreePanelView.stackedNumberPrefix(1), "01:")
        XCTAssertEqual(LabelTreePanelView.stackedNumberPrefix(12), "12:")
    }

    // MARK: - 2. FocusProofreadLayout Geometry, Degradation Chain & Fixed-Edge Growth

    func testFocusLayoutDegradationChainAndFixedEdgeSingleDirectionGrowth() {
        let anchor = CanvasViewportAnchor(x: 0.5, y: 0.5)

        // 1. Wide viewport: full preferred width (368) and preferred gap (84) on trailing side
        let wide = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 1280, height: 800),
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 220
            )
        )
        XCTAssertEqual(wide.placement, .trailing)
        XCTAssertEqual(wide.growthAnchor, .topEdge)
        XCTAssertEqual(wide.cardFrame.width, FocusProofreadLayout.defaultCardWidth, accuracy: 0.5)
        XCTAssertEqual(wide.actualAnchorGap, FocusProofreadLayout.defaultAnchorGap, accuracy: 0.5)
        XCTAssertEqual(wide.effectiveCanvasAnchor, anchor)

        // 2. Fixed top-edge single-direction growth: changing desiredCardHeight from 200 to 440 keeps minY identical!
        let tallSide = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 1280, height: 800),
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 440
            )
        )
        XCTAssertEqual(tallSide.cardFrame.minY, wide.cardFrame.minY, accuracy: 0.001)
        XCTAssertGreaterThan(tallSide.cardFrame.height, wide.cardFrame.height)

        // 3. Degradation step 1: compress gap down toward 48pt while keeping full 368pt card width
        // anchorX = 450, edgePadding = 18 -> available = 900 - 18 - 450 = 432 -> 432 - 368 = 64pt gap
        let compressedGap = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 900, height: 760),
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 220
            )
        )
        XCTAssertEqual(compressedGap.placement, .trailing)
        XCTAssertEqual(compressedGap.cardFrame.width, FocusProofreadLayout.defaultCardWidth, accuracy: 0.5)
        XCTAssertEqual(compressedGap.actualAnchorGap, 64, accuracy: 0.5)

        // 4. Degradation step 2: hold gap at 48pt and narrow width between 300pt and 368pt
        // anchorX = 390, edgePadding = 18 -> available = 780 - 18 - 390 = 372 -> gap=48, width=324
        let narrowedCard = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 780, height: 760),
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 220
            )
        )
        XCTAssertEqual(narrowedCard.placement, .trailing)
        XCTAssertEqual(narrowedCard.actualAnchorGap, FocusProofreadLayout.minAnchorGap, accuracy: 0.5)
        XCTAssertEqual(narrowedCard.cardFrame.width, 324, accuracy: 0.5)

        // 5. Degradation step 3: narrow viewport (< 48 + 300 available) -> bottom-center dock & anchor Y = 0.32
        let bottomShort = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 660, height: 740),
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 200
            )
        )
        XCTAssertEqual(bottomShort.placement, .bottom)
        XCTAssertEqual(bottomShort.growthAnchor, .bottomEdge)
        XCTAssertEqual(bottomShort.effectiveCanvasAnchor.y, FocusProofreadLayout.bottomDockCanvasAnchorY, accuracy: 0.001)

        // Bottom dock fixed bottom edge: growing desired height keeps cardFrame.maxY identical and moves minY upward
        let bottomTall = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 660, height: 740),
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 340
            )
        )
        XCTAssertEqual(bottomTall.placement, .bottom)
        XCTAssertEqual(bottomTall.cardFrame.maxY, bottomShort.cardFrame.maxY, accuracy: 0.001)
        XCTAssertLessThan(bottomTall.cardFrame.minY, bottomShort.cardFrame.minY)

        // 6. Mirroring to leading side places card cleanly to the left of anchor
        let leading = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 1280, height: 800),
                preferredAnchor: anchor,
                preferredSide: .leading,
                desiredCardHeight: 220
            )
        )
        XCTAssertEqual(leading.placement, .leading)
        XCTAssertLessThanOrEqual(leading.cardFrame.maxX, 1280 * 0.5 - FocusProofreadLayout.defaultAnchorGap + 1)
    }

    func testSectionHeightsCollapseReferenceWhenSingleHiddenAndEnableScrollingForLongText() {
        let singleHidden = FocusProofreadLayout.estimateSectionHeights(
            referenceText: "一段原译文",
            showsReferencePane: false,
            isAddedLabel: false,
            proofreadText: "短校对",
            cardWidth: 368,
            editorFontSize: 16,
            maxCardHeight: 460
        )
        XCTAssertEqual(singleHidden.referenceHeight, 0)
        XCTAssertFalse(singleHidden.referenceScrolls)

        let added = FocusProofreadLayout.estimateSectionHeights(
            referenceText: nil,
            showsReferencePane: true,
            isAddedLabel: true,
            proofreadText: "新增台词",
            cardWidth: 368,
            editorFontSize: 16,
            maxCardHeight: 460
        )
        XCTAssertEqual(added.referenceHeight, FocusProofreadLayout.addedBannerHeight)

        let veryLong = String(repeating: "这是一段非常非常长的漫画旁白台词，用于测试高度上限与内部滚动。", count: 30)
        let capped = FocusProofreadLayout.estimateSectionHeights(
            referenceText: veryLong,
            showsReferencePane: true,
            isAddedLabel: false,
            proofreadText: veryLong,
            cardWidth: 368,
            editorFontSize: 16,
            maxCardHeight: 420
        )
        XCTAssertLessThanOrEqual(capped.totalCardHeight, 421)
        XCTAssertTrue(capped.referenceScrolls)
        XCTAssertTrue(capped.editorScrolls)
    }

    // MARK: - 3. Continuous Navigation, Completion Endpoint, Undo & Auto-Confirm Setting

    @MainActor
    func testFocusContinuousProofreadCompletionSummaryUndoAndAutoConfirmToggle() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-focus-flow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg", "02.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "P1-1")
        _ = try seed.addLabel(pageIndex: 0, x: 0.5, y: 0.5, categoryIndex: 0, translation: "P1-2-deleted")
        _ = try seed.addLabel(pageIndex: 1, x: 0.8, y: 0.8, categoryIndex: 0, translation: "P2-1")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: dir.appendingPathComponent("flow_校对.txt"),
                referenceURL: nil
            )
        )
        vm.setProofreadPresentation(.focus)
        // Soft-delete P1-2 so sequential flow skips it
        vm.removeLabel(at: 1)
        vm.selectPage(0, selectingLabel: 0)

        // 1. With focusAutoConfirmOnNext == false: ⌘↩ advances without confirming
        store.focusAutoConfirmOnNext = false
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertFalse(vm.snapshot.pages[0].labels[0].proofreadConfirmed)
        XCTAssertFalse(vm.isFocusQueueCompleted)

        // 2. Re-enable auto-confirm and complete both active labels across pages
        store.focusAutoConfirmOnNext = true
        vm.selectPage(0, selectingLabel: 0)
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertTrue(vm.snapshot.pages[0].labels[0].proofreadConfirmed)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertFalse(vm.isFocusQueueCompleted)

        // Confirming the final active label triggers the Focus completion endpoint state
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertTrue(vm.snapshot.pages[1].labels[0].proofreadConfirmed)
        XCTAssertTrue(vm.isFocusQueueCompleted)

        // 3. Undoing (⌘Z) exits completion summary, unconfirms P2-1, keeps selection and focuses editor
        let triggerBeforeUndo = vm.focusEditorTrigger
        vm.undo()
        XCTAssertFalse(vm.isFocusQueueCompleted)
        XCTAssertFalse(vm.snapshot.pages[1].labels[0].proofreadConfirmed)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertGreaterThan(vm.focusEditorTrigger, triggerBeforeUndo)
    }

    // MARK: - 4. Focus Canvas Rules (Forced Overscroll, No Plain-Click Add) & Overlay Drawer Isolation

    @MainActor
    func testFocusCanvasForcesOverscrollAndBlocksAccidentalPlainClickAdd() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-focus-canvas-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        store.overscrollStageEnabled = false
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.25, categoryIndex: 0, translation: "台词")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: dir.appendingPathComponent("canvas_校对.txt"),
                referenceURL: nil
            )
        )
        vm.workMode = .label
        vm.setProofreadPresentation(.focus)

        let coordinator = InteractiveCanvasRepresentable.Coordinator(
            delegate: vm,
            settingsStore: store,
            appearance: DSAppearance()
        )
        coordinator.currentScale = 1.0
        coordinator.currentMetrics = CanvasLayoutMetrics(
            scaledSize: CGSize(width: 400, height: 400),
            documentSize: CGSize(width: 800, height: 800),
            imageOrigin: CGPoint(x: 200, y: 200)
        )

        // Forced overscroll stage even when classic setting is disabled
        let insets = coordinator.activeStageInsets(for: CGSize(width: 1000, height: 800))
        XCTAssertGreaterThan(insets.leading, CanvasViewportMath.defaultCanvasPadding)
        XCTAssertGreaterThan(insets.top, CanvasViewportMath.defaultCanvasPadding)

        // Plain single click and plain double click do NOT create labels in Focus mode
        coordinator.handleCanvasClick(atDocumentPoint: CGPoint(x: 350, y: 350), clickCount: 1, modifiers: [])
        coordinator.handleCanvasClick(atDocumentPoint: CGPoint(x: 350, y: 350), clickCount: 2, modifiers: [])
        XCTAssertEqual(vm.snapshot.pages[0].labels.count, 1)

        // ⌘ + Left Click adds a temporary label cleanly
        coordinator.handleCanvasClick(atDocumentPoint: CGPoint(x: 350, y: 350), clickCount: 1, modifiers: [.command])
        XCTAssertEqual(vm.snapshot.pages[0].labels.count, 2)

        // Hovering over the currently selected label in Focus mode suppresses the redundant tooltip,
        // while hovering over another (non-selected) label still schedules a hover preview.
        let scrollView = InteractiveCanvasScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 800))
        coordinator.scrollView = scrollView
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        // Label 0 is at normalized (0.25, 0.25) -> doc (200 + 100, 200 + 100) = (300, 300)
        // Label 1 was added at doc (350, 350)
        coordinator.updateHoverPreview(atDocumentPoint: CGPoint(x: 300, y: 300))
        XCTAssertNil(vm.canvasHoverState.pendingPreview)
        XCTAssertNil(vm.canvasHoverState.activePreview)

        coordinator.updateHoverPreview(atDocumentPoint: CGPoint(x: 350, y: 350))
        XCTAssertEqual(
            vm.canvasHoverState.pendingPreview?.id,
            CanvasHoverPreviewModel.labelID(vm.snapshot.pages[0].labels[1].runtimeId)
        )

        // In Classic Dual Proofread + Label mode, plain right-click opens the proofread context menu
        // (never silently deletes), while ⌘ + Right Click directly soft-deletes the pin.
        vm.setProofreadPresentation(.classic)
        vm.workMode = .label
        XCTAssertFalse(
            InteractiveCanvasRepresentable.Coordinator.shouldDirectDeleteOnSecondaryClick(
                cmdPressed: false,
                workMode: vm.workMode,
                reviewMode: vm.reviewMode,
                isFocusProofreadActive: vm.isFocusProofreadActive
            )
        )
        let cmdRightClickEvent = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: .zero,
                modifierFlags: [.command],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1.0
            )
        )
        coordinator.handleSecondaryClick(
            atDocumentPoint: CGPoint(x: 300, y: 300),
            event: cmdRightClickEvent,
            in: NSView()
        )
        XCTAssertTrue(vm.snapshot.pages[0].labels[0].isDeleted)
    }

    @MainActor
    func testFocusOverlayDrawersDefaultCollapsedAndStayIsolatedFromClassicPanels() throws {
        let suiteName = "com.labelplus.focus.layout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaults(suiteName) }

        let layout = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertFalse(layout.isFocusLeftDrawerVisible)
        XCTAssertFalse(layout.isFocusRightDrawerVisible)
        XCTAssertTrue(layout.isRightPanelVisible)

        // Toggling Focus right drawer never mutates classic right panel state
        layout.toggleRightPanel(isFocusMode: true)
        XCTAssertTrue(layout.isFocusRightDrawerVisible)
        XCTAssertTrue(layout.isRightPanelVisible)

        layout.toggleRightPanel(isFocusMode: false)
        XCTAssertTrue(layout.isFocusRightDrawerVisible)
        XCTAssertFalse(layout.isRightPanelVisible)

        // Focus right panel split ratio persists independently of classic proofread ratio
        XCTAssertEqual(layout.focusRightRatio, WorkspaceLayoutState.defaultFocusRightRatio, accuracy: 0.001)
        layout.focusRightRatio = 0.29
        XCTAssertEqual(layout.proofreadRightRatio, WorkspaceLayoutState.defaultProofreadRightRatio, accuracy: 0.001)
        let reloadedRatio = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(reloadedRatio.focusRightRatio, 0.29, accuracy: 0.001)

        // Toggling Focus card side persists cleanly
        XCTAssertEqual(layout.focusCardSide, .trailing)
        layout.toggleFocusCardSide()
        XCTAssertEqual(layout.focusCardSide, .leading)
        let reloaded = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(reloaded.focusCardSide, .leading)

        // Custom relative offset persists across reloads, mirrors symmetrically across anchor X, and resets cleanly
        layout.focusCardCustomOffset = CGSize(width: 110, height: -45)
        let reloadedWithOffset = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(reloadedWithOffset.focusCardCustomOffset?.width ?? 0, 110, accuracy: 0.001)
        XCTAssertEqual(reloadedWithOffset.focusCardCustomOffset?.height ?? 0, -45, accuracy: 0.001)

        reloadedWithOffset.toggleFocusCardSide(cardWidth: 368)
        XCTAssertEqual(reloadedWithOffset.focusCardCustomOffset?.width ?? 0, -(110 + 368), accuracy: 0.001)
        XCTAssertEqual(reloadedWithOffset.focusCardCustomOffset?.height ?? 0, -45, accuracy: 0.001)
        XCTAssertEqual(reloadedWithOffset.focusCardSide, .leading)

        reloadedWithOffset.resetFocusCardOffset()
        XCTAssertNil(reloadedWithOffset.focusCardCustomOffset)
        let reloadedAfterReset = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertNil(reloadedAfterReset.focusCardCustomOffset)
    }

    func testCustomRelativeOffsetAllowsLowerHalfPlacementWithInvariantTopEdge() {
        let vp = CGSize(width: 1280, height: 800)
        let anchor = CanvasViewportAnchor(x: 0.5, y: 0.5) // (640, 400)
        // Drag card down into lower half: top-left at (760, 520) -> relative (+120, +120)
        let rel = FocusProofreadLayout.relativeOffset(
            forCardOrigin: CGPoint(x: 760, y: 520),
            anchor: anchor,
            viewportSize: vp
        )
        XCTAssertEqual(rel.width, 120, accuracy: 0.001)
        XCTAssertEqual(rel.height, 120, accuracy: 0.001)

        let shortCard = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: vp,
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 200,
                customRelativeOffset: rel
            )
        )
        let tallCard = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: vp,
                preferredAnchor: anchor,
                preferredSide: .trailing,
                desiredCardHeight: 460,
                customRelativeOffset: rel
            )
        )
        // Top edge stays locked at y=520 for both short and tall labels (no upward jump!),
        // while tall card caps cleanly at bottomSafeInset instead of clipping off-screen.
        XCTAssertEqual(shortCard.cardFrame.minY, 520, accuracy: 1.0)
        XCTAssertEqual(tallCard.cardFrame.minY, shortCard.cardFrame.minY, accuracy: 0.001)
        XCTAssertLessThanOrEqual(tallCard.cardFrame.maxY, vp.height - FocusProofreadLayout.defaultBottomSafeInset + 1)
    }

    @MainActor
    func testOpeningAnyTxtMeoJsonOrProofreadFileDefaultsToInputModeAndIndexView() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-open-default-modes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.3, y: 0.4, categoryIndex: 0, translation: "台词一")

        let txtURL = dir.appendingPathComponent("ch01.txt")
        let meoURL = dir.appendingPathComponent("ch01.json")
        let proofLPURL = dir.appendingPathComponent("ch01_校对.txt")
        try seed.saveToFile(path: txtURL.path, format: .lpText)
        try seed.saveToFile(path: meoURL.path, format: .meoJson)

        let vm = WorkspaceViewModel(settingsStore: store)
        // Fresh workspace starts in Label + Group mode
        XCTAssertEqual(vm.workMode, .label)
        XCTAssertEqual(vm.viewMode, .group)

        // 1. Opening .txt enters Input + Index
        vm.openFile(url: txtURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertEqual(vm.workMode, .input)
        XCTAssertEqual(vm.viewMode, .index)

        // 2. Switching back to Label + Group then opening MEO .json enters Input + Index
        vm.workMode = .label
        vm.viewMode = .group
        vm.openFile(url: meoURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertEqual(vm.workMode, .input)
        XCTAssertEqual(vm.viewMode, .index)

        // 3. Creating & reopening .proofread.json enters Input + Index
        vm.workMode = .label
        vm.viewMode = .group
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: txtURL
            )
        )
        XCTAssertEqual(vm.workMode, .input)
        XCTAssertEqual(vm.viewMode, .index)

        let projectURL = try XCTUnwrap(vm.currentFileURL)
        vm.workMode = .label
        vm.viewMode = .group
        vm.openFile(url: projectURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertEqual(vm.workMode, .input)
        XCTAssertEqual(vm.viewMode, .index)
    }

    // MARK: - 5. Phase 2: Long-Press Pure Option Raw Preview, ⌘F Toggle, Filter Auto-Jump & Dual Anchor Pick

    @MainActor
    func testOptionPreviewControllerGuardsIMEKeyDownModifiersAndReset() {
        var states: [Bool] = []
        let controller = FocusOptionPreviewController(holdDelay: 0) { active in
            states.append(active)
        }

        // 1. Pure Option activates immediately (with 0 delay in test); releasing Option deactivates
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isPreviewActive)
        XCTAssertEqual(states, [true])

        controller.handleFlagsChanged(modifierFlags: [], isEligible: true, hasActiveMarkedText: false)
        XCTAssertFalse(controller.isPreviewActive)
        XCTAssertEqual(states, [true, false])

        // 2. Active CJK IME markedText blocks activation
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: true)
        XCTAssertFalse(controller.isPreviewActive)

        // 3. Combined modifiers (⌥ + ⌘) block activation
        controller.handleFlagsChanged(modifierFlags: [.option, .command], isEligible: true, hasActiveMarkedText: false)
        XCTAssertFalse(controller.isPreviewActive)

        // 4. KeyDown while holding Option (e.g. ⌥⌫) immediately cancels & suppresses until Option is released
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isPreviewActive)
        controller.handleKeyDown(modifierFlags: [.option])
        XCTAssertFalse(controller.isPreviewActive)
        // Still holding Option after keyDown must stay suppressed
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertFalse(controller.isPreviewActive)
        // Releasing Option clears suppression, allowing next hold to work cleanly
        controller.handleFlagsChanged(modifierFlags: [], isEligible: true, hasActiveMarkedText: false)
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isPreviewActive)

        // 5. Window resign / app switch reset unconditionally restores visibility
        controller.reset()
        XCTAssertFalse(controller.isPreviewActive)

        // 6. Scroll wheel with Option held cancels and suppresses until Option release; non-Option keyDown does NOT stick suppression
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isPreviewActive)
        controller.handlePointerOrScrollInterruption(modifierFlags: [.option])
        XCTAssertFalse(controller.isPreviewActive)
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertFalse(controller.isPreviewActive)
        controller.handleFlagsChanged(modifierFlags: [], isEligible: true, hasActiveMarkedText: false)

        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isPreviewActive)
        controller.handleKeyDown(modifierFlags: [])
        XCTAssertFalse(controller.isPreviewActive)
        // Because keyDown had no .option flag, next Option hold activates immediately without requiring release
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isPreviewActive)
        controller.reset()
    }

    @MainActor
    func testFocusSearchToggleFilterAutoJumpDualAnchorPickingAndMirrorShortcut() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-focus-phase2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg", "02.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "第一页原句")
        _ = try seed.addLabel(pageIndex: 1, x: 0.6, y: 0.6, categoryIndex: 0, translation: "第二页原句")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: dir.appendingPathComponent("phase2_校对.txt"),
                referenceURL: nil
            )
        )
        vm.setProofreadPresentation(.focus)

        // 1. ⌘F toggleSearchReplaceBar opens and closes symmetrically, restoring Focus editor focus on close
        XCTAssertFalse(vm.isShowingSearchReplace)
        vm.toggleSearchReplaceBar()
        XCTAssertTrue(vm.isShowingSearchReplace)
        let focusBeforeClose = vm.focusEditorTrigger
        vm.toggleSearchReplaceBar()
        XCTAssertFalse(vm.isShowingSearchReplace)
        XCTAssertGreaterThan(vm.focusEditorTrigger, focusBeforeClose)

        // 2. Switching filter to .changedOnly auto-jumps to Page 2, chained switch to .completed shows
        //    empty summary, and switching back to .all automatically restores the original Page 1 label!
        vm.selectPage(1, selectingLabel: 0)
        vm.updateSelectedTranslation("第二页校对修改")
        vm.selectPage(0, selectingLabel: 0)
        vm.reviewFilter = .changedOnly
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertFalse(vm.isFocusQueueCompleted)

        // Chained switch to .completed (empty) keeps pre-filter anchor (Page 0 Label 0)
        vm.reviewFilter = .completed
        XCTAssertTrue(vm.isFocusQueueCompleted)

        // Switching back to .all restores Page 0 Label 0 automatically (misclick recovery!)
        vm.reviewFilter = .all
        XCTAssertFalse(vm.isFocusQueueCompleted)
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 0)

        // If user intentionally edits/navigates while filtered, switching back to .all stays where they worked
        vm.reviewFilter = .changedOnly
        XCTAssertEqual(vm.selectedPageIndex, 1)
        vm.updateSelectedTranslation("第二页继续精修")
        vm.reviewFilter = .all
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)

        // 3. Targeted anchor picking writes independently to classic vs focus anchor slots
        //    and committing a .focus anchor must NOT flip classic `autoCenterLabel` on.
        store.autoCenterLabel = false
        vm.beginCanvasAnchorPicking(target: .focus)
        XCTAssertEqual(vm.viewportState.interactionMode, .pickingAnchor(.focus))
        // Mutual exclusion: raw preview cannot override active anchor picking
        vm.viewportState.setRawImagePreviewActive(true)
        XCTAssertEqual(vm.viewportState.interactionMode, .pickingAnchor(.focus))
        vm.commitPickedCanvasAnchor(CanvasViewportAnchor(x: 0.42, y: 0.36))
        XCTAssertEqual(vm.viewportState.interactionMode, .idle)
        XCTAssertEqual(store.focusCanvasAnchor, CanvasViewportAnchor(x: 0.42, y: 0.36))
        XCTAssertEqual(store.classicCanvasAnchor, .center)
        XCTAssertFalse(store.autoCenterLabel, "Committing .focus anchor must not mutate classic autoCenterLabel")

        vm.beginCanvasAnchorPicking(target: .classic)
        vm.commitPickedCanvasAnchor(CanvasViewportAnchor(x: 0.30, y: 0.40))
        XCTAssertEqual(store.classicCanvasAnchor, CanvasViewportAnchor(x: 0.30, y: 0.40))
        XCTAssertEqual(store.focusCanvasAnchor, CanvasViewportAnchor(x: 0.42, y: 0.36))
        XCTAssertTrue(store.autoCenterLabel)

        // 4. Focus mode blocks toggleWorkMode() so hidden HUD never mutates workMode
        let modeBeforeToggle = vm.workMode
        vm.toggleWorkMode()
        XCTAssertEqual(vm.workMode, modeBeforeToggle)

        // 4b. Focus + Single-Column keeps filter menu visible (prevents filter deadlock) and memoizes queue
        vm.switchProofreadViewToSingleColumn()
        XCTAssertEqual(vm.reviewMode, .proofreadSingleHidden)
        XCTAssertTrue(WorkspaceToolbarVisibility.showsFilterMenu(for: vm))
        vm.reviewFilter = .unreviewed
        let queueA = vm.focusNavigationQueue()
        let queueB = vm.focusNavigationQueue()
        XCTAssertEqual(queueA, queueB)
        XCTAssertEqual(queueA.count, 2)
        vm.resumeDualProofreadMode()

        // 5. ⌘⌥L focusMirrorCard default shortcut has zero conflicts
        XCTAssertEqual(
            store.binding(for: .focusMirrorCard),
            KeyBinding(key: .character("l"), command: true, option: true)
        )
        XCTAssertTrue(ShortcutConflictDetector.detectConflicts(in: store.shortcuts).isEmpty)

        // 6. Focus card layout invariants (3B): tight 184pt height never clips & 260pt viewport never overflows
        for maxH in [CGFloat(184), 210, 260, 420] {
            let dualSections = FocusProofreadLayout.estimateSectionHeights(
                referenceText: "第一行\n第二行\n第三行",
                showsReferencePane: true,
                isAddedLabel: false,
                proofreadText: "校对文本\n第二行",
                cardWidth: 320,
                editorFontSize: 16,
                maxCardHeight: maxH
            )
            XCTAssertLessThanOrEqual(dualSections.totalCardHeight, maxH, "Dual card must never exceed maxCardHeight \(maxH)")

            let singleSections = FocusProofreadLayout.estimateSectionHeights(
                referenceText: nil,
                showsReferencePane: false,
                isAddedLabel: false,
                proofreadText: "短句",
                cardWidth: 320,
                editorFontSize: 16,
                maxCardHeight: maxH
            )
            XCTAssertLessThanOrEqual(singleSections.totalCardHeight, maxH)
            XCTAssertGreaterThanOrEqual(singleSections.totalCardHeight, FocusProofreadLayout.defaultMinCardHeight)
        }

        let narrow260 = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 260, height: 600),
                preferredAnchor: .center,
                preferredSide: .trailing,
                desiredCardHeight: 240
            )
        )
        XCTAssertGreaterThanOrEqual(narrow260.cardFrame.minX, 0)
        XCTAssertLessThanOrEqual(narrow260.cardFrame.maxX, 260)

        let narrowCustom = FocusProofreadLayout.computeLayout(
            FocusCardLayoutInput(
                viewportSize: CGSize(width: 260, height: 600),
                preferredAnchor: .center,
                preferredSide: .trailing,
                desiredCardHeight: 240,
                customRelativeOffset: CGSize(width: 80, height: 20)
            )
        )
        XCTAssertGreaterThanOrEqual(narrowCustom.cardFrame.minX, 0)
        XCTAssertLessThanOrEqual(narrowCustom.cardFrame.maxX, 260)

        // 7. confirmAndJumpToNextUnreviewed distinguishes reached-queue-end vs filter-done vs project-all-done
        vm.reviewFilter = .all
        vm.selectPage(1, selectingLabel: 0)
        store.focusAutoConfirmOnNext = false
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertEqual(vm.statusMessage, store.t("focus.status.reached_queue_end"))

        store.focusAutoConfirmOnNext = true
        vm.reviewFilter = .changedOnly
        vm.selectPage(1, selectingLabel: 0)
        vm.confirmAndJumpToNextUnreviewed()
        // Label 0 on page 0 is still unconfirmed, so project is NOT all done -> reports filter-done
        XCTAssertEqual(
            vm.statusMessage,
            store.f("focus.status.filter_done_fmt", ReviewFilterMode.changedOnly.localizedName(for: store.appLanguage))
        )

        // 8. Mirror with asymmetric anchor handles clamping overlap by cleanly flipping side
        let layoutSuite = "com.labelplus.focus.mirror3b.\(UUID().uuidString)"
        let layoutDefaults = try XCTUnwrap(UserDefaults(suiteName: layoutSuite))
        defer { cleanupDefaults(layoutSuite) }
        let layoutState = WorkspaceLayoutState(userDefaults: layoutDefaults)
        layoutState.lastFocusCardWidth = 310
        layoutState.focusCardSide = .leading
        layoutState.focusCardCustomOffset = CGSize(width: -420, height: -50)
        let asymAnchor = CanvasViewportAnchor(x: 0.85, y: 0.5)
        layoutState.toggleFocusCardSide(
            viewportSize: CGSize(width: 1000, height: 800),
            anchor: asymAnchor
        )
        XCTAssertEqual(layoutState.focusCardSide, .trailing)

        // 9. ⌘F when search is open but host drawer is collapsed re-reveals & focuses instead of closing (3C)
        vm.openSearchReplaceBar()
        XCTAssertTrue(vm.isShowingSearchReplace)
        let focusBeforeCollapsedCmdF = vm.searchFocusTrigger
        vm.toggleSearchReplaceBar(isHostVisible: false)
        XCTAssertTrue(vm.isShowingSearchReplace)
        XCTAssertGreaterThan(vm.searchFocusTrigger, focusBeforeCollapsedCmdF)
        vm.toggleSearchReplaceBar(isHostVisible: true)
        XCTAssertFalse(vm.isShowingSearchReplace)

        // 10. Cross-page navigation clears focusPreFilterAnchor & clicking soft-deleted row clears completion state (3C)
        vm.reviewFilter = .all
        vm.selectPage(0, selectingLabel: 0)
        vm.reviewFilter = .changedOnly // jumps to Page 1, remembers Page 0 Label 0
        XCTAssertEqual(vm.selectedPageIndex, 1)
        // Cross-page navigation to Page 0 clears pre-filter anchor
        vm.reviewFilter = .all
        vm.selectPage(0, selectingLabel: 0)
        vm.removeSelectedLabel()
        vm.isFocusQueueCompleted = true
        let deletedRow = try XCTUnwrap(vm.proofreadTableRows(for: vm.snapshot.pages[0]).first(where: \.isDeleted))
        vm.selectProofreadRow(deletedRow, focusEditor: true)
        XCTAssertFalse(vm.isFocusQueueCompleted)
        XCTAssertTrue(vm.currentLabel?.isDeleted == true)
    }

    // MARK: - 6. Chained Split + Card Layout Extremes & Async Hold-Delay Option Preview (3D)

    @MainActor
    func testChainedWorkspaceSplitAndFocusCardLayoutAcrossExtremeWindowSizes() {
        let windowSizes = [
            CGSize(width: 760, height: 420),
            CGSize(width: 900, height: 520),
            CGSize(width: 1280, height: 800),
            CGSize(width: 1440, height: 900),
        ]
        let drawerConfigs: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (0, 1), (1, 1)]
        let anchors: [CanvasViewportAnchor] = [
            .center,
            CanvasViewportAnchor(x: 0.15, y: 0.15),
            CanvasViewportAnchor(x: 0.85, y: 0.85),
        ]

        for win in windowSizes {
            for (leftProg, rightProg) in drawerConfigs {
                let split = WorkspaceSplitMath.computeHorizontalLayout(
                    totalWidth: win.width,
                    sidebarProgress: leftProg,
                    rightPanelProgress: rightProg,
                    rightRatio: WorkspaceLayoutState.defaultFocusRightRatio
                )
                let canvasSize = CGSize(width: split.canvasWidth, height: win.height)

                for anchor in anchors {
                    for showsRef in [true, false] {
                        let probe = FocusProofreadLayout.computeLayout(
                            FocusCardLayoutInput(
                                viewportSize: canvasSize,
                                preferredAnchor: anchor,
                                preferredSide: .trailing,
                                desiredCardHeight: FocusProofreadLayout.defaultMinCardHeight
                            )
                        )
                        let sections = FocusProofreadLayout.estimateSectionHeights(
                            referenceText: "这是一段较长的原翻译稿参考文本\n包含多行换行用于测试极限视口压缩",
                            showsReferencePane: showsRef,
                            isAddedLabel: false,
                            proofreadText: "这是一段较长的校对译文\n第二行\n第三行",
                            cardWidth: probe.cardFrame.width,
                            editorFontSize: 16,
                            maxCardHeight: probe.maxCardHeight
                        )
                        XCTAssertLessThanOrEqual(
                            sections.totalCardHeight,
                            probe.maxCardHeight + 0.5,
                            "Section heights exceeded maxCardHeight at win=\(win) canvas=\(canvasSize)"
                        )

                        let finalLayout = FocusProofreadLayout.computeLayout(
                            FocusCardLayoutInput(
                                viewportSize: canvasSize,
                                preferredAnchor: anchor,
                                preferredSide: .trailing,
                                desiredCardHeight: sections.totalCardHeight
                            )
                        )
                        XCTAssertGreaterThanOrEqual(finalLayout.cardFrame.minX, 0)
                        XCTAssertLessThanOrEqual(finalLayout.cardFrame.maxX, canvasSize.width + 0.5)
                        XCTAssertGreaterThanOrEqual(finalLayout.cardFrame.minY, 0)
                        XCTAssertLessThanOrEqual(finalLayout.cardFrame.maxY, canvasSize.height + 0.5)
                    }
                }
            }
        }
    }

    @MainActor
    func testAsyncHoldDelayOptionPreviewReChecksLiveEligibilityAndModifiers() {
        var liveEligible = true
        var liveMods: NSEvent.ModifierFlags = [.option]
        var states: [Bool] = []

        let expActivated = expectation(description: "Option preview activates after holdDelay when still eligible")
        let controller = FocusOptionPreviewController(
            holdDelay: 0.04,
            eligibilityProvider: { liveEligible },
            modifierFlagsProvider: { liveMods },
            onPreviewStateChanged: { active in
                states.append(active)
                if active {
                    expActivated.fulfill()
                }
            }
        )

        // 1. Arm timer; must not activate synchronously
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isTimerPending)
        XCTAssertFalse(controller.isPreviewActive)

        wait(for: [expActivated], timeout: 1.0)
        XCTAssertTrue(controller.isPreviewActive)
        XCTAssertEqual(states, [true])

        // Deactivate cleanly
        liveMods = []
        controller.handleFlagsChanged(modifierFlags: [], isEligible: true, hasActiveMarkedText: false)
        XCTAssertFalse(controller.isPreviewActive)
        XCTAssertEqual(states, [true, false])

        // 2. Arm timer, then flip eligibility false before timer fires -> callback must NOT activate
        liveMods = [.option]
        liveEligible = true
        controller.handleFlagsChanged(modifierFlags: [.option], isEligible: true, hasActiveMarkedText: false)
        XCTAssertTrue(controller.isTimerPending)
        liveEligible = false

        let expGuarded = expectation(description: "Timer elapses without activating when ineligible")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            expGuarded.fulfill()
        }
        wait(for: [expGuarded], timeout: 1.0)
        XCTAssertFalse(controller.isPreviewActive)
        XCTAssertEqual(states, [true, false])
    }
}
