import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

// MARK: - AppKit Native Free-Pan & Cursor-Anchored Zoom Viewport

struct InteractiveCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var viewportState: CanvasViewportState
    @ObservedObject var settingsStore: AppSettingsStore
    let appearance: DSAppearance
    let cachedImage: CachedPageImage?
    let isLoadingImage: Bool
    let baseSize: CGSize

    func makeCoordinator() -> Coordinator {
        Coordinator(delegate: viewModel, settingsStore: settingsStore, appearance: appearance)
    }

    func makeNSView(context: Context) -> InteractiveCanvasScrollView {
        let scrollView = InteractiveCanvasScrollView()
        let coordinator = context.coordinator
        coordinator.scrollView = scrollView
        scrollView.coordinator = coordinator

        scrollView.drawsBackground = true
        scrollView.backgroundColor = appearance.canvasStageNSColor
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.allowsMagnification = false // We implement exact cursor-anchored zoom directly

        let clipView = FlippedClipView()
        clipView.drawsBackground = true
        clipView.backgroundColor = appearance.canvasStageNSColor
        clipView.postsBoundsChangedNotifications = true
        scrollView.contentView = clipView
        coordinator.observeClipBounds(clipView)

        let docView = CanvasDocumentNSView()
        docView.coordinator = coordinator
        scrollView.documentView = docView
        coordinator.documentView = docView

        coordinator.syncFromSwiftUI(
            delegate: viewModel,
            settingsStore: settingsStore,
            appearance: appearance,
            cachedImage: cachedImage,
            isLoadingImage: isLoadingImage,
            baseSize: baseSize
        )
        return scrollView
    }

    func updateNSView(_ nsView: InteractiveCanvasScrollView, context: Context) {
        if nsView.backgroundColor != appearance.canvasStageNSColor {
            nsView.backgroundColor = appearance.canvasStageNSColor
            nsView.contentView.backgroundColor = appearance.canvasStageNSColor
        }
        context.coordinator.syncFromSwiftUI(
            delegate: viewModel,
            settingsStore: settingsStore,
            appearance: appearance,
            cachedImage: cachedImage,
            isLoadingImage: isLoadingImage,
            baseSize: baseSize
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var scrollView: InteractiveCanvasScrollView?
        weak var documentView: CanvasDocumentNSView?

        var delegate: any CanvasInteractionDelegate
        var settingsStore: AppSettingsStore
        var appearance: DSAppearance
        var cachedImage: CachedPageImage?
        var isLoadingImage: Bool = false
        var baseSize: CGSize = CGSize(width: 720, height: 1000)

        var currentScale: Double = 0.8
        var currentMetrics: CanvasLayoutMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: CGSize(width: 720, height: 1000),
            scale: 0.8,
            viewportSize: CGSize(width: 600, height: 600)
        )
        var lastStageInsets: CanvasStageInsets = .standard
        var lastLayoutViewportSize: CGSize = .zero
        var lastKnownClipOrigin: CGPoint = .zero
        var lastCenteredPageIdentity: String?
        var lastHandledCenterToken: Int?
        var lastReportedViewportSize: CGSize = .zero
        var isSpacePressed: Bool = false
        var isApplyingLayoutUpdate: Bool = false
        private var clipBoundsObserver: NSObjectProtocol?

        var pendingContextMenuLabelIndex: Int?
        var pendingRestoreDeletedEntry: LabelDiffEntry?

        init(delegate: any CanvasInteractionDelegate, settingsStore: AppSettingsStore, appearance: DSAppearance) {
            self.delegate = delegate
            self.settingsStore = settingsStore
            self.appearance = appearance
            self.currentScale = CanvasViewportMath.clampScale(delegate.canvasScale)
        }

        deinit {
            if let clipBoundsObserver {
                NotificationCenter.default.removeObserver(clipBoundsObserver)
            }
        }

        func observeClipBounds(_ clipView: NSClipView) {
            if let clipBoundsObserver {
                NotificationCenter.default.removeObserver(clipBoundsObserver)
            }
            clipBoundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self, weak clipView] _ in
                MainActor.assumeIsolated {
                    guard let self, let clipView, !self.isApplyingLayoutUpdate else { return }
                    if self.lastLayoutViewportSize.width > 1, self.lastLayoutViewportSize.height > 1 {
                        self.lastKnownClipOrigin = clipView.bounds.origin
                    }
                }
            }
        }

        var hasRealViewportSize: Bool {
            guard let size = scrollView?.contentView.bounds.size else { return false }
            return size.width > 1 && size.height > 1
        }

        var viewportSize: CGSize {
            let size = scrollView?.contentView.bounds.size ?? .zero
            if size.width > 1, size.height > 1 {
                return size
            }
            return delegate.canvasViewportSize.width > 1
                ? delegate.canvasViewportSize
                : CGSize(width: 600, height: 600)
        }

        var effectivePinRadius: CGFloat {
            CGFloat(settingsStore.labelRadius * currentScale)
        }

        func activeStageInsets(for viewportSize: CGSize) -> CanvasStageInsets {
            CanvasViewportMath.stageInsets(
                viewportSize: viewportSize,
                anchor: delegate.activeCanvasAnchor,
                overscrollEnabled: delegate.isFocusProofreadActive ? true : settingsStore.overscrollStageEnabled
            )
        }

        func handleViewportResize(_ newSize: CGSize) {
            guard newSize.width > 1, newSize.height > 1 else { return }
            let changed = abs(newSize.width - lastReportedViewportSize.width) > 0.5
                || abs(newSize.height - lastReportedViewportSize.height) > 0.5
            guard changed else { return }
            let previousSize = lastLayoutViewportSize
            lastReportedViewportSize = newSize

            let nextInsets = activeStageInsets(for: newSize)
            let preservedOrigin: CGPoint
            if previousSize.width > 1, previousSize.height > 1 {
                preservedOrigin = CanvasViewportMath.viewportResizeAnchoredOrigin(
                    oldViewportSize: previousSize,
                    newViewportSize: newSize,
                    baseSize: baseSize,
                    scale: currentScale,
                    currentClipOrigin: lastKnownClipOrigin,
                    oldStageInsets: lastStageInsets,
                    newStageInsets: nextInsets
                )
            } else {
                // First real layout after mount: position the page naturally instead of locking onto (0, 0)
                // inside the overscroll top-left padding (which pushed uncentered pages into the bottom-right corner).
                preservedOrigin = CanvasViewportMath.initialPageClipOrigin(
                    baseSize: baseSize,
                    scale: currentScale,
                    viewportSize: newSize,
                    stageInsets: nextInsets
                )
            }

            updateDocumentLayout(preservingOrigin: preservedOrigin)

            if let req = delegate.canvasCenterRequest,
               req.token != lastHandledCenterToken {
                lastHandledCenterToken = req.token
                centerOnNormalizedPoint(x: req.x, y: req.y, animated: req.animated)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.delegate.canvasViewportSize != newSize {
                    self.delegate.canvasViewportSize = newSize
                }
            }
        }

        func syncFromSwiftUI(
            delegate: any CanvasInteractionDelegate,
            settingsStore: AppSettingsStore,
            appearance: DSAppearance,
            cachedImage: CachedPageImage?,
            isLoadingImage: Bool,
            baseSize: CGSize
        ) {
            self.delegate = delegate
            self.settingsStore = settingsStore
            self.appearance = appearance
            self.cachedImage = cachedImage
            self.isLoadingImage = isLoadingImage

            let oldScale = currentScale
            let newScale = CanvasViewportMath.clampScale(delegate.canvasScale)
            let oldBaseSize = self.baseSize
            self.baseSize = baseSize

            let vp = viewportSize
            let nextInsets = activeStageInsets(for: vp)
            let hasValidPrevLayout = lastLayoutViewportSize.width > 1 && lastLayoutViewportSize.height > 1
            let insetsChanged = hasValidPrevLayout && nextInsets != lastStageInsets
            let currentPageIdentity: String? = delegate.currentPage.map { "\($0.index):\($0.name)" }
            let pageChanged = (currentPageIdentity != lastCenteredPageIdentity)
            if pageChanged {
                lastCenteredPageIdentity = currentPageIdentity
            }

            let pendingCenterReq: CanvasCenterRequest? = {
                guard let req = delegate.canvasCenterRequest, req.token != lastHandledCenterToken else {
                    return nil
                }
                return req
            }()

            var targetOrigin: CGPoint?
            if hasRealViewportSize {
                if !hasValidPrevLayout || (pageChanged && pendingCenterReq == nil) {
                    targetOrigin = CanvasViewportMath.initialPageClipOrigin(
                        baseSize: baseSize,
                        scale: newScale,
                        viewportSize: vp,
                        stageInsets: nextInsets
                    )
                    currentScale = newScale
                } else if abs(newScale - oldScale) > 0.0001 || insetsChanged {
                    // External scale or stage-insets change: cancel any in-flight clip animation first,
                    // then keep viewport center visually anchored.
                    cancelOngoingClipAnimation()
                    let clipOrigin = scrollView?.contentView.bounds.origin ?? lastKnownClipOrigin
                    let anchor = CGPoint(x: vp.width * 0.5, y: vp.height * 0.5)
                    targetOrigin = CanvasViewportMath.zoomAnchoredOrigin(
                        oldScale: oldScale,
                        newScale: newScale,
                        oldBaseSize: oldBaseSize,
                        newBaseSize: baseSize,
                        viewportSize: vp,
                        currentClipOrigin: clipOrigin,
                        anchorInViewport: anchor,
                        oldStageInsets: lastStageInsets,
                        newStageInsets: nextInsets
                    )
                    currentScale = newScale
                }
            } else {
                currentScale = newScale
            }

            if delegate.isRawImagePreviewActive {
                delegate.canvasHoverState.clear()
            }

            if targetOrigin != nil {
                cancelOngoingClipAnimation()
            }
            updateDocumentLayout(preservingOrigin: targetOrigin)

            if hasRealViewportSize, let req = pendingCenterReq {
                lastHandledCenterToken = req.token
                centerOnNormalizedPoint(x: req.x, y: req.y, animated: req.animated)
            }
        }

        func cancelOngoingClipAnimation() {
            guard let clipView = scrollView?.contentView else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                ctx.allowsImplicitAnimation = false
                clipView.animator().setBoundsOrigin(clipView.bounds.origin)
            }
        }

        func applyCursorAnchoredZoom(to rawNewScale: Double, anchorInViewport: CGPoint) {
            let newScale = CanvasViewportMath.clampScale(rawNewScale)
            guard abs(newScale - currentScale) > 0.0001 else { return }

            cancelOngoingClipAnimation()
            let vp = viewportSize
            let insets = activeStageInsets(for: vp)
            let clipOrigin = scrollView?.contentView.bounds.origin ?? .zero
            let nextOrigin = CanvasViewportMath.zoomAnchoredOrigin(
                oldScale: currentScale,
                newScale: newScale,
                oldBaseSize: baseSize,
                newBaseSize: baseSize,
                viewportSize: vp,
                currentClipOrigin: clipOrigin,
                anchorInViewport: anchorInViewport,
                oldStageInsets: insets,
                newStageInsets: insets
            )

            currentScale = newScale
            updateDocumentLayout(preservingOrigin: nextOrigin)

            if abs(delegate.canvasScale - newScale) > 0.0001 {
                delegate.canvasScale = newScale
            }
        }

        func centerOnNormalizedPoint(x: Double, y: Double, animated: Bool) {
            guard let scrollView, let clipView = scrollView.contentView as? FlippedClipView else { return }
            let vp = viewportSize
            guard vp.width > 10, vp.height > 10 else { return }

            let insets = activeStageInsets(for: vp)
            let targetOrigin = CanvasViewportMath.anchoredClipOrigin(
                normalizedX: x,
                normalizedY: y,
                anchorInViewport: delegate.activeCanvasAnchor,
                baseSize: baseSize,
                scale: currentScale,
                viewportSize: vp,
                stageInsets: insets
            )

            let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            // Cancel any in-flight pan animation first so rapid sequential shortcuts never queue stale frames.
            cancelOngoingClipAnimation()
            lastKnownClipOrigin = targetOrigin
            if shouldAnimate {
                let duration: TimeInterval = delegate.isFocusProofreadActive ? 0.14 : 0.22
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = duration
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    ctx.allowsImplicitAnimation = true
                    clipView.animator().setBoundsOrigin(targetOrigin)
                } completionHandler: { [weak self, weak scrollView, weak clipView] in
                    Task { @MainActor in
                        if let scrollView, let clipView {
                            scrollView.reflectScrolledClipView(clipView)
                            self?.lastKnownClipOrigin = clipView.bounds.origin
                        }
                    }
                }
            } else {
                isApplyingLayoutUpdate = true
                clipView.setBoundsOrigin(targetOrigin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                isApplyingLayoutUpdate = false
            }
        }

        func updateDocumentLayout(preservingOrigin desiredOrigin: CGPoint?) {
            guard let scrollView, let docView = documentView else { return }
            let realViewport = hasRealViewportSize
            let vp = viewportSize
            let insets = activeStageInsets(for: vp)
            let metrics = CanvasViewportMath.layoutMetrics(
                baseSize: baseSize,
                scale: currentScale,
                viewportSize: vp,
                stageInsets: insets
            )
            currentMetrics = metrics
            if realViewport {
                lastStageInsets = insets
                lastLayoutViewportSize = vp
            }

            isApplyingLayoutUpdate = true
            defer { isApplyingLayoutUpdate = false }

            if docView.frame.size != metrics.documentSize {
                docView.frame = CGRect(origin: .zero, size: metrics.documentSize)
            }

            let categoryColors = delegate.categoryColorMap
            let usesTiled = cachedImage.map {
                CachedPageImage.shouldUseTiledRendering(
                    pixelSize: $0.pixelSize,
                    scaledSize: metrics.scaledSize
                )
            } ?? false

            let dimOpacity = AppSettingsStore.effectiveCanvasDimOpacity(
                isDarkMode: appearance.isDark,
                isEnabled: settingsStore.darkModeCanvasDimEnabled,
                intensity: settingsStore.darkModeCanvasDimOpacity
            )

            let visual = CanvasVisualLayer(
                page: delegate.currentPage,
                cachedImage: cachedImage,
                usesTiledImageLayer: usesTiled,
                isLoadingImage: isLoadingImage,
                language: settingsStore.appLanguage,
                appearance: appearance,
                metrics: metrics,
                workMode: delegate.workMode,
                selectedLabelIndex: delegate.selectedLabelIndex,
                categoryColorMap: categoryColors,
                markedLabelIDs: delegate.markedLabelIDs,
                showReviewOverlays: delegate.reviewMode.showsDualReviewUI,
                completedReviewLabelIDs: delegate.completedReviewLabelIDs,
                pageDiff: delegate.currentPageDiff,
                selectedDeletedReferenceIndex: delegate.currentLabel?.isDeleted == true ? delegate.currentLabel?.originIndex : nil,
                effectivePinRadius: effectivePinRadius,
                colorOpacity: settingsStore.labelColorOpacity,
                textOpaque: settingsStore.labelTextOpaque,
                selectedHighlightStyle: settingsStore.labelSelectedHighlightStyle,
                darkModeCanvasDimOpacity: dimOpacity,
                hideLabelPins: delegate.isRawImagePreviewActive
            )
            docView.updateHostedView(rootView: visual, size: metrics.documentSize)
            docView.updateTiledImageLayer(
                cgImage: usesTiled ? cachedImage?.cgImage : nil,
                frame: CGRect(origin: metrics.imageOrigin, size: metrics.scaledSize),
                isVisible: usesTiled && delegate.currentPage != nil
            )

            if let desiredOrigin {
                let clamped = CanvasViewportMath.clampedClipOrigin(
                    desiredOrigin,
                    documentSize: metrics.documentSize,
                    viewportSize: vp
                )
                scrollView.contentView.setBoundsOrigin(clamped)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                if realViewport {
                    lastKnownClipOrigin = clamped
                }
            } else {
                let current = scrollView.contentView.bounds.origin
                let clamped = CanvasViewportMath.clampedClipOrigin(
                    current,
                    documentSize: metrics.documentSize,
                    viewportSize: vp
                )
                if abs(current.x - clamped.x) > 0.5 || abs(current.y - clamped.y) > 0.5 {
                    scrollView.contentView.setBoundsOrigin(clamped)
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
                if realViewport {
                    lastKnownClipOrigin = clamped
                }
            }
        }

    }
}

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

final class InteractiveCanvasScrollView: NSScrollView {
    weak var coordinator: InteractiveCanvasRepresentable.Coordinator?
    private var scrollGestureResolver = CanvasScrollGestureResolver()

    override func layout() {
        super.layout()
        coordinator?.handleViewportResize(contentView.bounds.size)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let coordinator else {
            super.scrollWheel(with: event)
            return
        }
        coordinator.cancelOngoingClipAnimation()
        coordinator.clearHoverPreview()

        let modifierPressed = !event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        let action = scrollGestureResolver.resolve(
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            modifierPressed: modifierPressed,
            useWheelToScale: coordinator.settingsStore.useWheelToScale
        )

        switch action {
        case .pan:
            // Native NSScrollView handles 360° diagonal trackpad two-finger scrolling without axis locking
            super.scrollWheel(with: event)
            return
        case .ignore:
            return
        case .zoom:
            let rawDelta = event.hasPreciseScrollingDeltas
                ? Double(event.scrollingDeltaY) * 0.006
                : (event.scrollingDeltaY > 0 ? 0.08 : (event.scrollingDeltaY < 0 ? -0.08 : 0))
            let speedMultiplier = event.modifierFlags.contains(.shift) ? 2.0 : 1.0
            guard abs(rawDelta) > 0.0001 else { return }

            let anchor = viewportAnchor(for: event)
            coordinator.applyCursorAnchoredZoom(
                to: coordinator.currentScale + rawDelta * speedMultiplier,
                anchorInViewport: anchor
            )
        }
    }

    override func magnify(with event: NSEvent) {
        guard let coordinator else {
            super.magnify(with: event)
            return
        }
        coordinator.clearHoverPreview()
        let anchor = viewportAnchor(for: event)
        let nextScale = coordinator.currentScale * (1.0 + Double(event.magnification))
        coordinator.applyCursorAnchoredZoom(to: nextScale, anchorInViewport: anchor)
    }

    private func viewportAnchor(for event: NSEvent) -> CGPoint {
        guard let docView = documentView else {
            let vp = contentView.bounds.size
            return CGPoint(x: vp.width * 0.5, y: vp.height * 0.5)
        }
        let docPoint = docView.convert(event.locationInWindow, from: nil)
        let origin = contentView.bounds.origin
        return CGPoint(x: docPoint.x - origin.x, y: docPoint.y - origin.y)
    }
}

final class CanvasDocumentNSView: NSView {
    private enum DragMode {
        case none
        case panningCanvas(startWin: NSPoint, initialOrigin: CGPoint)
        case potentialClickOrPan(
            startWin: NSPoint,
            startDoc: CGPoint,
            initialOrigin: CGPoint,
            clickCount: Int,
            modifiers: NSEvent.ModifierFlags,
            isPanning: Bool
        )
        case draggingPin(index: Int, startWin: NSPoint, didDrag: Bool)
    }

    weak var coordinator: InteractiveCanvasRepresentable.Coordinator?
    private var tiledImageView: TiledPageImageNSView?
    private var hostingView: NSHostingView<CanvasVisualLayer>?
    private var dragMode: DragMode = .none
    private var trackingArea: NSTrackingArea?
    private var spaceKeyMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?
    private var isPointerInside: Bool = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    func updateHostedView(rootView: CanvasVisualLayer, size: CGSize) {
        if let hostingView {
            hostingView.rootView = rootView
            if hostingView.frame.size != size {
                hostingView.frame = CGRect(origin: .zero, size: size)
            }
        } else {
            let host = NSHostingView(rootView: rootView)
            host.translatesAutoresizingMaskIntoConstraints = true
            host.autoresizingMask = [.width, .height]
            if #available(macOS 13.0, *) {
                host.sizingOptions = []
            }
            host.frame = CGRect(origin: .zero, size: size)
            addSubview(host)
            self.hostingView = host
        }
    }

    func updateTiledImageLayer(cgImage: CGImage?, frame: CGRect, isVisible: Bool) {
        guard isVisible, let cgImage else {
            if let tiledImageView {
                tiledImageView.isHidden = true
                tiledImageView.update(cgImage: nil, frame: .zero)
            }
            return
        }
        let tiledView: TiledPageImageNSView
        if let existing = tiledImageView {
            tiledView = existing
        } else {
            let created = TiledPageImageNSView(frame: frame)
            if let hostingView {
                addSubview(created, positioned: .below, relativeTo: hostingView)
            } else {
                addSubview(created)
            }
            tiledImageView = created
            tiledView = created
        }
        tiledView.isHidden = false
        tiledView.update(cgImage: cgImage, frame: frame)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installSpaceMonitorIfNeeded()
        } else {
            removeSpaceMonitor()
        }
    }

    deinit {
        if let spaceKeyMonitor {
            NSEvent.removeMonitor(spaceKeyMonitor)
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
    }

    private func installSpaceMonitorIfNeeded() {
        if resignKeyObserver == nil, let window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.coordinator?.isSpacePressed = false
                    self?.coordinator?.clearHoverPreview()
                    self?.refreshCursor(forDocPoint: nil)
                }
            }
        }
        guard spaceKeyMonitor == nil else { return }
        spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self,
                  let coordinator = self.coordinator,
                  event.keyCode == 49 else { // Spacebar
                return event
            }

            // Always clear Space pan state on keyUp even if focus moved to a text field or sheet opened
            if event.type == .keyUp {
                if coordinator.isSpacePressed {
                    coordinator.isSpacePressed = false
                    self.refreshCursor(forDocPoint: nil)
                }
                return event
            }

            // Ignore modified Space shortcuts (⌃Space / ⌘Space / ⌥Space / ⇧Space) and anchor picking mode
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty,
                  !coordinator.delegate.isPickingAnchor,
                  let window = self.window,
                  event.window === window,
                  window === NSApp.keyWindow,
                  window.attachedSheet == nil,
                  !(window.firstResponder is NSText) else {
                return event
            }

            // Do not hijack Spacebar when another interactive control (button/picker/slider) holds focus
            let responderIsCanvas = (window.firstResponder === self)
            let responderIsInteractiveControl = (window.firstResponder is NSControl)
            guard responderIsCanvas || (self.isPointerInside && !responderIsInteractiveControl) else {
                return event
            }

            if !coordinator.isSpacePressed {
                coordinator.isSpacePressed = true
                self.refreshCursor(forDocPoint: nil)
            }
            return nil
        }
    }

    private func removeSpaceMonitor() {
        if let spaceKeyMonitor {
            NSEvent.removeMonitor(spaceKeyMonitor)
            self.spaceKeyMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        coordinator?.isSpacePressed = false
    }

    // MARK: - Mouse Hover

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        let docPoint = convert(event.locationInWindow, from: nil)
        coordinator?.updateHoverCoords(atDocumentPoint: docPoint)
        refreshCursor(forDocPoint: docPoint)
    }

    override func mouseMoved(with event: NSEvent) {
        isPointerInside = true
        let docPoint = convert(event.locationInWindow, from: nil)
        coordinator?.updateHoverCoords(atDocumentPoint: docPoint)
        refreshCursor(forDocPoint: docPoint)
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        coordinator?.updateHoverCoords(atDocumentPoint: nil)
        if case .none = dragMode {
            NSCursor.arrow.set()
        }
    }

    // MARK: - Left Click / Label Drag / Three-Finger & Space Canvas Pan

    override func mouseDown(with event: NSEvent) {
        guard let coordinator, let scrollView = coordinator.scrollView else { return }
        coordinator.clearHoverPreview()

        // Focus canvas so canvas keyboard shortcuts (Tab / Q / W / 1-9 / Space) activate immediately
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }

        let docPoint = convert(event.locationInWindow, from: nil)

        // Ctrl + Left Click acts as secondary click on macOS
        if event.modifierFlags.contains(.control) {
            coordinator.handleSecondaryClick(atDocumentPoint: docPoint, event: event, in: self)
            return
        }

        if coordinator.isSpacePressed {
            dragMode = .panningCanvas(
                startWin: event.locationInWindow,
                initialOrigin: scrollView.contentView.bounds.origin
            )
            NSCursor.closedHand.set()
            return
        }

        if let hitIdx = coordinator.hitTestLabel(atDocumentPoint: docPoint) {
            coordinator.handlePinSelected(hitIdx)
            dragMode = .draggingPin(index: hitIdx, startWin: event.locationInWindow, didDrag: false)
            return
        }

        if let deletedGhost = coordinator.hitTestDeletedGhost(atDocumentPoint: docPoint) {
            coordinator.handleDeletedGhostSelected(deletedGhost, clickCount: event.clickCount)
            return
        }

        dragMode = .potentialClickOrPan(
            startWin: event.locationInWindow,
            startDoc: docPoint,
            initialOrigin: scrollView.contentView.bounds.origin,
            clickCount: event.clickCount,
            modifiers: event.modifierFlags,
            isPanning: false
        )
    }

    override func mouseDragged(with event: NSEvent) {
        guard let coordinator else { return }
        let currentWin = event.locationInWindow

        switch dragMode {
        case .none:
            break

        case .panningCanvas(let startWin, let initialOrigin):
            panCanvas(from: startWin, to: currentWin, initialOrigin: initialOrigin)

        case .potentialClickOrPan(let startWin, let startDoc, let initialOrigin, let clickCount, let modifiers, let isPanning):
            let dx = currentWin.x - startWin.x
            let dy = currentWin.y - startWin.y
            let movedEnough = isPanning || hypot(dx, dy) >= 4.0
            if movedEnough {
                if !isPanning {
                    dragMode = .potentialClickOrPan(
                        startWin: startWin,
                        startDoc: startDoc,
                        initialOrigin: initialOrigin,
                        clickCount: clickCount,
                        modifiers: modifiers,
                        isPanning: true
                    )
                    NSCursor.closedHand.set()
                }
                panCanvas(from: startWin, to: currentWin, initialOrigin: initialOrigin)
            }

        case .draggingPin(let index, let startWin, let didDrag):
            let dx = currentWin.x - startWin.x
            let dy = currentWin.y - startWin.y
            if didDrag || hypot(dx, dy) >= 2.0 {
                let docPoint = convert(currentWin, from: nil)
                coordinator.handlePinDragged(index, documentPoint: docPoint, coalesce: didDrag)
                if !didDrag {
                    dragMode = .draggingPin(index: index, startWin: startWin, didDrag: true)
                }
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragMode = .none
            let docPoint = convert(event.locationInWindow, from: nil)
            refreshCursor(forDocPoint: docPoint)
        }
        guard let coordinator else { return }

        if case .potentialClickOrPan(_, let startDoc, _, let clickCount, let modifiers, let isPanning) = dragMode,
           !isPanning {
            coordinator.handleCanvasClick(
                atDocumentPoint: startDoc,
                clickCount: clickCount,
                modifiers: modifiers
            )
        }
    }

    // MARK: - Middle Mouse Button Pan

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, let scrollView = coordinator?.scrollView else {
            super.otherMouseDown(with: event)
            return
        }
        dragMode = .panningCanvas(
            startWin: event.locationInWindow,
            initialOrigin: scrollView.contentView.bounds.origin
        )
        NSCursor.closedHand.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2,
              case .panningCanvas(let startWin, let initialOrigin) = dragMode else {
            super.otherMouseDragged(with: event)
            return
        }
        panCanvas(from: startWin, to: event.locationInWindow, initialOrigin: initialOrigin)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseUp(with: event)
            return
        }
        dragMode = .none
        refreshCursor(forDocPoint: convert(event.locationInWindow, from: nil))
    }

    // MARK: - Right Click

    override func rightMouseDown(with event: NSEvent) {
        guard let coordinator else { return }
        coordinator.clearHoverPreview()
        let docPoint = convert(event.locationInWindow, from: nil)
        coordinator.handleSecondaryClick(atDocumentPoint: docPoint, event: event, in: self)
    }

    // MARK: - Helpers

    private func panCanvas(from startWin: NSPoint, to currentWin: NSPoint, initialOrigin: CGPoint) {
        guard let coordinator, let scrollView = coordinator.scrollView else { return }
        coordinator.cancelOngoingClipAnimation()
        coordinator.clearHoverPreview()
        // Window Y increases upward while flipped clipView origin Y increases downward.
        let dx = currentWin.x - startWin.x
        let dy = currentWin.y - startWin.y
        let rawOrigin = CGPoint(x: initialOrigin.x - dx, y: initialOrigin.y + dy)
        let clamped = CanvasViewportMath.clampedClipOrigin(
            rawOrigin,
            documentSize: coordinator.currentMetrics.documentSize,
            viewportSize: coordinator.viewportSize
        )
        scrollView.contentView.setBoundsOrigin(clamped)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        coordinator.lastKnownClipOrigin = clamped
    }

    private func refreshCursor(forDocPoint docPoint: CGPoint?) {
        switch dragMode {
        case .panningCanvas:
            NSCursor.closedHand.set()
            return
        case .potentialClickOrPan(_, _, _, _, _, let isPanning) where isPanning:
            NSCursor.closedHand.set()
            return
        default:
            break
        }

        if coordinator?.isSpacePressed == true {
            NSCursor.openHand.set()
            return
        }

        if let docPoint,
           coordinator?.hitTestLabel(atDocumentPoint: docPoint) != nil
            || coordinator?.hitTestDeletedGhost(atDocumentPoint: docPoint) != nil {
            NSCursor.pointingHand.set()
            return
        }

        NSCursor.arrow.set()
    }
}

