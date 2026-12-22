import AppKit
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceViewModel {
    // MARK: - Editing Actions

    func addPage(name: String) {
        perform {
            let idx = try session.addPage(name: name)
            selectedPageIndex = Int(idx)
            selectedLabelIndex = nil
            statusMessage = "已添加页面：\(name)"
        }
    }

    func removeSelectedPage() {
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.removePage(pageIndex: UInt32(pageIndex))
            sessionGeneration &+= 1
            clampSelection()
            statusMessage = "已移除当前页面"
        }
    }

    func addLabel(x: Double, y: Double, categoryIndex: UInt32? = nil, translation: String = "") {
        guard let pageIndex = selectedPageIndex else { return }
        let targetCategory = categoryIndex ?? activeCategoryIndex
        perform {
            let labelIdx = try session.addLabel(
                pageIndex: UInt32(pageIndex),
                x: min(max(x, 0.0), 1.0),
                y: min(max(y, 0.0), 1.0),
                categoryIndex: targetCategory,
                translation: translation
            )
            selectedLabelIndex = Int(labelIdx)
            if workMode == .input || settingsStore.instantTranslate {
                isEditorExpanded = true
                focusEditorTrigger &+= 1
            }
        }
        autoCompleteIfInSingleHiddenProofread(runtimeID: currentLabel?.runtimeId)
    }

    func restoreLabel(at labelIndex: Int) {
        guard let pageIndex = selectedPageIndex, let page = currentPage,
              page.labels.indices.contains(labelIndex), page.labels[labelIndex].isDeleted else { return }
        perform {
            try session.restoreLabel(pageIndex: UInt32(pageIndex), labelIndex: UInt32(labelIndex))
            selectedLabelIndex = labelIndex
            if isFocusProofreadActive {
                focusEditorTrigger &+= 1
            }
        }
    }

    func removeLabel(at labelIndex: Int) {
        guard let page = currentPage, page.labels.indices.contains(labelIndex), !page.labels[labelIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex else { return }
        let previousSelectedRuntimeID = currentLabel?.runtimeId
        perform {
            try session.removeLabel(pageIndex: UInt32(pageIndex), labelIndex: UInt32(labelIndex))
            sessionGeneration &+= 1
        }
        restoreLabelSelection(runtimeID: previousSelectedRuntimeID)
    }

    func removeSelectedLabel() {
        guard let labelIndex = selectedLabelIndex else { return }
        removeLabel(at: labelIndex)
    }

    func moveLabel(labelIndex: Int, x: Double, y: Double, coalesce: Bool) {
        guard let page = currentPage, page.labels.indices.contains(labelIndex), !page.labels[labelIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.moveLabelPosition(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                x: min(max(x, 0.0), 1.0),
                y: min(max(y, 0.0), 1.0),
                coalesce: coalesce
            )
        }
        if let page = currentPage, labelIndex >= 0, labelIndex < page.labels.count {
            autoCompleteIfInSingleHiddenProofread(runtimeID: page.labels[labelIndex].runtimeId)
        }
    }

    func reorderLabel(from fromIndex: Int, to toIndex: Int) {
        guard let page = currentPage, page.labels.indices.contains(fromIndex), !page.labels[fromIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex, fromIndex != toIndex else { return }
        perform {
            try session.reorderLabel(
                pageIndex: UInt32(pageIndex),
                fromIndex: UInt32(fromIndex),
                toIndex: UInt32(toIndex)
            )
            selectedLabelIndex = toIndex
        }
    }

    func updateSelectedTranslation(_ text: String) {
        guard let pageIndex = selectedPageIndex,
              let labelIndex = selectedLabelIndex,
              currentLabel?.isDeleted == false, currentLabel?.effectiveText != text else { return }
        focusPreFilterAnchor = nil

        let now = Date()
        let isSameTarget = lastTranslationEditTarget?.pageIndex == pageIndex
            && lastTranslationEditTarget?.labelIndex == labelIndex
        let withinWindow = lastTranslationEditTime.map {
            now.timeIntervalSince($0) <= translationCoalesceWindow
        } ?? false
        let shouldCoalesce = isSameTarget && withinWindow

        perform(resetTranslationBurst: false) {
            try session.setLabelTranslation(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                translation: text,
                coalesce: shouldCoalesce
            )
            lastTranslationEditTarget = (pageIndex, labelIndex)
            lastTranslationEditTime = now
        }
        autoCompleteIfInSingleHiddenProofread(runtimeID: currentLabel?.runtimeId)
    }

    func updateLabelCategory(labelIndex: Int, categoryIndex: UInt32) {
        guard let page = currentPage, page.labels.indices.contains(labelIndex), !page.labels[labelIndex].isDeleted else { return }
        guard let pageIndex = selectedPageIndex else { return }
        perform {
            try session.setLabelCategory(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                categoryIndex: categoryIndex
            )
            activeCategoryIndex = categoryIndex
        }
        if let page = currentPage, labelIndex >= 0, labelIndex < page.labels.count {
            autoCompleteIfInSingleHiddenProofread(runtimeID: page.labels[labelIndex].runtimeId)
        }
    }

    func updateSelectedCategory(_ categoryIndex: UInt32) {
        guard let labelIndex = selectedLabelIndex else {
            activeCategoryIndex = categoryIndex
            return
        }
        updateLabelCategory(labelIndex: labelIndex, categoryIndex: categoryIndex)
    }

    func updateComment(_ comment: String) {
        guard snapshot.comment != comment else { return }
        perform {
            try session.setComment(comment: comment)
            statusMessage = "已更新项目注释"
        }
    }

    func addCategory(name: String, colorHex: String? = nil) {
        perform {
            let newIdx = try session.addCategory(name: name, colorHex: colorHex)
            activeCategoryIndex = newIdx
            statusMessage = "已新增分组：\(name)"
        }
    }

    func updateCategory(index: UInt32, name: String, colorHex: String) {
        perform {
            try session.updateCategory(index: index, name: name, colorHex: colorHex)
            statusMessage = "已更新分组：\(name)"
        }
    }

    func removeCategory(index: UInt32) {
        perform {
            try session.removeCategory(index: index)
            if Int(activeCategoryIndex) >= snapshot.categories.count {
                activeCategoryIndex = UInt32(max(0, snapshot.categories.count - 1))
            }
            statusMessage = "已删除分组"
        }
    }

    func undo() {
        guard snapshot.canUndo else { return }
        resolveActiveEditorMarkedText(commitFirst: false)
        isFocusQueueCompleted = false
        let beforeSnapshot = snapshot
        let previousSelectedRuntimeID = currentLabel?.runtimeId
        perform {
            try session.undo()
        }
        editorForceSyncTrigger &+= 1
        if isProofreadSession,
           let target = Self.singleUnconfirmedTarget(before: beforeSnapshot, after: snapshot) {
            if selectedPageIndex != target.pageIndex {
                selectPage(target.pageIndex, selectingLabel: target.labelIndex)
                if isFocusProofreadActive {
                    focusEditorTrigger &+= 1
                }
            } else {
                selectLabel(target.labelIndex, focusEditor: isFocusProofreadActive, centerCanvas: true)
            }
            return
        }
        restoreLabelSelection(runtimeID: previousSelectedRuntimeID)
    }

    func redo() {
        guard snapshot.canRedo else { return }
        resolveActiveEditorMarkedText(commitFirst: false)
        isFocusQueueCompleted = false
        let beforeSnapshot = snapshot
        let previousSelectedRuntimeID = currentLabel?.runtimeId
        perform {
            try session.redo()
        }
        editorForceSyncTrigger &+= 1
        restoreLabelSelection(runtimeID: previousSelectedRuntimeID)
        if isProofreadSession,
           reviewFilter == .unreviewed,
           let confirmed = Self.singleConfirmedTarget(before: beforeSnapshot, after: snapshot),
           confirmed.runtimeID == previousSelectedRuntimeID {
            let unreviewedQueue = LabelNavigationQueue.filteredProofreadPositions(
                in: snapshot,
                diffByPageName: diffCacheByPageName,
                filter: .unreviewed
            )
            if case .target(let dest) = LabelNavigationQueue.step(
                in: unreviewedQueue,
                from: confirmed.pageIndex,
                currentLabelIndex: confirmed.labelIndex,
                direction: .forward,
                wrapAround: true
            ) {
                isFocusQueueCompleted = false
                if selectedPageIndex != dest.pageIndex {
                    selectPage(dest.pageIndex, selectingLabel: dest.labelIndex)
                    if isFocusProofreadActive {
                        focusEditorTrigger &+= 1
                    }
                } else {
                    selectLabel(dest.labelIndex, focusEditor: isFocusProofreadActive, centerCanvas: true)
                }
            } else if isFocusProofreadActive {
                isFocusQueueCompleted = true
            }
        }
    }

    /// Finds the unique active label whose `proofreadConfirmed` transitioned `true -> false`
    /// across a single-label confirmation undo (`undoDescription == nil`, excluding batch
    /// `confirmAll` / `confirmAllPages` / reconcile commands even when only 1 label remained).
    private static func singleUnconfirmedTarget(
        before: ProjectSnapshot,
        after: ProjectSnapshot
    ) -> (pageIndex: Int, labelIndex: Int, runtimeID: UInt64)? {
        guard before.undoDescription == nil else { return nil }
        return singleConfirmationToggleTarget(before: before, after: after, expectedNewValue: false)
    }

    /// Finds the unique active label whose `proofreadConfirmed` transitioned `false -> true`
    /// across a single-label confirmation redo (`redoDescription == nil`).
    private static func singleConfirmedTarget(
        before: ProjectSnapshot,
        after: ProjectSnapshot
    ) -> (pageIndex: Int, labelIndex: Int, runtimeID: UInt64)? {
        guard before.redoDescription == nil else { return nil }
        return singleConfirmationToggleTarget(before: before, after: after, expectedNewValue: true)
    }

    /// Detects a pure single-label confirmation toggle without structural, text, position, or
    /// category changes so multi-effect commands are never mistaken for a simple confirm toggle.
    private static func singleConfirmationToggleTarget(
        before: ProjectSnapshot,
        after: ProjectSnapshot,
        expectedNewValue: Bool
    ) -> (pageIndex: Int, labelIndex: Int, runtimeID: UInt64)? {
        guard before.pages.count == after.pages.count else { return nil }
        var match: (pageIndex: Int, labelIndex: Int, runtimeID: UInt64)?
        for pIdx in before.pages.indices {
            let beforeLabels = before.pages[pIdx].labels
            let afterLabels = after.pages[pIdx].labels
            guard beforeLabels.count == afterLabels.count else { return nil }
            for lIdx in beforeLabels.indices {
                let lhs = beforeLabels[lIdx]
                let rhs = afterLabels[lIdx]
                guard lhs.runtimeId == rhs.runtimeId,
                      lhs.isDeleted == rhs.isDeleted,
                      lhs.effectiveText == rhs.effectiveText,
                      lhs.categoryIndex == rhs.categoryIndex,
                      lhs.x == rhs.x,
                      lhs.y == rhs.y else {
                    return nil
                }
                if lhs.proofreadConfirmed != rhs.proofreadConfirmed {
                    guard !rhs.isDeleted, rhs.proofreadConfirmed == expectedNewValue, match == nil else {
                        return nil
                    }
                    match = (pIdx, lIdx, rhs.runtimeId)
                }
            }
        }
        return match
    }

    /// Keeps `selectedLabelIndex` anchored to the same label identity (`runtimeId`) when
    /// deletions, reorders, or undo/redo shift indices around the currently selected label.
    private func restoreLabelSelection(runtimeID: UInt64?) {
        guard let runtimeID, let page = currentPage else { return }
        if let idx = page.labels.firstIndex(where: { $0.runtimeId == runtimeID }) {
            selectedLabelIndex = idx
        }
    }

}
