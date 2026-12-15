import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

// MARK: - AppKit Native Free-Pan & Cursor-Anchored Zoom Viewport

struct InteractiveCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    let palette: ThemePalette
    let cachedImage: CachedPageImage?
    let isLoadingImage: Bool
    let baseSize: CGSize

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel, settingsStore: settingsStore, palette: palette)
    }

    func makeNSView(context: Context) -> InteractiveCanvasScrollView {
        let scrollView = InteractiveCanvasScrollView()
        let coordinator = context.coordinator
        coordinator.scrollView = scrollView
        scrollView.coordinator = coordinator

        scrollView.drawsBackground = true
        scrollView.backgroundColor = palette.canvasStageNSColor
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.allowsMagnification = false // We implement exact cursor-anchored zoom directly

        let clipView = FlippedClipView()
        clipView.drawsBackground = true
        clipView.backgroundColor = palette.canvasStageNSColor
        scrollView.contentView = clipView

        let docView = CanvasDocumentNSView()
        docView.coordinator = coordinator
        scrollView.documentView = docView
        coordinator.documentView = docView

        coordinator.syncFromSwiftUI(
            viewModel: viewModel,
            settingsStore: settingsStore,
            palette: palette,
            cachedImage: cachedImage,
            isLoadingImage: isLoadingImage,
            baseSize: baseSize
        )
        return scrollView
    }

    func updateNSView(_ nsView: InteractiveCanvasScrollView, context: Context) {
        if nsView.backgroundColor != palette.canvasStageNSColor {
            nsView.backgroundColor = palette.canvasStageNSColor
            nsView.contentView.backgroundColor = palette.canvasStageNSColor
        }
        context.coordinator.syncFromSwiftUI(
            viewModel: viewModel,
            settingsStore: settingsStore,
            palette: palette,
            cachedImage: cachedImage,
            isLoadingImage: isLoadingImage,
            baseSize: baseSize
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var scrollView: InteractiveCanvasScrollView?
        weak var documentView: CanvasDocumentNSView?

        var viewModel: WorkspaceViewModel
        var settingsStore: AppSettingsStore
        var palette: ThemePalette
        var cachedImage: CachedPageImage?
        var isLoadingImage: Bool = false
        var baseSize: CGSize = CGSize(width: 720, height: 1000)

        var currentScale: Double = 0.8
        var currentMetrics: CanvasLayoutMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: CGSize(width: 720, height: 1000),
            scale: 0.8,
            viewportSize: CGSize(width: 600, height: 600)
        )
        var lastHandledCenterToken: Int?
        var lastReportedViewportSize: CGSize = .zero
        var isSpacePressed: Bool = false

        private var pendingContextMenuLabelIndex: Int?
        private var pendingRestoreDeletedEntry: LabelDiffEntry?

        init(viewModel: WorkspaceViewModel, settingsStore: AppSettingsStore, palette: ThemePalette) {
            self.viewModel = viewModel
            self.settingsStore = settingsStore
            self.palette = palette
            self.currentScale = viewModel.canvasScale
        }

        var viewportSize: CGSize {
            let size = scrollView?.contentView.bounds.size ?? .zero
            if size.width > 1, size.height > 1 {
                return size
            }
            return viewModel.canvasViewportSize.width > 1
                ? viewModel.canvasViewportSize
                : CGSize(width: 600, height: 600)
        }

        var effectivePinRadius: CGFloat {
            CGFloat(settingsStore.labelRadius * currentScale)
        }

        func handleViewportResize(_ newSize: CGSize) {
            guard newSize.width > 1, newSize.height > 1 else { return }
            let changed = abs(newSize.width - lastReportedViewportSize.width) > 0.5
                || abs(newSize.height - lastReportedViewportSize.height) > 0.5
            guard changed else { return }
            lastReportedViewportSize = newSize

            updateDocumentLayout(preservingOrigin: scrollView?.contentView.bounds.origin)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.viewModel.canvasViewportSize != newSize {
                    self.viewModel.canvasViewportSize = newSize
                }
            }
        }

        func syncFromSwiftUI(
            viewModel: WorkspaceViewModel,
            settingsStore: AppSettingsStore,
            palette: ThemePalette,
            cachedImage: CachedPageImage?,
            isLoadingImage: Bool,
            baseSize: CGSize
        ) {
            self.viewModel = viewModel
            self.settingsStore = settingsStore
            self.palette = palette
            self.cachedImage = cachedImage
            self.isLoadingImage = isLoadingImage

            let oldScale = currentScale
            let newScale = viewModel.canvasScale
            let oldBaseSize = self.baseSize
            self.baseSize = baseSize

            var targetOrigin: CGPoint?
            if abs(newScale - oldScale) > 0.0001 {
                // External scale change (slider, 100%, Fit): zoom smoothly around the center of viewport
                let vp = viewportSize
                let clipOrigin = scrollView?.contentView.bounds.origin ?? .zero
                let anchor = CGPoint(x: vp.width * 0.5, y: vp.height * 0.5)
                targetOrigin = CanvasViewportMath.zoomAnchoredOrigin(
                    oldScale: oldScale,
                    newScale: newScale,
                    oldBaseSize: oldBaseSize,
                    newBaseSize: baseSize,
                    viewportSize: vp,
                    currentClipOrigin: clipOrigin,
                    anchorInViewport: anchor
                )
                currentScale = newScale
            }

            updateDocumentLayout(preservingOrigin: targetOrigin)

            if let req = viewModel.canvasCenterRequest,
               req.token != lastHandledCenterToken {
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
            let clipOrigin = scrollView?.contentView.bounds.origin ?? .zero
            let nextOrigin = CanvasViewportMath.zoomAnchoredOrigin(
                oldScale: currentScale,
                newScale: newScale,
                oldBaseSize: baseSize,
                newBaseSize: baseSize,
                viewportSize: vp,
                currentClipOrigin: clipOrigin,
                anchorInViewport: anchorInViewport
            )

            currentScale = newScale
            updateDocumentLayout(preservingOrigin: nextOrigin)

            if abs(viewModel.canvasScale - newScale) > 0.0001 {
                viewModel.canvasScale = newScale
            }
        }

        func centerOnNormalizedPoint(x: Double, y: Double, animated: Bool) {
            guard let scrollView, let clipView = scrollView.contentView as? FlippedClipView else { return }
            let vp = viewportSize
            guard vp.width > 10, vp.height > 10 else { return }

            let targetOrigin = CanvasViewportMath.centeredClipOrigin(
                normalizedX: x,
                normalizedY: y,
                baseSize: baseSize,
                scale: currentScale,
                viewportSize: vp
            )

            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    ctx.allowsImplicitAnimation = true
                    clipView.animator().setBoundsOrigin(targetOrigin)
                } completionHandler: { [weak scrollView, weak clipView] in
                    Task { @MainActor in
                        if let scrollView, let clipView {
                            scrollView.reflectScrolledClipView(clipView)
                        }
                    }
                }
            } else {
                cancelOngoingClipAnimation()
                clipView.setBoundsOrigin(targetOrigin)
                scrollView.reflectScrolledClipView(clipView)
            }
        }

        func updateDocumentLayout(preservingOrigin desiredOrigin: CGPoint?) {
            guard let scrollView, let docView = documentView else { return }
            let vp = viewportSize
            let metrics = CanvasViewportMath.layoutMetrics(
                baseSize: baseSize,
                scale: currentScale,
                viewportSize: vp
            )
            currentMetrics = metrics

            if docView.frame.size != metrics.documentSize {
                docView.frame = CGRect(origin: .zero, size: metrics.documentSize)
            }

            let categoryColors = viewModel.categoryColorMap
            let usesTiled = cachedImage.map {
                CachedPageImage.shouldUseTiledRendering(
                    pixelSize: $0.pixelSize,
                    scaledSize: metrics.scaledSize
                )
            } ?? false

            let dimOpacity = AppSettingsStore.effectiveCanvasDimOpacity(
                isDarkMode: palette.isDark,
                isEnabled: settingsStore.darkModeCanvasDimEnabled,
                intensity: settingsStore.darkModeCanvasDimOpacity
            )

            let visual = CanvasVisualLayer(
                page: viewModel.currentPage,
                cachedImage: cachedImage,
                usesTiledImageLayer: usesTiled,
                isLoadingImage: isLoadingImage,
                language: settingsStore.appLanguage,
                palette: palette,
                metrics: metrics,
                workMode: viewModel.workMode,
                selectedLabelIndex: viewModel.selectedLabelIndex,
                categoryColorMap: categoryColors,
                markedLabelIDs: viewModel.markedLabelIDs,
                showReviewOverlays: viewModel.reviewMode.showsDualReviewUI,
                completedReviewLabelIDs: viewModel.completedReviewLabelIDs,
                pageDiff: viewModel.currentPageDiff,
                selectedDeletedReferenceIndex: viewModel.selectedDeletedReferenceEntry?.referenceIndex
                    ?? (viewModel.currentLabel?.isDeleted == true ? viewModel.currentLabel?.originIndex : nil),
                effectivePinRadius: effectivePinRadius,
                colorOpacity: settingsStore.labelColorOpacity,
                textOpaque: settingsStore.labelTextOpaque,
                selectedHighlightStyle: settingsStore.labelSelectedHighlightStyle,
                darkModeCanvasDimOpacity: dimOpacity
            )
            docView.updateHostedView(rootView: visual, size: metrics.documentSize)
            docView.updateTiledImageLayer(
                cgImage: usesTiled ? cachedImage?.cgImage : nil,
                frame: CGRect(origin: metrics.imageOrigin, size: metrics.scaledSize),
                isVisible: usesTiled && viewModel.currentPage != nil
            )

            if let desiredOrigin {
                let clamped = CanvasViewportMath.clampedClipOrigin(
                    desiredOrigin,
                    documentSize: metrics.documentSize,
                    viewportSize: vp
                )
                scrollView.contentView.setBoundsOrigin(clamped)
                scrollView.reflectScrolledClipView(scrollView.contentView)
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
            }
        }

        // MARK: - Pointer & Context Menu Actions

        func hitTestLabel(atDocumentPoint point: CGPoint) -> Int? {
            guard let page = viewModel.currentPage else { return nil }
            return CanvasViewportMath.hitTestLabelIndex(
                atDocumentPoint: point,
                labels: page.labels,
                metrics: currentMetrics,
                effectivePinRadius: effectivePinRadius
            )
        }

        func hitTestDeletedGhost(atDocumentPoint point: CGPoint) -> LabelDiffEntry? {
            guard viewModel.reviewMode.showsDualReviewUI,
                  let pageDiff = viewModel.currentPageDiff else {
                return nil
            }
            let hitRadius = max(effectivePinRadius, 7.0) + 4.0
            let hitRadiusSq = hitRadius * hitRadius
            for entry in pageDiff.entries.reversed() where entry.status == .deleted {
                guard let rx = entry.referenceX, let ry = entry.referenceY else { continue }
                let cx = currentMetrics.imageOrigin.x + CGFloat(rx) * currentMetrics.scaledSize.width
                let cy = currentMetrics.imageOrigin.y + CGFloat(ry) * currentMetrics.scaledSize.height
                let dx = point.x - cx
                let dy = point.y - cy
                if dx * dx + dy * dy <= hitRadiusSq {
                    return entry
                }
            }
            return nil
        }

        func handleDeletedGhostSelected(_ entry: LabelDiffEntry, clickCount: Int) {
            if clickCount >= 2 {
                viewModel.restoreDeletedReferenceLabel(entry)
                if let restoredID = viewModel.currentLabel?.runtimeId {
                    viewModel.canvasHoverState.suppressUntilExit(id: CanvasHoverPreviewModel.labelID(restoredID))
                }
            } else {
                // Direct click on canvas ghost should not jump the viewport away from cursor
                viewModel.selectDeletedReferenceEntry(entry, centerCanvas: false)
                let refNum = Int(entry.referenceIndex ?? 0) + 1
                viewModel.canvasHoverState.suppressUntilExit(
                    id: CanvasHoverPreviewModel.deletedGhostID(
                        referenceNumber: refNum,
                        candidateRuntimeID: entry.candidateRuntimeId
                    )
                )
            }
        }

        func handlePinSelected(_ index: Int) {
            // Clicking directly on a pin on the canvas should never jump the viewport away from the cursor
            viewModel.selectLabel(index, focusEditor: viewModel.workMode == .input, centerCanvas: false)
            if let page = viewModel.currentPage, page.labels.indices.contains(index) {
                viewModel.canvasHoverState.suppressUntilExit(
                    id: CanvasHoverPreviewModel.labelID(page.labels[index].runtimeId)
                )
            }
        }

        func handlePinDragged(_ index: Int, documentPoint: CGPoint, coalesce: Bool) {
            let imgRect = currentMetrics.imageRect
            guard imgRect.width > 1, imgRect.height > 1 else { return }
            let nx = Double((documentPoint.x - imgRect.minX) / imgRect.width)
            let ny = Double((documentPoint.y - imgRect.minY) / imgRect.height)
            viewModel.selectedLabelIndex = index
            viewModel.moveLabel(labelIndex: index, x: nx, y: ny, coalesce: coalesce)
        }

        func handleCanvasClick(atDocumentPoint point: CGPoint, clickCount: Int, modifiers: NSEvent.ModifierFlags) {
            guard viewModel.currentPage != nil else { return }
            let imgRect = currentMetrics.imageRect
            guard imgRect.contains(point), imgRect.width > 1, imgRect.height > 1 else { return }

            let cmdPressed = modifiers.contains(.command)
            let shouldAdd: Bool
            if viewModel.workMode == .label {
                shouldAdd = (clickCount == 1)
            } else {
                shouldAdd = (cmdPressed && clickCount == 1) || (!cmdPressed && clickCount == 2)
            }
            guard shouldAdd else { return }

            let nx = Double((point.x - imgRect.minX) / imgRect.width)
            let ny = Double((point.y - imgRect.minY) / imgRect.height)
            viewModel.addLabel(x: nx, y: ny)
            if let addedID = viewModel.currentLabel?.runtimeId {
                viewModel.canvasHoverState.suppressUntilExit(id: CanvasHoverPreviewModel.labelID(addedID))
            }
        }

        func handleSecondaryClick(atDocumentPoint point: CGPoint, event: NSEvent, in view: NSView) {
            guard let page = viewModel.currentPage else { return }

            if let idx = hitTestLabel(atDocumentPoint: point), idx < page.labels.count {
                if viewModel.workMode == .label && !viewModel.reviewMode.showsDualReviewUI {
                    viewModel.removeLabel(at: idx)
                    return
                }

                // Input mode or Dual-File Proofread Mode: native context menu on label pin
                let label = page.labels[idx]
                let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
                pendingContextMenuLabelIndex = idx

                let menu = NSMenu(title: "标号操作")

                if viewModel.reviewMode.showsDualReviewUI {
                    let isDone = viewModel.isLabelReviewCompleted(runtimeID: label.runtimeId)
                    let doneItem = NSMenuItem(
                        title: isDone ? "取消校对完成 ✓" : "标记为校对完成 ✓",
                        action: #selector(contextMenuToggleReviewCompleted(_:)),
                        keyEquivalent: ""
                    )
                    doneItem.target = self
                    menu.addItem(doneItem)

                    if let diff = viewModel.diffEntry(forCandidateLabelIndex: idx),
                       diff.referenceIndex != nil,
                       diff.textChanged {
                        let revertItem = NSMenuItem(
                            title: "还原为原翻译稿文本",
                            action: #selector(contextMenuRevertToReference(_:)),
                            keyEquivalent: ""
                        )
                        revertItem.target = self
                        menu.addItem(revertItem)
                    }
                    menu.addItem(NSMenuItem.separator())
                }

                let markItem = NSMenuItem(
                    title: isMarked ? "取消标记" : "标记标号",
                    action: #selector(contextMenuToggleMark(_:)),
                    keyEquivalent: ""
                )
                markItem.target = self
                menu.addItem(markItem)

                let groupMenu = NSMenu(title: "移动到分组")
                for cat in viewModel.snapshot.categories {
                    let item = NSMenuItem(
                        title: cat.name,
                        action: #selector(contextMenuChangeGroup(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.tag = Int(cat.index)
                    item.state = (label.categoryIndex == cat.index) ? .on : .off
                    groupMenu.addItem(item)
                }
                let groupParent = NSMenuItem(title: "移动到分组", action: nil, keyEquivalent: "")
                groupParent.submenu = groupMenu
                menu.addItem(groupParent)

                menu.addItem(NSMenuItem.separator())

                let displayNum = viewModel.displayNumber(forRawLabelIndex: idx, in: page) ?? (idx + 1)

                let deleteItem = NSMenuItem(
                    title: "删除标号 #\(displayNum)",
                    action: #selector(contextMenuDeleteLabel(_:)),
                    keyEquivalent: ""
                )
                deleteItem.target = self
                menu.addItem(deleteItem)

                NSMenu.popUpContextMenu(menu, with: event, for: view)
                return
            }

            // Secondary click on a red dashed deleted ghost -> offer one-click restore
            if let deletedGhost = hitTestDeletedGhost(atDocumentPoint: point) {
                pendingRestoreDeletedEntry = deletedGhost
                let menu = NSMenu(title: "原翻译稿标号")
                let restoreItem = NSMenuItem(
                    title: "从原翻译稿恢复标号 #\(Int(deletedGhost.referenceIndex ?? 0) + 1)",
                    action: #selector(contextMenuRestoreDeletedGhost(_:)),
                    keyEquivalent: ""
                )
                restoreItem.target = self
                menu.addItem(restoreItem)
                NSMenu.popUpContextMenu(menu, with: event, for: view)
            }
        }

        @objc private func contextMenuToggleReviewCompleted(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex,
                  let page = viewModel.currentPage,
                  idx < page.labels.count else { return }
            viewModel.toggleReviewCompleted(runtimeID: page.labels[idx].runtimeId)
        }

        @objc private func contextMenuRevertToReference(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex else { return }
            viewModel.selectLabel(idx, focusEditor: false, centerCanvas: false)
            viewModel.revertSelectedLabelToReference()
        }

        @objc private func contextMenuRestoreDeletedGhost(_ sender: NSMenuItem) {
            guard let entry = pendingRestoreDeletedEntry else { return }
            viewModel.restoreDeletedReferenceLabel(entry)
        }

        @objc private func contextMenuToggleMark(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex,
                  let page = viewModel.currentPage,
                  idx < page.labels.count else { return }
            let displayNum = viewModel.displayNumber(forRawLabelIndex: idx, in: page) ?? (idx + 1)
            viewModel.toggleMark(label: page.labels[idx], displayNumber: displayNum)
        }

        @objc private func contextMenuChangeGroup(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex else { return }
            viewModel.updateLabelCategory(labelIndex: idx, categoryIndex: UInt32(sender.tag))
        }

        @objc private func contextMenuDeleteLabel(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex else { return }
            viewModel.removeLabel(at: idx)
        }

        func updateHoverCoords(atDocumentPoint point: CGPoint?) {
            guard let point, viewModel.currentPage != nil else {
                viewModel.hudState.cursorCoords = nil
                viewModel.canvasHoverState.clear()
                return
            }
            let imgRect = currentMetrics.imageRect
            if imgRect.contains(point), imgRect.width > 1, imgRect.height > 1 {
                let nx = min(max(Double((point.x - imgRect.minX) / imgRect.width), 0), 1)
                let ny = min(max(Double((point.y - imgRect.minY) / imgRect.height), 0), 1)
                viewModel.hudState.cursorCoords = (nx, ny)
            } else {
                viewModel.hudState.cursorCoords = nil
            }
            updateHoverPreview(atDocumentPoint: point)
        }

        func clearHoverPreview() {
            viewModel.canvasHoverState.clear()
        }

        func updateHoverPreview(atDocumentPoint point: CGPoint?) {
            guard let point,
                  !isSpacePressed,
                  let page = viewModel.currentPage,
                  let scrollView else {
                viewModel.canvasHoverState.clear()
                return
            }

            let clipOrigin = scrollView.contentView.bounds.origin
            let imgOrigin = currentMetrics.imageOrigin
            let scaledW = currentMetrics.scaledSize.width
            let scaledH = currentMetrics.scaledSize.height

            if let hitIdx = hitTestLabel(atDocumentPoint: point),
               hitIdx >= 0,
               hitIdx < page.labels.count {
                let label = page.labels[hitIdx]
                guard !label.isDeleted else {
                    viewModel.canvasHoverState.clear()
                    return
                }
                let displayNum = viewModel.displayNumber(forRawLabelIndex: hitIdx, in: page) ?? (hitIdx + 1)
                let cat = viewModel.snapshot.categories.first(where: { $0.index == label.categoryIndex })
                let catName = cat?.name ?? "分组 \(label.categoryIndex + 1)"
                let catHex = cat?.colorHex ?? "FF0000"

                let pinDocX = imgOrigin.x + CGFloat(label.x) * scaledW
                let pinDocY = imgOrigin.y + CGFloat(label.y) * scaledH
                let anchorInViewport = CGPoint(x: pinDocX - clipOrigin.x, y: pinDocY - clipOrigin.y)

                let kind: CanvasHoverPreviewKind
                if viewModel.reviewMode == .proofreadDual {
                    if viewModel.isProofreadSession {
                        if label.originIndex != nil {
                            let origText = label.originText ?? ""
                            let isModified = origText != label.effectiveText
                                || (label.originCategoryIndex != nil && label.originCategoryIndex != label.categoryIndex)
                            kind = .proofreadDerived(
                                displayNumber: displayNum,
                                categoryName: catName,
                                categoryColorHex: catHex,
                                originalText: origText,
                                proofreadText: label.effectiveText,
                                isModified: isModified,
                                isConfirmed: label.proofreadConfirmed
                            )
                        } else {
                            kind = .proofreadAdded(
                                displayNumber: displayNum,
                                categoryName: catName,
                                categoryColorHex: catHex,
                                proofreadText: label.effectiveText,
                                isConfirmed: label.proofreadConfirmed
                            )
                        }
                    } else {
                        let diffEntry = viewModel.diffEntry(forCandidateLabelIndex: hitIdx)
                        let isConfirmed = viewModel.isLabelReviewCompleted(runtimeID: label.runtimeId)
                        if diffEntry == nil || diffEntry?.status == .added || diffEntry?.referenceIndex == nil {
                            kind = .proofreadAdded(
                                displayNumber: displayNum,
                                categoryName: catName,
                                categoryColorHex: catHex,
                                proofreadText: label.effectiveText,
                                isConfirmed: isConfirmed
                            )
                        } else {
                            kind = .proofreadDerived(
                                displayNumber: displayNum,
                                categoryName: catName,
                                categoryColorHex: catHex,
                                originalText: diffEntry?.referenceText ?? "",
                                proofreadText: label.effectiveText,
                                isModified: diffEntry?.textChanged == true || diffEntry?.categoryChanged == true,
                                isConfirmed: isConfirmed
                            )
                        }
                    }
                } else {
                    kind = .standard(
                        displayNumber: displayNum,
                        categoryName: catName,
                        categoryColorHex: catHex,
                        text: label.effectiveText
                    )
                }

                viewModel.canvasHoverState.scheduleHover(
                    CanvasHoverPreviewModel(
                        id: CanvasHoverPreviewModel.labelID(label.runtimeId),
                        anchorInViewport: anchorInViewport,
                        pinRadius: effectivePinRadius,
                        kind: kind
                    )
                )
                return
            }

            if let deletedGhost = hitTestDeletedGhost(atDocumentPoint: point),
               let rx = deletedGhost.referenceX,
               let ry = deletedGhost.referenceY {
                let pinDocX = imgOrigin.x + CGFloat(rx) * scaledW
                let pinDocY = imgOrigin.y + CGFloat(ry) * scaledH
                let anchorInViewport = CGPoint(x: pinDocX - clipOrigin.x, y: pinDocY - clipOrigin.y)
                let refNum = Int(deletedGhost.referenceIndex ?? 0) + 1
                viewModel.canvasHoverState.scheduleHover(
                    CanvasHoverPreviewModel(
                        id: CanvasHoverPreviewModel.deletedGhostID(
                            referenceNumber: refNum,
                            candidateRuntimeID: deletedGhost.candidateRuntimeId
                        ),
                        anchorInViewport: anchorInViewport,
                        pinRadius: max(effectivePinRadius, 7.0),
                        kind: .proofreadDeletedGhost(
                            referenceNumber: refNum,
                            categoryName: deletedGhost.referenceCategoryName,
                            originalText: deletedGhost.referenceText
                        )
                    )
                )
                return
            }

            viewModel.canvasHoverState.scheduleHover(nil)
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

            // Ignore modified Space shortcuts (⌃Space / ⌘Space / ⌥Space / ⇧Space)
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty,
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

