import AppKit
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceViewModel {
    // MARK: - File Operations & Unsaved Guard

    /// Prompts the user to save or discard unsaved changes before a destructive action.
    /// Returns `true` if the caller may proceed, `false` if the user cancelled or save failed.
    func confirmDiscardUnsavedChanges(actionDescription: String) -> Bool {
        persistCurrentFileProgress()
        guard snapshot.isDirty else { return true }

        let defaultExt = settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
        let fileName = currentFileURL?.lastPathComponent ?? "未命名翻译.\(defaultExt)"

        switch WorkspaceDialogService.confirmUnsavedChanges(
            actionDescription: actionDescription,
            documentName: fileName
        ) {
        case .save:
            return saveDocument(bypassFormatCheck: true) && !snapshot.isDirty
        case .discard:
            return true
        case .cancel:
            return false
        }
    }

    func discardChangesAndReset() {
        replaceSession(Self.createBlankSession(using: settingsStore), fileURL: nil)
        hudState.elapsedSeconds = 0
        hudState.lastBackupDate = nil
        statusMessage = "就绪"
    }

    func newDocument() {
        guard confirmDiscardUnsavedChanges(actionDescription: "新建翻译") else { return }
        persistCurrentFileProgress()
        replaceSession(Self.createBlankSession(using: settingsStore), fileURL: nil)
        hudState.elapsedSeconds = 0
        hudState.lastBackupDate = nil
        statusMessage = "已新建空白翻译（预设分组：\(snapshot.categories.map(\.name).joined(separator: " / "))）"
    }


    func openDocumentPanel() {
        guard confirmDiscardUnsavedChanges(actionDescription: "打开其他翻译文件") else { return }
        if let url = WorkspaceDialogService.chooseOpenFile(title: "打开翻译文件（.txt / .json）") {
            openFile(url: url, skipUnsavedCheck: true, promptForBackup: true)
        }
    }

    func openRecentFile(_ entry: RecentFileEntry) {
        let url = entry.url
        guard FileManager.default.fileExists(atPath: url.path) else {
            settingsStore.removeRecentFile(path: entry.path)
            lastErrorMessage = "文件不存在，已从最近列表中移除：\(entry.displayName)"
            return
        }
        openFile(url: url, skipUnsavedCheck: false, promptForBackup: true)
    }

    func openFile(url: URL, skipUnsavedCheck: Bool = false, promptForBackup: Bool = true) {
        if !skipUnsavedCheck {
            guard confirmDiscardUnsavedChanges(actionDescription: "打开「\(url.lastPathComponent)」") else {
                return
            }
        }
        persistCurrentFileProgress()
        do {
            var loaded = try DocumentSession.fromAnyFile(path: url.path)
            if loaded.sessionKind() == .proofread, !validateProjectName(url) { return }
            let originalFormat = loaded.snapshot().sourceFormat
            if originalFormat == .lpText {
                loaded.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            var recoveredFromBackupName: String?
            if loaded.sessionKind() != .proofread && promptForBackup && settingsStore.autoCheckBackup,
               let newerBackup = BackupManager.findNewerDifferentBackup(
                   for: url,
                   currentSnapshot: loaded.snapshot()
               ) {
                if WorkspaceDialogService.confirmBinary(
                    title: "检测到更新的自动备份",
                    message: "备份文件「\(newerBackup.lastPathComponent)」比当前翻译文件更新且内容存在差异，是否加载该备份内容？（加载后文档标记为未保存，按 ⌘S 将按原文件格式保存覆盖）",
                    primaryTitle: "从备份恢复",
                    secondaryTitle: "打开原文件"
                ) {
                    loaded = try DocumentSession.fromFile(path: newerBackup.path)
                    loaded.markRecovered(targetFormat: originalFormat)
                    recoveredFromBackupName = newerBackup.lastPathComponent
                }
            }

            let savedProgress = settingsStore.recentProgress(for: url)
            replaceSession(loaded, fileURL: url)
            imagesDirectoryURL = url.deletingLastPathComponent()
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            if isProofreadSession {
                activateV2ProofreadReviewMode()
            }

            // Restore prior page & label progress if still valid
            if let savedProgress,
               savedProgress.pageIndex >= 0,
               savedProgress.pageIndex < snapshot.pages.count {
                selectedPageIndex = savedProgress.pageIndex
                let labelsCount = snapshot.pages[savedProgress.pageIndex].labels.count
                if savedProgress.labelIndex >= 0 && savedProgress.labelIndex < labelsCount {
                    selectedLabelIndex = savedProgress.labelIndex
                } else {
                    selectedLabelIndex = labelsCount > 0 ? 0 : nil
                }
                if let label = currentLabel {
                    activeCategoryIndex = label.categoryIndex
                }
            }
            refreshCachedCurrentImageURL()

            settingsStore.recordRecentFile(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            applyPageSwitchScaleStrategy()
            requestAutoCenterOnCurrentLabel(animated: false)
            if let backupName = recoveredFromBackupName {
                statusMessage = "已从备份 \(backupName) 恢复（确认后请按 ⌘S 保存）"
            } else {
                statusMessage = "已打开 \(url.lastPathComponent)（\(formatName(snapshot.sourceFormat))）"
            }
        } catch {
            reportError(error)
        }
    }


    private func validateProjectName(_ url: URL) -> Bool {
        let suffix = ".proofread.json"
        guard url.lastPathComponent.hasSuffix(suffix), url.lastPathComponent.count > suffix.count else {
            lastErrorMessage = "请先将工程重命名为「名称.proofread.json」，保存时会同时写入同目录的「名称.txt」。"
            return false
        }
        return true
    }

    /// Opens a v2 proofread project (.proofread.json) as the workspace document.
    @discardableResult
    func openProofreadProject(url: URL) -> Bool {
        guard validateProjectName(url) else { return false }
        guard confirmDiscardUnsavedChanges(
            actionDescription: "打开校对工程「" + url.lastPathComponent + "」"
        ) else {
            return false
        }
        persistCurrentFileProgress()
        do {
            let loaded = try DocumentSession.fromProofreadFile(path: url.path)
            replaceSession(loaded, fileURL: url)
            imagesDirectoryURL = url.deletingLastPathComponent()
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            fetchAndApplySnapshot()
            activateV2ProofreadReviewMode()
            settingsStore.recordRecentFile(url: url, pageIndex: 0, labelIndex: -1)
            statusMessage = "已打开校对工程「" + url.lastPathComponent + "」"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// Creates a v2 proofread project from LP text and opens it.
    @discardableResult
    func createProofreadProject(
        lpText: String, proofreadURL: URL, referenceURL: URL?,
        confirmSwitch: (() -> Bool)? = nil
    ) -> Bool {
        lastErrorMessage = nil
        let destination = proofreadURL.standardizedFileURL.resolvingSymlinksInPath()
        guard proofreadURL.pathExtension == "txt",
              destination != referenceURL?.standardizedFileURL.resolvingSymlinksInPath(),
              destination != currentFileURL?.standardizedFileURL.resolvingSymlinksInPath() else {
            lastErrorMessage = "请为校对稿选择新的 .txt 文件，不能覆盖原翻译稿或当前文档。"
            return false
        }
        let projectURL = proofreadURL.deletingPathExtension().appendingPathExtension("proofread.json")
        if let existing = [proofreadURL, projectURL].first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            lastErrorMessage = "「\(existing.lastPathComponent)」已存在，请选择新名称或打开已有工程。"
            return false
        }
        if snapshot.isDirty {
            let confirmed = confirmSwitch?() ?? confirmDiscardUnsavedChanges(actionDescription: "创建校对工程并切换文档")
            guard confirmed else { return false }
        }
        persistCurrentFileProgress()
        do {
            let loaded = try DocumentSession.createProofreadFromLpText(
                lp: lpText,
                proofreadPath: proofreadURL.path,
                presets: settingsStore.engineColorMatchingPresets,
                overwrite: false
            )
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            replaceSession(loaded, fileURL: projectURL)
            imagesDirectoryURL = proofreadURL.deletingLastPathComponent()
            fetchAndApplySnapshot()
            activateV2ProofreadReviewMode()
            settingsStore.recordRecentFile(url: projectURL, pageIndex: 0, labelIndex: -1)
            statusMessage = "已创建校对工程「" + projectURL.lastPathComponent + "」"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// LP text of the in-memory document (includes unsaved edits).
    func currentLpText() -> String {
        session.exportLpText()
    }

    @discardableResult
    func saveProofreadDocument() -> Bool {
        do {
            try session.saveProofread()
            resetTranslationCoalescing()
            fetchAndApplySnapshot()
            statusMessage = "已保存校对工程「" + (currentFileURL?.lastPathComponent ?? "") + "」"
            return true
        } catch {
            fetchAndApplySnapshot(force: true)
            reportError(error)
            return false
        }
    }

    func recoverFromBackupPanel() {
        guard confirmDiscardUnsavedChanges(actionDescription: "从备份中恢复") else { return }
        var initialDir: URL?
        if let url = currentFileURL {
            let perFileBakDir = BackupManager.backupDirectory(for: url)
            let rootBakDir = BackupManager.backupRootDirectory(for: url)
            if FileManager.default.fileExists(atPath: perFileBakDir.path) {
                initialDir = perFileBakDir
            } else if FileManager.default.fileExists(atPath: rootBakDir.path) {
                initialDir = rootBakDir
            } else {
                initialDir = url.deletingLastPathComponent()
            }
        }
        guard let bakURL = WorkspaceDialogService.chooseOpenFile(
            title: "选择要恢复的备份文件（.bak）",
            initialDirectory: initialDir
        ) else { return }

        loadBackupFile(at: bakURL)
    }

    func loadBackupFile(at bakURL: URL, targetFormat: DocumentFormat? = nil) {
        do {
            let loaded = try DocumentSession.fromFile(path: bakURL.path)
            let inferredFormat = targetFormat ?? BackupManager.inferredSourceFormat(
                forBackupURL: bakURL,
                fallback: settingsStore.defaultSaveFormat.engineFormat
            )
            loaded.markRecovered(targetFormat: inferredFormat)
            replaceSession(loaded, fileURL: nil)
            recoveredSuggestedBaseName = BackupManager.inferredSourceFilename(forBackupURL: bakURL).map {
                let stem = ($0 as NSString).deletingPathExtension
                return stem.isEmpty ? $0 : stem
            }
            imagesDirectoryURL = BackupManager.inferredProjectDirectory(forBackupURL: bakURL)
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            applyPageSwitchScaleStrategy()
            statusMessage = "已加载备份 \(bakURL.lastPathComponent)（\(formatName(inferredFormat))，未保存，请按 ⌘S 落盘）"
        } catch {
            reportError(error)
        }
    }

    @discardableResult
    func performBackupNow(force: Bool = false) -> URL? {
        guard !isProofreadSession, force || settingsStore.autoCheckBackup else { return nil }
        guard let url = currentFileURL, snapshot.isDirty else { return nil }
        // Never back up the read-only translation reference while in proofread / pseudo-translation mode
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           url.standardizedFileURL == refURL.standardizedFileURL {
            return nil
        }
        do {
            let bakURL = try BackupManager.createBackup(session: session, for: url)
            hudState.lastBackupDate = Date()
            return bakURL
        } catch {
            return nil
        }
    }

    @discardableResult
    func saveDocument(bypassFormatCheck: Bool = false) -> Bool {
        if interceptWithFormatCheckIfNeeded(bypassFormatCheck: bypassFormatCheck, onProceed: { [weak self] in
            _ = self?.saveDocument(bypassFormatCheck: true)
        }) {
            return false
        }
        if let url = currentFileURL {
            return saveDocument(to: url, format: snapshot.sourceFormat)
        } else {
            return saveDocumentAs(
                format: snapshot.sourceFormat,
                useExportTemplate: false,
                bypassFormatCheck: true
            )
        }
    }

    @discardableResult
    func saveDocumentAs(
        format: DocumentFormat,
        useExportTemplate: Bool = true,
        bypassFormatCheck: Bool = false
    ) -> Bool {
        if isProofreadSession && (!useExportTemplate || format != .lpText) {
            lastErrorMessage = "校对工程仅支持原地保存或导出 LP 副本。"
            return false
        }
        if interceptWithFormatCheckIfNeeded(bypassFormatCheck: bypassFormatCheck, onProceed: { [weak self] in
            _ = self?.saveDocumentAs(
                format: format,
                useExportTemplate: useExportTemplate,
                bypassFormatCheck: true
            )
        }) {
            return false
        }
        let ext = format == .lpText ? "txt" : "json"
        let baseName: String
        if !useExportTemplate, currentFileURL == nil, let recovered = recoveredSuggestedBaseName, !recovered.isEmpty {
            baseName = recovered
        } else {
            baseName = ExportTemplateFormatter.resolveBaseName(
                useTemplate: useExportTemplate && settingsStore.useExportNameTemplate,
                template: settingsStore.exportNameTemplate,
                currentFileURL: currentFileURL,
                imagesDirectoryURL: imagesDirectoryURL
            )
        }
        if let url = WorkspaceDialogService.chooseSaveFile(
            title: useExportTemplate ? "导出为 \(formatName(format))" : "保存为 \(formatName(format))",
            defaultName: "\(baseName).\(ext)",
            initialDirectory: currentFileURL?.deletingLastPathComponent() ?? imagesDirectoryURL,
            allowedContentTypes: isProofreadSession ? [.plainText] : nil,
            message: isProofreadSession ? "导出压平的 LP 副本。请选择新的 .txt 文件，不会覆盖已有文件。" : nil
        ) {
            if isProofreadSession { return exportProofreadLP(to: url) }
            return saveDocument(to: url, format: format)
        }
        return false
    }

    /// Export is a copy: it must not change the paired files, identity or undo checkpoint.
    @discardableResult
    func exportProofreadLP(to url: URL) -> Bool {
        guard isProofreadSession, let project = currentFileURL else { return false }
        let pairedLP = project.deletingPathExtension().deletingPathExtension().appendingPathExtension("txt")
        guard url.pathExtension == "txt",
              url.resolvingSymlinksInPath().standardizedFileURL != pairedLP.resolvingSymlinksInPath().standardizedFileURL else {
            lastErrorMessage = "请选择独立的 .txt 副本，工程配套文件请使用 ⌘S 保存。"
            return false
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            lastErrorMessage = "为防止覆盖原翻译稿，请为 LP 副本选择新文件名。"
            return false
        }
        do {
            try session.exportProofreadLpCopy(path: url.path)
            statusMessage = "已导出校对稿：\(url.lastPathComponent)"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func saveDocument(to url: URL, format: DocumentFormat) -> Bool {
        if isProofreadSession {
            guard url.standardizedFileURL == currentFileURL?.standardizedFileURL, format == .lpText else { return false }
            return saveProofreadDocument()
        }
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           url.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」，请保存到校对稿文件。"
            return false
        }
        do {
            try session.saveToFile(path: url.path, format: format)
            resetTranslationCoalescing()
            currentFileURL = url
            recoveredSuggestedBaseName = nil
            if imagesDirectoryURL == nil {
                imagesDirectoryURL = url.deletingLastPathComponent()
            }
            fetchAndApplySnapshot()
            if reviewMode.isInProofreadSession {
                persistReviewProgress()
            }
            settingsStore.recordRecentFile(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            settingsStore.updateRecentProgress(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex
            )
            statusMessage = "已保存 \(url.lastPathComponent)（\(formatName(format))）"
            return true
        } catch {
            reportError(error)
            return false
        }
    }


    func exportCurrentPageAsLP(bypassFormatCheck: Bool = false) {
        guard !isProofreadSession else { return }
        guard let pageIndex = selectedPageIndex, let page = currentPage else { return }
        if interceptWithFormatCheckIfNeeded(
            pageIndex: pageIndex,
            bypassFormatCheck: bypassFormatCheck,
            onProceed: { [weak self] in
                self?.exportCurrentPageAsLP(bypassFormatCheck: true)
            }
        ) {
            return
        }
        let pageStem = (page.name as NSString).deletingPathExtension
        let safeStem = pageStem.isEmpty ? page.name : pageStem
        if let url = WorkspaceDialogService.chooseSaveFile(
            title: "导出当前页（\(page.name)）为 LP 文件",
            defaultName: "\(safeStem).txt",
            initialDirectory: imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent()
        ) {
            do {
                try session.savePageLpText(pageIndex: UInt32(pageIndex), path: url.path)
                statusMessage = "已导出当前页：\(url.lastPathComponent)"
            } catch {
                reportError(error)
            }
        }
    }

}
