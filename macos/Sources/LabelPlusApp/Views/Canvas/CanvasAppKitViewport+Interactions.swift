import AppKit
import LabelPlusEngine
import SwiftUI

extension InteractiveCanvasRepresentable.Coordinator {
    // MARK: - Pointer & Context Menu Actions

    func hitTestLabel(atDocumentPoint point: CGPoint) -> Int? {
        guard !delegate.isRawImagePreviewActive,
              let page = delegate.currentPage else { return nil }
        return CanvasViewportMath.hitTestLabelIndex(
            atDocumentPoint: point,
            labels: page.labels,
            metrics: currentMetrics,
            effectivePinRadius: effectivePinRadius
        )
    }

    func hitTestDeletedGhost(atDocumentPoint point: CGPoint) -> LabelDiffEntry? {
        guard !delegate.isRawImagePreviewActive,
              delegate.reviewMode.showsDualReviewUI,
              let pageDiff = delegate.currentPageDiff else {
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
            delegate.restoreDeletedReferenceLabel(entry)
            if let restoredID = delegate.currentLabel?.runtimeId {
                delegate.canvasHoverState.suppressUntilExit(id: CanvasHoverPreviewModel.labelID(restoredID))
            }
        } else {
            // Direct click on canvas ghost should not jump the viewport away from cursor
            delegate.selectDeletedReferenceEntry(entry, centerCanvas: false)
            let refNum = Int(entry.referenceIndex ?? 0) + 1
            delegate.canvasHoverState.suppressUntilExit(
                id: CanvasHoverPreviewModel.deletedGhostID(
                    referenceNumber: refNum,
                    candidateRuntimeID: entry.candidateRuntimeId
                )
            )
        }
    }

    func handlePinSelected(_ index: Int) {
        // Clicking directly on a pin on the canvas should never jump the viewport away from the cursor
        delegate.selectLabel(
            index,
            focusEditor: delegate.isFocusProofreadActive || delegate.workMode == .input,
            centerCanvas: false
        )
        if let page = delegate.currentPage, page.labels.indices.contains(index) {
            delegate.canvasHoverState.suppressUntilExit(
                id: CanvasHoverPreviewModel.labelID(page.labels[index].runtimeId)
            )
        }
    }

    func handlePinDragged(_ index: Int, documentPoint: CGPoint, coalesce: Bool) {
        let imgRect = currentMetrics.imageRect
        guard imgRect.width > 1, imgRect.height > 1 else { return }
        let nx = Double((documentPoint.x - imgRect.minX) / imgRect.width)
        let ny = Double((documentPoint.y - imgRect.minY) / imgRect.height)
        delegate.selectedLabelIndex = index
        delegate.moveLabel(labelIndex: index, x: nx, y: ny, coalesce: coalesce)
    }

    func handleCanvasClick(atDocumentPoint point: CGPoint, clickCount: Int, modifiers: NSEvent.ModifierFlags) {
        guard delegate.currentPage != nil else { return }
        let imgRect = currentMetrics.imageRect
        guard imgRect.contains(point), imgRect.width > 1, imgRect.height > 1 else { return }

        let cmdPressed = modifiers.contains(.command)
        let shouldAdd: Bool
        if delegate.isFocusProofreadActive {
            // Focus proofreading prevents accidental label creation on plain clicks; only ⌘ + Left Click adds.
            shouldAdd = (cmdPressed && clickCount == 1)
        } else if delegate.workMode == .label {
            shouldAdd = (clickCount == 1)
        } else {
            shouldAdd = (cmdPressed && clickCount == 1) || (!cmdPressed && clickCount == 2)
        }
        guard shouldAdd else { return }

        let nx = Double((point.x - imgRect.minX) / imgRect.width)
        let ny = Double((point.y - imgRect.minY) / imgRect.height)
        delegate.addLabel(x: nx, y: ny)
        if let addedID = delegate.currentLabel?.runtimeId {
            delegate.canvasHoverState.suppressUntilExit(id: CanvasHoverPreviewModel.labelID(addedID))
        }
    }

    nonisolated static func shouldDirectDeleteOnSecondaryClick(
        cmdPressed: Bool,
        workMode: WorkMode,
        reviewMode: ReviewSessionMode,
        isFocusProofreadActive: Bool
    ) -> Bool {
        cmdPressed || (workMode == .label && !reviewMode.showsDualReviewUI && !isFocusProofreadActive)
    }

    func handleSecondaryClick(atDocumentPoint point: CGPoint, event: NSEvent, in view: NSView) {
        guard let page = delegate.currentPage else { return }

        if let idx = hitTestLabel(atDocumentPoint: point), idx < page.labels.count {
            let cmdPressed = event.modifierFlags.contains(.command)
            let shouldDirectDelete = Self.shouldDirectDeleteOnSecondaryClick(
                cmdPressed: cmdPressed,
                workMode: delegate.workMode,
                reviewMode: delegate.reviewMode,
                isFocusProofreadActive: delegate.isFocusProofreadActive
            )
            if shouldDirectDelete {
                delegate.removeLabel(at: idx)
                return
            }

            // Input mode or Focus Proofread Mode: native context menu on label pin
            let label = page.labels[idx]
            let isMarked = delegate.isLabelMarked(runtimeID: label.runtimeId)
            pendingContextMenuLabelIndex = idx

            let menu = NSMenu(title: "标号操作")

            if delegate.reviewMode.showsDualReviewUI {
                let isDone = delegate.isLabelReviewCompleted(runtimeID: label.runtimeId)
                let doneItem = NSMenuItem(
                    title: isDone ? "取消校对完成 ✓" : "标记为校对完成 ✓",
                    action: #selector(contextMenuToggleReviewCompleted(_:)),
                    keyEquivalent: ""
                )
                doneItem.target = self
                menu.addItem(doneItem)

                if let diff = delegate.diffEntry(forCandidateLabelIndex: idx),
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
            for cat in delegate.snapshot.categories {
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

            let displayNum = delegate.displayNumber(forRawLabelIndex: idx, in: page) ?? (idx + 1)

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
              let page = delegate.currentPage,
              idx < page.labels.count else { return }
        delegate.toggleReviewCompleted(runtimeID: page.labels[idx].runtimeId)
    }

    @objc private func contextMenuRevertToReference(_ sender: NSMenuItem) {
        guard let idx = pendingContextMenuLabelIndex else { return }
        delegate.selectLabel(idx, focusEditor: false, centerCanvas: false)
        delegate.revertSelectedLabelToReference()
    }

    @objc private func contextMenuRestoreDeletedGhost(_ sender: NSMenuItem) {
        guard let entry = pendingRestoreDeletedEntry else { return }
        delegate.restoreDeletedReferenceLabel(entry)
    }

    @objc private func contextMenuToggleMark(_ sender: NSMenuItem) {
        guard let idx = pendingContextMenuLabelIndex,
              let page = delegate.currentPage,
              idx < page.labels.count else { return }
        let displayNum = delegate.displayNumber(forRawLabelIndex: idx, in: page) ?? (idx + 1)
        delegate.toggleMark(label: page.labels[idx], displayNumber: displayNum)
    }

    @objc private func contextMenuChangeGroup(_ sender: NSMenuItem) {
        guard let idx = pendingContextMenuLabelIndex else { return }
        delegate.updateLabelCategory(labelIndex: idx, categoryIndex: UInt32(sender.tag))
    }

    @objc private func contextMenuDeleteLabel(_ sender: NSMenuItem) {
        guard let idx = pendingContextMenuLabelIndex else { return }
        delegate.removeLabel(at: idx)
    }

    func updateHoverCoords(atDocumentPoint point: CGPoint?) {
        guard let point, delegate.currentPage != nil else {
            delegate.hudState.cursorCoords = nil
            delegate.canvasHoverState.clear()
            return
        }
        let imgRect = currentMetrics.imageRect
        if imgRect.contains(point), imgRect.width > 1, imgRect.height > 1 {
            let nx = min(max(Double((point.x - imgRect.minX) / imgRect.width), 0), 1)
            let ny = min(max(Double((point.y - imgRect.minY) / imgRect.height), 0), 1)
            delegate.hudState.cursorCoords = (nx, ny)
        } else {
            delegate.hudState.cursorCoords = nil
        }
        updateHoverPreview(atDocumentPoint: point)
    }

    func clearHoverPreview() {
        delegate.canvasHoverState.clear()
    }

    func updateHoverPreview(atDocumentPoint point: CGPoint?) {
        guard let point,
              !isSpacePressed,
              !delegate.isRawImagePreviewActive,
              let page = delegate.currentPage,
              let scrollView else {
            delegate.canvasHoverState.clear()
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
                delegate.canvasHoverState.clear()
                return
            }
            // In Focus Proofreading mode, the floating card already displays the selected label's content.
            if delegate.isFocusProofreadActive && delegate.selectedLabelIndex == hitIdx {
                delegate.canvasHoverState.clear()
                return
            }
            let displayNum = delegate.displayNumber(forRawLabelIndex: hitIdx, in: page) ?? (hitIdx + 1)
            let cat = delegate.snapshot.categories.first(where: { $0.index == label.categoryIndex })
            let catName = cat?.name ?? "分组 \(label.categoryIndex + 1)"
            let catHex = cat?.colorHex ?? "FF0000"

            let pinDocX = imgOrigin.x + CGFloat(label.x) * scaledW
            let pinDocY = imgOrigin.y + CGFloat(label.y) * scaledH
            let anchorInViewport = CGPoint(x: pinDocX - clipOrigin.x, y: pinDocY - clipOrigin.y)

            let kind: CanvasHoverPreviewKind
            if delegate.reviewMode == .proofreadDual {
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
                kind = .standard(
                    displayNumber: displayNum,
                    categoryName: catName,
                    categoryColorHex: catHex,
                    text: label.effectiveText
                )
            }

            delegate.canvasHoverState.scheduleHover(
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
            if delegate.isFocusProofreadActive,
               let current = delegate.currentLabel,
               current.isDeleted,
               (deletedGhost.candidateRuntimeId == current.runtimeId
                || (deletedGhost.referenceIndex != nil && deletedGhost.referenceIndex == current.originIndex)) {
                delegate.canvasHoverState.clear()
                return
            }
            let pinDocX = imgOrigin.x + CGFloat(rx) * scaledW
            let pinDocY = imgOrigin.y + CGFloat(ry) * scaledH
            let anchorInViewport = CGPoint(x: pinDocX - clipOrigin.x, y: pinDocY - clipOrigin.y)
            let refNum = Int(deletedGhost.referenceIndex ?? 0) + 1
            delegate.canvasHoverState.scheduleHover(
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

        delegate.canvasHoverState.scheduleHover(nil)
    }
}
