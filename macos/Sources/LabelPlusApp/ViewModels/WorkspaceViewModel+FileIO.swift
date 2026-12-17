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
        let urls = WorkspaceDialogService.chooseOpenFiles(
            title: "打开翻译文件（支持多选合并多个 .txt / .json）",
            allowedContentTypes: [.plainText, .json],
            initialDirectory: currentFileURL?.deletingLastPathComponent() ?? imagesDirectoryURL,
            allowsMultipleSelection: true
        )
        guard !urls.isEmpty else { return }
        if urls.count == 1 {
            openFile(url: urls[0], skipUnsavedCheck: true, promptForBackup: true)
        } else {
            presentMultiTranslationMerge(
                initialDirectory: urls[0].deletingLastPathComponent(),
                initialFiles: urls
            )
        }
    }

    func openMultipleTranslationFilesPanel() {
        guard confirmDiscardUnsavedChanges(actionDescription: "打开并合并多个翻译文件") else { return }
        let initialDir = WorkspaceDialogService.chooseDirectory(
            title: "选择项目图片目录（第一步）",
            prompt: "选择图片目录",
            initialDirectory: imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent()
        )
        guard let initialDir else { return }
        let files = WorkspaceDialogService.chooseOpenFiles(
            title: "选择多个翻译文件（第二步，可多选 .txt / .json）",
            prompt: "加载翻译文件",
            allowedContentTypes: [.plainText, .json],
            initialDirectory: initialDir,
            allowsMultipleSelection: true
        )
        presentMultiTranslationMerge(initialDirectory: initialDir, initialFiles: files)
    }

    func presentMultiTranslationMerge(initialDirectory: URL?, initialFiles: [URL]) {
        multiMergeInitialDirectory = initialDirectory
        multiMergeInitialFiles = initialFiles
        isShowingMultiMergeSheet = true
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
            let isV2Project = isProofreadProjectFile(path: url.path)
            if promptForBackup,
               !isV2Project,
               url.pathExtension.lowercased() == "txt",
               let companionProject = Self.detectCompanionProofreadProject(forTextURL: url) {
                if WorkspaceDialogService.confirmBinary(
                    title: settingsStore.t("proofread.detect.title"),
                    message: settingsStore.f(
                        "proofread.detect.message",
                        url.lastPathComponent,
                        companionProject.lastPathComponent
                    ),
                    primaryTitle: settingsStore.t("proofread.detect.open_project"),
                    secondaryTitle: settingsStore.t("proofread.detect.open_text")
                ) {
                    openFile(url: companionProject, skipUnsavedCheck: true, promptForBackup: promptForBackup)
                    return
                }
            }
            var loaded: DocumentSession
            if isV2Project {
                guard validateProjectName(url) else { return }
                loaded = try loadV2ProofreadSession(for: url)
            } else {
                loaded = try DocumentSession.fromAnyFile(path: url.path)
            }
            let originalFormat = loaded.snapshot().sourceFormat
            if originalFormat == .lpText && !isV2Project {
                loaded.applyPresetColors(presets: settingsStore.engineColorMatchingPresets)
            }

            var recoveredFromBackupName: String?
            if isV2Project {
                if promptForBackup && settingsStore.autoCheckBackup,
                   let newerPair = BackupManager.findNewerDifferentProofreadBackup(
                       for: url,
                       currentSnapshot: loaded.snapshot()
                   ) {
                    let pairHint = newerPair.lpURL != nil
                        ? "检测到成对的较新校对备份（工程 JSON + 配套 LP，时间：\(newerPair.timestampName)），内容与当前工程存在差异。"
                        : "检测到较新的校对工程备份（\(newerPair.jsonURL.lastPathComponent)，缺少配套 LP 备份，恢复后将自动从 JSON 重建压平 LP）。"
                    if WorkspaceDialogService.confirmBinary(
                        title: "检测到更新的校对工程备份",
                        message: "\(pairHint)是否按对恢复？（恢复后工程标记为未保存，按 ⌘S 将同时写回工程与校对稿）",
                        primaryTitle: "从备份恢复",
                        secondaryTitle: "打开原工程"
                    ) {
                        let backupSession = try DocumentSession.fromProofreadFile(path: newerPair.jsonURL.path)
                        let lpTarget = safeRecoveryCompanionLPURL(for: url, loadedSession: loaded)
                        try backupSession.markProofreadRecovered(
                            projectPath: url.path,
                            lpPath: lpTarget.path
                        )
                        loaded = backupSession
                        recoveredFromBackupName = newerPair.timestampName
                    }
                }
            } else if promptForBackup && settingsStore.autoCheckBackup,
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
            imagesDirectoryURL = settingsStore.savedImagesDirectory(for: url) ?? url.deletingLastPathComponent()
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            if isProofreadSession {
                activateV2ProofreadReviewMode()
                syncV2ProofreadMetadataAfterOpen(for: url)
            }

            // Restore prior page & label progress if still valid (never auto-selecting a soft-deleted slot)
            if let savedProgress,
               savedProgress.pageIndex >= 0,
               savedProgress.pageIndex < snapshot.pages.count {
                selectedPageIndex = savedProgress.pageIndex
                let targetPage = snapshot.pages[savedProgress.pageIndex]
                if savedProgress.labelIndex >= 0,
                   savedProgress.labelIndex < targetPage.labels.count,
                   !targetPage.labels[savedProgress.labelIndex].isDeleted {
                    selectedLabelIndex = savedProgress.labelIndex
                } else {
                    selectedLabelIndex = ProofreadTableBuilder.activeLabelIndices(in: targetPage).first
                }
                if let label = currentLabel, !label.isDeleted {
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
                statusMessage = isProofreadSession
                    ? "已从校对备份 \(backupName) 恢复（未保存，按 ⌘S 将写回工程与重建校对 LP）"
                    : "已从备份 \(backupName) 恢复（确认后请按 ⌘S 保存）"
            } else if pendingAmbiguousCompanion != nil {
                statusMessage = "已打开校对工程「\(url.lastPathComponent)」，请先确认配套校对稿 (.txt) 路径以免误覆盖原翻译稿"
            } else {
                statusMessage = "已打开 \(url.lastPathComponent)（\(formatName(snapshot.sourceFormat))）"
                if isProofreadSession {
                    reconcileCompanionLPIfNeeded()
                }
            }
        } catch {
            reportError(error)
        }
    }


    private func loadV2ProofreadSession(for projectURL: URL) throws -> DocumentSession {
        // Portable sidecar metadata in the Engine ALWAYS takes precedence over local UserDefaults cache.
        // Only pass a cached custom path when explicitly recorded, never blindly guessing an existing sibling `.txt`.
        if let cachedCustom = settingsStore.savedProofreadCompanionLP(for: projectURL) {
            return try DocumentSession.fromProofreadFileWithLpPath(
                path: projectURL.path,
                lpPath: cachedCustom.path
            )
        }
        return try DocumentSession.fromProofreadFile(path: projectURL.path)
    }

    private func safeRecoveryCompanionLPURL(for projectURL: URL, loadedSession: DocumentSession?) -> URL {
        if let boundPath = loadedSession?.proofreadCompanionLpPath(), !boundPath.isEmpty {
            return URL(fileURLWithPath: boundPath)
        }
        if let cached = settingsStore.savedProofreadCompanionLP(for: projectURL) {
            return cached
        }
        let defaultLP = AppSettingsStore.defaultProofreadCompanionLP(for: projectURL)
        if !FileManager.default.fileExists(atPath: defaultLP.path) {
            return defaultLP
        }
        // Avoid blindly overwriting an existing sibling `.txt` that might be the original translation.
        let stem = defaultLP.deletingPathExtension().lastPathComponent
        return defaultLP.deletingLastPathComponent().appendingPathComponent("\(stem)_恢复校对.txt")
    }

    private func syncV2ProofreadMetadataAfterOpen(for projectURL: URL, fallbackReferenceURL: URL? = nil) {
        if let refPath = session.proofreadReferenceLpPath(), !refPath.isEmpty {
            referenceTranslationURL = URL(fileURLWithPath: refPath)
        } else if let fallbackReferenceURL {
            referenceTranslationURL = fallbackReferenceURL
        }

        switch session.proofreadCompanionStatus() {
        case .bound(let lpPath):
            pendingAmbiguousCompanion = nil
            settingsStore.recordProofreadCompanionLP(
                projectURL: projectURL,
                lpURL: URL(fileURLWithPath: lpPath)
            )
        case .ambiguousExistingFile(let candidatePath, let matchesReferenceBaseline):
            pendingAmbiguousCompanion = AmbiguousProofreadCompanion(
                projectURL: projectURL,
                candidateLPURL: URL(fileURLWithPath: candidatePath),
                matchesReferenceBaseline: matchesReferenceBaseline
            )
        case .unbound:
            pendingAmbiguousCompanion = nil
        }
    }

    private func validateProjectName(_ url: URL) -> Bool {
        let suffix = ".proofread.json"
        let lowerName = url.lastPathComponent.lowercased()
        guard lowerName.hasSuffix(suffix), lowerName.count > suffix.count else {
            lastErrorMessage = "请先将校对工程命名为「名称.proofread.json」，以免与普通 JSON 或原翻译稿混淆。"
            return false
        }
        return true
    }

    /// Opens a v2 proofread project (.proofread.json) as the workspace document.
    @discardableResult
    func openProofreadProject(
        url: URL,
        skipUnsavedCheck: Bool = false,
        promptForBackup: Bool = true
    ) -> Bool {
        guard validateProjectName(url) else { return false }
        if !skipUnsavedCheck {
            guard confirmDiscardUnsavedChanges(
                actionDescription: "打开校对工程「" + url.lastPathComponent + "」"
            ) else {
                return false
            }
        }
        persistCurrentFileProgress()
        do {
            var loaded = try loadV2ProofreadSession(for: url)
            var recoveredFromBackupName: String?
            if promptForBackup && settingsStore.autoCheckBackup,
               let newerPair = BackupManager.findNewerDifferentProofreadBackup(
                   for: url,
                   currentSnapshot: loaded.snapshot()
               ) {
                let pairHint = newerPair.lpURL != nil
                    ? "检测到成对的较新校对备份（\(newerPair.timestampName)），是否按对恢复？"
                    : "检测到较新的校对工程 JSON 备份（\(newerPair.timestampName)，将自动重建压平 LP），是否恢复？"
                if WorkspaceDialogService.confirmBinary(
                    title: "检测到更新的校对工程备份",
                    message: pairHint,
                    primaryTitle: "从备份恢复",
                    secondaryTitle: "打开原工程"
                ) {
                    let backupSession = try DocumentSession.fromProofreadFile(path: newerPair.jsonURL.path)
                    let lpTarget = safeRecoveryCompanionLPURL(for: url, loadedSession: loaded)
                    try backupSession.markProofreadRecovered(
                        projectPath: url.path,
                        lpPath: lpTarget.path
                    )
                    loaded = backupSession
                    recoveredFromBackupName = newerPair.timestampName
                }
            }
            replaceSession(loaded, fileURL: url)
            imagesDirectoryURL = url.deletingLastPathComponent()
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            activateV2ProofreadReviewMode()
            syncV2ProofreadMetadataAfterOpen(for: url)
            settingsStore.recordRecentFile(
                url: url,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            applyPageSwitchScaleStrategy()
            requestAutoCenterOnCurrentLabel(animated: false)
            if let backupName = recoveredFromBackupName {
                statusMessage = "已从校对备份 \(backupName) 恢复（未保存，按 ⌘S 将写回工程与重建校对 LP）"
            } else if pendingAmbiguousCompanion != nil {
                statusMessage = "已打开校对工程「\(url.lastPathComponent)」，请先确认配套校对稿 (.txt) 路径以免误覆盖原翻译稿"
            } else {
                statusMessage = "已打开校对工程「" + url.lastPathComponent + "」"
                reconcileCompanionLPIfNeeded()
            }
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// Creates a v2 proofread project from LP text and opens it.
    /// `projectURL` may differ from `proofreadURL`'s stem to support custom proofread filenames.
    @discardableResult
    func createProofreadProject(
        lpText: String,
        proofreadURL: URL,
        projectURL customProjectURL: URL? = nil,
        referenceURL: URL?,
        confirmSwitch: (() -> Bool)? = nil
    ) -> Bool {
        lastErrorMessage = nil
        let destination = proofreadURL.standardizedFileURL.resolvingSymlinksInPath()
        guard proofreadURL.pathExtension.lowercased() == "txt",
              destination != referenceURL?.standardizedFileURL.resolvingSymlinksInPath(),
              destination != currentFileURL?.standardizedFileURL.resolvingSymlinksInPath() else {
            lastErrorMessage = "请为校对稿选择新的 .txt 文件，不能覆盖原翻译稿或当前文档。"
            return false
        }
        let projectURL = customProjectURL
            ?? proofreadURL.deletingPathExtension().appendingPathExtension("proofread.json")
        guard projectURL.pathExtension.lowercased() == "json",
              projectURL.standardizedFileURL.resolvingSymlinksInPath() != destination else {
            lastErrorMessage = "工程文件路径必须为有效的 .proofread.json 文件。"
            return false
        }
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
            let loaded = try DocumentSession.createProofreadFromLpTextWithPaths(
                lp: lpText,
                projectPath: projectURL.path,
                proofreadPath: proofreadURL.path,
                referencePath: referenceURL?.path,
                presets: settingsStore.engineColorMatchingPresets,
                overwrite: false
            )
            settingsStore.recordProofreadCompanionLP(projectURL: projectURL, lpURL: proofreadURL)
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            replaceSession(loaded, fileURL: projectURL)
            imagesDirectoryURL = proofreadURL.deletingLastPathComponent()
            activateV2ProofreadReviewMode()
            syncV2ProofreadMetadataAfterOpen(for: projectURL, fallbackReferenceURL: referenceURL)
            settingsStore.recordRecentFile(
                url: projectURL,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            applyPageSwitchScaleStrategy()
            requestAutoCenterOnCurrentLabel(animated: false)
            if proofreadURL.deletingPathExtension().lastPathComponent
                != AppSettingsStore.defaultProofreadCompanionLP(for: projectURL).deletingPathExtension().lastPathComponent {
                statusMessage = "已创建校对工程「\(projectURL.lastPathComponent)」↔「\(proofreadURL.lastPathComponent)」"
            } else {
                statusMessage = "已创建校对工程「\(projectURL.lastPathComponent)」"
            }
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    /// Detects an associated `.proofread.json` project in the same directory when opening a `.txt` file.
    /// Priority:
    /// 1) A project whose portable `.meta.json` sidecar explicitly binds `companion_lp_path` to `txtURL`
    ///    (never matching a project whose `reference_lp_path` is `txtURL`).
    /// 2) A same-stem `<stem>.proofread.json` project that does not treat `txtURL` as its read-only reference
    ///    or bind a different companion LP.
    nonisolated static func detectCompanionProofreadProject(forTextURL txtURL: URL) -> URL? {
        guard txtURL.pathExtension.lowercased() == "txt" else { return nil }
        let targetResolved = txtURL.standardizedFileURL.resolvingSymlinksInPath()
        let dir = txtURL.deletingLastPathComponent()
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        struct PortableMetaPeek: Decodable {
            let companion_lp_path: String?
            let reference_lp_path: String?
        }

        func resolvePortable(_ raw: String?, baseDir: URL) -> URL? {
            guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = trimmed.hasPrefix("/")
                ? URL(fileURLWithPath: trimmed)
                : baseDir.appendingPathComponent(trimmed)
            return candidate.standardizedFileURL.resolvingSymlinksInPath()
        }

        let proofreadProjects = entries
            .filter { $0.lastPathComponent.lowercased().hasSuffix(".proofread.json") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        var sameStemCandidate: URL?
        let expectedSameStemName = "\(txtURL.deletingPathExtension().lastPathComponent).proofread.json".lowercased()

        for projURL in proofreadProjects {
            guard isProofreadProjectFile(path: projURL.path) else { continue }
            let metaURL = dir.appendingPathComponent(".\(projURL.lastPathComponent).meta.json")
            var meta: PortableMetaPeek?
            if let data = try? Data(contentsOf: metaURL) {
                meta = try? JSONDecoder().decode(PortableMetaPeek.self, from: data)
            }

            let refResolved = resolvePortable(meta?.reference_lp_path, baseDir: dir)
            if refResolved == targetResolved {
                continue
            }
            let compResolved = resolvePortable(meta?.companion_lp_path, baseDir: dir)
            if compResolved == targetResolved {
                return projURL
            }
            if projURL.lastPathComponent.lowercased() == expectedSameStemName,
               compResolved == nil {
                sameStemCandidate = projURL
            }
        }
        return sameStemCandidate
    }

    /// Presents a Save Panel to migrate the active legacy dual-file proofread session
    /// (reference `.txt` + proofread `.txt` + `.review.json`) into a v2 `.proofread.json` project.
    func presentUpgradeLegacyDualFileToV2Panel() {
        guard reviewMode.isInProofreadSession,
              !isProofreadSession,
              let refURL = referenceTranslationURL,
              let proofURL = currentFileURL else {
            return
        }
        let defaultProjectName = "\(proofURL.deletingPathExtension().lastPathComponent).proofread.json"
        let panel = NSSavePanel()
        panel.title = settingsStore.t("proofread.upgrade.panel_title")
        panel.message = settingsStore.t("proofread.upgrade.panel_message")
        panel.nameFieldStringValue = defaultProjectName
        panel.directoryURL = proofURL.deletingLastPathComponent()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let rawURL = panel.url else { return }

        let projectURL: URL
        if rawURL.lastPathComponent.lowercased().hasSuffix(".proofread.json") {
            projectURL = rawURL
        } else {
            let base = rawURL.deletingPathExtension()
            projectURL = base.appendingPathExtension("proofread.json")
        }

        let overwrite = FileManager.default.fileExists(atPath: projectURL.path)
        var inMemoryTargets: [ProofreadConfirmedTarget] = []
        for page in snapshot.pages {
            var activeIdx: UInt32 = 0
            for label in page.labels where !label.isDeleted {
                if completedReviewLabelIDs.contains(label.runtimeId) {
                    inMemoryTargets.append(
                        ProofreadConfirmedTarget(pageName: page.name, activeLabelIndex: activeIdx)
                    )
                }
                activeIdx += 1
            }
        }
        _ = upgradeLegacyDualFileToV2ProofreadProject(
            referenceURL: refURL,
            proofreadURL: proofURL,
            projectURL: projectURL,
            inMemoryCandidateLP: session.exportLpText(),
            inMemoryConfirmedTargets: inMemoryTargets,
            overwrite: overwrite
        )
    }

    /// Migrates a legacy dual-file pair (`referenceURL` + `proofreadURL` + `.review.json`)
    /// into a v2 `.proofread.json` project, preserving edits, deleted records, additions, and
    /// confirmation checkmarks, then switches the workspace directly into the new v2 project.
    @discardableResult
    func upgradeLegacyDualFileToV2ProofreadProject(
        referenceURL: URL,
        proofreadURL: URL,
        projectURL customProjectURL: URL? = nil,
        inMemoryCandidateLP: String? = nil,
        inMemoryConfirmedTargets: [ProofreadConfirmedTarget]? = nil,
        overwrite: Bool = false
    ) -> Bool {
        lastErrorMessage = nil
        let refResolved = referenceURL.standardizedFileURL.resolvingSymlinksInPath()
        let proofResolved = proofreadURL.standardizedFileURL.resolvingSymlinksInPath()
        guard proofreadURL.pathExtension.lowercased() == "txt",
              refResolved != proofResolved else {
            lastErrorMessage = "旧双文件升级需要独立的原翻译稿与 .txt 校对稿。"
            return false
        }
        let projectURL = customProjectURL
            ?? proofreadURL.deletingPathExtension().appendingPathExtension("proofread.json")
        guard projectURL.lastPathComponent.lowercased().hasSuffix(".proofread.json") else {
            lastErrorMessage = "校对工程文件名必须以 .proofread.json 结尾。"
            return false
        }
        if !overwrite && FileManager.default.fileExists(atPath: projectURL.path) {
            lastErrorMessage = "「\(projectURL.lastPathComponent)」已存在，请选择新名称或直接打开已有工程。"
            return false
        }

        do {
            let refSession = try DocumentSession.fromFile(path: referenceURL.path)
            let refLP = refSession.exportLpText()

            let candidateLP: String
            let confirmedTargets: [ProofreadConfirmedTarget]
            if let inMemoryCandidateLP, let inMemoryConfirmedTargets {
                candidateLP = inMemoryCandidateLP
                confirmedTargets = inMemoryConfirmedTargets
            } else {
                let candSession = try DocumentSession.fromFile(path: proofreadURL.path)
                let candSnap = candSession.snapshot()
                candidateLP = candSession.exportLpText()
                let loadedProgress = ReviewProgressStore.loadCompletedRuntimeIDs(
                    for: candSnap,
                    proofreadFileURL: proofreadURL
                )
                var targets: [ProofreadConfirmedTarget] = []
                for page in candSnap.pages {
                    var activeIdx: UInt32 = 0
                    for label in page.labels where !label.isDeleted {
                        if loadedProgress.completedIDs.contains(label.runtimeId) {
                            targets.append(
                                ProofreadConfirmedTarget(pageName: page.name, activeLabelIndex: activeIdx)
                            )
                        }
                        activeIdx += 1
                    }
                }
                confirmedTargets = targets
            }

            persistCurrentFileProgress()
            let migrated = try DocumentSession.migrateDualFileToProofreadProject(
                referenceLp: refLP,
                candidateLp: candidateLP,
                confirmedTargets: confirmedTargets,
                projectPath: projectURL.path,
                proofreadPath: proofreadURL.path,
                referencePath: referenceURL.path,
                presets: settingsStore.engineColorMatchingPresets,
                overwrite: overwrite
            )
            settingsStore.recordProofreadCompanionLP(projectURL: projectURL, lpURL: proofreadURL)
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            replaceSession(migrated, fileURL: projectURL)
            imagesDirectoryURL = proofreadURL.deletingLastPathComponent()
            activateV2ProofreadReviewMode()
            syncV2ProofreadMetadataAfterOpen(for: projectURL, fallbackReferenceURL: referenceURL)
            settingsStore.recordRecentFile(
                url: projectURL,
                pageIndex: selectedPageIndex ?? 0,
                labelIndex: selectedLabelIndex ?? -1
            )
            applyPageSwitchScaleStrategy()
            requestAutoCenterOnCurrentLabel(animated: false)
            statusMessage = settingsStore.f("proofread.upgrade.success", projectURL.lastPathComponent)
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

    var currentProofreadCompanionLPURL: URL? {
        guard isProofreadSession else { return nil }
        if let path = session.proofreadCompanionLpPath(), !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    @discardableResult
    func retargetProofreadCompanionLP(to newLPURL: URL) -> Bool {
        guard isProofreadSession, let projectURL = currentFileURL else { return false }
        let normalized = newLPURL.standardizedFileURL.resolvingSymlinksInPath()
        let engineRefNormalized = session.proofreadReferenceLpPath()
            .map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() }
        guard newLPURL.pathExtension.lowercased() == "txt",
              normalized != projectURL.standardizedFileURL.resolvingSymlinksInPath(),
              normalized != referenceTranslationURL?.standardizedFileURL.resolvingSymlinksInPath(),
              normalized != engineRefNormalized else {
            lastErrorMessage = "请选择独立的 .txt 校对稿路径，不能覆盖原翻译稿或工程文件。"
            return false
        }
        do {
            try session.setProofreadCompanionLpPath(lpPath: newLPURL.path)
            settingsStore.recordProofreadCompanionLP(projectURL: projectURL, lpURL: newLPURL)
            pendingAmbiguousCompanion = nil
            statusMessage = "已将配套校对稿路径更改为「\(newLPURL.lastPathComponent)」（按 ⌘S 立即写入）"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    @discardableResult
    func confirmAmbiguousCompanionLP() -> Bool {
        guard let pending = pendingAmbiguousCompanion else { return false }
        guard retargetProofreadCompanionLP(to: pending.candidateLPURL) else { return false }
        reconcileCompanionLPIfNeeded()
        return true
    }

    func presentRetargetProofreadCompanionLPPanel() {
        guard isProofreadSession, let projectURL = currentFileURL else { return }
        let currentLP = currentProofreadCompanionLPURL
            ?? pendingAmbiguousCompanion?.candidateLPURL
            ?? AppSettingsStore.defaultProofreadCompanionLP(for: projectURL)
        let defaultName: String
        if pendingAmbiguousCompanion?.matchesReferenceBaseline == true {
            let stem = AppSettingsStore.defaultProofreadCompanionLP(for: projectURL)
                .deletingPathExtension().lastPathComponent
            defaultName = "\(stem)_校对.txt"
        } else if settingsStore.useExportNameTemplate {
            let base = ExportTemplateFormatter.resolveBaseName(
                useTemplate: true,
                template: settingsStore.exportNameTemplate,
                currentFileURL: currentLP,
                imagesDirectoryURL: imagesDirectoryURL
            )
            defaultName = "\(base).txt"
        } else {
            defaultName = currentLP.lastPathComponent
        }
        guard let picked = WorkspaceDialogService.chooseSaveFile(
            title: "设置校对工程配套输出文件名（.txt）",
            prompt: "设为配套校对稿",
            defaultName: defaultName,
            initialDirectory: currentLP.deletingLastPathComponent(),
            allowedContentTypes: [.plainText],
            message: "按 ⌘S 保存校对工程时，将自动同步写入此自定义 .txt 校对稿路径。"
        ) else { return }
        if retargetProofreadCompanionLP(to: picked) {
            _ = saveProofreadDocument()
        }
    }

    @discardableResult
    func saveProofreadDocument() -> Bool {
        if let pending = pendingAmbiguousCompanion, session.proofreadCompanionLpPath() == nil {
            lastErrorMessage = pending.matchesReferenceBaseline
                ? "检测到同名「\(pending.candidateLPURL.lastPathComponent)」内容与原翻译稿一致，已阻止直接覆盖。请先指定独立的配套校对稿 (.txt) 路径。"
                : "尚未确认校对工程的配套输出路径（目录中已存在同名「\(pending.candidateLPURL.lastPathComponent)」）。请先确认或重新指定配套 .txt 路径后再保存。"
            return false
        }
        do {
            try session.saveProofread()
            pendingAmbiguousCompanion = nil
            resetTranslationCoalescing()
            fetchAndApplySnapshot()
            if let projectURL = currentFileURL,
               let companionLP = currentProofreadCompanionLPURL,
               companionLP.standardizedFileURL != AppSettingsStore.defaultProofreadCompanionLP(for: projectURL).standardizedFileURL {
                statusMessage = "已保存校对工程「\(projectURL.lastPathComponent)」及配套「\(companionLP.lastPathComponent)」"
            } else {
                statusMessage = "已保存校对工程「" + (currentFileURL?.lastPathComponent ?? "") + "」"
            }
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
            if BackupManager.isProofreadBackupURL(bakURL) || isProofreadProjectFile(path: bakURL.path) {
                let loaded = try DocumentSession.fromProofreadFile(path: bakURL.path)
                let projectDir = BackupManager.inferredProjectDirectory(forBackupURL: bakURL)
                let inferredName = BackupManager.inferredSourceFilename(forBackupURL: bakURL)
                    ?? "恢复校对工程.proofread.json"
                let targetProjectURL = projectDir.appendingPathComponent(inferredName)
                let existingProjectSession = FileManager.default.fileExists(atPath: targetProjectURL.path)
                    ? (try? DocumentSession.fromProofreadFile(path: targetProjectURL.path))
                    : nil
                let targetLPURL = safeRecoveryCompanionLPURL(
                    for: targetProjectURL,
                    loadedSession: existingProjectSession
                )
                try loaded.markProofreadRecovered(
                    projectPath: targetProjectURL.path,
                    lpPath: targetLPURL.path
                )
                replaceSession(loaded, fileURL: targetProjectURL)
                imagesDirectoryURL = projectDir
                hudState.elapsedSeconds = 0
                hudState.lastBackupDate = nil
                activateV2ProofreadReviewMode()
                syncV2ProofreadMetadataAfterOpen(for: targetProjectURL)
                applyPageSwitchScaleStrategy()
                statusMessage = "已从校对备份 \(bakURL.lastPathComponent) 恢复（未保存，按 ⌘S 将写回工程与重建压平 LP）"
                return
            }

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
        guard force || settingsStore.autoCheckBackup else { return nil }
        guard let url = currentFileURL, snapshot.isDirty else { return nil }
        if isProofreadSession {
            do {
                let pair = try BackupManager.createProofreadBackupPair(session: session, for: url)
                hudState.lastBackupDate = Date()
                return pair.jsonURL
            } catch {
                return nil
            }
        }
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
            let sourceForTemplate = isProofreadSession
                ? (currentProofreadCompanionLPURL ?? currentFileURL)
                : currentFileURL
            let resolved = ExportTemplateFormatter.resolveBaseName(
                useTemplate: useExportTemplate && settingsStore.useExportNameTemplate,
                template: settingsStore.exportNameTemplate,
                currentFileURL: sourceForTemplate,
                imagesDirectoryURL: imagesDirectoryURL
            )
            if isProofreadSession && !(useExportTemplate && settingsStore.useExportNameTemplate) {
                baseName = "\(resolved)_导出"
            } else {
                baseName = resolved
            }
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
    func exportProofreadLP(to url: URL, allowOverwrite: Bool = false) -> Bool {
        guard isProofreadSession, let project = currentFileURL else { return false }
        let pairedLP = currentProofreadCompanionLPURL
            ?? AppSettingsStore.defaultProofreadCompanionLP(for: project)
        let normalizedTarget = url.resolvingSymlinksInPath().standardizedFileURL
        guard url.pathExtension.lowercased() == "txt",
              normalizedTarget != pairedLP.resolvingSymlinksInPath().standardizedFileURL,
              normalizedTarget != referenceTranslationURL?.resolvingSymlinksInPath().standardizedFileURL else {
            lastErrorMessage = "请选择独立的 .txt 副本，工程配套文件请使用 ⌘S 保存。"
            return false
        }
        if !allowOverwrite && FileManager.default.fileExists(atPath: url.path) {
            lastErrorMessage = "为防止覆盖原翻译稿，请为 LP 副本选择新文件名。"
            return false
        }
        do {
            try session.exportProofreadLpCopyWithOverwrite(path: url.path, overwrite: allowOverwrite)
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
