import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class RecentInteractionRegressionTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, UserDefaults, String) {
        let suiteName = "com.labelplus.regression.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        return (store, defaults, suiteName)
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

    private func makeSampleMergeFixture(
        rootDir: URL,
        presets: [CategoryPreset]
    ) throws -> (imagesDir: URL, sources: [LoadedTranslationSource], plan: MultiTranslationMergePlan) {
        let imagesDir = rootDir.appendingPathComponent("images", isDirectory: true)
        let sourcesDir = rootDir.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)

        try Data("img1".utf8).write(to: imagesDir.appendingPathComponent("001.jpg"))
        try Data("img2".utf8).write(to: imagesDir.appendingPathComponent("002.jpg"))

        let src1URL = sourcesDir.appendingPathComponent("part1.txt")
        let s1 = try DocumentSession.withPresetsAndPages(
            presets: presets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try s1.addLabel(pageIndex: 0, x: 0.25, y: 0.30, categoryIndex: 0, translation: "第一页合并文本")
        try s1.saveToFile(path: src1URL.path, format: .lpText)

        let src2URL = sourcesDir.appendingPathComponent("part2.txt")
        let s2 = try DocumentSession.withPresetsAndPages(
            presets: presets,
            pageNames: ["002.jpg"],
            defaultFormat: .lpText
        )
        _ = try s2.addLabel(pageIndex: 0, x: 0.60, y: 0.45, categoryIndex: 0, translation: "第二页合并文本")
        try s2.saveToFile(path: src2URL.path, format: .lpText)

        let loaded1 = try MultiTranslationMergeService.loadSource(from: src1URL)
        let loaded2 = try MultiTranslationMergeService.loadSource(from: src2URL)
        let sources = [loaded1, loaded2]
        let plan = MultiTranslationMergeService.buildPlan(
            imagesDirectory: imagesDir,
            sources: sources,
            existingSelections: [:]
        )
        return (imagesDir, sources, plan)
    }

    // MARK: - 1. Merge Saved to Different Directory Reopens Images

    @MainActor
    func testMergeSavedToDifferentDirectoryReopensImages() throws {
        let (store, defaults, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let rootDir = try makeTempDirectory(prefix: "lp-merge-diffdir")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let outputDir = rootDir.appendingPathComponent("output", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let (imagesDir, sources, plan) = try makeSampleMergeFixture(
            rootDir: rootDir,
            presets: store.engineCreationPresets
        )
        let mergedURL = outputDir.appendingPathComponent("chapter_merged.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        try vm.mergeAndSaveForEditing(
            plan: plan,
            destinationURL: mergedURL,
            format: .lpText,
            includeUnmatchedDiskImages: true,
            includeExtraNonDiskPages: false,
            sourceCount: sources.count
        )

        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, mergedURL.standardizedFileURL)
        XCTAssertEqual(vm.imagesDirectoryURL?.standardizedFileURL, imagesDir.standardizedFileURL)
        XCTAssertEqual(
            vm.cachedCurrentImageURL?.standardizedFileURL,
            imagesDir.appendingPathComponent("001.jpg").standardizedFileURL
        )
        XCTAssertEqual(vm.missingPageCountOnDisk, 0)

        // Simulate app restart with a fresh AppSettingsStore backed by the same UserDefaults
        let reloadedStore = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        let reopenedVM = WorkspaceViewModel(settingsStore: reloadedStore)
        reopenedVM.openFile(url: mergedURL, skipUnsavedCheck: true, promptForBackup: false)

        XCTAssertEqual(reopenedVM.imagesDirectoryURL?.standardizedFileURL, imagesDir.standardizedFileURL)
        XCTAssertEqual(
            reopenedVM.cachedCurrentImageURL?.standardizedFileURL,
            imagesDir.appendingPathComponent("001.jpg").standardizedFileURL
        )
        XCTAssertEqual(reopenedVM.missingPageCountOnDisk, 0)

        reopenedVM.selectPage(1)
        XCTAssertEqual(
            reopenedVM.cachedCurrentImageURL?.standardizedFileURL,
            imagesDir.appendingPathComponent("002.jpg").standardizedFileURL
        )
    }

    // MARK: - 2. Merge Save Failure Does Not Replace Current Session

    @MainActor
    func testMergeSaveFailureDoesNotReplaceCurrentSession() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let rootDir = try makeTempDirectory(prefix: "lp-merge-fail")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let existingDir = rootDir.appendingPathComponent("existing", isDirectory: true)
        try FileManager.default.createDirectory(at: existingDir, withIntermediateDirectories: true)
        let existingURL = existingDir.appendingPathComponent("keep_me.txt")
        let existingSession = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["keep.jpg"],
            defaultFormat: .lpText
        )
        _ = try existingSession.addLabel(pageIndex: 0, x: 0.4, y: 0.4, categoryIndex: 0, translation: "原有会话内容")
        try existingSession.saveToFile(path: existingURL.path, format: .lpText)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: existingURL, skipUnsavedCheck: true, promptForBackup: false)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, existingURL.standardizedFileURL)

        let (_, sources, plan) = try makeSampleMergeFixture(
            rootDir: rootDir,
            presets: store.engineCreationPresets
        )
        // Destination points to a non-existent parent directory so saveToFile fails deterministically
        let invalidDest = rootDir
            .appendingPathComponent("nonexistent_parent", isDirectory: true)
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent("out.txt")

        XCTAssertThrowsError(
            try vm.mergeAndSaveForEditing(
                plan: plan,
                destinationURL: invalidDest,
                format: .lpText,
                includeUnmatchedDiskImages: true,
                includeExtraNonDiskPages: false,
                sourceCount: sources.count
            )
        )

        // Existing session, file URL, image directory, and content must remain completely untouched
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, existingURL.standardizedFileURL)
        XCTAssertEqual(vm.imagesDirectoryURL?.standardizedFileURL, existingDir.standardizedFileURL)
        XCTAssertEqual(vm.snapshot.pages.count, 1)
        XCTAssertEqual(vm.snapshot.pages.first?.name, "keep.jpg")
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "原有会话内容")
    }

    // MARK: - 3. Merged Document Is Clean (Not Dirty) After Save

    @MainActor
    func testMergeAndSaveLeavesDocumentCleanNotDirty() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let rootDir = try makeTempDirectory(prefix: "lp-merge-clean")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let (imagesDir, sources, plan) = try makeSampleMergeFixture(
            rootDir: rootDir,
            presets: store.engineCreationPresets
        )
        let mergedURL = imagesDir.appendingPathComponent("merged_clean.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        try vm.mergeAndSaveForEditing(
            plan: plan,
            destinationURL: mergedURL,
            format: .lpText,
            includeUnmatchedDiskImages: true,
            includeExtraNonDiskPages: false,
            sourceCount: sources.count
        )

        XCTAssertFalse(vm.snapshot.isDirty)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, mergedURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mergedURL.path))

        let reloaded = try DocumentSession.fromFile(path: mergedURL.path)
        let snap = reloaded.snapshot()
        XCTAssertEqual(snap.pages.map(\.name), ["001.jpg", "002.jpg"])
        XCTAssertEqual(snap.pages[0].labels.first?.translation, "第一页合并文本")
        XCTAssertEqual(snap.pages[1].labels.first?.translation, "第二页合并文本")
    }

    // MARK: - 4. Merge Blocks Overwriting Read-Only Reference File in Proofread Mode

    @MainActor
    func testMergeBlocksOverwritingReadOnlyReferenceInProofreadMode() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let rootDir = try makeTempDirectory(prefix: "lp-merge-ro-ref")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let origURL = rootDir.appendingPathComponent("original_ref.txt")
        let origSession = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try origSession.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "只读原稿内容")
        try origSession.saveToFile(path: origURL.path, format: .lpText)
        let originalBytes = try Data(contentsOf: origURL)

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.openFile(url: origURL, skipUnsavedCheck: true, promptForBackup: false)
        let proofLPURL = rootDir.appendingPathComponent("original_ref_校对.txt")
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: origSession.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: origURL
            )
        )
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        let proofURL = try XCTUnwrap(vm.currentFileURL)
        XCTAssertEqual(vm.referenceTranslationURL?.standardizedFileURL, origURL.standardizedFileURL)

        let (_, sources, plan) = try makeSampleMergeFixture(
            rootDir: rootDir,
            presets: store.engineCreationPresets
        )

        XCTAssertThrowsError(
            try vm.mergeAndSaveForEditing(
                plan: plan,
                destinationURL: origURL,
                format: .lpText,
                includeUnmatchedDiskImages: true,
                includeExtraNonDiskPages: false,
                sourceCount: sources.count
            )
        )

        // Read-only reference bytes on disk and active proofread session must stay intact
        XCTAssertEqual(try Data(contentsOf: origURL), originalBytes)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, proofURL.standardizedFileURL)
    }

    // MARK: - 5. Proofread Review Stats Exclude Soft-Deleted Labels

    @MainActor
    func testProofreadReviewStatsExcludeSoftDeletedLabels() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let rootDir = try makeTempDirectory(prefix: "lp-review-stats")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "标号一")
        _ = try seed.addLabel(pageIndex: 0, x: 0.5, y: 0.5, categoryIndex: 0, translation: "标号二")
        _ = try seed.addLabel(pageIndex: 0, x: 0.8, y: 0.8, categoryIndex: 0, translation: "标号三")
        _ = try seed.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "第二页唯一标号")
        let lpText = seed.exportLpText()

        let proofURL = rootDir.appendingPathComponent("chapter_校对.txt")
        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: lpText,
                proofreadURL: proofURL,
                referenceURL: nil,
                confirmSwitch: { true }
            )
        )
        XCTAssertTrue(vm.isProofreadSession)

        // Confirm label 0 and label 1, then soft-delete label 1 -> stats must become (1, 2)
        vm.selectPage(0)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.toggleReviewCompletedOnSelectedLabel()
        vm.selectLabel(1, focusEditor: false, centerCanvas: false)
        vm.toggleReviewCompletedOnSelectedLabel()
        vm.removeSelectedLabel()

        let page0 = try XCTUnwrap(vm.snapshot.pages.first)
        XCTAssertEqual(page0.labels.count, 3)
        XCTAssertTrue(page0.labels[1].isDeleted)
        let stats0 = vm.reviewStats(for: page0)
        XCTAssertEqual(stats0.completed, 1)
        XCTAssertEqual(stats0.total, 2)

        // Soft-delete the only label on page 2 -> stats must become (0, 0)
        vm.selectPage(1)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.toggleReviewCompletedOnSelectedLabel()
        vm.removeSelectedLabel()

        let page1 = vm.snapshot.pages[1]
        XCTAssertTrue(page1.labels[0].isDeleted)
        let stats1 = vm.reviewStats(for: page1)
        XCTAssertEqual(stats1.completed, 0)
        XCTAssertEqual(stats1.total, 0)
    }

    // MARK: - 6. One-Shot Focus Ripple Stops After Single Burst

    func testOneShotFocusRippleStopsAfterSingleBurst() throws {
        // Active during Phase 1a (0...burst1Duration)
        let early = try XCTUnwrap(
            SelectedLabelRippleTimeline.sampleOneShot(elapsed: 0.08, colorOpacity: 0.3, pinRadius: 18)
        )
        let mid = try XCTUnwrap(
            SelectedLabelRippleTimeline.sampleOneShot(elapsed: 0.45, colorOpacity: 0.3, pinRadius: 18)
        )
        let end = try XCTUnwrap(
            SelectedLabelRippleTimeline.sampleOneShot(
                elapsed: SelectedLabelRippleTimeline.burst1Duration,
                colorOpacity: 0.3,
                pinRadius: 18
            )
        )
        XCTAssertGreaterThan(mid.scale, early.scale)
        XCTAssertLessThan(mid.opacity, early.opacity)
        XCTAssertEqual(end.opacity, 0.0, accuracy: 0.001)

        // Stopped completely after burst1Duration (no Phase 1b echo, no Phase 2 ambient loop)
        XCTAssertNil(SelectedLabelRippleTimeline.sampleOneShot(elapsed: -0.01, colorOpacity: 0.5, pinRadius: 18))
        XCTAssertNil(
            SelectedLabelRippleTimeline.sampleOneShot(
                elapsed: SelectedLabelRippleTimeline.burst1Duration + 0.01,
                colorOpacity: 0.5,
                pinRadius: 18
            )
        )
        XCTAssertNil(
            SelectedLabelRippleTimeline.sampleOneShot(
                elapsed: SelectedLabelRippleTimeline.burst2Start + 0.10,
                colorOpacity: 0.5,
                pinRadius: 18
            )
        )
        XCTAssertNil(
            SelectedLabelRippleTimeline.sampleOneShot(
                elapsed: SelectedLabelRippleTimeline.ambientStart + 0.15,
                colorOpacity: 0.5,
                pinRadius: 18
            )
        )
        XCTAssertNil(SelectedLabelRippleTimeline.sampleOneShot(elapsed: 12.0, colorOpacity: 0.5, pinRadius: 18))
    }

    // MARK: - 7. Proofread Reference Height Ratio Bounds and Persistence

    @MainActor
    func testProofreadReferenceHeightRatioBoundsAndPersistence() throws {
        let suiteName = "com.labelplus.layout.refheight.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaults(suiteName) }

        let state = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(
            state.proofreadReferenceHeightRatio,
            WorkspaceLayoutState.defaultProofreadReferenceHeightRatio,
            accuracy: 0.0001
        )

        // Lower and upper clamping
        state.proofreadReferenceHeightRatio = 0.02
        XCTAssertEqual(state.proofreadReferenceHeightRatio, 0.16, accuracy: 0.0001)

        state.proofreadReferenceHeightRatio = 0.95
        XCTAssertEqual(state.proofreadReferenceHeightRatio, 0.65, accuracy: 0.0001)

        // Valid assignment persists across WorkspaceLayoutState re-instantiation
        state.proofreadReferenceHeightRatio = 0.44
        let restored = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(restored.proofreadReferenceHeightRatio, 0.44, accuracy: 0.0001)

        // Out-of-range raw value in UserDefaults is clamped on init
        defaults.set(0.99, forKey: "LabelPlus.layout.proofreadReferenceHeightRatio")
        let clampedOnLoad = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(clampedOnLoad.proofreadReferenceHeightRatio, 0.65, accuracy: 0.0001)

        // Reset restores default ratio (0.30) and persists it
        clampedOnLoad.resetToDefaultLayout()
        XCTAssertEqual(
            clampedOnLoad.proofreadReferenceHeightRatio,
            WorkspaceLayoutState.defaultProofreadReferenceHeightRatio,
            accuracy: 0.0001
        )
        let afterReset = WorkspaceLayoutState(userDefaults: defaults)
        XCTAssertEqual(
            afterReset.proofreadReferenceHeightRatio,
            WorkspaceLayoutState.defaultProofreadReferenceHeightRatio,
            accuracy: 0.0001
        )
    }

    // MARK: - 8. Undo Confirmation Restores Target Selection Under Unreviewed Filter

    @MainActor
    func testUndoConfirmationRestoresTargetSelectionAndCanvasCenterUnderUnreviewedFilter() throws {
        let (store, _, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = try makeTempDirectory(prefix: "lp-undo-confirm")
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.15, y: 0.25, categoryIndex: 0, translation: "第一页第一句")
        _ = try seed.addLabel(pageIndex: 0, x: 0.75, y: 0.65, categoryIndex: 0, translation: "第一页第二句")
        _ = try seed.addLabel(pageIndex: 1, x: 0.40, y: 0.50, categoryIndex: 0, translation: "第二页第一句")

        let vm = WorkspaceViewModel(settingsStore: store)
        let proofLPURL = dir.appendingPathComponent("chapter_校对.txt")
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: proofLPURL,
                referenceURL: nil
            )
        )
        vm.reviewFilter = .unreviewed
        vm.selectPage(0)
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)

        let p0L0ID = try XCTUnwrap(vm.snapshot.pages[0].labels.first?.runtimeId)
        let p0L1ID = vm.snapshot.pages[0].labels[1].runtimeId
        let p1L0ID = vm.snapshot.pages[1].labels[0].runtimeId

        // 1. Same-page confirm & jump under `.unreviewed`: jumps from label 0 -> label 1
        vm.confirmAndJumpToNextUnreviewed()
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 1)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p0L1ID)
        XCTAssertEqual(vm.proofreadTableRows(for: vm.snapshot.pages[0]).map(\.proofreadRuntimeId), [p0L1ID])

        // Immediately pressing ⌘Z undoes label 0's confirmation AND jumps selection + canvas back to label 0
        vm.undo()
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p0L0ID)
        XCTAssertFalse(vm.snapshot.pages[0].labels[0].proofreadConfirmed)
        XCTAssertEqual(vm.proofreadTableRows(for: vm.snapshot.pages[0]).map(\.proofreadRuntimeId), [p0L0ID, p0L1ID])
        let samePageCenter = try XCTUnwrap(vm.canvasCenterRequest)
        XCTAssertEqual(samePageCenter.x, 0.15, accuracy: 0.0001)
        XCTAssertEqual(samePageCenter.y, 0.25, accuracy: 0.0001)

        // 2. Cross-page confirm & jump: confirm label 0, then confirm label 1 -> jumps to page 1 label 0
        vm.confirmAndJumpToNextUnreviewed() // confirms p0L0 -> moves to p0L1
        vm.confirmAndJumpToNextUnreviewed() // confirms p0L1 -> moves to p1L0
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p1L0ID)

        // Pressing ⌘Z switches back to page 0, selects p0L1, and centers canvas on p0L1
        vm.undo()
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 1)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p0L1ID)
        XCTAssertFalse(vm.snapshot.pages[0].labels[1].proofreadConfirmed)
        let crossPageCenter = try XCTUnwrap(vm.canvasCenterRequest)
        XCTAssertEqual(crossPageCenter.x, 0.75, accuracy: 0.0001)
        XCTAssertEqual(crossPageCenter.y, 0.65, accuracy: 0.0001)

        // 3. Batch confirmAll -> undo with multiple labels does NOT jump away from current selection
        vm.undo() // undo p0L0 too so both labels on page 0 are unconfirmed
        vm.selectLabel(1, focusEditor: false, centerCanvas: false)
        vm.markCurrentPageReviewCompleted()
        vm.undo()
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 1)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p0L1ID)

        // 4. Batch confirmAll when ONLY 1 unconfirmed label remains on the page -> undo still does NOT jump away
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.toggleReviewCompletedOnSelectedLabel() // p0L0 confirmed; only p0L1 remains unconfirmed on page 0
        vm.selectLabel(0, focusEditor: false, centerCanvas: false)
        vm.markCurrentPageReviewCompleted() // confirms only p0L1
        XCTAssertTrue(vm.snapshot.pages[0].labels[1].proofreadConfirmed)
        vm.undo()
        XCTAssertFalse(vm.snapshot.pages[0].labels[1].proofreadConfirmed)
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p0L0ID)

        // 5. Batch confirmAllPages when ONLY 1 unconfirmed label remains in the entire project -> undo does NOT jump
        vm.selectLabel(1, focusEditor: false, centerCanvas: false)
        vm.toggleReviewCompletedOnSelectedLabel() // now only p1L0 is unconfirmed in whole project
        vm.selectPage(0, selectingLabel: 0)
        vm.markAllProjectReviewCompleted()
        XCTAssertTrue(vm.snapshot.pages[1].labels[0].proofreadConfirmed)
        vm.undo()
        XCTAssertFalse(vm.snapshot.pages[1].labels[0].proofreadConfirmed)
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p0L0ID)

        // 6. Redo re-confirming the currently selected label under `.unreviewed` advances to the next unreviewed label
        vm.selectLabel(1, focusEditor: false, centerCanvas: false)
        vm.undo() // unconfirm p0L1 (p0L1 is now unconfirmed; p1L0 is also unconfirmed)
        XCTAssertEqual(vm.selectedPageIndex, 0)
        XCTAssertEqual(vm.selectedLabelIndex, 1)
        XCTAssertFalse(vm.snapshot.pages[0].labels[1].proofreadConfirmed)

        vm.redo() // re-confirms p0L1 -> should advance across pages to p1L0 under `.unreviewed`
        XCTAssertTrue(vm.snapshot.pages[0].labels[1].proofreadConfirmed)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertEqual(vm.currentLabel?.runtimeId, p1L0ID)

        // 7. Standard session rejects session-backed proofread diff calls & negative page index throws
        let stdSession = DocumentSession()
        XCTAssertThrowsError(try ProofreadTableBuilder.buildV2ProjectDiff(session: stdSession))
        XCTAssertThrowsError(try ProofreadTableBuilder.buildV2PageDiff(session: stdSession, pageIndex: 0))
        XCTAssertThrowsError(try ProofreadTableBuilder.buildV2PageDiff(session: vm.session, pageIndex: -1))
    }
}
