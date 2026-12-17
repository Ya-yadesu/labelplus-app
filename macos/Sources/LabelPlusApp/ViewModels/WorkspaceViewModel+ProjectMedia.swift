import AppKit
import Foundation
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceViewModel {
    var pendingImageConflictCount: Int {
        (activeImageConflict != nil ? 1 : 0) + remainingImageConflicts.count
    }


    // MARK: - New Translation, Project Pictures Management & Drag-and-Drop

    /// Step 1 of creating a new translation: native macOS Save Panel with format picker
    /// -> opens Step 2 dual-pane picture shuttle WITHOUT writing an empty file yet.
    /// The translation file is only written to disk when the user selects pictures and confirms Step 2.
    func presentNewTranslationPanel(initialDirectory: URL? = nil) {
        guard confirmDiscardUnsavedChanges(actionDescription: "新建翻译") else { return }

        let targetDir = initialDirectory ?? currentFileURL?.deletingLastPathComponent() ?? imagesDirectoryURL
        guard let picked = WorkspaceDialogService.chooseNewTranslationDestination(
            initialFormat: settingsStore.defaultSaveFormat,
            initialDirectory: targetDir
        ) else { return }
        let rawURL = picked.rawURL
        let finalURL = picked.finalURL
        let chosenFormat = picked.format

        // Guard against overwriting read-only reference translation file
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           finalURL.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」。"
            return
        }

        // Secondary overwrite confirmation if extension normalization changed rawURL to an existing file
        if finalURL.standardizedFileURL != rawURL.standardizedFileURL,
           FileManager.default.fileExists(atPath: finalURL.path) {
            guard WorkspaceDialogService.confirmBinary(
                title: "文件「\(finalURL.lastPathComponent)」已存在",
                message: "新建翻译将在选择图片并确认后覆盖该已有文件，是否继续？",
                primaryTitle: "继续",
                secondaryTitle: "取消",
                style: .warning
            ) else { return }
        }

        beginNewTranslationPictureSelection(targetFileURL: finalURL, format: chosenFormat.engineFormat)
    }

    /// Opens Step 2 dual-pane picture shuttle for a pending new translation file without touching disk yet.
    func beginNewTranslationPictureSelection(targetFileURL: URL, format: DocumentFormat) {
        let projectDir = targetFileURL.deletingLastPathComponent()
        let images = ProjectImageScanner.scanImageFilenames(in: projectDir)
        projectPicturesSheetMode = .newProject(
            directory: projectDir,
            targetFileURL: targetFileURL,
            targetFormat: format,
            availableImages: images
        )
        statusMessage = "请为「\(targetFileURL.lastPathComponent)」选择要纳入的图片（确认后正式落盘）"
    }

    /// Finalizes the New Translation flow after the user picks pictures and confirms:
    /// writes the translation file atomically to disk and transitions cleanly into editing.
    @discardableResult
    func finalizeNewTranslationFile(
        at fileURL: URL,
        format: DocumentFormat,
        directoryURL: URL,
        selectedImageNames: [String]
    ) -> Bool {
        guard !selectedImageNames.isEmpty else { return false }
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           fileURL.standardizedFileURL == refURL.standardizedFileURL {
            lastErrorMessage = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」。"
            return false
        }

        persistCurrentFileProgress()
        do {
            let presets = settingsStore.engineCreationPresets
            let cleanSession = try DocumentSession.withPresetsAndPages(
                presets: presets,
                pageNames: selectedImageNames,
                defaultFormat: format
            )
            try cleanSession.saveToFile(path: fileURL.path, format: format)
            cleanSession.markSaved()

            replaceSession(cleanSession, fileURL: fileURL)
            imagesDirectoryURL = directoryURL
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            settingsStore.recordRecentFile(url: fileURL, pageIndex: 0, labelIndex: -1)
            applyPageSwitchScaleStrategy()
            statusMessage = "已创建「\(fileURL.lastPathComponent)」并导入 \(selectedImageNames.count) 张图片"
            return true
        } catch {
            reportError(error)
            return false
        }
    }

    func createNewDocumentFromFolder(directoryURL: URL, selectedImageNames: [String]) {
        guard !selectedImageNames.isEmpty else { return }
        persistCurrentFileProgress()
        do {
            let presets = settingsStore.engineCreationPresets
            let format = settingsStore.defaultSaveFormat.engineFormat
            let newSession = try DocumentSession.withPresetsAndPages(
                presets: presets,
                pageNames: selectedImageNames,
                defaultFormat: format
            )
            replaceSession(newSession, fileURL: nil)
            imagesDirectoryURL = directoryURL
            hudState.elapsedSeconds = 0
            hudState.lastBackupDate = nil
            applyPageSwitchScaleStrategy()
            statusMessage = "已从「\(directoryURL.lastPathComponent)」导入 \(selectedImageNames.count) 张图片"
        } catch {
            reportError(error)
        }
    }

    func presentEditProjectPicturesPanel() {
        guard !isProofreadSession else { return }
        guard let targetDirectory = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent() else {
            lastErrorMessage = "当前尚未打开或新建翻译项目，请先新建或打开一个翻译文件。"
            return
        }
        let images = ProjectImageScanner.scanImageFilenames(in: targetDirectory)
        projectPicturesSheetMode = .editExisting(directory: targetDirectory, availableImages: images)
    }

    func presentPictureRemapSheet() {
        guard !isProofreadSession else { return }
        guard !snapshot.pages.isEmpty else {
            statusMessage = "当前项目暂无页面需要匹配图片"
            return
        }
        guard (imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent()) != nil else {
            lastErrorMessage = "当前尚未确定项目所在文件夹，请先保存或打开翻译文件。"
            return
        }
        isShowingPictureRemapSheet = true
    }

    func applyProjectPictureSelection(
        directoryURL: URL,
        selectedImageNames: [String]
    ) {
        guard !selectedImageNames.isEmpty else { return }
        imagesDirectoryURL = directoryURL

        let currentNames = snapshot.pages.map(\.name)
        guard currentNames != selectedImageNames else {
            statusMessage = "项目图片列表无变更"
            return
        }

        let selectedSet = Set(selectedImageNames)
        let existingSet = Set(currentNames)
        let removedCount = currentNames.filter { !selectedSet.contains($0) }.count
        let addedCount = selectedImageNames.filter { !existingSet.contains($0) }.count

        perform {
            try session.syncPages(desiredPageNames: selectedImageNames, description: "管理项目图片")
            sessionGeneration &+= 1
            statusMessage = "已更新项目图片（共 \(selectedImageNames.count) 页，新增 \(addedCount) 页，移除 \(removedCount) 页，支持 ⌘Z 单步撤销）"
        }
        applyPageSwitchScaleStrategy()
    }

    func applyPictureRemaps(targetNamesByPageIndex: [Int: String]) {
        let entries: [PageRenameEntry] = targetNamesByPageIndex
            .sorted(by: { $0.key < $1.key })
            .compactMap { idx, rawName in
                let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard idx >= 0,
                      idx < snapshot.pages.count,
                      !trimmed.isEmpty,
                      snapshot.pages[idx].name != trimmed else {
                    return nil
                }
                return PageRenameEntry(pageIndex: UInt32(idx), newName: trimmed)
            }
        guard !entries.isEmpty else {
            statusMessage = "图片文件名未发生变更"
            return
        }

        perform {
            let changed = try session.batchRenamePages(renames: entries, description: "匹配图片文件名")
            statusMessage = "已完成 \(changed) 个页面的图片文件名匹配（支持 ⌘Z 单步撤销）"
        }
        imageLoader.invalidateAll()
        refreshCachedCurrentImageURL()
        refreshMissingPageCountOnDisk(force: true)
        imageLoader.load(url: cachedCurrentImageURL)
    }

    func addExternalPicturesPanel() {
        guard !isProofreadSession else { return }
        let dir = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent()
        let urls = WorkspaceDialogService.chooseExternalImages(initialDirectory: dir)
        guard !urls.isEmpty else { return }
        importExternalImageURLs(urls)
    }

    func importExternalImageURLs(_ urls: [URL]) {
        guard !isProofreadSession else { return }
        let validImages = urls
            .filter { $0.isFileURL && ProjectImageScanner.isSupportedImageFile($0) }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
        guard !validImages.isEmpty else {
            statusMessage = "未选择受支持的图片文件"
            return
        }

        let targetDir: URL
        if let existingDir = imagesDirectoryURL ?? currentFileURL?.deletingLastPathComponent() {
            imagesDirectoryURL = existingDir
            targetDir = existingDir
        } else {
            let inferredDir = validImages[0].deletingLastPathComponent()
            imagesDirectoryURL = inferredDir
            targetDir = inferredDir
        }

        let resolvedTargetDir = targetDir.standardizedFileURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        var existingPageNames = Set(snapshot.pages.map(\.name))
        var namesToAdd: [String] = []
        var skippedDuplicates: [String] = []
        var conflicts: [PendingImageConflict] = []

        for sourceURL in validImages {
            let fileName = sourceURL.lastPathComponent
            let sourceDir = sourceURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            if sourceDir.path != resolvedTargetDir.path {
                let destURL = resolvedTargetDir.appendingPathComponent(fileName)
                if fm.fileExists(atPath: destURL.path) {
                    conflicts.append(
                        PendingImageConflict(
                            filename: fileName,
                            existingURL: destURL,
                            incomingURL: sourceURL,
                            destinationDirectory: resolvedTargetDir
                        )
                    )
                    continue
                }
                do {
                    try fm.copyItem(at: sourceURL, to: destURL)
                } catch {
                    reportError(error)
                    return
                }
            }

            if existingPageNames.contains(fileName) {
                skippedDuplicates.append(fileName)
            } else {
                existingPageNames.insert(fileName)
                namesToAdd.append(fileName)
            }
        }

        if !namesToAdd.isEmpty {
            perform {
                var lastIdx: UInt32 = 0
                for name in namesToAdd {
                    lastIdx = try session.addPage(name: name)
                }
                selectedPageIndex = Int(lastIdx)
                selectedLabelIndex = nil
            }
            applyPageSwitchScaleStrategy()
        }

        if !conflicts.isEmpty {
            enqueueImageConflicts(conflicts)
            statusMessage = namesToAdd.isEmpty
                ? "发现 \(conflicts.count) 个同名图片冲突，请在弹窗中选择处理方式"
                : "已添加 \(namesToAdd.count) 张图片，另有 \(conflicts.count) 个同名冲突待确认"
        } else if !namesToAdd.isEmpty {
            statusMessage = "已添加 \(namesToAdd.count) 张图片到当前项目"
        } else if !skippedDuplicates.isEmpty {
            statusMessage = "所选 \(skippedDuplicates.count) 张图片已在当前项目中"
        }
    }

    private func enqueueImageConflicts(_ conflicts: [PendingImageConflict]) {
        guard !conflicts.isEmpty else { return }
        if activeImageConflict == nil {
            activeImageConflict = conflicts[0]
            remainingImageConflicts.append(contentsOf: conflicts.dropFirst())
        } else {
            remainingImageConflicts.append(contentsOf: conflicts)
        }
    }

    func resolveActiveImageConflict(_ choice: ImageConflictChoice) {
        guard let conflict = activeImageConflict else { return }
        let fm = FileManager.default
        let existingPageNames = Set(snapshot.pages.map(\.name))

        do {
            switch choice {
            case .keepExisting:
                if !existingPageNames.contains(conflict.filename) {
                    perform {
                        let idx = try session.addPage(name: conflict.filename)
                        selectedPageIndex = Int(idx)
                        selectedLabelIndex = nil
                    }
                    applyPageSwitchScaleStrategy()
                }
                statusMessage = "已保留项目目录中的已有图片「\(conflict.filename)」"

            case .replaceWithIncoming:
                let tempCopy = conflict.destinationDirectory
                    .appendingPathComponent(".lp_replace_\(UUID().uuidString)_\(conflict.filename)")
                try fm.copyItem(at: conflict.incomingURL, to: tempCopy)
                defer { try? fm.removeItem(at: tempCopy) }
                _ = try fm.replaceItemAt(conflict.existingURL, withItemAt: tempCopy)

                imageLoader.invalidateAll()
                if !existingPageNames.contains(conflict.filename) {
                    perform {
                        let idx = try session.addPage(name: conflict.filename)
                        selectedPageIndex = Int(idx)
                        selectedLabelIndex = nil
                    }
                    applyPageSwitchScaleStrategy()
                }
                refreshCachedCurrentImageURL()
                imageLoader.load(url: cachedCurrentImageURL)
                statusMessage = "已使用外部图片替换「\(conflict.filename)」"

            case .autoRenameIncoming:
                let newName = PictureMatchingService.uniqueAutoRenameFilename(
                    for: conflict.filename,
                    in: conflict.destinationDirectory
                )
                let newDestURL = conflict.destinationDirectory.appendingPathComponent(newName)
                try fm.copyItem(at: conflict.incomingURL, to: newDestURL)
                perform {
                    let idx = try session.addPage(name: newName)
                    selectedPageIndex = Int(idx)
                    selectedLabelIndex = nil
                }
                applyPageSwitchScaleStrategy()
                statusMessage = "已自动重命名并共存导入「\(newName)」"

            case .skip:
                statusMessage = "已跳过冲突图片「\(conflict.filename)」"
            }
        } catch {
            reportError(error)
        }

        if !remainingImageConflicts.isEmpty {
            activeImageConflict = remainingImageConflicts.removeFirst()
        } else {
            activeImageConflict = nil
        }
        refreshMissingPageCountOnDisk(force: true)
    }

    /// Builds, saves, and activates a merged translation session for editing.
    /// Guarantees that read-only reference protection or disk write failures leave the
    /// current workspace session untouched.
    func mergeAndSaveForEditing(
        plan: MultiTranslationMergePlan,
        destinationURL: URL,
        format: DefaultSaveFormat,
        includeUnmatchedDiskImages: Bool,
        includeExtraNonDiskPages: Bool,
        sourceCount: Int
    ) throws {
        if reviewMode.isInProofreadSession,
           let refURL = referenceTranslationURL,
           destinationURL.standardizedFileURL == refURL.standardizedFileURL {
            let msg = String(
                format: settingsStore.t("merge.error.overwrite_readonly_ref"),
                refURL.lastPathComponent
            )
            throw NSError(
                domain: "LabelPlus.MultiTranslationMerge",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: msg]
            )
        }

        let merged = try MultiTranslationMergeService.buildMergedSession(
            plan: plan,
            includeUnmatchedDiskImages: includeUnmatchedDiskImages,
            includeExtraNonDiskPages: includeExtraNonDiskPages,
            presets: settingsStore.engineColorMatchingPresets,
            defaultFormat: format.engineFormat
        )
        try merged.saveToFile(path: destinationURL.path, format: format.engineFormat)
        merged.markSaved()
        applyMergedTranslationSession(
            merged,
            fileURL: destinationURL,
            imagesDirectory: plan.imagesDirectory,
            sourceCount: sourceCount,
            matchedCount: plan.matchedDiskImages
        )
    }

    func applyMergedTranslationSession(
        _ merged: DocumentSession,
        fileURL: URL? = nil,
        imagesDirectory: URL,
        sourceCount: Int,
        matchedCount: Int
    ) {
        persistCurrentFileProgress()
        replaceSession(merged, fileURL: fileURL)
        imagesDirectoryURL = imagesDirectory
        recoveredSuggestedBaseName = fileURL == nil
            ? String(format: settingsStore.t("merge.save.suggested_stem"), imagesDirectory.lastPathComponent)
            : nil
        hudState.elapsedSeconds = 0
        hudState.lastBackupDate = nil
        if let fileURL {
            settingsStore.recordImagesDirectory(imagesDirectory, for: fileURL)
            settingsStore.recordRecentFile(url: fileURL, pageIndex: 0, labelIndex: -1)
        }
        applyPageSwitchScaleStrategy()
        if let fileURL {
            statusMessage = String(
                format: settingsStore.t("merge.status.saved"),
                sourceCount,
                fileURL.lastPathComponent,
                matchedCount,
                snapshot.pages.count
            )
        } else {
            statusMessage = String(
                format: settingsStore.t("merge.status.unsaved"),
                sourceCount,
                matchedCount,
                snapshot.pages.count
            )
        }
    }

    func handleDroppedFileURLs(_ urls: [URL]) {
        let droppedTranslationFiles = urls.filter {
            $0.isFileURL
                && ProjectImageScanner.supportedTranslationExtensions.contains($0.pathExtension.lowercased())
                && !isProofreadProjectFile(path: $0.path)
        }
        if droppedTranslationFiles.count >= 2 {
            guard confirmDiscardUnsavedChanges(actionDescription: "合并多个翻译文件") else { return }
            presentMultiTranslationMerge(
                initialDirectory: droppedTranslationFiles[0].deletingLastPathComponent(),
                initialFiles: droppedTranslationFiles
            )
            return
        }

        switch ProjectImageScanner.classifyDroppedURLs(urls) {
        case .translationFile(let url):
            openFile(url: url, skipUnsavedCheck: false, promptForBackup: true)
        case .backupFile(let url):
            guard confirmDiscardUnsavedChanges(actionDescription: "从备份「\(url.lastPathComponent)」恢复") else {
                return
            }
            loadBackupFile(at: url)
        case .directory(let dir):
            presentNewTranslationPanel(initialDirectory: dir)
        case .imageFiles(let imageURLs):
            if currentFileURL == nil && imagesDirectoryURL == nil && !snapshot.isDirty,
               let firstDir = imageURLs.first?.deletingLastPathComponent() {
                presentNewTranslationPanel(initialDirectory: firstDir)
            } else {
                importExternalImageURLs(imageURLs)
            }
        case .unsupported:
            statusMessage = "不支持拖放的文件类型（请拖入 .txt/.json 翻译文件、.bak 备份、图片或图片文件夹）"
        }
    }

}
