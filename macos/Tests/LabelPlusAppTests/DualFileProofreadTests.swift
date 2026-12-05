import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class DualFileProofreadTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.proofread.\(UUID().uuidString)"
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

    @MainActor
    func testCloneToProofreadImmediatelyMaterializesOnDiskAndIsolatesReferenceAndBackups() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proofread-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let origURL = tempDir.appendingPathComponent("第01话.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "初翻第一句")
        _ = try seed.addLabel(pageIndex: 0, x: 0.6, y: 0.5, categoryIndex: 0, translation: "初翻第二句")
        try seed.saveToFile(path: origURL.path, format: .lpText)
        let originalBytes = try Data(contentsOf: origURL)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertEqual(vm.reviewMode, .translation)

        // Enter Proofread Mode by cloning -> immediately writes 第01话_校对.txt to disk
        let entered = vm.enterProofreadModeByCloningCurrentDocument()
        XCTAssertTrue(entered)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)

        let proofURL = try XCTUnwrap(vm.currentFileURL)
        XCTAssertEqual(proofURL.lastPathComponent, "第01话_校对.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: proofURL.path))
        XCTAssertEqual(vm.referenceTranslationURL?.standardizedFileURL, origURL.standardizedFileURL)

        // Attempting to overwrite the read-only reference translation file must be blocked
        XCTAssertFalse(vm.saveDocument(to: origURL, format: .lpText))
        XCTAssertNotNil(vm.lastErrorMessage)

        // Editing proofread file + triggering backup must ONLY touch proofread file & proofread backup bucket
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("校对润色后的第一句")
        let bakURL = try XCTUnwrap(vm.performBackupNow(force: true))
        XCTAssertTrue(bakURL.path.contains(BackupManager.sourceBucketName(for: proofURL)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: BackupManager.backupDirectory(for: origURL).path))

        // Original translation file bytes on disk remain 100% untouched
        XCTAssertEqual(try Data(contentsOf: origURL), originalBytes)

        // Subsequent suggested clone URL avoids colliding with existing 第01话_校对.txt
        let nextSuggested = ReviewProgressStore.suggestedProofreadCopyURL(for: origURL)
        XCTAssertEqual(nextSuggested.lastPathComponent, "第01话_校对2.txt")
    }

    @MainActor
    func testThreeStateModePersistenceRestoreDeletedAndRevertDiffActions() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proofread-3state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let origURL = tempDir.appendingPathComponent("ch02.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "原句A")
        _ = try seed.addLabel(pageIndex: 0, x: 0.5, y: 0.4, categoryIndex: 0, translation: "待删原句B")
        _ = try seed.addLabel(pageIndex: 0, x: 0.7, y: 0.7, categoryIndex: 0, translation: "原句C")
        _ = try seed.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "第二页原句")
        try seed.saveToFile(path: origURL.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.enterProofreadModeByCloningCurrentDocument())
        let proofURL = try XCTUnwrap(vm.currentFileURL)

        // Modify #1 ("原句A" -> "校对A") and delete #2 ("待删原句B")
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("校对A")
        vm.removeLabel(at: 1)

        // Diff must keep #3 ("原句C", now candidate index 1) aligned & unchanged while flagging #2 as deleted!
        let pageDiff = try XCTUnwrap(vm.currentPageDiff)
        XCTAssertEqual(pageDiff.modifiedCount, 1)
        XCTAssertEqual(pageDiff.unchangedCount, 1)
        XCTAssertEqual(pageDiff.deletedCount, 1)

        // Confirm & jump to next unreviewed (`⌘↩`) marks candidate #0 done and jumps to candidate #1 ("原句C")
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        let firstID = try XCTUnwrap(vm.currentLabel?.runtimeId)
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: firstID))
        XCTAssertEqual(vm.selectedLabelIndex, 1)

        // Switch ② -> ③ (pseudo-translation single column): hides dual UI, editing auto-completes edited label
        vm.switchProofreadViewToSingleColumn()
        XCTAssertEqual(vm.reviewMode, .proofreadSingleHidden)
        XCTAssertFalse(vm.reviewMode.showsDualReviewUI)
        let secondID = try XCTUnwrap(vm.currentLabel?.runtimeId)
        vm.updateSelectedTranslation("在单栏精修的C")
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: secondID))

        // Resume ③ -> ②: continues existing progress seamlessly (both firstID and secondID stay completed!)
        vm.resumeDualProofreadMode()
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: firstID))
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: secondID))

        // Restore deleted reference label ("待删原句B") and verify undo works cleanly
        let deletedEntry = try XCTUnwrap(vm.currentPageDiff?.entries.first(where: { $0.status == .deleted }))
        vm.restoreDeletedReferenceLabel(deletedEntry)
        XCTAssertEqual(vm.currentPageDiff?.deletedCount, 0)
        vm.undo()
        XCTAssertEqual(vm.currentPageDiff?.deletedCount, 1)

        // Revert modified candidate #0 back to original reference text ("原句A")
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.revertSelectedLabelToReference()
        XCTAssertEqual(vm.currentLabel?.translation, "原句A")
        XCTAssertEqual(vm.diffEntry(forCandidateLabelIndex: 0)?.status, .unchanged)

        // Save proofread file and verify progress reloads in a fresh ViewModel from backup/review_progress/
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
        let progressFile = ReviewProgressStore.progressFileURL(for: proofURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: progressFile.path))

        let freshVM = WorkspaceViewModel(settingsStore: store)
        freshVM.openFile(url: proofURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(freshVM.enterProofreadModeWithReference(referenceURL: origURL))
        XCTAssertEqual(freshVM.reviewCompletionStats.completed, 2)
    }

    func testReviewShortcutConflictReservation() {
        var bindings = Dictionary(
            uniqueKeysWithValues: ShortcutActionID.allCases.map { ($0, $0.defaultBinding) }
        )
        bindings[.labelMarkToggle] = KeyBinding(key: .returnKey, command: true, option: true)
        let conflicts = ShortcutConflictDetector.detectConflicts(in: bindings)
        XCTAssertTrue(conflicts.contains { $0.contains("⌥⌘↩") })
    }

    @MainActor
    func testProgressFingerprintRejectsOppositeCornerEmptyOrShortFalseMatchesAndPeeksSavedReference() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proofread-fp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let origURL = tempDir.appendingPathComponent("orig.txt")
        let proofURL = tempDir.appendingPathComponent("orig_校对.txt")

        let s1 = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try s1.addLabel(pageIndex: 0, x: 0.10, y: 0.10, categoryIndex: 0, translation: "")
        _ = try s1.addLabel(pageIndex: 0, x: 0.20, y: 0.20, categoryIndex: 0, translation: "嗯")
        _ = try s1.addLabel(pageIndex: 0, x: 0.30, y: 0.30, categoryIndex: 0, translation: "这是一句足够长的独特台词")
        try s1.saveToFile(path: origURL.path, format: .lpText)

        // Save progress where all 3 labels were marked completed
        let snap1 = s1.snapshot()
        let allIDs = Set(snap1.pages[0].labels.map(\.runtimeId))
        ReviewProgressStore.saveProgress(
            snapshot: snap1,
            completedRuntimeIDs: allIDs,
            proofreadFileURL: proofURL,
            referenceFileURL: origURL
        )

        // Peek saved reference URL for one-click resume
        XCTAssertEqual(
            ReviewProgressStore.peekSavedReferenceURL(for: proofURL)?.standardizedFileURL,
            origURL.standardizedFileURL
        )

        // Now build a modified proofread snapshot where original (0.1,0.1) empty & (0.2,0.2) "嗯" were deleted,
        // and completely unrelated empty / "嗯" labels exist at the opposite corner (0.9,0.9) / (0.85,0.85),
        // while the distinctive sentence moved slightly by 0.08.
        let s2 = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try s2.addLabel(pageIndex: 0, x: 0.90, y: 0.90, categoryIndex: 0, translation: "")
        _ = try s2.addLabel(pageIndex: 0, x: 0.85, y: 0.85, categoryIndex: 0, translation: "嗯")
        _ = try s2.addLabel(pageIndex: 0, x: 0.36, y: 0.34, categoryIndex: 0, translation: "这是一句足够长的独特台词")

        let restored = ReviewProgressStore.loadCompletedRuntimeIDs(
            for: s2.snapshot(),
            proofreadFileURL: proofURL
        )
        let s2Labels = s2.snapshot().pages[0].labels
        XCTAssertFalse(restored.completedIDs.contains(s2Labels[0].runtimeId)) // empty at opposite corner NOT matched
        XCTAssertFalse(restored.completedIDs.contains(s2Labels[1].runtimeId)) // short "嗯" at opposite corner NOT matched
        XCTAssertTrue(restored.completedIDs.contains(s2Labels[2].runtimeId))  // distinctive sentence moved nearby IS matched
    }

    @MainActor
    func testDeletedGhostSelectionExpandsEditorWithoutJumpAndMissingPageRestoresCleanly() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proofread-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let origURL = tempDir.appendingPathComponent("ch03.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg", "02.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.25, categoryIndex: 0, translation: "第一页保留")
        _ = try seed.addLabel(pageIndex: 0, x: 0.65, y: 0.65, categoryIndex: 0, translation: "第一页待删")
        _ = try seed.addLabel(pageIndex: 1, x: 0.40, y: 0.40, categoryIndex: 0, translation: "第二页整页台词")
        try seed.saveToFile(path: origURL.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.enterProofreadModeByCloningCurrentDocument())

        // Delete label #2 on page 1 -> click ghost on canvas (`centerCanvas: false`) must expand editor without jumping
        vm.removeLabel(at: 1)
        let deleted = try XCTUnwrap(vm.currentPageDiff?.entries.first(where: { $0.status == .deleted }))
        vm.isEditorExpanded = false
        let tokenBefore = vm.canvasCenterRequest?.token
        vm.selectDeletedReferenceEntry(deleted, centerCanvas: false)
        XCTAssertTrue(vm.isEditorExpanded)
        XCTAssertEqual(vm.canvasCenterRequest?.token, tokenBefore)

        // Delete entire page 2 ("02.jpg") -> missingReferencePages detects it & restoreMissingReferencePage recovers it
        vm.selectPage(1)
        vm.removeSelectedPage()
        XCTAssertEqual(vm.missingReferencePages.map(\.pageName), ["02.jpg"])

        vm.restoreMissingReferencePage(named: "02.jpg")
        XCTAssertTrue(vm.missingReferencePages.isEmpty)
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["01.jpg", "02.jpg"])
        XCTAssertEqual(vm.snapshot.pages[1].labels.first?.translation, "第二页整页台词")
    }

    @MainActor
    func testEnterProofreadModeWithPairFromBlankStateLoadsReferenceAndProofreadCorrectly() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proofread-pair-\(UUID().uuidString)", isDirectory: true)
        let transDir = rootDir.appendingPathComponent("chapter04", isDirectory: true)
        let proofDir = rootDir.appendingPathComponent("proofread_files", isDirectory: true)
        try FileManager.default.createDirectory(at: transDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: proofDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        // Put the image alongside the translation file to verify smart image-dir fallback
        try Data("img".utf8).write(to: transDir.appendingPathComponent("01.jpg"))

        let refURL = transDir.appendingPathComponent("ch04.txt")
        let refSeed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try refSeed.addLabel(pageIndex: 0, x: 0.20, y: 0.20, categoryIndex: 0, translation: "原句未改")
        _ = try refSeed.addLabel(pageIndex: 0, x: 0.60, y: 0.60, categoryIndex: 0, translation: "初翻台词")
        try refSeed.saveToFile(path: refURL.path, format: .lpText)

        let proofURL = proofDir.appendingPathComponent("ch04_校对.txt")
        let proofSeed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try proofSeed.addLabel(pageIndex: 0, x: 0.20, y: 0.20, categoryIndex: 0, translation: "原句未改")
        _ = try proofSeed.addLabel(pageIndex: 0, x: 0.60, y: 0.60, categoryIndex: 0, translation: "润色后的台词")
        try proofSeed.saveToFile(path: proofURL.path, format: .lpText)

        // Start from a completely clean blank startup state
        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertFalse(vm.hasOpenDocumentForProofread)

        // Legacy single-arg path must refuse blank state instead of comparing against an empty document
        XCTAssertFalse(vm.enterProofreadModeWithExistingProofread(proofreadURL: proofURL))
        XCTAssertEqual(vm.reviewMode, .translation)

        // Same-file pair must be rejected
        XCTAssertFalse(vm.enterProofreadModeWithPair(referenceURL: refURL, proofreadURL: refURL))
        XCTAssertEqual(vm.reviewMode, .translation)

        // Explicit pair loads BOTH reference and proofread cleanly
        XCTAssertTrue(vm.enterProofreadModeWithPair(referenceURL: refURL, proofreadURL: proofURL))
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, proofURL.standardizedFileURL)
        XCTAssertEqual(vm.referenceTranslationURL?.standardizedFileURL, refURL.standardizedFileURL)
        XCTAssertEqual(vm.referenceTranslationSnapshot?.pages.first?.labels.count, 2)
        // Images live in transDir while proofURL is in proofDir -> imagesDirectoryURL falls back to transDir
        XCTAssertEqual(
            vm.imagesDirectoryURL?.standardizedFileURL.resolvingSymlinksInPath(),
            transDir.standardizedFileURL.resolvingSymlinksInPath()
        )

        // Verify diff is accurate (1 unchanged, 1 modified; 0 falsely marked as added)
        let entries = try XCTUnwrap(vm.currentPageDiff?.entries)
        XCTAssertEqual(entries.filter { $0.status == .unchanged }.count, 1)
        XCTAssertEqual(entries.filter { $0.status == .modified }.count, 1)
        XCTAssertEqual(entries.filter { $0.status == .added }.count, 0)
        XCTAssertEqual(entries.first(where: { $0.status == .modified })?.referenceText, "初翻台词")
        XCTAssertEqual(entries.first(where: { $0.status == .modified })?.candidateText, "润色后的台词")
    }
}
