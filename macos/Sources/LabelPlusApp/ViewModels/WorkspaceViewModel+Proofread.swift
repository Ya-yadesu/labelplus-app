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
        if let deleted = selectedDeletedReferenceEntry {
            return deleted
        }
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

    /// Unified rows for the two-column proofread correspondence table ("翻译 | 校对"),
    /// transparently supporting both v2 proofread projects and legacy dual-file sessions.
    /// Memoized so 60fps hover and column-divider drags are O(1).
    func proofreadTableRows(for page: PageSnapshot) -> [ProofreadTableRow] {
        let key = ProofreadTableCacheKey(
            sessionGeneration: sessionGeneration,
            snapshotRevision: snapshot.revision,
            pageIndex: page.index,
            pageName: page.name,
            diffRevision: diffCacheRevision,
            isProofreadSession: isProofreadSession,
            filter: reviewFilter,
            completedIDs: completedReviewLabelIDs,
            markedIDs: markedLabelIDs
        )
        if cachedProofreadTableKey == key {
            return cachedProofreadTableRows
        }
        let pageDiff = diffCacheByPageName[page.name]
        let rows: [ProofreadTableRow]
        if isProofreadSession {
            rows = ProofreadTableBuilder.buildRowsForV2(
                page: page,
                categories: snapshot.categories,
                pageDiff: pageDiff,
                markedLabelIDs: markedLabelIDs,
                filter: reviewFilter
            )
        } else {
            rows = ProofreadTableBuilder.buildRowsForLegacy(
                page: page,
                categories: snapshot.categories,
                pageDiff: pageDiff,
                completedIDs: completedReviewLabelIDs,
                markedLabelIDs: markedLabelIDs,
                filter: reviewFilter
            )
        }
        cachedProofreadTableKey = key
        cachedProofreadTableRows = rows
        return rows
    }

    func selectProofreadRow(_ row: ProofreadTableRow, focusEditor: Bool = false) {
        if let rawIdx = row.proofreadRawIndex {
            selectLabel(rawIdx, focusEditor: focusEditor)
            return
        }
        switch row.restoreAction {
        case .v2SoftDeleted(let rawIdx):
            selectedDeletedReferenceEntry = nil
            selectedLabelIndex = rawIdx
            isEditorExpanded = true
            requestAutoCenterOnCurrentLabel(animated: true)
        case .legacyDeletedReference(let entry):
            selectDeletedReferenceEntry(entry)
        case nil:
            if let entry = row.diffEntry, entry.status == .deleted {
                selectDeletedReferenceEntry(entry)
            }
        }
    }

    func restoreProofreadRow(_ row: ProofreadTableRow) {
        switch row.restoreAction {
        case .v2SoftDeleted(let rawIdx):
            restoreLabel(at: rawIdx)
        case .legacyDeletedReference(let entry):
            restoreDeletedReferenceLabel(entry)
        case nil:
            if let entry = row.diffEntry, entry.status == .deleted {
                restoreDeletedReferenceLabel(entry)
            }
        }
    }

    func isProofreadRowSelected(_ row: ProofreadTableRow) -> Bool {
        if let rawIdx = row.proofreadRawIndex {
            return selectedLabelIndex == rawIdx && selectedDeletedReferenceEntry == nil
        }
        switch row.restoreAction {
        case .v2SoftDeleted(let rawIdx):
            if selectedLabelIndex == rawIdx && selectedDeletedReferenceEntry == nil {
                return true
            }
            if let del = selectedDeletedReferenceEntry,
               let entry = row.diffEntry,
               del.candidateRuntimeId != nil && del.candidateRuntimeId == entry.candidateRuntimeId {
                return true
            }
            return false
        case .legacyDeletedReference(let entry):
            return selectedDeletedReferenceEntry?.referenceIndex == entry.referenceIndex
        case nil:
            return false
        }
    }

    func isLabelReviewCompleted(runtimeID: UInt64) -> Bool {
        if isProofreadSession {
            return completedReviewLabelIDs.contains(runtimeID)
        }
        return reviewMode.isInProofreadSession && completedReviewLabelIDs.contains(runtimeID)
    }

    var reviewCompletionStats: (completed: Int, total: Int) {
        var total = 0
        var completed = 0
        for page in snapshot.pages {
            for label in page.labels where !label.isDeleted {
                total += 1
                let isDone = isProofreadSession
                    ? label.proofreadConfirmed
                    : completedReviewLabelIDs.contains(label.runtimeId)
                if isDone {
                    completed += 1
                }
            }
        }
        return (completed, total)
    }

    /// Per-page proofread completion counts shared by both `reviewStatsStrip` and thumbnail subtitles (C4).
    /// Soft-deleted labels are excluded from both `completed` and `total`; empty pages yield `(0, 0)`.
    func reviewStats(for page: PageSnapshot) -> (completed: Int, total: Int) {
        var total = 0
        var completed = 0
        for label in page.labels where !label.isDeleted {
            total += 1
            let isDone = isProofreadSession
                ? label.proofreadConfirmed
                : completedReviewLabelIDs.contains(label.runtimeId)
            if isDone {
                completed += 1
            }
        }
        return (completed, total)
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
        selectedDeletedReferenceEntry = nil
        syncCompletedIDsFromV2Snapshot()
        recomputeProjectDiff(forceFull: true)
    }

    /// Reference pages that were completely deleted from the editable proofread document.
    var missingReferencePages: [PageDiffSnapshot] {
        guard reviewMode == .proofreadDual, let diff = projectDiff else { return [] }
        let currentNames = Set(snapshot.pages.map(\.name))
        return diff.pages.filter { !currentNames.contains($0.pageName) }
    }


    // MARK: - Dual-File Review & Proofread Mode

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

    /// Ensures unsaved edits on the original translation document are never silently dropped or
    /// left out-of-sync with disk when transitioning into Dual-File Proofread Mode.
    private func prepareOriginalDocumentForProofreadSwitch(
        actionDescription: String,
        skipUnsavedCheck: Bool
    ) -> Bool {
        guard !skipUnsavedCheck && snapshot.isDirty else { return true }
        guard confirmDiscardUnsavedChanges(actionDescription: actionDescription) else {
            return false
        }
        // If user chose "不保存" and the original file exists on disk, reload clean disk state so
        // frozen reference (and any cloned proofread file) stays 100% consistent with disk.
        if snapshot.isDirty, let origURL = currentFileURL {
            do {
                let cleanDiskSession = try DocumentSession.fromFile(path: origURL.path)
                if cleanDiskSession.snapshot().sourceFormat == .lpText {
                    cleanDiskSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
                }
                replaceSession(cleanDiskSession, fileURL: origURL, resetReviewSession: false)
            } catch {
                reportError(error)
                return false
            }
        }
        return true
    }

    @discardableResult
    func enterProofreadModeByCloningCurrentDocument(
        destinationURL: URL? = nil,
        skipUnsavedCheck: Bool = false
    ) -> Bool {
        guard prepareOriginalDocumentForProofreadSwitch(
            actionDescription: "创建校对副本并进入校对模式",
            skipUnsavedCheck: skipUnsavedCheck
        ) else {
            return false
        }

        let targetURL: URL
        if let explicit = destinationURL {
            targetURL = explicit
        } else if let refURL = currentFileURL {
            targetURL = ReviewProgressStore.suggestedProofreadCopyURL(for: refURL)
        } else {
            let ext = settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
            guard let picked = WorkspaceDialogService.chooseSaveFile(
                title: "创建校对稿文件（立即落盘）",
                prompt: "创建校对稿",
                defaultName: "未命名翻译_校对.\(ext)",
                initialDirectory: imagesDirectoryURL
            ) else { return false }
            targetURL = picked
        }

        if let refURL = currentFileURL,
           targetURL.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对稿路径不能与原翻译稿相同，避免覆盖原稿。"
            return false
        }

        let frozenReferenceSnapshot = snapshot
        let frozenReferenceURL = currentFileURL
        let previousPageIndex = selectedPageIndex
        let previousLabelIndex = selectedLabelIndex
        let targetFormat = frozenReferenceURL != nil
            ? frozenReferenceSnapshot.sourceFormat
            : settingsStore.defaultSaveFormat.engineFormat

        do {
            // Immediately write proofread copy atomically to disk without modifying the original translation file
            try session.saveToFile(path: targetURL.path, format: targetFormat)
            let proofreadSession = try DocumentSession.fromFile(path: targetURL.path)
            if targetFormat == .lpText {
                proofreadSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            replaceSession(proofreadSession, fileURL: targetURL, resetReviewSession: false)
            if imagesDirectoryURL == nil {
                imagesDirectoryURL = targetURL.deletingLastPathComponent()
            }

            referenceTranslationSnapshot = frozenReferenceSnapshot
            referenceTranslationURL = frozenReferenceURL
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil
            completedReviewLabelIDs = []

            if let p = previousPageIndex, p >= 0, p < snapshot.pages.count {
                selectedPageIndex = p
                if let l = previousLabelIndex, l >= 0, l < snapshot.pages[p].labels.count {
                    selectedLabelIndex = l
                }
            }

            recomputeProjectDiff(forceFull: true)
            persistReviewProgress()
            settingsStore.recordRecentFile(
                url: targetURL,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            statusMessage = "已创建校对稿「\(targetURL.lastPathComponent)」并进入双文件校对（原翻译稿只读）"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// Whether the workspace currently holds a real open or edited document that can serve as one side
    /// of a dual-file proofread session (false in the clean blank startup state).
    var hasOpenDocumentForProofread: Bool {
        currentFileURL != nil || !snapshot.pages.isEmpty
    }

    @discardableResult
    func enterProofreadModeWithPair(
        referenceURL: URL,
        proofreadURL: URL,
        skipUnsavedCheck: Bool = false
    ) -> Bool {
        let normalizedRef = referenceURL.standardizedFileURL
        let normalizedProof = proofreadURL.standardizedFileURL
        guard normalizedRef != normalizedProof else {
            lastErrorMessage = "原翻译稿与校对稿不能是同一个文件。"
            return false
        }
        guard FileManager.default.fileExists(atPath: normalizedRef.path) else {
            lastErrorMessage = "原翻译稿文件不存在：\(normalizedRef.lastPathComponent)"
            return false
        }
        guard FileManager.default.fileExists(atPath: normalizedProof.path) else {
            lastErrorMessage = "校对稿文件不存在：\(normalizedProof.lastPathComponent)"
            return false
        }

        if !skipUnsavedCheck && snapshot.isDirty {
            guard confirmDiscardUnsavedChanges(actionDescription: "打开翻译稿与校对稿进入校对模式") else {
                return false
            }
        }

        do {
            // Validate & load both files before mutating any workspace state.
            let refSession = try DocumentSession.fromFile(path: normalizedRef.path)
            if refSession.snapshot().sourceFormat == .lpText {
                refSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }
            let proofreadSession = try DocumentSession.fromFile(path: normalizedProof.path)
            if proofreadSession.snapshot().sourceFormat == .lpText {
                proofreadSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            let frozenReferenceSnapshot = refSession.snapshot()
            replaceSession(proofreadSession, fileURL: normalizedProof, resetReviewSession: false)

            // Automatically bind the images directory to the newly opened chapter's folder
            // (falling back to the reference folder if images live alongside the translation file).
            let proofreadDir = normalizedProof.deletingLastPathComponent()
            let referenceDir = normalizedRef.deletingLastPathComponent()
            if proofreadDir.standardizedFileURL == referenceDir.standardizedFileURL {
                imagesDirectoryURL = proofreadDir
            } else {
                let proofreadHasImage = snapshot.pages.contains {
                    Self.safeImageURL(in: proofreadDir, pageName: $0.name) != nil
                }
                let referenceHasImage = snapshot.pages.contains {
                    Self.safeImageURL(in: referenceDir, pageName: $0.name) != nil
                }
                imagesDirectoryURL = (!proofreadHasImage && referenceHasImage) ? referenceDir : proofreadDir
            }

            referenceTranslationSnapshot = frozenReferenceSnapshot
            referenceTranslationURL = normalizedRef
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil

            let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
                for: snapshot,
                proofreadFileURL: normalizedProof
            )
            completedReviewLabelIDs = restored.completedIDs
            recomputeProjectDiff(forceFull: true)
            persistReviewProgress()
            settingsStore.recordRecentFile(
                url: normalizedProof,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            statusMessage = "已加载校对稿「\(normalizedProof.lastPathComponent)」对照只读翻译稿「\(normalizedRef.lastPathComponent)」"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func enterProofreadModeWithExistingProofread(
        proofreadURL: URL,
        skipUnsavedCheck: Bool = false
    ) -> Bool {
        if let refURL = currentFileURL {
            return enterProofreadModeWithPair(
                referenceURL: refURL,
                proofreadURL: proofreadURL,
                skipUnsavedCheck: skipUnsavedCheck
            )
        }
        guard !snapshot.pages.isEmpty else {
            lastErrorMessage = "当前尚未打开翻译稿，请同时选择原翻译稿与校对稿后再进入校对模式。"
            return false
        }
        guard prepareOriginalDocumentForProofreadSwitch(
            actionDescription: "打开已有校对稿进行对照审阅",
            skipUnsavedCheck: skipUnsavedCheck
        ) else {
            return false
        }

        let frozenReferenceSnapshot = snapshot

        do {
            let proofreadSession = try DocumentSession.fromFile(path: proofreadURL.path)
            if proofreadSession.snapshot().sourceFormat == .lpText {
                proofreadSession.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            replaceSession(proofreadSession, fileURL: proofreadURL, resetReviewSession: false)
            imagesDirectoryURL = proofreadURL.deletingLastPathComponent()

            referenceTranslationSnapshot = frozenReferenceSnapshot
            referenceTranslationURL = nil
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil

            let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
                for: snapshot,
                proofreadFileURL: proofreadURL
            )
            completedReviewLabelIDs = restored.completedIDs
            recomputeProjectDiff(forceFull: true)
            persistReviewProgress()
            settingsStore.recordRecentFile(
                url: proofreadURL,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            statusMessage = "已加载校对稿「\(proofreadURL.lastPathComponent)」对照只读翻译稿"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func enterProofreadModeWithReference(referenceURL: URL) -> Bool {
        if let currentURL = currentFileURL,
           referenceURL.standardizedFileURL == currentURL.standardizedFileURL {
            lastErrorMessage = "参照翻译稿不能与当前正在编辑的校对稿是同一个文件。"
            return false
        }
        do {
            let refSession = try DocumentSession.fromFile(path: referenceURL.path)
            referenceTranslationSnapshot = refSession.snapshot()
            referenceTranslationURL = referenceURL
            reviewMode = .proofreadDual
            reviewFilter = .all
            selectedDeletedReferenceEntry = nil

            if let proofURL = currentFileURL {
                let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
                    for: snapshot,
                    proofreadFileURL: proofURL
                )
                completedReviewLabelIDs = restored.completedIDs
                persistReviewProgress()
            } else {
                completedReviewLabelIDs = []
            }
            recomputeProjectDiff(forceFull: true)
            statusMessage = "已载入只读翻译稿「\(referenceURL.lastPathComponent)」进入双文件校对"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    func switchProofreadViewToSingleColumn() {
        guard reviewMode == .proofreadDual else { return }
        reviewMode = .proofreadSingleHidden
        selectedDeletedReferenceEntry = nil
        persistReviewProgress()
        statusMessage = "已隐藏原翻译稿（校对中·单栏：当前仍在编辑校对稿，点击顶部按钮可随时恢复对照）"
    }

    func resumeDualProofreadMode() {
        guard reviewMode == .proofreadSingleHidden,
              isProofreadSession || referenceTranslationSnapshot != nil else { return }
        reviewMode = .proofreadDual
        recomputeProjectDiff(forceFull: true)
        let stats = reviewCompletionStats
        statusMessage = "已恢复校对对照模式（延续进度：已完成 \(stats.completed) / \(stats.total)）"
    }

    func exitProofreadMode() {
        guard reviewMode.isInProofreadSession, !isProofreadSession else { return }
        persistReviewProgress()
        resetReviewSessionState()
        statusMessage = "已退出双文件校对模式"
    }

    func recomputeProjectDiff(forceFull: Bool = false) {
        if isProofreadSession {
            guard reviewMode == .proofreadDual else {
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
            return
        }

        guard reviewMode == .proofreadDual,
              let refSnap = referenceTranslationSnapshot else {
            projectDiff = nil
            diffCacheCandidateSnapshot = nil
            diffCacheByPageName.removeAll()
            diffCacheRevision &+= 1
            return
        }

        let canUseIncremental: Bool = {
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

        if !canUseIncremental {
            let full = diffProjects(reference: refSnap, candidate: snapshot)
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
        let refPagesByName = Dictionary(
            refSnap.pages.map { ($0.name, $0) },
            uniquingKeysWith: { _, last in last }
        )

        var anyPageUpdated = false
        for i in snapshot.pages.indices {
            let currPage = snapshot.pages[i]
            if currPage != prev.pages[i] {
                anyPageUpdated = true
                let refLabels = refPagesByName[currPage.name]?.labels ?? []
                let updatedPageDiff = diffSinglePage(
                    pageName: currPage.name,
                    referenceCategories: refSnap.categories,
                    candidateCategories: snapshot.categories,
                    referenceLabels: refLabels,
                    candidateLabels: currPage.labels
                )
                diffCacheByPageName[currPage.name] = updatedPageDiff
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

    func restoreMissingReferencePage(named pageName: String) {
        guard reviewMode == .proofreadDual,
              let refSnap = referenceTranslationSnapshot,
              let refPage = refSnap.pages.first(where: { $0.name == pageName }),
              !snapshot.pages.contains(where: { $0.name == pageName }) else {
            return
        }

        let refCatNames: [UInt32: String] = Dictionary(
            uniqueKeysWithValues: refSnap.categories.map { ($0.index, $0.name) }
        )
        let candCatByName: [String: UInt32] = Dictionary(
            uniqueKeysWithValues: snapshot.categories.map { ($0.name, $0.index) }
        )

        let restoreInputs: [RestoreLabelInput] = refPage.labels.map { label in
            let targetCat = refCatNames[label.categoryIndex].flatMap { candCatByName[$0] } ?? 0
            return RestoreLabelInput(
                x: min(max(label.x, 0.0), 1.0),
                y: min(max(label.y, 0.0), 1.0),
                categoryIndex: targetCat,
                translation: label.effectiveText
            )
        }

        perform {
            let newPageIdx = try session.restorePageWithLabels(
                pageName: refPage.name,
                labels: restoreInputs,
                description: "恢复缺失页面"
            )
            selectedPageIndex = Int(newPageIdx)
            selectedLabelIndex = refPage.labels.isEmpty ? nil : 0
            statusMessage = "已恢复原翻译稿缺失页面「\(refPage.name)」（含 \(refPage.labels.count) 条标号，支持 ⌘Z 单步撤销）"
        }
        recomputeProjectDiff(forceFull: true)
    }

    func toggleReviewCompleted(runtimeID: UInt64) {
        if isProofreadSession {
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
            return
        }

        guard reviewMode.isInProofreadSession else { return }
        if completedReviewLabelIDs.contains(runtimeID) {
            completedReviewLabelIDs.remove(runtimeID)
        } else {
            completedReviewLabelIDs.insert(runtimeID)
        }
        persistReviewProgress()
    }

    func toggleReviewCompletedOnSelectedLabel() {
        guard reviewMode.isInProofreadSession, let label = currentLabel, !label.isDeleted else { return }
        toggleReviewCompleted(runtimeID: label.runtimeId)
        let done = isLabelReviewCompleted(runtimeID: label.runtimeId)
        statusMessage = done ? "已标记为校对完成 ✓" : "已取消校对完成标记"
    }

    func confirmAndJumpToNextUnreviewed() {
        guard reviewMode == .proofreadDual else {
            selectNextLabel(crossPage: true)
            return
        }
        if let label = currentLabel, !label.isDeleted {
            if isProofreadSession {
                if let pageIndex = selectedPageIndex,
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
            } else {
                completedReviewLabelIDs.insert(label.runtimeId)
                persistReviewProgress()
            }
        }

        guard !snapshot.pages.isEmpty else { return }
        let startPage = selectedPageIndex ?? 0
        let startLabel = (selectedLabelIndex ?? -1) + 1

        func isUnreviewed(_ label: LabelSnapshot) -> Bool {
            guard !label.isDeleted else { return false }
            return isProofreadSession ? !label.proofreadConfirmed : !completedReviewLabelIDs.contains(label.runtimeId)
        }

        // Search forward across all pages, wrapping once to catch earlier unreviewed items
        for pageOffset in 0..<snapshot.pages.count {
            let pIdx = (startPage + pageOffset) % snapshot.pages.count
            let page = snapshot.pages[pIdx]
            let firstIdx = (pageOffset == 0) ? startLabel : 0
            if firstIdx < page.labels.count {
                for lIdx in firstIdx..<page.labels.count {
                    if isUnreviewed(page.labels[lIdx]) {
                        if selectedPageIndex != pIdx {
                            selectPage(pIdx)
                        }
                        selectLabel(lIdx, focusEditor: true, centerCanvas: true)
                        return
                    }
                }
            }
        }
        // Check labels before startLabel on startPage
        if startPage < snapshot.pages.count {
            let page = snapshot.pages[startPage]
            let upper = min(startLabel, page.labels.count)
            for lIdx in 0..<upper {
                if isUnreviewed(page.labels[lIdx]) {
                    selectLabel(lIdx, focusEditor: true, centerCanvas: true)
                    return
                }
            }
        }
        statusMessage = "全项目标号均已校对完成 ✓"
    }

    func jumpToNextDiffEntry() {
        jumpDiffEntry(forward: true)
    }

    func jumpToPreviousDiffEntry() {
        jumpDiffEntry(forward: false)
    }

    private func jumpDiffEntry(forward: Bool) {
        guard reviewMode == .proofreadDual, let diff = projectDiff else { return }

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
            if !missingReferencePages.isEmpty {
                let names = missingReferencePages.prefix(3).map(\.pageName).joined(separator: "、")
                statusMessage = "当前页面无标号差异，但校对稿缺失原翻译稿中的 \(missingReferencePages.count) 个页面（\(names)）"
            } else {
                statusMessage = "当前校对稿与原翻译稿无差异"
            }
            return
        }

        let currentRuntimeID = currentLabel?.runtimeId
        let currentTargetIdx: Int? = targets.firstIndex { t in
            guard t.pageIndex == selectedPageIndex else { return false }
            if let del = selectedDeletedReferenceEntry {
                return t.entry.status == .deleted && t.entry.referenceIndex == del.referenceIndex
            }
            if let sel = selectedLabelIndex {
                if let candIdx = t.entry.candidateIndex {
                    return candIdx == UInt32(sel)
                }
                // Unified v2 soft-deleted selection: selectedLabelIndex points directly to the soft-deleted raw slot
                if isProofreadSession,
                   t.entry.status == .deleted,
                   let rid = t.entry.candidateRuntimeId,
                   rid == currentRuntimeID {
                    return true
                }
            }
            return false
        }

        func rawOrderIndex(for target: DiffTarget) -> Int {
            if let candIdx = target.entry.candidateIndex {
                return Int(candIdx)
            }
            if isProofreadSession,
               let rid = target.entry.candidateRuntimeId,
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
        guard entry.status == .deleted else { return }
        // In v2 proofread projects, always route soft-deleted label selection through the single
        // `selectedLabelIndex` channel so table clicks, canvas ghost clicks, and ⌘⌥↑/↓ stay 100% consistent.
        if isProofreadSession, let page = currentPage {
            let rawIdx = entry.candidateRuntimeId.flatMap { rid in
                page.labels.firstIndex(where: { $0.runtimeId == rid && $0.isDeleted })
            } ?? entry.referenceIndex.flatMap { refIdx in
                page.labels.firstIndex(where: { $0.originIndex == refIdx && $0.isDeleted })
            }
            if let rawIdx {
                selectedDeletedReferenceEntry = nil
                selectedLabelIndex = rawIdx
                isEditorExpanded = true
                if centerCanvas {
                    requestAutoCenterOnCurrentLabel(animated: true)
                }
                statusMessage = "已选中已删除的标号（原 #\(Int(entry.referenceIndex ?? 0) + 1)），双击虚影或点击恢复按钮可还原"
                return
            }
        }
        selectedLabelIndex = nil
        selectedDeletedReferenceEntry = entry
        isEditorExpanded = true
        if centerCanvas {
            requestAutoCenterOnCurrentLabel(animated: true)
        }
        statusMessage = "已选中翻译稿中被删除的标号（原 #\(Int(entry.referenceIndex ?? 0) + 1)），双击虚影或点击下方按钮可恢复"
    }

    func restoreDeletedReferenceLabel(_ entry: LabelDiffEntry) {
        guard entry.status == .deleted else { return }
        if isProofreadSession {
            if let page = currentPage {
                let rawIdx = entry.candidateRuntimeId.flatMap { rid in
                    page.labels.firstIndex(where: { $0.runtimeId == rid && $0.isDeleted })
                } ?? entry.referenceIndex.flatMap { refIdx in
                    page.labels.firstIndex(where: { $0.originIndex == refIdx && $0.isDeleted })
                }
                if let rawIdx {
                    selectedDeletedReferenceEntry = nil
                    restoreLabel(at: rawIdx)
                    requestAutoCenterOnCurrentLabel(animated: true)
                }
            }
            return
        }

        guard let pageIndex = selectedPageIndex,
              let rx = entry.referenceX,
              let ry = entry.referenceY else { return }

        let targetCategory: UInt32
        if let catName = entry.referenceCategoryName,
           let matchedCat = snapshot.categories.first(where: { $0.name == catName }) {
            targetCategory = matchedCat.index
        } else {
            targetCategory = 0
        }

        selectedDeletedReferenceEntry = nil
        perform {
            let newIdx = try session.addLabel(
                pageIndex: UInt32(pageIndex),
                x: min(max(rx, 0.0), 1.0),
                y: min(max(ry, 0.0), 1.0),
                categoryIndex: targetCategory,
                translation: entry.referenceText
            )
            selectedLabelIndex = Int(newIdx)
            statusMessage = "已从原翻译稿恢复标号 #\(Int(newIdx) + 1)（支持 ⌘Z 撤销）"
        }
        requestAutoCenterOnCurrentLabel(animated: true)
    }

    func revertLabelToReference(at labelIndex: Int) {
        guard reviewMode == .proofreadDual,
              let pageIndex = selectedPageIndex,
              let page = currentPage,
              page.labels.indices.contains(labelIndex),
              !page.labels[labelIndex].isDeleted else {
            return
        }
        let targetText: String
        if isProofreadSession {
            let label = page.labels[labelIndex]
            guard label.originIndex != nil, let originText = label.originText, originText != label.effectiveText else {
                return
            }
            targetText = originText
        } else {
            guard let entry = diffEntry(forCandidateLabelIndex: labelIndex),
                  entry.referenceIndex != nil,
                  entry.textChanged else {
                return
            }
            targetText = entry.referenceText
        }
        let displayNum = displayNumber(forRawLabelIndex: labelIndex, in: page) ?? (labelIndex + 1)
        perform {
            try session.setLabelTranslation(
                pageIndex: UInt32(pageIndex),
                labelIndex: UInt32(labelIndex),
                translation: targetText,
                coalesce: false
            )
            statusMessage = "已还原标号 #\(displayNum) 为原翻译稿文本（支持 ⌘Z 撤销）"
        }
    }

    func revertSelectedLabelToReference() {
        guard let labelIndex = selectedLabelIndex else { return }
        revertLabelToReference(at: labelIndex)
    }

    func markCurrentPageReviewCompleted() {
        guard reviewMode.isInProofreadSession, let page = currentPage else { return }
        if isProofreadSession, let pageIndex = selectedPageIndex {
            let activeCount = page.labels.filter { !$0.isDeleted }.count
            perform {
                try session.confirmAll(pageIndex: UInt32(pageIndex))
            }
            statusMessage = "已将当前页 \(activeCount) 条标号全部标为校对完成 ✓"
            return
        }
        for label in page.labels {
            completedReviewLabelIDs.insert(label.runtimeId)
        }
        persistReviewProgress()
        statusMessage = "已将当前页 \(page.labels.count) 条标号全部标为校对完成 ✓"
    }

    func markAllProjectReviewCompleted() {
        guard reviewMode.isInProofreadSession else { return }
        if isProofreadSession {
            perform {
                try session.confirmAllPages()
            }
            statusMessage = "已将全项目标号全部标为校对完成 ✓（支持 ⌘Z 单步撤销）"
            return
        }
        for page in snapshot.pages {
            for label in page.labels {
                completedReviewLabelIDs.insert(label.runtimeId)
            }
        }
        persistReviewProgress()
        statusMessage = "已将全项目标号全部标为校对完成 ✓"
    }

    func persistReviewProgress() {
        guard !isProofreadSession,
              reviewMode.isInProofreadSession,
              let proofURL = currentFileURL else {
            return
        }
        ReviewProgressStore.saveProgress(
            snapshot: snapshot,
            completedRuntimeIDs: completedReviewLabelIDs,
            proofreadFileURL: proofURL,
            referenceFileURL: referenceTranslationURL
        )
    }

    func autoCompleteIfInSingleHiddenProofread(runtimeID: UInt64?) {
        guard reviewMode == .proofreadSingleHidden, let runtimeID else { return }
        if isProofreadSession {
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
            return
        }
        if completedReviewLabelIDs.insert(runtimeID).inserted {
            persistReviewProgress()
        }
    }

    func resetReviewSessionState() {
        reviewMode = .translation
        reviewFilter = .all
        referenceTranslationSnapshot = nil
        referenceTranslationURL = nil
        projectDiff = nil
        diffCacheCandidateSnapshot = nil
        diffCacheByPageName.removeAll()
        diffCacheRevision &+= 1
        completedReviewLabelIDs.removeAll()
        selectedDeletedReferenceEntry = nil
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
                    syncCompletedIDsFromV2Snapshot()
                    recomputeProjectDiff(forceFull: true)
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
            syncCompletedIDsFromV2Snapshot()
            recomputeProjectDiff(forceFull: true)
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
