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

    /// Writes a legacy `.review.json` fixture directly to disk to test read-only migration compatibility.
    private func writeLegacyReviewProgressFixture(
        snapshot: ProjectSnapshot,
        completedRuntimeIDs: Set<UInt64>,
        proofreadFileURL: URL,
        referenceFileURL: URL?
    ) throws {
        func fnv1a(_ text: String) -> String {
            let normalized = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var hash: UInt64 = 14695981039346656037
            for byte in normalized.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            return String(format: "%016llx", hash)
        }

        var completedByPage: [String: [CompletedLabelFingerprint]] = [:]
        for page in snapshot.pages {
            let fps = page.labels.enumerated().compactMap { idx, lbl -> CompletedLabelFingerprint? in
                guard completedRuntimeIDs.contains(lbl.runtimeId) else { return nil }
                let normalized = lbl.effectiveText
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return CompletedLabelFingerprint(
                    labelIndex: idx,
                    x: lbl.x,
                    y: lbl.y,
                    textHash: fnv1a(lbl.effectiveText),
                    textLength: normalized.count
                )
            }
            if !fps.isEmpty {
                completedByPage[page.name] = fps
            }
        }

        let payload = PersistedReviewProgress(
            version: 1,
            referenceFilePath: referenceFileURL?.standardizedFileURL.path,
            updatedAt: Date().timeIntervalSince1970,
            completedByPage: completedByPage
        )
        let dir = ReviewProgressStore.progressDirectory(for: proofreadFileURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(payload)
        try data.write(to: ReviewProgressStore.progressFileURL(for: proofreadFileURL), options: .atomic)
    }

    @MainActor
    func testCreateProofreadProjectMaterializesOnDiskAndIsolatesReferenceAndBackups() throws {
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

        let proofLPURL = ReviewProgressStore.suggestedProofreadCopyURL(for: origURL)
        XCTAssertEqual(proofLPURL.lastPathComponent, "第01话_校对.txt")
        let entered = vm.createProofreadProject(
            lpText: seed.exportLpText(),
            proofreadURL: proofLPURL,
            referenceURL: origURL
        )
        XCTAssertTrue(entered)
        XCTAssertTrue(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)

        let projectURL = try XCTUnwrap(vm.currentFileURL)
        XCTAssertEqual(projectURL.lastPathComponent, "第01话_校对.proofread.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: proofLPURL.path))
        XCTAssertEqual(vm.referenceTranslationURL?.standardizedFileURL, origURL.standardizedFileURL)

        // Attempting to overwrite the read-only reference translation file must be blocked
        XCTAssertFalse(vm.saveDocument(to: origURL, format: .lpText))
        XCTAssertNotNil(vm.lastErrorMessage)

        // Editing proofread project + triggering backup must ONLY touch project backup bucket
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("校对润色后的第一句")
        let bakURL = try XCTUnwrap(vm.performBackupNow(force: true))
        XCTAssertTrue(bakURL.path.contains(BackupManager.sourceBucketName(for: projectURL)))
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
        let proofLPURL = tempDir.appendingPathComponent("ch02_校对.txt")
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
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: origURL
            )
        )
        let projectURL = try XCTUnwrap(vm.currentFileURL)

        // Modify #1 ("原句A" -> "校对A") and soft-delete #2 ("待删原句B")
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.updateSelectedTranslation("校对A")
        vm.removeLabel(at: 1)

        // Diff must keep #3 ("原句C", raw index 2) aligned & unchanged while flagging #2 as deleted
        let pageDiff = try XCTUnwrap(vm.currentPageDiff)
        XCTAssertEqual(pageDiff.modifiedCount, 1)
        XCTAssertEqual(pageDiff.unchangedCount, 1)
        XCTAssertEqual(pageDiff.deletedCount, 1)

        // Confirm & jump to next unreviewed (`⌘↩`) marks #0 done and jumps to #2 ("原句C")
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        let firstID = try XCTUnwrap(vm.currentLabel?.runtimeId)
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: firstID))
        XCTAssertEqual(vm.selectedLabelIndex, 2)

        // Switch ② -> ③ (hidden reference column): hides dual UI, editing auto-completes edited label
        vm.switchProofreadViewToSingleColumn()
        XCTAssertEqual(vm.reviewMode, .proofreadSingleHidden)
        XCTAssertFalse(vm.reviewMode.showsDualReviewUI)
        let secondID = try XCTUnwrap(vm.currentLabel?.runtimeId)
        vm.updateSelectedTranslation("在单栏精修的C")
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: secondID))

        // Resume ③ -> ②: continues existing progress seamlessly (both firstID and secondID stay completed)
        vm.resumeDualProofreadMode()
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: firstID))
        XCTAssertTrue(vm.isLabelReviewCompleted(runtimeID: secondID))

        // Restore soft-deleted reference label ("待删原句B") and verify undo works cleanly
        let deletedEntry = try XCTUnwrap(vm.currentPageDiff?.entries.first(where: { $0.status == .deleted }))
        vm.restoreDeletedReferenceLabel(deletedEntry)
        XCTAssertEqual(vm.currentPageDiff?.deletedCount, 0)
        vm.undo()
        XCTAssertEqual(vm.currentPageDiff?.deletedCount, 1)

        // Revert modified candidate #0 back to original reference text ("原句A")
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.revertSelectedLabelToReference()
        XCTAssertEqual(vm.currentLabel?.effectiveText, "原句A")
        XCTAssertEqual(vm.diffEntry(forCandidateLabelIndex: 0)?.status, .unchanged)

        // Save v2 proofread project and verify confirmation progress reloads in a fresh ViewModel
        // (Reverting #0 clears its confirmation via engine SetText, leaving #2 confirmed)
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
        let freshVM = WorkspaceViewModel(settingsStore: store)
        freshVM.openFile(url: projectURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(freshVM.isProofreadSession)
        XCTAssertEqual(freshVM.reviewCompletionStats.completed, 1)
        XCTAssertFalse(freshVM.snapshot.pages[0].labels[0].proofreadConfirmed)
        XCTAssertTrue(freshVM.snapshot.pages[0].labels[2].proofreadConfirmed)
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
    func testLegacyProgressFingerprintRejectsOppositeCornerEmptyOrShortFalseMatchesAndPeeksSavedReference() throws {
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

        // Write a legacy .review.json where all 3 labels were marked completed
        let snap1 = s1.snapshot()
        let allIDs = Set(snap1.pages[0].labels.map(\.runtimeId))
        try writeLegacyReviewProgressFixture(
            snapshot: snap1,
            completedRuntimeIDs: allIDs,
            proofreadFileURL: proofURL,
            referenceFileURL: origURL
        )

        // Peek saved reference URL for auto-fill in EnterProofreadSheet
        XCTAssertEqual(
            ReviewProgressStore.peekSavedReferenceURL(for: proofURL)?.standardizedFileURL,
            origURL.standardizedFileURL
        )

        // Build a modified proofread snapshot where original (0.1,0.1) empty & (0.2,0.2) "嗯" were deleted,
        // and unrelated empty / "嗯" labels exist at the opposite corner, while the distinctive sentence moved slightly.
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
        XCTAssertFalse(restored.completedIDs.contains(s2Labels[0].runtimeId))
        XCTAssertFalse(restored.completedIDs.contains(s2Labels[1].runtimeId))
        XCTAssertTrue(restored.completedIDs.contains(s2Labels[2].runtimeId))
    }

    @MainActor
    func testDeletedGhostSelectionExpandsEditorWithoutJump() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proofread-ghost-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let origURL = tempDir.appendingPathComponent("ch03.txt")
        let proofLPURL = tempDir.appendingPathComponent("ch03_校对.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.25, categoryIndex: 0, translation: "第一页保留")
        _ = try seed.addLabel(pageIndex: 0, x: 0.65, y: 0.65, categoryIndex: 0, translation: "第一页待删")
        try seed.saveToFile(path: origURL.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: origURL
            )
        )

        // Delete label #2 on page 1 -> click ghost on canvas (`centerCanvas: false`) must expand editor without jumping
        vm.removeLabel(at: 1)
        let deleted = try XCTUnwrap(vm.currentPageDiff?.entries.first(where: { $0.status == .deleted }))
        vm.isEditorExpanded = false
        let tokenBefore = vm.canvasCenterRequest?.token
        vm.selectDeletedReferenceEntry(deleted, centerCanvas: false)
        XCTAssertTrue(vm.isEditorExpanded)
        XCTAssertEqual(vm.selectedLabelIndex, 1)
        XCTAssertEqual(vm.canvasCenterRequest?.token, tokenBefore)
    }

    @MainActor
    func testMigrateDualTextPairFromBlankStateMatchesByDistanceAndSimilarityWithImageFallback() throws {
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
        let projectURL = proofDir.appendingPathComponent("ch04_校对.proofread.json")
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

        // Same-file pair must be rejected
        XCTAssertFalse(
            vm.upgradeLegacyDualFileToV2ProofreadProject(
                referenceURL: refURL,
                proofreadURL: refURL,
                projectURL: projectURL
            )
        )
        XCTAssertEqual(vm.reviewMode, .translation)

        // Migrating dual .txt pair creates a v2 .proofread.json project with matched diffs
        XCTAssertTrue(
            vm.upgradeLegacyDualFileToV2ProofreadProject(
                referenceURL: refURL,
                proofreadURL: proofURL,
                projectURL: projectURL
            )
        )
        XCTAssertTrue(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, projectURL.standardizedFileURL)
        XCTAssertEqual(vm.referenceTranslationURL?.standardizedFileURL, refURL.standardizedFileURL)
        // Images live in transDir while projectURL is in proofDir -> imagesDirectoryURL falls back to transDir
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

extension DualFileProofreadTests {
    @MainActor
    private func withProjectFixture(_ body: (WorkspaceViewModel, URL, URL, String) throws -> Void) throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("chapter.txt")
        let destination = dir.appendingPathComponent("review.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets, pageNames: ["001.jpg"], defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.25, categoryIndex: 0, translation: "原文一")
        _ = try seed.addLabel(pageIndex: 0, x: 0.75, y: 0.75, categoryIndex: 0, translation: "原文二")
        try seed.saveToFile(path: source.path, format: .lpText)
        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: source, skipUnsavedCheck: true, promptForBackup: false)
        try body(vm, source, destination, seed.exportLpText())
    }

    @MainActor
    func testCancelProjectSwitchBeforeWritingEitherFile() throws {
        try withProjectFixture { vm, source, destination, lp in
            vm.updateSelectedTranslation("未保存")
            let other = source.deletingLastPathComponent().appendingPathComponent("other.txt")
            try lp.write(to: other, atomically: true, encoding: .utf8)
            var asked = false
            XCTAssertFalse(vm.createProofreadProject(lpText: lp, proofreadURL: destination, referenceURL: other) {
                asked = true
                return false
            })
            XCTAssertTrue(asked)
            XCTAssertEqual(vm.currentFileURL, source)
            XCTAssertEqual(vm.currentLabel?.effectiveText, "未保存")
            XCTAssertTrue(vm.snapshot.isDirty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.deletingPathExtension().appendingPathExtension("proofread.json").path))
        }
    }

    @MainActor
    func testProjectCreationProtectsSourceAndExistingLP() throws {
        try withProjectFixture { vm, source, destination, lp in
            let original = try Data(contentsOf: source)
            XCTAssertFalse(vm.createProofreadProject(lpText: lp, proofreadURL: source, referenceURL: source))
            XCTAssertEqual(try Data(contentsOf: source), original)
            try "人工校对".write(to: destination, atomically: true, encoding: .utf8)
            XCTAssertFalse(vm.createProofreadProject(lpText: lp, proofreadURL: destination, referenceURL: source))
            XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "人工校对")
            XCTAssertEqual(vm.currentFileURL, source)
        }
    }

    @MainActor
    func testProjectExportIsIndependentOfSaveAndBackup() throws {
        try withProjectFixture { vm, source, destination, lp in
            XCTAssertTrue(vm.createProofreadProject(lpText: lp, proofreadURL: destination, referenceURL: source))
            let project = try XCTUnwrap(vm.currentFileURL)
            let original = try Data(contentsOf: project)
            let paired = try Data(contentsOf: destination)
            vm.updateSelectedTranslation("新校对")
            XCTAssertFalse(vm.saveDocumentAs(format: .lpText, useExportTemplate: false))
            XCTAssertFalse(vm.saveDocumentAs(format: .meoJson))
            XCTAssertFalse(vm.exportProofreadLP(to: destination))
            XCTAssertFalse(vm.exportProofreadLP(to: source))
            let copy = source.deletingLastPathComponent().appendingPathComponent("copy.txt")
            XCTAssertFalse(vm.saveDocument(to: copy, format: .lpText))
            XCTAssertTrue(vm.exportProofreadLP(to: copy))
            XCTAssertEqual(try Data(contentsOf: copy).prefix(3), Data([0xef, 0xbb, 0xbf]))
            XCTAssertTrue(try String(contentsOf: copy, encoding: .utf8).contains("新校对"))
            XCTAssertEqual(try Data(contentsOf: project), original)
            XCTAssertEqual(try Data(contentsOf: destination), paired)
            XCTAssertEqual(vm.currentFileURL, project)
            XCTAssertTrue(vm.snapshot.isDirty)
            // P1: Proofread project now creates paired atomic backups (.proofread.json.bak + .txt.bak) without clearing dirty state
            let backupJson = try XCTUnwrap(vm.performBackupNow(force: true))
            XCTAssertTrue(backupJson.lastPathComponent.hasSuffix(BackupManager.proofreadBackupJsonSuffix))
            let backupBase = String(backupJson.lastPathComponent.dropLast(BackupManager.proofreadBackupJsonSuffix.count))
            let backupLp = backupJson.deletingLastPathComponent().appendingPathComponent("\(backupBase)\(BackupManager.proofreadBackupLpSuffix)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: backupLp.path))
            XCTAssertTrue(vm.snapshot.isDirty)
            XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
            XCTAssertFalse(vm.snapshot.isDirty)
            XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: copy))
            XCTAssertNotEqual(try Data(contentsOf: project), original)
        }
    }

    @MainActor
    func testDeletedLabelIsReadOnlyAndHiddenFromHitTestingAndExport() throws {
        try withProjectFixture { vm, source, destination, lp in
            XCTAssertTrue(vm.createProofreadProject(lpText: lp, proofreadURL: destination, referenceURL: source))
            vm.removeLabel(at: 0)
            let labels = try XCTUnwrap(vm.currentPage?.labels)
            XCTAssertTrue(labels[0].isDeleted)
            vm.updateSelectedTranslation("无效修改")
            XCTAssertEqual(vm.currentLabel?.effectiveText, "原文一")
            let metrics = CanvasLayoutMetrics(scaledSize: CGSize(width: 200, height: 200), documentSize: CGSize(width: 200, height: 200), imageOrigin: .zero)
            XCTAssertNil(CanvasViewportMath.hitTestLabelIndex(atDocumentPoint: CGPoint(x: 50, y: 50), labels: labels, metrics: metrics, effectivePinRadius: 8))
            XCTAssertEqual(CanvasViewportMath.hitTestLabelIndex(atDocumentPoint: CGPoint(x: 150, y: 150), labels: labels, metrics: metrics, effectivePinRadius: 8), 1)
            XCTAssertEqual(SearchReplaceService.findAllMatches(in: vm.snapshot, query: "原文").matches.map(\.labelIndex), [1])
            XCTAssertFalse(vm.currentLpText().contains("原文一"))
            vm.restoreLabel(at: 0)
            XCTAssertTrue(vm.currentLpText().contains("原文一"))
            vm.undo()
            XCTAssertTrue(vm.currentLabel?.isDeleted == true)
            vm.redo()
            XCTAssertTrue(vm.currentLabel?.isDeleted == false)
        }
    }

    @MainActor
    func testSaveCheckpointDivergenceAndPartialWriteRecovery() throws {
        try withProjectFixture { vm, source, destination, lp in
            XCTAssertTrue(vm.createProofreadProject(lpText: lp, proofreadURL: destination, referenceURL: source))
            vm.updateSelectedTranslation("保存点")
            XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
            vm.undo()
            vm.updateSelectedTranslation("新分支")
            XCTAssertTrue(vm.snapshot.isDirty)
            XCTAssertFalse(vm.snapshot.canRedo)
            try FileManager.default.removeItem(at: destination)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            XCTAssertFalse(vm.saveDocument(bypassFormatCheck: true))
            XCTAssertTrue(vm.snapshot.isDirty)
            let project = try XCTUnwrap(vm.currentFileURL)
            XCTAssertTrue(try String(contentsOf: project, encoding: .utf8).contains("新分支"))
            try FileManager.default.removeItem(at: destination)
            XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
            XCTAssertFalse(vm.snapshot.isDirty)
            XCTAssertTrue(try String(contentsOf: destination, encoding: .utf8).contains("新分支"))
        }
    }

    @MainActor
    func testNoncanonicalProjectDoesNotReplaceWorkspace() throws {
        try withProjectFixture { vm, source, destination, lp in
            _ = try DocumentSession.createProofreadFromLpText(lp: lp, proofreadPath: destination.path, presets: [], overwrite: false)
            let ambiguous = source.deletingPathExtension().appendingPathExtension("json")
            try FileManager.default.copyItem(at: destination.deletingPathExtension().appendingPathExtension("proofread.json"), to: ambiguous)
            vm.openFile(url: ambiguous, skipUnsavedCheck: true, promptForBackup: false)
            XCTAssertEqual(vm.currentFileURL, source)
            XCTAssertFalse(vm.isProofreadSession)
            XCTAssertNotNil(vm.lastErrorMessage)
        }
    }

    @MainActor
    func testV2ProofreadTableDeletionSequentialNumberingReorderAndRestore() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appendingPathComponent("chapter.txt")
        let destination = dir.appendingPathComponent("chapter_校对.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        for i in 1...20 {
            let x = 0.05 + Double((i - 1) % 5) * 0.2
            let y = 0.1 + Double((i - 1) / 5) * 0.2
            _ = try seed.addLabel(
                pageIndex: 0,
                x: x,
                y: y,
                categoryIndex: UInt32(i % 2 == 0 ? 1 : 0),
                translation: "第\(i)句"
            )
        }
        try seed.saveToFile(path: source.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: source, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: destination, referenceURL: source))
        XCTAssertTrue(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)

        // Delete label #15 (raw index 14)
        vm.removeLabel(at: 14)

        let page = try XCTUnwrap(vm.currentPage)
        let rows = vm.proofreadTableRows(for: page)
        XCTAssertEqual(rows.count, 20)
        XCTAssertEqual(Set(rows.map(\.id)).count, 20)

        // 1..14 align 1:1
        for i in 0..<14 {
            XCTAssertFalse(rows[i].isDeleted)
            XCTAssertEqual(rows[i].translationNumber, i + 1)
            XCTAssertEqual(rows[i].proofreadDisplayNumber, i + 1)
        }
        // #15 is deleted: translation keeps #15, proofread cell is blank
        XCTAssertTrue(rows[14].isDeleted)
        XCTAssertEqual(rows[14].translationNumber, 15)
        XCTAssertNil(rows[14].proofreadDisplayNumber)
        XCTAssertNil(rows[14].proofreadText)

        // #16..#20 remain visible with sequential proofread numbers 15..19
        for i in 15..<20 {
            XCTAssertFalse(rows[i].isDeleted)
            XCTAssertEqual(rows[i].translationNumber, i + 1)
            XCTAssertEqual(rows[i].proofreadDisplayNumber, i)
        }

        // Active-only review stats count 19 active labels
        XCTAssertEqual(vm.currentPageReviewStats.total, 19)
        let row16Runtime = try XCTUnwrap(rows[15].proofreadRuntimeId)
        vm.toggleReviewCompleted(runtimeID: row16Runtime)
        XCTAssertEqual(vm.currentPageReviewStats.completed, 1)

        // Reorder display #15 (raw index 15) up by 1 skips soft-deleted slot #14 and lands before display #14
        vm.moveLabelByActiveStep(from: 15, delta: -1)
        let pageAfterMove = try XCTUnwrap(vm.currentPage)
        let rowsAfterMove = vm.proofreadTableRows(for: pageAfterMove)
        XCTAssertEqual(rowsAfterMove[13].translationNumber, 16)
        XCTAssertEqual(rowsAfterMove[13].proofreadDisplayNumber, 14)
        XCTAssertEqual(rowsAfterMove[14].translationNumber, 14)
        XCTAssertEqual(rowsAfterMove[14].proofreadDisplayNumber, 15)

        // Category change updates group bucketing cleanly
        let movedRawIdx = try XCTUnwrap(rowsAfterMove[13].proofreadRawIndex)
        vm.updateLabelCategory(labelIndex: movedRawIdx, categoryIndex: 0)
        let pageAfterCat = try XCTUnwrap(vm.currentPage)
        XCTAssertEqual(vm.proofreadTableRows(for: pageAfterCat)[13].groupCategoryIndex, 0)

        // Restore deleted #15 brings active count back to 20
        let deletedRow = try XCTUnwrap(vm.proofreadTableRows(for: pageAfterCat).first(where: \.isDeleted))
        vm.restoreProofreadRow(deletedRow)
        let pageAfterRestore = try XCTUnwrap(vm.currentPage)
        XCTAssertEqual(vm.proofreadTableRows(for: pageAfterRestore).filter { !$0.isDeleted }.count, 20)
        XCTAssertEqual(vm.currentPageReviewStats.total, 20)
    }

    @MainActor
    func testV2ProofreadBatchReplaceFormatFixAndScriptConversionWithSingleStepUndo() async throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        store.selectedTranslationAPI = .systemLocal

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-v2-batch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appendingPathComponent("chapter.txt")
        let destination = dir.appendingPathComponent("chapter_校对.txt")
        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "foo...简体")
        _ = try seed.addLabel(pageIndex: 0, x: 0.5, y: 0.5, categoryIndex: 0, translation: "foo...简体测试")
        _ = try seed.addLabel(pageIndex: 0, x: 0.8, y: 0.8, categoryIndex: 0, translation: "foo\n\n语言转换")
        try seed.saveToFile(path: source.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: source, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: destination, referenceURL: source))
        XCTAssertTrue(vm.isProofreadSession)

        // Capabilities unlock batch rewrite in v2 proofread sessions
        XCTAssertTrue(vm.capabilities.canRunBatchReplaceAll)
        XCTAssertTrue(vm.capabilities.canRunBatchFormatFix)
        XCTAssertTrue(vm.capabilities.canConvertScript)

        // Soft-delete label #0; all batch operations must leave it untouched
        vm.removeLabel(at: 0)
        XCTAssertTrue(vm.snapshot.pages[0].labels[0].isDeleted)

        // 1. Batch Search & Replace All + single-step undo/redo
        vm.searchQuery = "foo"
        vm.replaceQuery = "bar"
        vm.replaceAllSearchMatches()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].effectiveText, "foo...简体")
        XCTAssertTrue(vm.snapshot.pages[0].labels[0].isDeleted)
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar...简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n\n语言转换")

        vm.undo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "foo...简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "foo\n\n语言转换")
        vm.redo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar...简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n\n语言转换")

        // 2. Format Checker Fix All + single-step undo
        vm.fixAllFormatIssues()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].effectiveText, "foo...简体")
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar…简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n语言转换")

        vm.undo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar...简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n\n语言转换")
        vm.redo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar…简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n语言转换")

        // 3. Local ICU Traditional conversion + single-step undo
        await vm.convertAllTranslations(direction: .toTraditional)
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].effectiveText, "foo...简体")
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar…簡體測試")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n語言轉換")

        vm.undo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].effectiveText, "bar…简体测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[2].effectiveText, "bar\n语言转换")
    }

    @MainActor
    func testUpgradeLegacyDualFileWithReviewProgressToV2ProofreadProject() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-v2-upgrade-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let refURL = dir.appendingPathComponent("ch05.txt")
        let proofURL = dir.appendingPathComponent("ch05_校对.txt")
        let projectURL = dir.appendingPathComponent("ch05_校对.proofread.json")

        let refSeed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try refSeed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "原文A")
        _ = try refSeed.addLabel(pageIndex: 0, x: 0.5, y: 0.5, categoryIndex: 0, translation: "待删原文B")
        _ = try refSeed.addLabel(pageIndex: 0, x: 0.7, y: 0.7, categoryIndex: 0, translation: "保留原文C")
        _ = try refSeed.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "第二页原文")
        try refSeed.saveToFile(path: refURL.path, format: .lpText)

        let proofSeed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try proofSeed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "校对润色A")
        _ = try proofSeed.addLabel(pageIndex: 0, x: 0.7, y: 0.7, categoryIndex: 0, translation: "保留原文C")
        _ = try proofSeed.addLabel(pageIndex: 0, x: 0.88, y: 0.88, categoryIndex: 1, translation: "校对新增D")
        _ = try proofSeed.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "第二页原文")
        try proofSeed.saveToFile(path: proofURL.path, format: .lpText)

        // Write legacy .review.json progress marking #0 ("校对润色A") and #2 ("校对新增D") as confirmed
        let proofSnap = proofSeed.snapshot()
        let completedIDs: Set<UInt64> = [
            proofSnap.pages[0].labels[0].runtimeId,
            proofSnap.pages[0].labels[2].runtimeId
        ]
        try writeLegacyReviewProgressFixture(
            snapshot: proofSnap,
            completedRuntimeIDs: completedIDs,
            proofreadFileURL: proofURL,
            referenceFileURL: refURL
        )

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(
            vm.upgradeLegacyDualFileToV2ProofreadProject(
                referenceURL: refURL,
                proofreadURL: proofURL,
                projectURL: projectURL
            )
        )
        XCTAssertTrue(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, projectURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectURL.path))

        let page0Labels = vm.snapshot.pages[0].labels
        XCTAssertEqual(page0Labels.count, 4)

        let modified = try XCTUnwrap(page0Labels.first(where: { $0.originText == "原文A" }))
        XCTAssertEqual(modified.effectiveText, "校对润色A")
        XCTAssertFalse(modified.isDeleted)
        XCTAssertTrue(modified.proofreadConfirmed)

        let deleted = try XCTUnwrap(page0Labels.first(where: { $0.originText == "待删原文B" }))
        XCTAssertTrue(deleted.isDeleted)

        let unchanged = try XCTUnwrap(page0Labels.first(where: { $0.originText == "保留原文C" }))
        XCTAssertEqual(unchanged.effectiveText, "保留原文C")
        XCTAssertFalse(unchanged.isDeleted)
        XCTAssertFalse(unchanged.proofreadConfirmed)

        let added = try XCTUnwrap(page0Labels.first(where: { $0.layer == .proofread && $0.originIndex == nil }))
        XCTAssertEqual(added.effectiveText, "校对新增D")
        XCTAssertFalse(added.isDeleted)
        XCTAssertTrue(added.proofreadConfirmed)

        XCTAssertEqual(vm.currentPageReviewStats.total, 3)
        XCTAssertEqual(vm.currentPageReviewStats.completed, 2)

        // Reloading the saved .proofread.json in a fresh ViewModel preserves everything
        let freshVM = WorkspaceViewModel(settingsStore: store)
        freshVM.openFile(url: projectURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(freshVM.isProofreadSession)
        XCTAssertEqual(freshVM.snapshot.pages[0].labels.count, 4)
        XCTAssertEqual(freshVM.currentPageReviewStats.total, 3)
        XCTAssertEqual(freshVM.currentPageReviewStats.completed, 2)
    }

    @MainActor
    func testDetectCompanionProofreadProjectMatchesBoundAndSameStemWhileIgnoringReference() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-v2-detect-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let refURL = dir.appendingPathComponent("raw_translation.txt")
        let customCompanionURL = dir.appendingPathComponent("custom_export.txt")
        let customProjectURL = dir.appendingPathComponent("custom_project.proofread.json")

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.25, categoryIndex: 0, translation: "测试句子")
        try seed.saveToFile(path: refURL.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: refURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: customCompanionURL,
                projectURL: customProjectURL,
                referenceURL: refURL
            )
        )

        // Bound custom companion .txt resolves to custom_project.proofread.json
        XCTAssertEqual(
            WorkspaceViewModel.detectCompanionProofreadProject(forTextURL: customCompanionURL)?.standardizedFileURL.resolvingSymlinksInPath(),
            customProjectURL.standardizedFileURL.resolvingSymlinksInPath()
        )
        // Read-only reference .txt is strictly ignored
        XCTAssertNil(WorkspaceViewModel.detectCompanionProofreadProject(forTextURL: refURL))

        // Unbound same-stem .txt + .proofread.json falls back cleanly
        let sameStemTxt = dir.appendingPathComponent("episode09.txt")
        let sameStemProj = dir.appendingPathComponent("episode09.proofread.json")
        _ = try DocumentSession.createProofreadFromLpText(
            lp: seed.exportLpText(),
            proofreadPath: sameStemTxt.path,
            presets: store.engineCreationPresets,
            overwrite: false
        )
        XCTAssertEqual(
            WorkspaceViewModel.detectCompanionProofreadProject(forTextURL: sameStemTxt)?.standardizedFileURL.resolvingSymlinksInPath(),
            sameStemProj.standardizedFileURL.resolvingSymlinksInPath()
        )

        // Unrelated .txt returns nil
        let unrelatedTxt = dir.appendingPathComponent("other.txt")
        try seed.saveToFile(path: unrelatedTxt.path, format: .lpText)
        XCTAssertNil(WorkspaceViewModel.detectCompanionProofreadProject(forTextURL: unrelatedTxt))
    }
}
