import AppKit
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceViewModel {
    func refreshMissingPageCountOnDisk(force: Bool = false) {
        let pageNames = snapshot.pages.map(\.name)
        if !force,
           lastCheckedImagesDirForMissingCount == imagesDirectoryURL,
           lastCheckedPageNamesForMissingCount == pageNames {
            return
        }
        lastCheckedImagesDirForMissingCount = imagesDirectoryURL
        lastCheckedPageNamesForMissingCount = pageNames

        guard let dir = imagesDirectoryURL else {
            if missingPageCountOnDisk != 0 {
                missingPageCountOnDisk = 0
            }
            return
        }
        let count = pageNames.reduce(0) { acc, name in
            acc + (Self.safeImageURL(in: dir, pageName: name) == nil ? 1 : 0)
        }
        if missingPageCountOnDisk != count {
            missingPageCountOnDisk = count
        }
    }


    func imageURL(forPageName name: String) -> URL? {
        guard let dir = imagesDirectoryURL else { return nil }
        return Self.safeImageURL(in: dir, pageName: name)
    }

    /// Resolves a page image path strictly within `directory`, normalizing Windows subdirectory
    /// backslashes (`ch01\001.jpg` -> `ch01/001.jpg`) while preventing `..`, drive prefixes, and symlink traversal.
    nonisolated static func safeImageURL(in directory: URL, pageName name: String) -> URL? {
        let normalized = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty,
              !normalized.hasPrefix("/") else {
            return nil
        }
        // Reject Windows drive-letter absolute paths (e.g. `C:/foo.jpg`)
        if normalized.count >= 2 {
            let secondIdx = normalized.index(normalized.startIndex, offsetBy: 1)
            if normalized[normalized.startIndex].isASCII && normalized[normalized.startIndex].isLetter && normalized[secondIdx] == ":" {
                return nil
            }
        }

        let baseDir = directory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = baseDir.appendingPathComponent(normalized).standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath()

        let basePath = baseDir.path.hasSuffix("/") ? baseDir.path : baseDir.path + "/"
        guard resolvedCandidate.path.hasPrefix(basePath) else {
            return nil
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedCandidate.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }
        return resolvedCandidate
    }

    // MARK: - Mode, Scale & Navigation

    func toggleWorkMode() {
        guard !isFocusProofreadActive else { return }
        workMode = workMode.toggled
        viewMode = (workMode == .input)
            ? settingsStore.inputModeDefaultViewMode
            : settingsStore.labelModeDefaultViewMode
        let lang = settingsStore.appLanguage
        statusMessage = "\(workMode.localizedName(for: lang)) · \(viewMode.localizedName(for: lang))"
    }

    func toggleViewMode() {
        viewMode = viewMode.toggled
    }

    /// Loaded files (`.txt`, MEO `.json`, `.proofread.json`, backups, merged files) default to
    /// Input mode + sequential Index list so translators/proofreaders can start reading & editing immediately.
    func applyLoadedDocumentDefaultModes() {
        workMode = .input
        viewMode = .index
    }

    func selectCategoryByNumber(_ oneBasedNumber: Int) -> Bool {
        let targetIndex = oneBasedNumber - 1
        guard targetIndex >= 0, targetIndex < snapshot.categories.count else {
            return false
        }
        activeCategoryIndex = UInt32(targetIndex)
        if viewMode == .group, let selectedLabelIndex {
            // Keep selected label or let group bar reflect active group cleanly
            _ = selectedLabelIndex
        }
        statusMessage = "当前分组：[\(oneBasedNumber)] \(snapshot.categories[targetIndex].name)"
        return true
    }

    /// Quick-switches category via `⌘ + 1~8`: updates the selected active label's category
    /// when a label is selected, and always syncs `activeCategoryIndex`.
    @discardableResult
    func applyCategoryToSelectedLabelOrActive(byNumber oneBasedNumber: Int) -> Bool {
        let targetIndex = oneBasedNumber - 1
        guard targetIndex >= 0, targetIndex < snapshot.categories.count else {
            return false
        }
        let targetCat = UInt32(targetIndex)
        activeCategoryIndex = targetCat
        if let label = currentLabel, !label.isDeleted, let labelIdx = selectedLabelIndex {
            if label.categoryIndex != targetCat {
                updateLabelCategory(labelIndex: labelIdx, categoryIndex: targetCat)
            } else {
                statusMessage = "当前分组：[\(oneBasedNumber)] \(snapshot.categories[targetIndex].name)"
            }
        } else {
            statusMessage = "当前分组：[\(oneBasedNumber)] \(snapshot.categories[targetIndex].name)"
        }
        return true
    }

    // MARK: - Custom Canvas Anchor Picking

    func beginCanvasAnchorPicking(target: CanvasAnchorTarget? = nil) {
        resetOptionPreview()
        canvasHoverState.clear()
        let resolvedTarget = target ?? (isFocusProofreadActive ? .focus : .classic)
        viewportState.enterAnchorPicking(resolvedTarget)
    }

    func commitPickedCanvasAnchor(_ rawAnchor: CanvasViewportAnchor) {
        let clamped = rawAnchor.clamped
        let target = viewportState.pickingAnchorTarget
        switch target {
        case .focus:
            settingsStore.focusCanvasAnchor = clamped
        case .classic:
            settingsStore.classicCanvasAnchor = clamped
            if !settingsStore.autoCenterLabel {
                settingsStore.autoCenterLabel = true
            }
        }
        viewportState.exitAnchorPicking()
        if currentLabel != nil {
            requestAutoCenterOnCurrentLabel(animated: true)
        }
        let xPct = Int((clamped.x * 100).rounded())
        let yPct = Int((clamped.y * 100).rounded())
        statusMessage = settingsStore.f("canvas.anchor_picker.saved_fmt", xPct, yPct)
        onAnchorPickingEnded?()
    }

    func cancelCanvasAnchorPicking() {
        guard viewportState.isPickingAnchor else { return }
        viewportState.exitAnchorPicking()
        onAnchorPickingEnded?()
    }

    private enum PageLabelSelection {
        case firstActive
        case exact(Int)
        case none
    }

    func selectPage(_ index: Int, selectingLabel labelIndex: Int) {
        focusPreFilterAnchor = nil
        selectPage(index, selection: .exact(labelIndex))
    }

    func selectPage(_ index: Int) {
        focusPreFilterAnchor = nil
        selectPage(index, selection: .firstActive)
    }

    /// Internal page selection that preserves `focusPreFilterAnchor` during automatic filter-switch jumps.
    func selectPagePreservingFilterAnchor(_ index: Int, selectingLabel labelIndex: Int) {
        selectPage(index, selection: .exact(labelIndex))
    }

    private func selectPage(_ index: Int, selection: PageLabelSelection) {
        guard index >= 0, index < snapshot.pages.count else { return }
        let changedPage = (selectedPageIndex != index)
        isFocusQueueCompleted = false
        resetTranslationCoalescing()
        selectedPageIndex = index
        let page = snapshot.pages[index]
        switch selection {
        case .firstActive:
            selectedLabelIndex = ProofreadTableBuilder.activeLabelIndices(in: page).first
        case .exact(let preferred):
            if preferred >= 0, preferred < page.labels.count, !page.labels[preferred].isDeleted {
                selectedLabelIndex = preferred
            } else {
                selectedLabelIndex = ProofreadTableBuilder.activeLabelIndices(in: page).first
            }
        case .none:
            selectedLabelIndex = nil
        }
        if let label = currentLabel, !label.isDeleted {
            activeCategoryIndex = label.categoryIndex
        }
        refreshCachedCurrentImageURL()
        if changedPage {
            applyPageSwitchScaleStrategy()
        }
        requestAutoCenterOnCurrentLabel(animated: !changedPage)
        persistCurrentFileProgress()
    }

    func selectPreviousPage() {
        guard !snapshot.pages.isEmpty else { return }
        let current = selectedPageIndex ?? 0
        let target = (current - 1 + snapshot.pages.count) % snapshot.pages.count
        selectPage(target)
    }

    func selectNextPage() {
        guard !snapshot.pages.isEmpty else { return }
        let current = selectedPageIndex ?? 0
        let target = (current + 1) % snapshot.pages.count
        selectPage(target)
    }

    var isCurrentPageImageReady: Bool {
        guard let url = cachedCurrentImageURL else { return true }
        return imageLoader.currentURL == url && !imageLoader.isLoading
    }

    func applyPageSwitchScaleStrategy() {
        switch settingsStore.newPictureScaleStrategy {
        case .keepPrevious:
            pendingFitWindowAfterImageLoad = false
        case .defaultScale:
            pendingFitWindowAfterImageLoad = false
            canvasScale = 0.8
        case .fullSize:
            pendingFitWindowAfterImageLoad = false
            canvasScale = 1.0
        case .fitWindow:
            fitCurrentPageToWindow()
        }
    }

    func fitCurrentPageToWindow() {
        if let url = cachedCurrentImageURL {
            if imageLoader.currentURL == url && !imageLoader.isLoading {
                pendingFitWindowAfterImageLoad = false
                let pixelSize = imageLoader.loadedImage?.pixelSize ?? CGSize(width: 720, height: 1000)
                applyFitWindowScale(for: pixelSize)
            } else {
                // Defer fit calculation until async imageLoader finishes decoding the target page
                pendingFitWindowAfterImageLoad = true
            }
        } else {
            pendingFitWindowAfterImageLoad = false
            applyFitWindowScale(for: CGSize(width: 720, height: 1000))
        }
    }

    func handlePageImageLoadFinished(pixelSize: CGSize?) {
        if pendingFitWindowAfterImageLoad {
            pendingFitWindowAfterImageLoad = false
            applyFitWindowScale(for: pixelSize ?? CGSize(width: 720, height: 1000))
        }
        if pendingAutoCenterAfterImageLoad {
            pendingAutoCenterAfterImageLoad = false
            requestAutoCenterOnCurrentLabel(animated: false)
        }
    }

    func requestAutoCenterOnCurrentLabel(animated: Bool = true) {
        guard isFocusProofreadActive || settingsStore.autoCenterLabel else { return }
        guard let label = currentLabel else { return }
        let targetPoint = (x: label.x, y: label.y)

        if !isCurrentPageImageReady || pendingFitWindowAfterImageLoad {
            pendingAutoCenterAfterImageLoad = true
            return
        }
        pendingAutoCenterAfterImageLoad = false
        canvasCenterCounter &+= 1
        canvasCenterRequest = CanvasCenterRequest(
            x: targetPoint.x,
            y: targetPoint.y,
            animated: animated,
            token: canvasCenterCounter
        )
    }

    func refreshCachedCurrentImageURL() {
        guard let page = currentPage else {
            if cachedCurrentImageURL != nil {
                cachedCurrentImageURL = nil
            }
            imageLoader.load(url: nil)
            return
        }
        let resolved = imageURL(forPageName: page.name)
        if cachedCurrentImageURL != resolved {
            cachedCurrentImageURL = resolved
        }
        // Synchronously drive the image loader BEFORE SwiftUI evaluates the next frame so
        // preloaded/cached pages swap in atomically on Frame 1 without a 1-frame 720x1000 flash.
        imageLoader.load(url: resolved)
        imageLoader.prefetch(urls: prefetchNeighborImageURLs())
    }

    /// Returns proximity-ordered image URLs (`+1, -1, +2, -2, +3, -3`) around the active page
    /// for sliding-window background preloading in `PageImageLoader`.
    func prefetchNeighborImageURLs(radius: Int = PageImageLoader.defaultPrefetchRadius) -> [URL] {
        guard let currentIndex = selectedPageIndex,
              imagesDirectoryURL != nil else {
            return []
        }
        let pages = snapshot.pages
        let neighborIndices = PageImageLoader.neighborIndices(
            around: currentIndex,
            totalCount: pages.count,
            radius: radius
        )
        return neighborIndices.compactMap { idx in
            imageURL(forPageName: pages[idx].name)
        }
    }

    func applyFitWindowScale(for pixelSize: CGSize) {
        guard pixelSize.width > 0, pixelSize.height > 0,
              canvasViewportSize.width > 80, canvasViewportSize.height > 80 else {
            return
        }
        let availW = max(canvasViewportSize.width - 48, 80)
        let availH = max(canvasViewportSize.height - 48, 80)
        let ratio = min(availW / pixelSize.width, availH / pixelSize.height)
        canvasScale = min(max(Double(ratio), 0.1), 4.0)
    }

    func selectPreviousLabel(crossPage: Bool = false) {
        guard let page = currentPage else { return }
        resetTranslationCoalescing()
        if crossPage {
            let queue = isFocusProofreadActive
                ? focusNavigationQueue()
                : LabelNavigationQueue.activePositions(in: snapshot)
            guard case .target(let dest) = LabelNavigationQueue.step(
                in: queue,
                from: selectedPageIndex,
                currentLabelIndex: selectedLabelIndex,
                direction: .backward,
                wrapAround: true
            ) else { return }
            isFocusQueueCompleted = false
            if selectedPageIndex != dest.pageIndex {
                selectPage(dest.pageIndex, selection: .exact(dest.labelIndex))
                if isFocusProofreadActive {
                    focusEditorTrigger &+= 1
                }
            } else {
                selectLabel(dest.labelIndex, focusEditor: isFocusProofreadActive, centerCanvas: true)
            }
            return
        }
        let activeIndices = ProofreadTableBuilder.activeLabelIndices(in: page)
        if let idx = selectedLabelIndex,
           let prevActive = activeIndices.last(where: { $0 < idx }) {
            selectedLabelIndex = prevActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
            return
        }
        if let lastActive = activeIndices.last {
            selectedLabelIndex = lastActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
        }
    }

    func selectNextLabel(crossPage: Bool = false) {
        guard let page = currentPage else { return }
        resetTranslationCoalescing()
        if crossPage {
            let queue = isFocusProofreadActive
                ? focusNavigationQueue()
                : LabelNavigationQueue.activePositions(in: snapshot)
            guard case .target(let dest) = LabelNavigationQueue.step(
                in: queue,
                from: selectedPageIndex,
                currentLabelIndex: selectedLabelIndex,
                direction: .forward,
                wrapAround: false
            ) else {
                if isFocusProofreadActive && queue.isEmpty {
                    isFocusQueueCompleted = true
                }
                return
            }
            isFocusQueueCompleted = false
            if selectedPageIndex != dest.pageIndex {
                selectPage(dest.pageIndex, selection: .exact(dest.labelIndex))
                if isFocusProofreadActive {
                    focusEditorTrigger &+= 1
                }
            } else {
                selectLabel(dest.labelIndex, focusEditor: isFocusProofreadActive, centerCanvas: true)
            }
            return
        }
        let activeIndices = ProofreadTableBuilder.activeLabelIndices(in: page)
        if let idx = selectedLabelIndex,
           let nextActive = activeIndices.first(where: { $0 > idx }) {
            selectedLabelIndex = nextActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
            return
        }
        if let firstActive = activeIndices.first {
            selectedLabelIndex = firstActive
            if let label = currentLabel {
                activeCategoryIndex = label.categoryIndex
            }
            requestAutoCenterOnCurrentLabel(animated: true)
            persistCurrentFileProgress()
        }
    }

    func selectLabel(_ index: Int, focusEditor: Bool = false, centerCanvas: Bool = true) {
        focusPreFilterAnchor = nil
        selectLabelInternal(index, focusEditor: focusEditor, centerCanvas: centerCanvas)
    }

    /// Internal label selection preserving `focusPreFilterAnchor` during automatic filter-switch jumps.
    func selectLabelPreservingFilterAnchor(_ index: Int, focusEditor: Bool = false, centerCanvas: Bool = true) {
        selectLabelInternal(index, focusEditor: focusEditor, centerCanvas: centerCanvas)
    }

    private func selectLabelInternal(_ index: Int, focusEditor: Bool, centerCanvas: Bool) {
        isFocusQueueCompleted = false
        if selectedLabelIndex != index {
            resetTranslationCoalescing()
        }
        selectedLabelIndex = index
        if let label = currentLabel {
            activeCategoryIndex = label.categoryIndex
        }
        if focusEditor {
            isEditorExpanded = true
            focusEditorTrigger &+= 1
        }
        if centerCanvas {
            requestAutoCenterOnCurrentLabel(animated: true)
        }
        persistCurrentFileProgress()
    }

    // MARK: - Label Marks & Quick Adjustments

    func isLabelMarked(runtimeID: UInt64) -> Bool {
        markedLabelIDs.contains(runtimeID)
    }

    func toggleMark(label: LabelSnapshot, displayNumber: Int) {
        if markedLabelIDs.contains(label.runtimeId) {
            markedLabelIDs.remove(label.runtimeId)
            statusMessage = "已取消标号 #\(displayNumber) 的标记"
        } else {
            markedLabelIDs.insert(label.runtimeId)
            statusMessage = "已标记标号 #\(displayNumber)"
        }
    }

    func toggleMarkOnSelectedLabel() {
        guard let label = currentLabel, let labelIndex = selectedLabelIndex, !label.isDeleted else { return }
        let number = displayNumber(forRawLabelIndex: labelIndex) ?? (labelIndex + 1)
        toggleMark(label: label, displayNumber: number)
    }

    func moveSelectedLabelIndex(delta: Int) {
        guard let currentIdx = selectedLabelIndex else { return }
        moveLabelByActiveStep(from: currentIdx, delta: delta)
    }

    /// Reorders an active label by `delta` (`-1` or `+1`) in sequential active order,
    /// skipping any soft-deleted slots so each step changes the visible display number by ±1.
    func moveLabelByActiveStep(from rawIndex: Int, delta: Int) {
        guard let targetIdx = adjacentActiveLabelIndex(from: rawIndex, delta: delta) else { return }
        reorderLabel(from: rawIndex, to: targetIdx)
    }

    func cycleSelectedLabelCategory(delta: Int) {
        let count = snapshot.categories.count
        guard count > 0 else { return }
        if let label = currentLabel, let labelIdx = selectedLabelIndex {
            let currentCat = Int(label.categoryIndex)
            let nextCat = (currentCat + delta % count + count) % count
            updateLabelCategory(labelIndex: labelIdx, categoryIndex: UInt32(nextCat))
        } else {
            let currentCat = Int(activeCategoryIndex)
            let nextCat = (currentCat + delta % count + count) % count
            activeCategoryIndex = UInt32(nextCat)
        }
    }

    func applyPresetColorsToCurrentSession() {
        session.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
        fetchAndApplySnapshot()
        statusMessage = "已同步预设分组颜色"
    }

}
