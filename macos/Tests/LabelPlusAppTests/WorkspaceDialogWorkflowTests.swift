import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class WorkspaceDialogWorkflowTests: XCTestCase {
    @MainActor
    private func makeIsolatedWorkspace() throws -> (WorkspaceViewModel, StubWorkspaceDialogs, AppSettingsStore, String) {
        let suiteName = "com.labelplus.dialog_workflows.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        let dialogs = StubWorkspaceDialogs()
        let vm = WorkspaceViewModel(settingsStore: store, dialogs: dialogs)
        return (vm, dialogs, store, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeSampleDocument(
        to url: URL,
        presets: [CategoryPreset],
        pageName: String = "001.jpg",
        text: String = "初始译文"
    ) throws {
        let seed = try DocumentSession.withPresetsAndPages(
            presets: presets,
            pageNames: [pageName],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.3, y: 0.4, categoryIndex: 0, translation: text)
        try seed.saveToFile(path: url.path, format: .lpText)
    }

    // MARK: - P0: Unsaved Changes Protection

    @MainActor
    func testCleanDocumentSkipsUnsavedConfirmation() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-clean")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("clean.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets)

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertFalse(vm.snapshot.isDirty)

        XCTAssertTrue(vm.confirmDiscardUnsavedChanges(actionDescription: "关闭文档"))
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 0)
    }

    @MainActor
    func testUnsavedChangesCancelKeepsDocumentAndDirtyState() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("dirty.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, text: "原文内容")

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("未保存修改")
        XCTAssertTrue(vm.snapshot.isDirty)

        dialogs.unsavedDecisions = [.cancel]
        XCTAssertFalse(vm.confirmDiscardUnsavedChanges(actionDescription: "打开新文件"))
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "未保存修改")
    }

    @MainActor
    func testUnsavedChangesDiscardAllowsProceedingWithoutWritingDisk() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-discard")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("discard.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, text: "磁盘旧版")
        let originalBytes = try Data(contentsOf: fileURL)

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("准备放弃的修改")
        XCTAssertTrue(vm.snapshot.isDirty)

        dialogs.unsavedDecisions = [.discard]
        XCTAssertTrue(vm.confirmDiscardUnsavedChanges(actionDescription: "新建翻译"))
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)
        XCTAssertEqual(try Data(contentsOf: fileURL), originalBytes)
    }

    @MainActor
    func testUnsavedChangesSaveSucceedsAndClearsDirty() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-save")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("save_me.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, text: "旧内容")

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("已确认保存的新内容")
        XCTAssertTrue(vm.snapshot.isDirty)

        dialogs.unsavedDecisions = [.save]
        XCTAssertTrue(vm.confirmDiscardUnsavedChanges(actionDescription: "切换文件"))
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)
        XCTAssertFalse(vm.snapshot.isDirty)

        let reloaded = try DocumentSession.fromFile(path: fileURL.path)
        XCTAssertEqual(reloaded.snapshot().pages.first?.labels.first?.translation, "已确认保存的新内容")
    }

    @MainActor
    func testUnsavedChangesSaveCancelledAtPathPickerAbortsAction() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-save-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Create an untitled dirty session (currentFileURL == nil) so `.save` triggers Save As panel
        vm.createNewDocumentFromFolder(directoryURL: dir, selectedImageNames: ["001.jpg"])
        vm.addLabel(x: 0.25, y: 0.25)
        vm.updateSelectedTranslation("未命名草稿")
        XCTAssertNil(vm.currentFileURL)
        XCTAssertTrue(vm.snapshot.isDirty)

        dialogs.unsavedDecisions = [.save]
        dialogs.saveFileResults = [nil]

        XCTAssertFalse(vm.confirmDiscardUnsavedChanges(actionDescription: "打开其他文件"))
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)
        XCTAssertEqual(dialogs.saveFileCount, 1)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "未命名草稿")
    }

    @MainActor
    func testUnsavedChangesSaveWriteFailureAbortsAndKeepsSession() throws {
        let (vm, dialogs, _, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-save-fail")
        defer { try? FileManager.default.removeItem(at: dir) }

        vm.createNewDocumentFromFolder(directoryURL: dir, selectedImageNames: ["001.jpg"])
        vm.addLabel(x: 0.3, y: 0.3)
        vm.updateSelectedTranslation("必须保留的草稿")
        XCTAssertTrue(vm.snapshot.isDirty)

        let invalidDest = dir
            .appendingPathComponent("missing_parent", isDirectory: true)
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent("fail.txt")

        dialogs.unsavedDecisions = [.save]
        dialogs.saveFileResults = [invalidDest]

        XCTAssertFalse(vm.confirmDiscardUnsavedChanges(actionDescription: "打开其他文件"))
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)
        XCTAssertEqual(dialogs.saveFileCount, 1)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertNil(vm.currentFileURL)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "必须保留的草稿")
    }

    @MainActor
    func testOpenDocumentPanelCancelAtUnsavedPromptKeepsCurrentSession() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-open-cancel-unsaved")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileA = dir.appendingPathComponent("a.txt")
        try writeSampleDocument(to: fileA, presets: store.engineCreationPresets, text: "文件 A")

        vm.openFile(url: fileA, skipUnsavedCheck: true, promptForBackup: false)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("文件 A 的未保存改动")

        // Do not queue openFilesResults: cancelling at the unsaved-changes guard must short-circuit
        // before opening the file picker (an unexpected picker call will XCTFail in StubWorkspaceDialogs).
        dialogs.unsavedDecisions = [.cancel]

        vm.openDocumentPanel()

        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)
        XCTAssertEqual(dialogs.openFilesCount, 0)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, fileA.standardizedFileURL)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "文件 A 的未保存改动")
    }

    // MARK: - P0: Overwrite Protection, Backup Recovery & Read-Only Reference

    @MainActor
    func testNewTranslationRejectsSecondaryOverwriteLeavesExistingFileUntouched() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-overwrite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let existingTxt = dir.appendingPathComponent("chapter.txt")
        let rawJson = dir.appendingPathComponent("chapter.json")
        try writeSampleDocument(to: existingTxt, presets: store.engineCreationPresets, text: "已有重要译文")
        let originalBytes = try Data(contentsOf: existingTxt)

        // Simulate extension normalization changing rawURL (.json) -> finalURL (.txt) where .txt already exists
        dialogs.newTranslationResults = [(rawURL: rawJson, finalURL: existingTxt, format: .lpText)]
        dialogs.binaryDecisions = [false]

        vm.presentNewTranslationPanel(initialDirectory: dir)

        XCTAssertEqual(dialogs.newTranslationCount, 1)
        XCTAssertEqual(dialogs.binaryConfirmationCount, 1)
        XCTAssertNil(vm.projectPicturesSheetMode)
        XCTAssertEqual(try Data(contentsOf: existingTxt), originalBytes)
    }

    @MainActor
    func testOpenDocumentPanelCancelFilePickerKeepsCurrentSession() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-open-empty")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileA = dir.appendingPathComponent("stay.txt")
        try writeSampleDocument(to: fileA, presets: store.engineCreationPresets, text: "保持打开")

        vm.openFile(url: fileA, skipUnsavedCheck: true, promptForBackup: false)
        dialogs.openFilesResults = [[]]

        vm.openDocumentPanel()

        XCTAssertEqual(dialogs.openFilesCount, 1)
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 0)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, fileA.standardizedFileURL)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "保持打开")
    }

    @MainActor
    func testAutoBackupRecoveryRejectAndAcceptBranches() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        store.autoCheckBackup = true
        let dir = try makeTempDirectory(prefix: "lp-dlg-backup")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("story.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, text: "原文件版本")

        // Create a newer differing backup for story.txt
        let backupSession = try DocumentSession.fromFile(path: fileURL.path)
        try backupSession.setLabelTranslation(pageIndex: 0, labelIndex: 0, translation: "较新的自动备份版本", coalesce: false)
        let bakURL = try BackupManager.createBackup(session: backupSession, for: fileURL)
        // Ensure backup mtime is strictly newer than fileURL
        let futureDate = Date().addingTimeInterval(10)
        try FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: bakURL.path)

        // 1. Reject recovery -> loads original file cleanly
        dialogs.binaryDecisions = [false]
        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: true)
        XCTAssertEqual(dialogs.binaryConfirmationCount, 1)
        XCTAssertFalse(vm.snapshot.isDirty)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "原文件版本")

        // 2. Accept recovery -> loads backup content and marks document dirty
        dialogs.binaryDecisions = [true]
        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: true)
        XCTAssertEqual(dialogs.binaryConfirmationCount, 2)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "较新的自动备份版本")
    }

    @MainActor
    func testNewTranslationBlocksOverwritingReadOnlyReferenceInProofreadMode() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-ro-ref")
        defer { try? FileManager.default.removeItem(at: dir) }
        let origURL = dir.appendingPathComponent("orig.txt")
        try writeSampleDocument(to: origURL, presets: store.engineCreationPresets, text: "只读原稿")
        let originalBytes = try Data(contentsOf: origURL)

        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.enterProofreadModeByCloningCurrentDocument())

        dialogs.newTranslationResults = [(rawURL: origURL, finalURL: origURL, format: .lpText)]
        vm.presentNewTranslationPanel(initialDirectory: dir)

        XCTAssertEqual(dialogs.newTranslationCount, 1)
        XCTAssertNotNil(vm.lastErrorMessage)
        XCTAssertNil(vm.projectPicturesSheetMode)
        XCTAssertEqual(try Data(contentsOf: origURL), originalBytes)
    }

    // MARK: - P1: Other Business Entry Cancellations

    @MainActor
    func testNewTranslationCancelDestinationPickerKeepsCurrentSession() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-new-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("current.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, text: "当前工程")

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        dialogs.newTranslationResults = [nil]

        vm.presentNewTranslationPanel(initialDirectory: dir)

        XCTAssertEqual(dialogs.newTranslationCount, 1)
        XCTAssertNil(vm.projectPicturesSheetMode)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, fileURL.standardizedFileURL)
    }

    @MainActor
    func testAddExternalPicturesCancelSelectionKeepsPagesUnchanged() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-ext-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("pages.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, pageName: "001.jpg")

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        dialogs.externalImageResults = [[]]

        vm.addExternalPicturesPanel()

        XCTAssertEqual(dialogs.externalImagesCount, 1)
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg"])
    }

    @MainActor
    func testUpgradeLegacyDualFileToV2CancelPreservesLegacyProofreadSession() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-upgrade-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let origURL = dir.appendingPathComponent("legacy.txt")
        try writeSampleDocument(to: origURL, presets: store.engineCreationPresets, text: "旧双文件初翻")

        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.enterProofreadModeByCloningCurrentDocument())
        let proofURL = try XCTUnwrap(vm.currentFileURL)
        XCTAssertFalse(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)

        dialogs.saveFileResults = [nil]
        vm.presentUpgradeLegacyDualFileToV2Panel()

        XCTAssertEqual(dialogs.saveFileCount, 1)
        XCTAssertFalse(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, proofURL.standardizedFileURL)
    }

    @MainActor
    func testSaveDocumentAsCancelPreservesCurrentFileURL() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-dlg-saveas-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("original.txt")
        try writeSampleDocument(to: fileURL, presets: store.engineCreationPresets, text: "原文件")

        vm.openFile(url: fileURL, skipUnsavedCheck: true, promptForBackup: false)
        dialogs.saveFileResults = [nil]

        let saved = vm.saveDocumentAs(format: .lpText, useExportTemplate: false, bypassFormatCheck: true)

        XCTAssertFalse(saved)
        XCTAssertEqual(dialogs.saveFileCount, 1)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, fileURL.standardizedFileURL)
    }
}
