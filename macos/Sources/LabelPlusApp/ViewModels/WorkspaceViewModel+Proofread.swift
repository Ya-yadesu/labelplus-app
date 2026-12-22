import AppKit
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceViewModel {
    var currentPageDiff: PageDiffSnapshot? {
        guard reviewMode == .proofreadDual,
              let pageName = currentPage?.name else {
            return nil
        }
        return diffCacheByPageName[pageName]
    }

    func diffEntry(forCandidateLabelIndex index: Int) -> LabelDiffEntry? {
        currentPageDiff?.entries.first(where: { $0.candidateIndex == UInt32(index) })
    }

    var currentSelectedDiffEntry: LabelDiffEntry? {
        guard let idx = selectedLabelIndex else { return nil }
        if isProofreadSession, let label = currentLabel, label.isDeleted {
            return currentPageDiff?.entries.first(where: { $0.candidateRuntimeId == label.runtimeId })
        }
        return diffEntry(forCandidateLabelIndex: idx)
    }

    func displayNumber(forRawLabelIndex rawIndex: Int, in page: PageSnapshot? = nil) -> Int? {
        guard let targetPage = page ?? currentPage else { return nil }
        return ProofreadTableBuilder.displayNumber(forRawLabelIndex: rawIndex, in: targetPage)
    }

    func adjacentActiveLabelIndex(from rawIndex: Int, delta: Int) -> Int? {
        guard let page = currentPage else { return nil }
        return ProofreadTableBuilder.adjacentActiveLabelIndex(from: rawIndex, delta: delta, in: page)
    }

    /// Rows for the two-column proofread correspondence table ("翻译 | 校对"),
    /// backed directly by the active v2 proofread project.
    /// Memoized so 60fps hover and column-divider drags are O(1).
    func proofreadTableRows(for page: PageSnapshot) -> [ProofreadTableRow] {
        guard isProofreadSession else { return [] }
        let key = ProofreadTableCacheKey(
            sessionGeneration: sessionGeneration,
            snapshotRevision: snapshot.revision,
            pageIndex: page.index,
            pageName: page.name,
            diffRevision: diffCacheRevision,
            filter: reviewFilter,
            markedIDs: markedLabelIDs
        )
        if cachedProofreadTableKey == key {
            return cachedProofreadTableRows
        }
        let pageDiff = diffCacheByPageName[page.name]
        let rows = ProofreadTableBuilder.buildRowsForV2(
            page: page,
            categories: snapshot.categories,
            pageDiff: pageDiff,
            markedLabelIDs: markedLabelIDs,
            filter: reviewFilter
        )
        cachedProofreadTableKey = key
        cachedProofreadTableRows = rows
        return rows
    }

    func selectProofreadRow(_ row: ProofreadTableRow, focusEditor: Bool = false) {
        if let rawIdx = row.proofreadRawIndex {
            selectLabel(rawIdx, focusEditor: focusEditor)
            return
        }
        if case .v2SoftDeleted(let rawIdx) = row.restoreAction {
            isFocusQueueCompleted = false
            focusPreFilterAnchor = nil
            selectedLabelIndex = rawIdx
            isEditorExpanded = true
            requestAutoCenterOnCurrentLabel(animated: true)
        }
    }

    func restoreProofreadRow(_ row: ProofreadTableRow) {
        if case .v2SoftDeleted(let rawIdx) = row.restoreAction {
            restoreLabel(at: rawIdx)
        }
    }

    func isProofreadRowSelected(_ row: ProofreadTableRow) -> Bool {
        if let rawIdx = row.proofreadRawIndex {
            return selectedLabelIndex == rawIdx
        }
        if case .v2SoftDeleted(let rawIdx) = row.restoreAction {
            return selectedLabelIndex == rawIdx
        }
        return false
    }

    func isLabelReviewCompleted(runtimeID: UInt64) -> Bool {
        isProofreadSession && completedReviewLabelIDs.contains(runtimeID)
    }

    private static func computePageReviewStats(_ page: PageSnapshot) -> (completed: Int, total: Int) {
        var total = 0
        var completed = 0
        for label in page.labels where !label.isDeleted {
            total += 1
            if label.proofreadConfirmed {
                completed += 1
            }
        }
        return (completed, total)
    }

    /// Incrementally maintains per-page and project-wide review completion stats keyed by
    /// `(sessionGeneration, snapshot.revision)`. Reads within the same revision are O(1),
    /// and edits on a single page only re-scan that page rather than the entire project.
    private func ensureReviewStatsCacheFresh() {
        let rev = snapshot.revision
        if cachedReviewStatsGeneration == sessionGeneration && cachedReviewStatsRevision == rev {
            return
        }

        if cachedReviewStatsGeneration == sessionGeneration
            && cachedReviewStatsPages.count == snapshot.pages.count
            && cachedReviewPageStats.count == snapshot.pages.count {
            var totalCompleted = cachedReviewTotalStats.completed
            var totalCount = cachedReviewTotalStats.total
            for idx in snapshot.pages.indices {
                let currentPage = snapshot.pages[idx]
                if currentPage != cachedReviewStatsPages[idx] {
                    let oldStats = cachedReviewPageStats[idx]
                    let newStats = Self.computePageReviewStats(currentPage)
                    totalCompleted += newStats.completed - oldStats.completed
                    totalCount += newStats.total - oldStats.total
                    cachedReviewPageStats[idx] = newStats
                    cachedReviewStatsPages[idx] = currentPage
                }
            }
            cachedReviewTotalStats = (totalCompleted, totalCount)
            cachedReviewStatsRevision = rev
            return
        }

        var pageStats: [(completed: Int, total: Int)] = []
        pageStats.reserveCapacity(snapshot.pages.count)
        var totalCompleted = 0
        var totalCount = 0
        for page in snapshot.pages {
            let stats = Self.computePageReviewStats(page)
            pageStats.append(stats)
            totalCompleted += stats.completed
            totalCount += stats.total
        }
        cachedReviewStatsGeneration = sessionGeneration
        cachedReviewStatsRevision = rev
        cachedReviewStatsPages = snapshot.pages
        cachedReviewPageStats = pageStats
        cachedReviewTotalStats = (totalCompleted, totalCount)
    }

    var reviewCompletionStats: (completed: Int, total: Int) {
        ensureReviewStatsCacheFresh()
        return cachedReviewTotalStats
    }

    /// Per-page proofread completion counts shared by both `reviewStatsStrip` and thumbnail subtitles (C4).
    /// Soft-deleted labels are excluded from both `completed` and `total`; empty pages yield `(0, 0)`.
    func reviewStats(for page: PageSnapshot) -> (completed: Int, total: Int) {
        ensureReviewStatsCacheFresh()
        let idx = Int(page.index)
        if cachedReviewPageStats.indices.contains(idx),
           cachedReviewStatsPages.indices.contains(idx),
           cachedReviewStatsPages[idx] == page {
            return cachedReviewPageStats[idx]
        }
        return Self.computePageReviewStats(page)
    }

    var currentPageReviewStats: (completed: Int, total: Int) {
        guard let page = currentPage else { return (0, 0) }
        return reviewStats(for: page)
    }

    func syncCompletedIDsFromV2Snapshot() {
        guard isProofreadSession else { return }
        var ids: Set<UInt64> = []
        for page in snapshot.pages {
            for label in page.labels where !label.isDeleted && label.proofreadConfirmed {
                ids.insert(label.runtimeId)
            }
        }
        completedReviewLabelIDs = ids
    }

    func activateV2ProofreadReviewMode() {
        guard isProofreadSession else { return }
        reviewMode = .proofreadDual
        reviewFilter = .all
        isFocusQueueCompleted = false
        syncCompletedIDsFromV2Snapshot()
        recomputeProjectDiff(forceFull: true)
        if isFocusProofreadActive, currentLabel != nil {
            requestAutoCenterOnCurrentLabel(animated: false)
        }
    }

    // MARK: - Focus / Classic Presentation Controls

    func setProofreadPresentation(_ presentation: ProofreadPresentation) {
        isFocusQueueCompleted = false
        focusPreFilterAnchor = nil
        if settingsStore.preferredProofreadPresentation != presentation {
            settingsStore.preferredProofreadPresentation = presentation
        }
        if presentation == .classic {
            viewportState.focusEffectiveAnchor = nil
            resetOptionPreview()
        }
        guard reviewMode.isInProofreadSession else { return }
        if presentation == .focus {
            if currentLabel != nil {
                focusEditorTrigger &+= 1
                requestAutoCenterOnCurrentLabel(animated: true)
            }
            statusMessage = settingsStore.t("focus.status.entered")
        } else {
            statusMessage = settingsStore.t("focus.status.exited_classic")
        }
    }

    func toggleProofreadPresentation() {
        guard reviewMode.isInProofreadSession else { return }
        setProofreadPresentation(activeProofreadPresentation.toggled)
    }

    /// Returns the active filtered label navigation queue for Focus proofreading.
    /// Memoized by `(sessionGeneration, snapshot.revision, diffCacheRevision, reviewFilter, isProofreadSession)`
    /// so arrow/navigation keypresses never recompute full-project diffs on every step.
    func focusNavigationQueue() -> [LabelNavigationQueue.Position] {
        let key = FocusNavQueueCacheKey(
            sessionGeneration: sessionGeneration,
            snapshotRevision: snapshot.revision,
            diffCacheRevision: diffCacheRevision,
            reviewFilter: reviewFilter,
            isProofreadSession: isProofreadSession
        )
        if cachedFocusNavQueueKey == key {
            return cachedFocusNavQueue
        }
        let computed: [LabelNavigationQueue.Position]
        if isProofreadSession {
            computed = LabelNavigationQueue.filteredProofreadPositions(
                in: snapshot,
                diffByPageName: diffCacheByPageName,
                filter: reviewFilter
            )
        } else {
            computed = LabelNavigationQueue.activePositions(in: snapshot)
        }
        cachedFocusNavQueueKey = key
        cachedFocusNavQueue = computed
        return computed
    }

    /// Returns the 1-based position of the currently selected active label within `focusNavigationQueue()`.
    func focusQueueProgress() -> (currentOneBased: Int?, total: Int) {
        let queue = focusNavigationQueue()
        guard let pageIndex = selectedPageIndex,
              let labelIndex = selectedLabelIndex,
              let idx = queue.firstIndex(where: { $0.pageIndex == pageIndex && $0.labelIndex == labelIndex }) else {
            return (nil, queue.count)
        }
        return (idx + 1, queue.count)
    }

    /// Selects the first available label in `focusNavigationQueue()` (used when resetting from endpoint state).
    func jumpToFirstLabelInFocusQueue() {
        isFocusQueueCompleted = false
        let queue = focusNavigationQueue()
        guard let first = queue.first else { return }
        if selectedPageIndex != first.pageIndex {
            selectPage(first.pageIndex, selectingLabel: first.labelIndex)
            focusEditorTrigger &+= 1
        } else {
            selectLabel(first.labelIndex, focusEditor: true, centerCanvas: true)
        }
    }

    /// Ensures switching `reviewFilter` in Focus mode immediately lands on a valid entry in the new
    /// filtered queue (or displays the completion/empty-filter summary when no entries match).
    /// Remembers the pre-filter label so switching back (e.g. after a misclick) restores the original
    /// selection automatically unless the user explicitly navigated/edited elsewhere in the meantime.
    func syncSelectionAfterFocusFilterChange() {
        guard isFocusProofreadActive, !snapshot.pages.isEmpty else { return }
        let queue = focusNavigationQueue()

        // 1. If we previously auto-jumped away on a filter switch, restore that remembered label
        //    the moment the user switches back to any filter that includes it.
        if let saved = focusPreFilterAnchor,
           let restored = queue.first(where: { $0.runtimeId == saved.runtimeId }) {
            focusPreFilterAnchor = nil
            isFocusQueueCompleted = false
            if selectedPageIndex != restored.pageIndex {
                selectPagePreservingFilterAnchor(restored.pageIndex, selectingLabel: restored.labelIndex)
                focusEditorTrigger &+= 1
            } else {
                selectLabelPreservingFilterAnchor(restored.labelIndex, focusEditor: true, centerCanvas: true)
            }
            return
        }

        // Capture the user's current active label before auto-jumping away (preserve across chained filter clicks).
        if focusPreFilterAnchor == nil,
           let pIdx = selectedPageIndex,
           let lIdx = selectedLabelIndex,
           let label = currentLabel,
           !label.isDeleted {
            let currentlyMatches = queue.contains(where: { $0.pageIndex == pIdx && $0.labelIndex == lIdx })
            if !currentlyMatches {
                focusPreFilterAnchor = LabelNavigationQueue.Position(
                    pageIndex: pIdx,
                    labelIndex: lIdx,
                    runtimeId: label.runtimeId
                )
            }
        }

        guard !queue.isEmpty else {
            isFocusQueueCompleted = true
            return
        }
        isFocusQueueCompleted = false
        if let pIdx = selectedPageIndex,
           let lIdx = selectedLabelIndex,
           currentLabel?.isDeleted == false,
           queue.contains(where: { $0.pageIndex == pIdx && $0.labelIndex == lIdx }) {
            return
        }
        let first = queue[0]
        if selectedPageIndex != first.pageIndex {
            selectPagePreservingFilterAnchor(first.pageIndex, selectingLabel: first.labelIndex)
            focusEditorTrigger &+= 1
        } else {
            selectLabelPreservingFilterAnchor(first.labelIndex, focusEditor: true, centerCanvas: true)
        }
    }

    // MARK: - Proofread View Mode Controls

    /// Whether the workspace currently holds a real open or edited document that can serve as a
    /// translation baseline for creating a v2 proofread project (false in the clean blank startup state).
    var hasOpenDocumentForProofread: Bool {
        currentFileURL != nil || !snapshot.pages.isEmpty
    }

    func handlePrimaryReviewModeButtonTap() {
        switch reviewMode {
        case .translation:
            isShowingEnterProofreadSheet = true
        case .proofreadDual:
            switchProofreadViewToSingleColumn()
        case .proofreadSingleHidden:
            resumeDualProofreadMode()
        }
    }

    func switchProofreadViewToSingleColumn() {
        guard isProofreadSession, reviewMode == .proofreadDual else { return }
        reviewMode = .proofreadSingleHidden
        statusMessage = "已隐藏原翻译稿（校对中·单栏：当前仍在编辑校对稿，点击顶部按钮可随时恢复对照）"
    }

    func resumeDualProofreadMode() {
        guard isProofreadSession, reviewMode == .proofreadSingleHidden else { return }
        reviewMode = .proofreadDual
        recomputeProjectDiff(forceFull: true)
        let stats = reviewCompletionStats
        statusMessage = "已恢复校对对照模式（延续进度：已完成 \(stats.completed) / \(stats.total)）"
    }

    func recomputeProjectDiff(forceFull: Bool = false) {
        guard isProofreadSession, reviewMode == .proofreadDual else {
            projectDiff = nil
            diffCacheCandidateSnapshot = nil
            diffCacheByPageName.removeAll()
            diffCacheRevision &+= 1
            return
        }

        let canUseIncrementalV2: Bool = {
            guard !forceFull,
                  let prev = diffCacheCandidateSnapshot,
                  !diffCacheByPageName.isEmpty,
                  prev.categories == snapshot.categories,
                  prev.pages.count == snapshot.pages.count else {
                return false
            }
            for i in snapshot.pages.indices where snapshot.pages[i].name != prev.pages[i].name {
                return false
            }
            return true
        }()

        if !canUseIncrementalV2 {
            let full = ProofreadTableBuilder.buildV2ProjectDiff(snapshot: snapshot)
            projectDiff = full
            diffCacheCandidateSnapshot = snapshot
            diffCacheByPageName = Dictionary(
                full.pages.map { ($0.pageName, $0) },
                uniquingKeysWith: { _, last in last }
            )
            diffCacheRevision &+= 1
            return
        }

        guard let prev = diffCacheCandidateSnapshot else { return }
        var anyPageUpdated = false
        for i in snapshot.pages.indices {
            let currPage = snapshot.pages[i]
            if currPage != prev.pages[i] {
                anyPageUpdated = true
                diffCacheByPageName[currPage.name] = ProofreadTableBuilder.buildV2PageDiff(
                    page: currPage,
                    categories: snapshot.categories
                )
            }
        }
        diffCacheCandidateSnapshot = snapshot
        guard anyPageUpdated, let existingDiff = projectDiff else { return }
        rebuildProjectDiffTotals(from: existingDiff)
    }

    private func rebuildProjectDiffTotals(from existingDiff: ProjectDiffSnapshot) {
        var rebuiltPages: [PageDiffSnapshot] = []
        rebuiltPages.reserveCapacity(existingDiff.pages.count)
        var totalUnchanged: UInt32 = 0
        var totalModified: UInt32 = 0
        var totalAdded: UInt32 = 0
        var totalDeleted: UInt32 = 0

        for oldPage in existingDiff.pages {
            let pageDiff = diffCacheByPageName[oldPage.pageName] ?? oldPage
            rebuiltPages.append(pageDiff)
            totalUnchanged += pageDiff.unchangedCount
            totalModified += pageDiff.modifiedCount
            totalAdded += pageDiff.addedCount
            totalDeleted += pageDiff.deletedCount
        }

        projectDiff = ProjectDiffSnapshot(
            pages: rebuiltPages,
            totalUnchanged: totalUnchanged,
            totalModified: totalModified,
            totalAdded: totalAdded,
            totalDeleted: totalDeleted
        )
        diffCacheRevision &+= 1
    }

    func toggleReviewCompleted(runtimeID: UInt64) {
        guard isProofreadSession else { return }
        for (pIdx, page) in snapshot.pages.enumerated() {
            if let lIdx = page.labels.firstIndex(where: { $0.runtimeId == runtimeID }),
               !page.labels[lIdx].isDeleted {
                let target = !page.labels[lIdx].proofreadConfirmed
                perform {
                    try session.setProofreadConfirmed(
                        pageIndex: UInt32(pIdx),
                        labelIndex: UInt32(lIdx),
                        confirmed: target
                    )
                }
                return
            }
        }
    }

    func toggleReviewCompletedOnSelectedLabel() {
        guard isProofreadSession, let label = currentLabel, !label.isDeleted else { return }
        toggleReviewCompleted(runtimeID: label.runtimeId)
        let done = isLabelReviewCompleted(runtimeID: label.runtimeId)
        statusMessage = done ? "已标记为校对完成 ✓" : "已取消校对完成标记"
    }

    func confirmAndJumpToNextUnreviewed() {
        guard isProofreadSession, (reviewMode == .proofreadDual || isFocusProofreadActive) else {
            selectNextLabel(crossPage: true)
            return
        }
        resolveActiveEditorMarkedText(commitFirst: true)
        let shouldAutoConfirm = settingsStore.focusAutoConfirmOnNext
        if shouldAutoConfirm,
           let label = currentLabel,
           !label.isDeleted,
           let pageIndex = selectedPageIndex,
           let labelIndex = selectedLabelIndex,
           !label.proofreadConfirmed {
            perform {
                try session.setProofreadConfirmed(
                    pageIndex: UInt32(pageIndex),
                    labelIndex: UInt32(labelIndex),
                    confirmed: true
                )
            }
        }

        guard !snapshot.pages.isEmpty else { return }
        let targetQueue: [LabelNavigationQueue.Position]
        let wrapAround: Bool
        if shouldAutoConfirm {
            switch reviewFilter {
            case .all, .unreviewed:
                targetQueue = LabelNavigationQueue.filteredProofreadPositions(
                    in: snapshot,
                    diffByPageName: diffCacheByPageName,
                    filter: .unreviewed
                )
                wrapAround = true
            case .changedOnly:
                targetQueue = LabelNavigationQueue.filteredProofreadPositions(
                    in: snapshot,
                    diffByPageName: diffCacheByPageName,
                    filter: .changedOnly
                ).filter { pos in
                    !snapshot.pages[pos.pageIndex].labels[pos.labelIndex].proofreadConfirmed
                }
                wrapAround = true
            case .completed:
                targetQueue = LabelNavigationQueue.filteredProofreadPositions(
                    in: snapshot,
                    diffByPageName: diffCacheByPageName,
                    filter: .completed
                )
                wrapAround = !isFocusProofreadActive
            }
        } else {
            targetQueue = focusNavigationQueue()
            wrapAround = !isFocusProofreadActive
        }

        guard case .target(let dest) = LabelNavigationQueue.step(
            in: targetQueue,
            from: selectedPageIndex,
            currentLabelIndex: selectedLabelIndex,
            direction: .forward,
            wrapAround: wrapAround
        ) else {
            if isFocusProofreadActive {
                isFocusQueueCompleted = true
            }
            let stats = reviewCompletionStats
            let isProjectAllDone = stats.total > 0 && stats.completed == stats.total
            if isProjectAllDone {
                statusMessage = settingsStore.t("focus.status.all_done")
            } else if !shouldAutoConfirm {
                statusMessage = settingsStore.t("focus.status.reached_queue_end")
            } else {
                statusMessage = settingsStore.f(
                    "focus.status.filter_done_fmt",
                    reviewFilter.localizedName(for: settingsStore.appLanguage)
                )
            }
            return
        }
        isFocusQueueCompleted = false
        if selectedPageIndex != dest.pageIndex {
            selectPage(dest.pageIndex, selectingLabel: dest.labelIndex)
            selectLabel(dest.labelIndex, focusEditor: true, centerCanvas: false)
        } else {
            selectLabel(dest.labelIndex, focusEditor: true, centerCanvas: true)
        }
    }

    func jumpToNextDiffEntry() {
        jumpDiffEntry(forward: true)
    }

    func jumpToPreviousDiffEntry() {
        jumpDiffEntry(forward: false)
    }

    private func jumpDiffEntry(forward: Bool) {
        guard isProofreadSession, reviewMode == .proofreadDual, let diff = projectDiff else { return }

        struct DiffTarget {
            let pageIndex: Int
            let entry: LabelDiffEntry
        }

        var targets: [DiffTarget] = []
        for (pIdx, page) in snapshot.pages.enumerated() {
            guard let pageDiff = diff.pages.first(where: { $0.pageName == page.name }) else { continue }
            for entry in pageDiff.entries where entry.status != .unchanged {
                targets.append(DiffTarget(pageIndex: pIdx, entry: entry))
            }
        }
        guard !targets.isEmpty else {
            statusMessage = "当前校对稿与原翻译稿无差异"
            return
        }

        let currentRuntimeID = currentLabel?.runtimeId
        let currentTargetIdx: Int? = targets.firstIndex { t in
            guard t.pageIndex == selectedPageIndex, let sel = selectedLabelIndex else { return false }
            if let candIdx = t.entry.candidateIndex {
                return candIdx == UInt32(sel)
            }
            if t.entry.status == .deleted,
               let rid = t.entry.candidateRuntimeId,
               rid == currentRuntimeID {
                return true
            }
            return false
        }

        func rawOrderIndex(for target: DiffTarget) -> Int {
            if let candIdx = target.entry.candidateIndex {
                return Int(candIdx)
            }
            if let rid = target.entry.candidateRuntimeId,
               target.pageIndex < snapshot.pages.count,
               let raw = snapshot.pages[target.pageIndex].labels.firstIndex(where: { $0.runtimeId == rid }) {
                return raw
            }
            return Int(target.entry.referenceIndex ?? 0)
        }

        let nextIdx: Int
        if let cur = currentTargetIdx {
            nextIdx = forward
                ? (cur + 1) % targets.count
                : (cur - 1 + targets.count) % targets.count
        } else {
            let curPage = selectedPageIndex ?? 0
            let curLabel = selectedLabelIndex ?? -1
            if forward {
                nextIdx = targets.firstIndex(where: { t in
                    if t.pageIndex != curPage { return t.pageIndex > curPage }
                    return rawOrderIndex(for: t) > curLabel
                }) ?? 0
            } else {
                nextIdx = targets.lastIndex(where: { t in
                    if t.pageIndex != curPage { return t.pageIndex < curPage }
                    return rawOrderIndex(for: t) < curLabel
                }) ?? (targets.count - 1)
            }
        }

        let chosen = targets[nextIdx]
        if selectedPageIndex != chosen.pageIndex {
            selectPage(chosen.pageIndex)
        }
        if let candIdx = chosen.entry.candidateIndex {
            selectLabel(Int(candIdx), focusEditor: false, centerCanvas: true)
        } else {
            selectDeletedReferenceEntry(chosen.entry, centerCanvas: true)
        }
    }

    func selectDeletedReferenceEntry(_ entry: LabelDiffEntry, centerCanvas: Bool = true) {
        guard isProofreadSession, entry.status == .deleted, let page = currentPage else { return }
        let rawIdx = entry.candidateRuntimeId.flatMap { rid in
            page.labels.firstIndex(where: { $0.runtimeId == rid && $0.isDeleted })
        } ?? entry.referenceIndex.flatMap { refIdx in
            page.labels.firstIndex(where: { $0.originIndex == refIdx && $0.isDeleted })
        }
        guard let rawIdx else { return }
        isFocusQueueCompleted = false
        selectedLabelIndex = rawIdx
        isEditorExpanded = true
        if centerCanvas {
            requestAutoCenterOnCurrentLabel(animated: true)
        }
        statusMessage = "已选中已删除的标号（原 #\(Int(entry.referenceIndex ?? 0) + 1)），双击虚影或点击恢复按钮可还原"
    }

    func restoreDeletedReferenceLabel(_ entry: LabelDiffEntry) {
        guard isProofreadSession, entry.status == .deleted, let page = currentPage else { return }
        let rawIdx = entry.candidateRuntimeId.flatMap { rid in
            page.labels.firstIndex(where: { $0.runtimeId == rid && $0.isDeleted })
        } ?? entry.referenceIndex.flatMap { refIdx in
            page.labels.firstIndex(where: { $0.originIndex == refIdx && $0.isDeleted })
        }
        guard let rawIdx else { return }
        restoreLabel(at: rawIdx)
        requestAutoCenterOnCurrentLabel(animated: true)
    }

    func revertLabelToReference(at labelIndex: Int) {
        guard isProofreadSession,
              reviewMode == .proofreadDual,
              let pageIndex = selectedPageIndex,
              let page = currentPage,
              page.labels.indices.contains(labelIndex),
              !page.labels[labelIndex].isDeleted else {
            return
        }
        let label = page.labels[labelIndex]
        guard label.originIndex != nil,
              let originText = label.originText,
              originText != label.effectiveText else {
            return
        }
        let displayNum = displayNumber(forRawLabelIndex: labelIndex, in: page) ?? (labelIndex + 1)
        resolveActiveEditorMarkedText(commitFirst: false)
        perform {
            try session.setLabelTranslation(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                translation: originText,
                coalesce: false
            )
            editorForceSyncTrigger &+= 1
            statusMessage = "已还原标号 #\(displayNum) 为原翻译稿文本（支持 ⌘Z 撤销）"
        }
    }

    func revertSelectedLabelToReference() {
        guard let labelIndex = selectedLabelIndex else { return }
        revertLabelToReference(at: labelIndex)
    }

    func markCurrentPageReviewCompleted() {
        guard isProofreadSession, let pageIndex = selectedPageIndex, let page = currentPage else { return }
        let activeCount = page.labels.filter { !$0.isDeleted }.count
        perform {
            try session.confirmAll(pageIndex: UInt32(pageIndex))
        }
        statusMessage = "已将当前页 \(activeCount) 条标号全部标为校对完成 ✓"
    }

    func markAllProjectReviewCompleted() {
        guard isProofreadSession else { return }
        perform {
            try session.confirmAllPages()
        }
        statusMessage = "已将全项目标号全部标为校对完成 ✓（支持 ⌘Z 单步撤销）"
    }

    func autoCompleteIfInSingleHiddenProofread(runtimeID: UInt64?) {
        guard isProofreadSession, reviewMode == .proofreadSingleHidden, let runtimeID else { return }
        if let pageIndex = selectedPageIndex,
           let page = currentPage,
           let lIdx = page.labels.firstIndex(where: { $0.runtimeId == runtimeID }),
           !page.labels[lIdx].isDeleted,
           !page.labels[lIdx].proofreadConfirmed {
            perform {
                try session.setProofreadConfirmed(
                    pageIndex: UInt32(pageIndex),
                    labelIndex: UInt32(lIdx),
                    confirmed: true
                )
            }
        }
    }

    func resetReviewSessionState() {
        reviewMode = .translation
        reviewFilter = .all
        isFocusQueueCompleted = false
        focusPreFilterAnchor = nil
        viewportState.focusEffectiveAnchor = nil
        resetOptionPreview()
        viewportState.resetInteractionMode()
        referenceTranslationURL = nil
        projectDiff = nil
        diffCacheCandidateSnapshot = nil
        diffCacheByPageName.removeAll()
        diffCacheRevision &+= 1
        completedReviewLabelIDs.removeAll()
        activeReconcileReport = nil
        pendingAmbiguousCompanion = nil
    }

    // MARK: - External LP Reconcile (P1)

    /// Checks the companion `.txt` file against the opened v2 proofread project.
    /// - Small non-ambiguous drift (only when JSON is unchanged since last sync and no add/delete):
    ///   auto-applies as a single undoable command (never writes to disk).
    /// - Stale LP after partial save, large/ambiguous/add/delete drift, or structural conflict:
    ///   opens `ReconcileSheet` without touching the project.
    @discardableResult
    func reconcileCompanionLPIfNeeded() -> ReconcileReport? {
        guard isProofreadSession else { return nil }
        guard case .bound = session.proofreadCompanionStatus() else {
            return nil
        }
        do {
            let report = try session.reconcileCompanionLp()
            handleReconcileReport(report)
            return report
        } catch {
            reportError(error)
            return nil
        }
    }

    @discardableResult
    func reconcileExternalLPText(
        _ externalLP: String,
        externalPath: String? = nil,
        allowAutoApply: Bool = false
    ) -> ReconcileReport? {
        guard isProofreadSession else { return nil }
        do {
            let report = try session.reconcileExternalLp(
                externalLp: externalLP,
                externalLpPath: externalPath,
                allowAutoApply: allowAutoApply
            )
            handleReconcileReport(report)
            return report
        } catch {
            reportError(error)
            return nil
        }
    }

    private func handleReconcileReport(_ report: ReconcileReport) {
        switch report.status {
        case .noDrift:
            activeReconcileReport = nil
        case .autoApplicable:
            activeReconcileReport = nil
            do {
                let applied = try session.applyReconcile(
                    expectedRevision: report.baseRevision,
                    changes: report.changes
                )
                if applied > 0 {
                    fetchAndApplySnapshot(force: true)
                    statusMessage = "已自动回流外部 LP 改动（\(applied) 处，支持 ⌘Z 单步撤销，按 ⌘S 保存）"
                }
            } catch {
                reportError(error)
            }
        case .needsReview, .structuralConflict, .staleCompanionLp:
            activeReconcileReport = report
        }
    }

    @discardableResult
    func applyAcceptedReconcileChanges(
        _ accepted: [ReconcileChangeItem],
        expectedRevision: UInt64? = nil
    ) -> UInt32 {
        guard isProofreadSession else { return 0 }
        let targetRevision = expectedRevision ?? activeReconcileReport?.baseRevision ?? snapshot.revision
        activeReconcileReport = nil
        guard !accepted.isEmpty else {
            statusMessage = "已忽略外部 LP 改动，保留当前校对工程内容"
            return 0
        }
        do {
            let applied = try session.applyReconcile(
                expectedRevision: targetRevision,
                changes: accepted
            )
            fetchAndApplySnapshot(force: true)
            statusMessage = "已同步外部 LP 改动（\(applied) 处，支持 ⌘Z 单步撤销，按 ⌘S 保存）"
            return applied
        } catch {
            reportError(error)
            return 0
        }
    }

    @discardableResult
    func rebuildCompanionLPFromProject() -> Bool {
        activeReconcileReport = nil
        return saveProofreadDocument()
    }

    func inspectStaleCompanionLPManually(from report: ReconcileReport) {
        let targetPath = report.externalLpPath ?? currentProofreadCompanionLPURL?.path
        guard let targetPath else { return }
        let url = URL(fileURLWithPath: targetPath)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            lastErrorMessage = "无法读取配套 LP 文件：\(url.lastPathComponent)"
            return
        }
        _ = reconcileExternalLPText(text, externalPath: targetPath, allowAutoApply: false)
    }

    func keepProofreadProjectIgnoringExternalLP() {
        activeReconcileReport = nil
        statusMessage = "已以校对工程为准，忽略外部 LP 改动（按 ⌘S 保存将重导配套 LP）"
    }

    func openExternalLPAsPlainText(from report: ReconcileReport) {
        activeReconcileReport = nil
        let targetPath = report.externalLpPath ?? currentProofreadCompanionLPURL?.path
        guard let targetPath else { return }
        let url = URL(fileURLWithPath: targetPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            lastErrorMessage = "外部 LP 文件不存在：\(url.lastPathComponent)"
            return
        }
        openFile(url: url, skipUnsavedCheck: true, promptForBackup: false)
    }
}
