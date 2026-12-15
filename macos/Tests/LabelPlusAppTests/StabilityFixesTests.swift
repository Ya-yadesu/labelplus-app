import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class StabilityFixesTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.stability.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        return (store, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    // MARK: - #18 Windows Backslash Path Compatibility

    func testSafeImageURLSupportsWindowsBackslashesAndBlocksEscapes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-winpath-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root.appendingPathComponent("project", isDirectory: true)
        let nestedDir = projectDir.appendingPathComponent("vol1/ch01", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let targetImage = nestedDir.appendingPathComponent("001.jpg")
        try Data("img".utf8).write(to: targetImage)

        let outsideImage = root.appendingPathComponent("secret.jpg")
        try Data("secret".utf8).write(to: outsideImage)

        let escapeLink = projectDir.appendingPathComponent("escape.jpg")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outsideImage)

        // Windows backslash relative path resolves to the exact nested image
        let resolved = WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "vol1\\ch01\\001.jpg")
        XCTAssertEqual(
            resolved?.standardizedFileURL.resolvingSymlinksInPath(),
            targetImage.standardizedFileURL.resolvingSymlinksInPath()
        )

        // Malicious / absolute / symlink-escape paths are rejected
        XCTAssertNil(WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "..\\secret.jpg"))
        XCTAssertNil(WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "vol1\\..\\..\\secret.jpg"))
        XCTAssertNil(WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "C:\\vol1\\ch01\\001.jpg"))
        XCTAssertNil(WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "c:/vol1/ch01/001.jpg"))
        XCTAssertNil(WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "/etc/passwd"))
        XCTAssertNil(WorkspaceViewModel.safeImageURL(in: projectDir, pageName: "escape.jpg"))
    }

    // MARK: - #19 LP Delimiter Safety Guards (FFI Smoke Test)

    func testEngineRejectsMalformedPageNamesAndForgedCommentHeadersOverFFI() throws {
        let session = DocumentSession()
        XCTAssertThrowsError(try session.addPage(name: "01.jpg\n02.jpg"))
        XCTAssertThrowsError(try session.addPage(name: "01]<<<<<<<<.jpg"))
        XCTAssertThrowsError(try session.setComment(comment: "正常备注\n>>>>>>>>[forged.jpg]<<<<<<<<"))

        // Valid page name and benign comment still work
        let idx = try session.addPage(name: "ch01\\001.jpg")
        XCTAssertEqual(idx, 0)
        try session.setComment(comment: "正常两行\n备注内容")
        XCTAssertEqual(session.snapshot().comment, "正常两行\n备注内容")
    }

    // MARK: - #27 FormatChecker CRLF Compatibility & Save-As/Export Interception

    @MainActor
    func testFormatCheckerCRLFNormalizationAndSaveAsInterception() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        store.checkFormatWhenSave = true

        let session = DocumentSession()
        _ = try session.addPage(name: "01.jpg")
        _ = try session.addPage(name: "02.jpg")
        // Page 0: clean Windows CRLF text (must NOT be flagged or batch-rewritten)
        _ = try session.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "第一行\r\n第二行")
        // Page 1: CRLF extra blank line (MUST be flagged and fixed)
        _ = try session.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "甲\r\n\r\n乙")

        let snap = session.snapshot()
        let issues = FormatCheckerService.scan(snapshot: snap)
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.pageIndex, 1)
        XCTAssertEqual(issues.first?.kind, .extraBlankLines)
        XCTAssertEqual(FormatCheckerService.autoFixText("甲\r\n\r\n乙", onlyKind: .extraBlankLines), "甲\n乙")

        let batch = FormatCheckerService.buildBatchFixUpdates(snapshot: snap)
        XCTAssertEqual(batch.count, 1)
        XCTAssertEqual(batch.first?.pageIndex, 1)
        XCTAssertEqual(batch.first?.translation, "甲\n乙")

        // Scoped scan on page 0 only has 0 issues
        XCTAssertTrue(FormatCheckerService.scan(snapshot: snap, pageIndex: 0).isEmpty)

        // Verify ViewModel saveDocumentAs intercepts when checkFormatWhenSave == true
        let vm = WorkspaceViewModel(settingsStore: store)
        vm.addPage(name: "01.jpg")
        vm.addPage(name: "02.jpg")
        vm.selectPage(1)
        vm.addLabel(x: 0.5, y: 0.5, translation: "上段\r\n\r\n下段")

        let didSaveAs = vm.saveDocumentAs(format: .lpText)
        XCTAssertFalse(didSaveAs)
        XCTAssertTrue(vm.isShowingFormatChecker)
        XCTAssertEqual(vm.formatCheckerIssues.count, 1)
        vm.cancelPendingFormatCheckSave()
        XCTAssertFalse(vm.isShowingFormatChecker)

        // Export current page intercepts when current page (page 1) has an issue
        vm.exportCurrentPageAsLP()
        XCTAssertTrue(vm.isShowingFormatChecker)
        XCTAssertEqual(vm.formatCheckerIssues.count, 1)
        vm.cancelPendingFormatCheckSave()
    }

    // MARK: - #29 Backup Full-Project Fingerprint

    func testBackupFingerprintDetectsCoordCommentCategoryAndColorChanges() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-bak-fp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let txtURL = tempDir.appendingPathComponent("ch01.txt")
        let session = DocumentSession()
        _ = try session.addPage(name: "01.jpg")
        _ = try session.addLabel(pageIndex: 0, x: 0.25, y: 0.25, categoryIndex: 0, translation: "台词")
        try session.saveToFile(path: txtURL.path, format: .lpText)

        let past = Date().addingTimeInterval(-60)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: txtURL.path)

        let baselineSession = try DocumentSession.fromFile(path: txtURL.path)
        let baselineSnap = baselineSession.snapshot()

        // 1. Identical backup -> NOT reported as different (even if newer)
        _ = try BackupManager.createBackup(session: session, for: txtURL, date: Date())
        XCTAssertNil(BackupManager.findNewerDifferentBackup(for: txtURL, currentSnapshot: baselineSnap))

        // 2. Coordinate-only move (same text) -> MUST be detected
        try session.moveLabelPosition(pageIndex: 0, labelIndex: 0, x: 0.75, y: 0.80, coalesce: false)
        let movedBackup = try BackupManager.createBackup(session: session, for: txtURL, date: Date().addingTimeInterval(2))
        XCTAssertEqual(
            BackupManager.findNewerDifferentBackup(for: txtURL, currentSnapshot: baselineSnap)?.standardizedFileURL,
            movedBackup.standardizedFileURL
        )

        // Move back to baseline coords, edit only comment -> MUST be detected
        try session.moveLabelPosition(pageIndex: 0, labelIndex: 0, x: 0.25, y: 0.25, coalesce: false)
        try session.setComment(comment: "新增项目备注")
        let commentBackup = try BackupManager.createBackup(session: session, for: txtURL, date: Date().addingTimeInterval(4))
        XCTAssertEqual(
            BackupManager.findNewerDifferentBackup(for: txtURL, currentSnapshot: baselineSnap)?.standardizedFileURL,
            commentBackup.standardizedFileURL
        )

        // Reset comment, change only label category -> MUST be detected
        try session.setComment(comment: "")
        try session.setLabelCategory(pageIndex: 0, labelIndex: 0, categoryIndex: 1)
        let catBackup = try BackupManager.createBackup(session: session, for: txtURL, date: Date().addingTimeInterval(6))
        XCTAssertEqual(
            BackupManager.findNewerDifferentBackup(for: txtURL, currentSnapshot: baselineSnap)?.standardizedFileURL,
            catBackup.standardizedFileURL
        )

        // 3. Category color change: ignored for LP .txt (which lacks color persistence), detected for MEO .json
        try session.setLabelCategory(pageIndex: 0, labelIndex: 0, categoryIndex: 0)
        let firstCatName = session.snapshot().categories[0].name
        try session.updateCategory(index: 0, name: firstCatName, colorHex: "#00FF00")
        _ = try BackupManager.createBackup(session: session, for: txtURL, date: Date().addingTimeInterval(8))
        XCTAssertNil(BackupManager.findNewerDifferentBackup(for: txtURL, currentSnapshot: baselineSnap))

        let jsonURL = tempDir.appendingPathComponent("ch01.json")
        let jsonSession = DocumentSession()
        _ = try jsonSession.addPage(name: "01.jpg")
        try jsonSession.saveToFile(path: jsonURL.path, format: .meoJson)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: jsonURL.path)
        let jsonBaseline = try DocumentSession.fromFile(path: jsonURL.path).snapshot()

        let jsonFirstCatName = jsonSession.snapshot().categories[0].name
        try jsonSession.updateCategory(index: 0, name: jsonFirstCatName, colorHex: "#00FF00")
        let colorBackup = try BackupManager.createBackup(session: jsonSession, for: jsonURL, date: Date().addingTimeInterval(10))
        XCTAssertEqual(
            BackupManager.findNewerDifferentBackup(for: jsonURL, currentSnapshot: jsonBaseline)?.standardizedFileURL,
            colorBackup.standardizedFileURL
        )
    }

    // MARK: - #30 Manual Backup Recovery Format & Suggested Filename Inference

    @MainActor
    func testManualBackupRecoveryInfersSourceFormatAndSuggestedName() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        // User default format is MEO JSON, but the recovered backup belongs to a .txt project
        store.defaultSaveFormat = .meoJson

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-bak-recover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let txtURL = tempDir.appendingPathComponent("第01话.txt")
        let session = DocumentSession()
        _ = try session.addPage(name: "01.jpg")
        _ = try session.addLabel(pageIndex: 0, x: 0.5, y: 0.5, categoryIndex: 0, translation: "恢复内容")
        let bakURL = try BackupManager.createBackup(session: session, for: txtURL, date: Date())

        XCTAssertEqual(BackupManager.inferredSourceFilename(forBackupURL: bakURL), "第01话.txt")
        XCTAssertEqual(
            BackupManager.inferredSourceFormat(forBackupURL: bakURL, fallback: .meoJson),
            .lpText
        )

        // Legacy flat `backup/foo.bak` falls back to defaultSaveFormat
        let legacyBakURL = tempDir.appendingPathComponent("backup/legacy.bak")
        XCTAssertNil(BackupManager.inferredSourceFilename(forBackupURL: legacyBakURL))
        XCTAssertEqual(
            BackupManager.inferredSourceFormat(forBackupURL: legacyBakURL, fallback: .meoJson),
            .meoJson
        )

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.loadBackupFile(at: bakURL)

        XCTAssertNil(vm.currentFileURL)
        XCTAssertEqual(vm.snapshot.sourceFormat, .lpText)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "恢复内容")
        XCTAssertEqual(
            vm.imagesDirectoryURL?.standardizedFileURL.resolvingSymlinksInPath(),
            tempDir.standardizedFileURL.resolvingSymlinksInPath()
        )
    }

    @MainActor
    func testSelectedLabelIdentitySurvivesDeletingOtherLabelAndUndoRedo() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.createNewDocumentFromFolder(directoryURL: FileManager.default.temporaryDirectory, selectedImageNames: ["001.jpg"])
        vm.workMode = .label

        for i in 1...5 {
            vm.addLabel(x: 0.1 * Double(i), y: 0.2, translation: "译文\(i)")
        }
        XCTAssertEqual(vm.selectedLabelIndex, 4)
        XCTAssertEqual(vm.currentLabel?.translation, "译文5")

        // Add blank label #6 -> becomes selected (index 5)
        vm.addLabel(x: 0.7, y: 0.5)
        let blankLabelID = try XCTUnwrap(vm.currentLabel?.runtimeId)
        XCTAssertEqual(vm.selectedLabelIndex, 5)
        XCTAssertEqual(vm.currentLabel?.translation, "")

        // Delete #2 (index 1) -> indices shift; blank label is now index 4 (#5) and stays selected
        vm.removeLabel(at: 1)
        XCTAssertEqual(vm.currentPage?.labels.count, 5)
        XCTAssertEqual(vm.selectedLabelIndex, 4)
        XCTAssertEqual(vm.currentLabel?.runtimeId, blankLabelID)
        XCTAssertEqual(vm.currentLabel?.translation, "")

        // Undo delete -> #2 restored, blank label returns to index 5 (#6) and MUST remain selected
        vm.undo()
        XCTAssertEqual(vm.currentPage?.labels.count, 6)
        XCTAssertEqual(vm.selectedLabelIndex, 5)
        XCTAssertEqual(vm.currentLabel?.runtimeId, blankLabelID)
        XCTAssertEqual(vm.currentLabel?.translation, "")

        // Redo delete -> blank label shifts back to index 4 (#5) and remains selected
        vm.redo()
        XCTAssertEqual(vm.selectedLabelIndex, 4)
        XCTAssertEqual(vm.currentLabel?.runtimeId, blankLabelID)

        // Restore all 6 labels, select middle label #4 ("译文4", index 3), delete #1 (index 0)
        vm.undo()
        vm.selectLabel(3)
        let middleID = try XCTUnwrap(vm.currentLabel?.runtimeId)
        XCTAssertEqual(vm.currentLabel?.translation, "译文4")

        vm.removeLabel(at: 0)
        XCTAssertEqual(vm.selectedLabelIndex, 2)
        XCTAssertEqual(vm.currentLabel?.runtimeId, middleID)
        XCTAssertEqual(vm.currentLabel?.translation, "译文4")

        vm.undo()
        XCTAssertEqual(vm.selectedLabelIndex, 3)
        XCTAssertEqual(vm.currentLabel?.runtimeId, middleID)
        XCTAssertEqual(vm.currentLabel?.translation, "译文4")
    }
}
