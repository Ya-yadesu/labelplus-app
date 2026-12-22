import AppKit
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceViewModel {
    // MARK: - Full-Project Search & Replace (`⌘F`)

    func openSearchReplaceBar() {
        isShowingSearchReplace = true
        searchFocusTrigger &+= 1
        refreshSearchMatches(autoJumpToFirst: false)
    }

    func toggleSearchReplaceBar(isHostVisible: Bool = true) {
        if isShowingSearchReplace && isHostVisible {
            closeSearchReplaceBar()
        } else {
            openSearchReplaceBar()
        }
    }

    func closeSearchReplaceBar() {
        isShowingSearchReplace = false
        editorSelectionRequest = nil
        if isFocusProofreadActive, currentLabel?.isDeleted == false {
            focusEditorTrigger &+= 1
        }
    }

    func refreshSearchMatches(autoJumpToFirst: Bool = false) {
        let previousMatch: SearchMatch? = {
            guard let idx = currentSearchMatchIndex, idx >= 0, idx < searchMatches.count else {
                return nil
            }
            return searchMatches[idx]
        }()

        let result = SearchReplaceService.findAllMatches(
            in: session,
            query: searchQuery,
            ignoreCase: searchIgnoreCase,
            useRegex: searchUseRegex
        )
        searchMatches = result.matches
        searchRegexError = SearchReplaceService.localizedRegexError(
            result.regexError,
            language: settingsStore.appLanguage
        )

        guard !result.matches.isEmpty else {
            currentSearchMatchIndex = nil
            return
        }

        if let prev = previousMatch,
           let matchedIdx = result.matches.firstIndex(where: {
               $0.pageIndex == prev.pageIndex
                   && $0.runtimeId == prev.runtimeId
                   && $0.utf16Range == prev.utf16Range
           }) {
            currentSearchMatchIndex = matchedIdx
        } else if autoJumpToFirst {
            jumpToSearchMatch(at: 0)
        } else {
            currentSearchMatchIndex = nil
        }
    }

    func findNextSearchMatch() {
        if searchMatches.isEmpty && !searchQuery.isEmpty {
            refreshSearchMatches(autoJumpToFirst: false)
        }
        guard let nextIdx = SearchReplaceService.nextMatchIndex(
            in: searchMatches,
            currentIndex: currentSearchMatchIndex,
            anchorPageIndex: selectedPageIndex,
            anchorLabelIndex: selectedLabelIndex,
            wrapAround: searchWrapAround
        ) else {
            if !searchMatches.isEmpty {
                statusMessage = "已到达最后一个匹配项"
            }
            return
        }
        jumpToSearchMatch(at: nextIdx)
    }

    func findPreviousSearchMatch() {
        if searchMatches.isEmpty && !searchQuery.isEmpty {
            refreshSearchMatches(autoJumpToFirst: false)
        }
        guard let prevIdx = SearchReplaceService.previousMatchIndex(
            in: searchMatches,
            currentIndex: currentSearchMatchIndex,
            anchorPageIndex: selectedPageIndex,
            anchorLabelIndex: selectedLabelIndex,
            wrapAround: searchWrapAround
        ) else {
            if !searchMatches.isEmpty {
                statusMessage = "已到达第一个匹配项"
            }
            return
        }
        jumpToSearchMatch(at: prevIdx)
    }

    func jumpToSearchMatch(at index: Int) {
        guard index >= 0, index < searchMatches.count else { return }
        let match = searchMatches[index]
        let pageIdx = Int(match.pageIndex)
        let labelIdx = Int(match.labelIndex)
        currentSearchMatchIndex = index

        if selectedPageIndex != pageIdx {
            selectPage(pageIdx, selectingLabel: labelIdx)
        } else {
            selectLabel(labelIdx, focusEditor: false)
        }
        isEditorExpanded = true

        selectionRequestCounter &+= 1
        let targetID = "\(sessionGeneration)-\(match.runtimeId)"
        editorSelectionRequest = EditorSelectionRequest(
            targetID: targetID,
            range: match.utf16Range,
            token: selectionRequestCounter
        )
        statusMessage = "匹配项 \(index + 1) / \(searchMatches.count) · \(match.pageName) #\(labelIdx + 1)"
    }

    func replaceCurrentSearchMatch() {
        guard !searchQuery.isEmpty else { return }
        if searchMatches.isEmpty {
            refreshSearchMatches(autoJumpToFirst: false)
        }
        guard !searchMatches.isEmpty else { return }

        let targetIdx: Int
        if let current = currentSearchMatchIndex, current >= 0, current < searchMatches.count {
            targetIdx = current
        } else if let anchorNext = SearchReplaceService.nextMatchIndex(
            in: searchMatches,
            currentIndex: nil,
            anchorPageIndex: selectedPageIndex,
            anchorLabelIndex: selectedLabelIndex,
            wrapAround: true
        ) {
            targetIdx = anchorNext
        } else {
            targetIdx = 0
        }

        let match = searchMatches[targetIdx]
        let pageIdx = Int(match.pageIndex)
        let labelIdx = Int(match.labelIndex)
        guard pageIdx >= 0,
              pageIdx < snapshot.pages.count,
              labelIdx >= 0,
              labelIdx < snapshot.pages[pageIdx].labels.count else {
            refreshSearchMatches(autoJumpToFirst: false)
            return
        }

        let oldText = snapshot.pages[pageIdx].labels[labelIdx].effectiveText
        guard let newText = SearchReplaceService.replaceSingleMatch(
            in: oldText,
            utf16Range: match.utf16Range,
            replacement: replaceQuery,
            query: searchQuery,
            ignoreCase: searchIgnoreCase,
            useRegex: searchUseRegex
        ) else {
            return
        }

        let deltaLen = (newText as NSString).length - (oldText as NSString).length
        let afterOffset = max(0, match.utf16Range.location + match.utf16Range.length + deltaLen)

        let displayNum = displayNumber(
            forRawLabelIndex: labelIdx,
            in: snapshot.pages[pageIdx]
        ) ?? (labelIdx + 1)

        perform {
            try session.setLabelTranslation(
                pageIndex: match.pageIndex,
                labelIndex: match.labelIndex,
                translation: newText,
                coalesce: false
            )
            statusMessage = "已替换 1 处匹配（\(match.pageName) #\(displayNum)）"
        }

        // Advance cleanly to the next match after the replacement offset to avoid infinite loops
        refreshSearchMatches(autoJumpToFirst: false)
        if let nextAfter = searchMatches.firstIndex(where: { m in
            if m.pageIndex != match.pageIndex { return m.pageIndex > match.pageIndex }
            if m.labelIndex != match.labelIndex { return m.labelIndex > match.labelIndex }
            return m.utf16Range.location >= afterOffset
        }) {
            jumpToSearchMatch(at: nextAfter)
        } else if searchWrapAround && !searchMatches.isEmpty {
            jumpToSearchMatch(at: 0)
        } else {
            currentSearchMatchIndex = nil
        }
    }

    func replaceAllSearchMatches() {
        guard !searchQuery.isEmpty else { return }
        let plan = SearchReplaceService.buildReplaceAllUpdates(
            in: session,
            query: searchQuery,
            replacement: replaceQuery,
            ignoreCase: searchIgnoreCase,
            useRegex: searchUseRegex
        )
        searchRegexError = SearchReplaceService.localizedRegexError(
            plan.regexError,
            language: settingsStore.appLanguage
        )
        if plan.regexError != nil {
            return
        }
        guard !plan.updates.isEmpty else {
            statusMessage = "全部替换：未产生文本改动"
            return
        }

        perform {
            let labelCount = try session.batchSetTranslations(
                updates: plan.updates,
                description: "查找并全部替换"
            )
            statusMessage = "已替换 \(plan.replacementCount) 处匹配（涉及 \(labelCount) 条标号，支持 ⌘Z 单步撤销）"
        }
        refreshSearchMatches(autoJumpToFirst: false)
    }

    // MARK: - Format Checker

    var hasPendingSaveAfterFormatCheck: Bool {
        pendingSaveAfterFormatCheck != nil
    }

    func interceptWithFormatCheckIfNeeded(
        pageIndex: Int? = nil,
        bypassFormatCheck: Bool,
        onProceed: @escaping () -> Void
    ) -> Bool {
        guard !bypassFormatCheck && settingsStore.checkFormatWhenSave else {
            return false
        }
        let issues = FormatCheckerService.scan(session: session, pageIndex: pageIndex)
        guard !issues.isEmpty else { return false }
        formatCheckerPageIndexFilter = pageIndex
        formatCheckerIssues = issues
        pendingSaveAfterFormatCheck = onProceed
        isShowingFormatChecker = true
        return true
    }

    func runManualFormatCheck() {
        pendingSaveAfterFormatCheck = nil
        formatCheckerPageIndexFilter = nil
        formatCheckerIssues = FormatCheckerService.scan(session: session)
        if formatCheckerIssues.isEmpty {
            statusMessage = "格式检查完成：未发现多余空行或不规范省略号"
        } else {
            isShowingFormatChecker = true
        }
    }

    func refreshFormatCheckerIssues() {
        formatCheckerIssues = FormatCheckerService.scan(
            session: session,
            pageIndex: formatCheckerPageIndexFilter
        )
    }

    func jumpToFormatIssue(_ issue: FormatIssue) {
        let pageIdx = Int(issue.pageIndex)
        let labelIdx = Int(issue.labelIndex)
        if selectedPageIndex != pageIdx {
            selectPage(pageIdx)
        }
        selectLabel(labelIdx, focusEditor: true)
    }

    func fixFormatIssue(_ issue: FormatIssue) {
        let pageIdx = Int(issue.pageIndex)
        let labelIdx = Int(issue.labelIndex)
        guard pageIdx >= 0,
              pageIdx < snapshot.pages.count,
              labelIdx >= 0,
              labelIdx < snapshot.pages[pageIdx].labels.count else {
            refreshFormatCheckerIssues()
            return
        }
        let original = snapshot.pages[pageIdx].labels[labelIdx].effectiveText
        let fixed = FormatCheckerService.autoFixText(original, onlyKind: issue.kind)
        guard fixed != original else {
            refreshFormatCheckerIssues()
            return
        }
        perform {
            try session.setLabelTranslation(
                pageIndex: issue.pageIndex,
                labelIndex: issue.labelIndex,
                translation: fixed,
                coalesce: false
            )
        }
        refreshFormatCheckerIssues()
    }

    func fixAllFormatIssues() {
        let updates = FormatCheckerService.buildBatchFixUpdates(
            session: session,
            pageIndex: formatCheckerPageIndexFilter
        )
        guard !updates.isEmpty else {
            refreshFormatCheckerIssues()
            return
        }
        perform {
            let count = try session.batchSetTranslations(updates: updates, description: "格式批量更正")
            statusMessage = "已一键更正 \(count) 条标号的格式问题"
        }
        refreshFormatCheckerIssues()
    }

    func continuePendingSaveAfterFormatCheck() {
        let action = pendingSaveAfterFormatCheck
        pendingSaveAfterFormatCheck = nil
        formatCheckerPageIndexFilter = nil
        isShowingFormatChecker = false
        action?()
    }

    func cancelPendingFormatCheckSave() {
        pendingSaveAfterFormatCheck = nil
        formatCheckerPageIndexFilter = nil
        isShowingFormatChecker = false
    }

    // MARK: - Traditional <-> Simplified Batch Conversion

    func convertAllTranslations(direction: ScriptConversionDirection) async {
        guard !isConvertingScript else { return }
        let startRevision = snapshot.revision
        var targets: [(pageIndex: Int, labelIndex: Int, text: String)] = []
        for (pIdx, page) in snapshot.pages.enumerated() {
            for (lIdx, label) in page.labels.enumerated() where !label.isDeleted {
                let text = label.effectiveText
                if !text.isEmpty {
                    targets.append((pIdx, lIdx, text))
                }
            }
        }
        guard !targets.isEmpty else {
            statusMessage = "\(direction.displayName)：当前文档无待转换译文"
            return
        }

        isConvertingScript = true
        statusMessage = "正在执行「\(direction.displayName)」…"
        defer { isConvertingScript = false }

        do {
            let api = settingsStore.selectedTranslationAPI
            let creds: (appId: String, secretKey: String) = api == .baiduTranslate
                ? settingsStore.loadBaiduCredentials()
                : (appId: "", secretKey: "")
            let convertedTexts = try await ScriptConversionService.convertBatch(
                texts: targets.map(\.text),
                direction: direction,
                api: api,
                baiduAppId: creds.appId,
                baiduSecretKey: creds.secretKey
            )

            // Guard against concurrent document edits or file switches while remote API was in flight
            guard snapshot.revision == startRevision else {
                statusMessage = "\(direction.displayName)已取消：转换期间文档发生变更，请重试"
                return
            }

            var updates: [TranslationUpdate] = []
            for (target, newText) in zip(targets, convertedTexts) where newText != target.text {
                updates.append(
                    TranslationUpdate(
                        pageIndex: UInt32(target.pageIndex),
                        labelIndex: UInt32(target.labelIndex),
                        translation: newText
                    )
                )
            }
            guard !updates.isEmpty else {
                statusMessage = "\(direction.displayName)完成：无需修改"
                return
            }

            perform {
                let changedCount = try session.batchSetTranslations(
                    updates: updates,
                    description: direction.displayName
                )
                statusMessage = "\(direction.displayName)完成：已更新 \(changedCount) 条标号（支持 ⌘Z 单步撤销）"
            }
        } catch {
            reportError(error)
        }
    }

    // MARK: - Update Checker

    func checkForUpdates(userInitiated: Bool) async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        if userInitiated {
            statusMessage = "正在检查更新…"
        }
        defer { isCheckingUpdates = false }

        do {
            let result = try await UpdateCheckerService.checkLatestRelease()
            if result.hasUpdate {
                switch dialogs.presentUpdateAvailable(
                    latestVersion: "\(result.latestVersion)",
                    currentVersion: "\(result.currentVersion)"
                ) {
                case .download:
                    NSWorkspace.shared.open(result.releaseURL)
                case .remindLater:
                    settingsStore.lastUpdateNoticeTimestamp = Date().timeIntervalSince1970
                case .close:
                    break
                }
            } else if userInitiated {
                dialogs.showInfoAlert(
                    title: "当前已是最新版本",
                    message: "LabelPlus 当前版本 \(result.currentVersion) 已是最新。"
                )
                statusMessage = "当前已是最新版本（\(result.currentVersion)）"
            }
        } catch {
            if userInitiated {
                reportError(error)
            }
        }
    }

}
