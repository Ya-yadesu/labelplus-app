import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class PriorityFeaturesTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.priority.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "priority_settings",
            persistDebounceInterval: 0
        )
        return (store, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Item 2a: Proofread Paired Auto-Backup & Recovery

    @MainActor
    func testProofreadPairedBackupDetectionAndJsonOnlyRecoveryRebuildsLP() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-pair-bak-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.35, categoryIndex: 0, translation: "初翻内容")
        let lpText = seed.exportLpText()

        let proofLP = dir.appendingPathComponent("ch01_校对.txt")
        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.createProofreadProject(lpText: lpText, proofreadURL: proofLP, referenceURL: nil))
        let projectURL = try XCTUnwrap(vm.currentFileURL)
        XCTAssertTrue(vm.capabilities.canAutoBackup)

        // Make an unsaved edit and back up in the future so mtime > project file
        vm.updateSelectedTranslation("备份中的校对稿")
        XCTAssertTrue(vm.snapshot.isDirty)
        let futureDate = Date().addingTimeInterval(10)
        let pair = try BackupManager.createProofreadBackupPair(
            session: vm.session,
            for: projectURL,
            date: futureDate
        )
        try FileManager.default.setAttributes(
            [.modificationDate: futureDate],
            ofItemAtPath: pair.jsonURL.path
        )
        XCTAssertNotNil(pair.lpURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pair.jsonURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(pair.lpURL).path))

        // Reopen original project on disk -> detects newer different paired backup
        let diskSession = try DocumentSession.fromProofreadFile(path: projectURL.path)
        let detected = BackupManager.findNewerDifferentProofreadBackup(
            for: projectURL,
            currentSnapshot: diskSession.snapshot()
        )
        XCTAssertEqual(detected?.jsonURL.standardizedFileURL, pair.jsonURL.standardizedFileURL)
        XCTAssertNotNil(detected?.lpURL)

        // Delete the .txt.bak to simulate JSON-only backup -> still detected (lpURL == nil), recovery rebuilds LP
        if let lpBak = pair.lpURL {
            try FileManager.default.removeItem(at: lpBak)
        }
        let detectedJsonOnly = BackupManager.findNewerDifferentProofreadBackup(
            for: projectURL,
            currentSnapshot: diskSession.snapshot()
        )
        XCTAssertEqual(detectedJsonOnly?.jsonURL.standardizedFileURL, pair.jsonURL.standardizedFileURL)
        XCTAssertNil(detectedJsonOnly?.lpURL)

        // Remove companion LP on disk and recover manually from JSON-only backup -> save rebuilds flattened LP
        try FileManager.default.removeItem(at: proofLP)
        vm.loadBackupFile(at: pair.jsonURL)
        XCTAssertTrue(vm.isProofreadSession)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.currentLabel?.effectiveText, "备份中的校对稿")
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
        XCTAssertFalse(vm.snapshot.isDirty)
        let rebuilt = try String(contentsOf: proofLP, encoding: .utf8)
        XCTAssertTrue(rebuilt.contains("备份中的校对稿"))
    }

    // MARK: - Item 2b: Custom Proofread Filenames & Retargeting

    @MainActor
    func testCustomProofreadProjectAndCompanionLPFilenamesPersistAndRetarget() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-custom-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["01.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.4, y: 0.5, categoryIndex: 0, translation: "原文")

        let customProjectURL = dir.appendingPathComponent("第一话_工程档案.proofread.json")
        let customLPURL = dir.appendingPathComponent("Ch01 校对：小王.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(
            vm.createProofreadProject(
                lpText: seed.exportLpText(),
                proofreadURL: customLPURL,
                projectURL: customProjectURL,
                referenceURL: nil
            )
        )
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, customProjectURL.standardizedFileURL)
        XCTAssertEqual(vm.currentProofreadCompanionLPURL?.standardizedFileURL, customLPURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: customProjectURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: customLPURL.path))

        // Export template strips `.proofread.json` cleanly when resolving `%FILE%`
        let baseName = ExportTemplateFormatter.resolveBaseName(
            useTemplate: true,
            template: "%FILE%_交付",
            currentFileURL: customProjectURL,
            imagesDirectoryURL: dir
        )
        XCTAssertEqual(baseName, "第一话_工程档案_交付")

        // Retarget companion LP to a different custom filename and save
        let renamedLP = dir.appendingPathComponent("Ch01_最终校对定稿.txt")
        XCTAssertTrue(vm.retargetProofreadCompanionLP(to: renamedLP))
        vm.updateSelectedTranslation("定稿台词")
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))
        XCTAssertTrue(try String(contentsOf: renamedLP, encoding: .utf8).contains("定稿台词"))

        // Reopen project in a fresh ViewModel using persisted store -> remembers custom companion LP!
        let vm2 = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm2.openProofreadProject(url: customProjectURL, skipUnsavedCheck: true, promptForBackup: false))
        XCTAssertEqual(vm2.currentProofreadCompanionLPURL?.standardizedFileURL, renamedLP.standardizedFileURL)
    }

    // MARK: - Item 3a: External LP Reconcile (Auto, Review, Structural Conflict)

    @MainActor
    func testExternalLPReconcileAutoAppliesSmallDriftAndRoutesLargeOrStructuralToSheet() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-reconcile-vm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        for i in 1...5 {
            _ = try seed.addLabel(
                pageIndex: 0,
                x: 0.1 * Double(i),
                y: 0.2 * Double(i),
                categoryIndex: 0,
                translation: "台词\(i)"
            )
        }
        let lpURL = dir.appendingPathComponent("ep01_校对.txt")
        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: lpURL, referenceURL: nil))
        let projectURL = try XCTUnwrap(vm.currentFileURL)

        // 1. Small external edit (1 label changed) -> auto-reconciles on open, single undo reverts!
        let origLP = try String(contentsOf: lpURL, encoding: .utf8)
        let smallEditedLP = origLP.replacingOccurrences(of: "台词1", with: "外部微调台词1")
        try smallEditedLP.write(to: lpURL, atomically: true, encoding: .utf8)

        let vmSmall = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vmSmall.openProofreadProject(url: projectURL, skipUnsavedCheck: true, promptForBackup: false))
        XCTAssertNil(vmSmall.activeReconcileReport)
        XCTAssertTrue(vmSmall.snapshot.isDirty)
        XCTAssertEqual(vmSmall.snapshot.pages[0].labels[0].effectiveText, "外部微调台词1")
        vmSmall.undo()
        XCTAssertFalse(vmSmall.snapshot.isDirty)
        XCTAssertEqual(vmSmall.snapshot.pages[0].labels[0].effectiveText, "台词1")

        // 2. Large edit (all 5 labels changed > auto limit of 3) -> presents ReconcileSheet (.needsReview)
        var largeEditedLP = origLP
        for i in 1...5 {
            largeEditedLP = largeEditedLP.replacingOccurrences(of: "台词\(i)", with: "大改台词\(i)")
        }
        try largeEditedLP.write(to: lpURL, atomically: true, encoding: .utf8)

        let vmLarge = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vmLarge.openProofreadProject(url: projectURL, skipUnsavedCheck: true, promptForBackup: false))
        let reviewReport = try XCTUnwrap(vmLarge.activeReconcileReport)
        XCTAssertEqual(reviewReport.status, .needsReview)
        XCTAssertEqual(reviewReport.changes.count, 5)
        // Selectively accept only the first 2 changes
        let applied = vmLarge.applyAcceptedReconcileChanges(Array(reviewReport.changes.prefix(2)))
        XCTAssertEqual(applied, 2)
        XCTAssertNil(vmLarge.activeReconcileReport)
        XCTAssertTrue(vmLarge.snapshot.isDirty)

        // 3. Structural conflict (extra page added in external LP) -> refuses auto-apply, exits work
        let structuralLP = origLP + "\n>>>>>>>>[002.jpg]<<<<<<<<\n"
        try structuralLP.write(to: lpURL, atomically: true, encoding: .utf8)
        let vmStruct = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vmStruct.openProofreadProject(url: projectURL, skipUnsavedCheck: true, promptForBackup: false))
        let structReport = try XCTUnwrap(vmStruct.activeReconcileReport)
        XCTAssertEqual(structReport.status, .structuralConflict)
        XCTAssertFalse(structReport.structuralReasons.isEmpty)
        XCTAssertFalse(vmStruct.snapshot.isDirty)

        // Exit 2: open external LP as plain text switches to standard translation session
        vmStruct.openExternalLPAsPlainText(from: structReport)
        XCTAssertFalse(vmStruct.isProofreadSession)
        XCTAssertEqual(vmStruct.snapshot.pages.map(\.name), ["001.jpg", "002.jpg"])
    }

    // MARK: - Item 3b: Multi-Translation File Merge

    @MainActor
    func testMultiTranslationMergeAlignsDiskImagesResolvesConflictsAndUnifiesCategories() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-multi-merge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Create 3 comic images on disk
        for name in ["1.jpg", "2.jpg", "10.jpg"] {
            try Data("img".utf8).write(to: dir.appendingPathComponent(name))
        }

        // Translator A translated 1.jpg (with category 框内) and left 2.jpg empty
        let fileA = dir.appendingPathComponent("partA.txt")
        let textA = "\u{FEFF}1,0\n-\n框内\n框外\n-\nA备注\n\n\n>>>>>>>>[1.jpg]<<<<<<<<\n----------------[1]----------------[0.2000,0.3000,1]\nA第一页\n\n>>>>>>>>[2.jpg]<<<<<<<<\n"
        try textA.write(to: fileA, atomically: true, encoding: .utf8)

        // Translator B translated sub\2.jpg (with new category 拟声) and also translated 1.jpg
        let fileB = dir.appendingPathComponent("partB.txt")
        let textB = "\u{FEFF}1,0\n-\n框外\n拟声\n-\nB备注\n\n\n>>>>>>>>[sub\\2.jpg]<<<<<<<<\n----------------[1]----------------[0.5000,0.6000,2]\n轰隆\n\n>>>>>>>>[1.jpg]<<<<<<<<\n----------------[1]----------------[0.2000,0.3000,1]\nB第一页\n\n"
        try textB.write(to: fileB, atomically: true, encoding: .utf8)

        let srcA = try MultiTranslationMergeService.loadSource(from: fileA)
        let srcB = try MultiTranslationMergeService.loadSource(from: fileB)
        let plan = MultiTranslationMergeService.buildPlan(imagesDirectory: dir, sources: [srcA, srcB])

        XCTAssertEqual(plan.diskSlots.map(\.imageName), ["1.jpg", "2.jpg", "10.jpg"])
        XCTAssertEqual(plan.totalDiskImages, 3)
        XCTAssertEqual(plan.matchedDiskImages, 2)
        XCTAssertEqual(plan.unmatchedDiskImages, 1)
        // 1.jpg has non-empty labels in BOTH A and B -> flagged as conflict
        XCTAssertTrue(plan.diskSlots[0].hasConflict)
        // 2.jpg has empty in A and 1 label in B -> auto-selects non-empty B, no conflict!
        XCTAssertFalse(plan.diskSlots[1].hasConflict)
        XCTAssertEqual(plan.diskSlots[1].selectedSourceID, srcB.id)
        // 10.jpg has no match
        XCTAssertFalse(plan.diskSlots[2].isMatched)

        let merged = try MultiTranslationMergeService.buildMergedSession(
            plan: plan,
            includeUnmatchedDiskImages: true,
            includeExtraNonDiskPages: false,
            presets: store.engineColorMatchingPresets,
            defaultFormat: .lpText
        )
        let snap = merged.snapshot()
        XCTAssertEqual(snap.pages.map(\.name), ["1.jpg", "2.jpg", "10.jpg"])
        XCTAssertEqual(snap.categories.map(\.name), ["框内", "框外", "拟声"])
        XCTAssertEqual(snap.pages[0].labels.first?.effectiveText, "A第一页")
        XCTAssertEqual(snap.pages[0].labels.first?.categoryIndex, 0) // 框内
        XCTAssertEqual(snap.pages[1].labels.first?.effectiveText, "轰隆")
        XCTAssertEqual(snap.pages[1].labels.first?.categoryIndex, 2) // 拟声 remapped cleanly!
        XCTAssertTrue(snap.pages[2].labels.isEmpty)
        XCTAssertTrue(snap.comment.contains("A备注"))
        XCTAssertTrue(snap.comment.contains("B备注"))
    }

    // MARK: - Item 4: Canvas Hover Popover Edge-Clamping & State

    @MainActor
    func testCanvasHoverLayoutClampsAtEdgesAndFlipsCleanly() {
        let viewport = CGSize(width: 800, height: 600)
        let popover = CGSize(width: 276, height: 120)

        // Center pin -> placed cleanly to the right of pin
        let centerOrigin = CanvasHoverLayout.computePopoverOrigin(
            anchorInViewport: CGPoint(x: 300, y: 250),
            pinRadius: 16,
            popoverSize: popover,
            viewportSize: viewport
        )
        XCTAssertGreaterThan(centerOrigin.x, 300)
        XCTAssertLessThanOrEqual(centerOrigin.x + popover.width, viewport.width - CanvasHoverLayout.edgeMargin)

        // Pin near right-bottom edge -> flips left and stays fully inside viewport
        let edgeOrigin = CanvasHoverLayout.computePopoverOrigin(
            anchorInViewport: CGPoint(x: 760, y: 560),
            pinRadius: 16,
            popoverSize: popover,
            viewportSize: viewport
        )
        XCTAssertLessThan(edgeOrigin.x + popover.width, 760)
        XCTAssertGreaterThanOrEqual(edgeOrigin.x, CanvasHoverLayout.edgeMargin)
        XCTAssertGreaterThanOrEqual(edgeOrigin.y, CanvasHoverLayout.edgeMargin)
        XCTAssertLessThanOrEqual(edgeOrigin.y + popover.height, viewport.height - CanvasHoverLayout.edgeMargin)

        // HoverState updates & clears cleanly
        let state = CanvasHoverState()
        XCTAssertNil(state.activePreview)
        let preview = CanvasHoverPreviewModel(
            id: "label-1",
            anchorInViewport: CGPoint(x: 100, y: 100),
            pinRadius: 14,
            kind: .proofreadDerived(
                displayNumber: 1,
                categoryName: "框内",
                categoryColorHex: "FF0000",
                originalText: "原翻译",
                proofreadText: "现校对",
                isModified: true,
                isConfirmed: false
            )
        )
        state.update(preview)
        XCTAssertEqual(state.activePreview, preview)
        state.clear()
        XCTAssertNil(state.activePreview)
    }

    @MainActor
    func testCanvasHoverDwellDelayAndPostAddSuppression() async throws {
        let state = CanvasHoverState(dwellDelayNanoseconds: 60_000_000) // 60ms for fast deterministic tests
        let pinA = CanvasHoverPreviewModel(
            id: CanvasHoverPreviewModel.labelID(101),
            anchorInViewport: CGPoint(x: 120, y: 120),
            pinRadius: 14,
            kind: .standard(displayNumber: 1, categoryName: "框内", categoryColorHex: "FF0000", text: "台词A")
        )
        let pinB = CanvasHoverPreviewModel(
            id: CanvasHoverPreviewModel.labelID(102),
            anchorInViewport: CGPoint(x: 200, y: 160),
            pinRadius: 14,
            kind: .standard(displayNumber: 2, categoryName: "框外", categoryColorHex: "0000FF", text: "台词B")
        )

        // 1. Brief sweep across pinA (< dwell delay) must never flash the popover
        state.scheduleHover(pinA)
        XCTAssertNil(state.activePreview)
        try await Task.sleep(nanoseconds: 20_000_000)
        state.scheduleHover(nil)
        try await Task.sleep(nanoseconds: 70_000_000)
        XCTAssertNil(state.activePreview)

        // 2. Freshly added pinA suppressed until pointer exits -> stays hidden even after dwell delay
        state.suppressUntilExit(id: pinA.id)
        state.scheduleHover(pinA)
        try await Task.sleep(nanoseconds: 90_000_000)
        XCTAssertNil(state.activePreview)

        // 3. Moving off pinA lifts suppression; intentionally hovering back on pinA shows popover after dwell delay
        state.scheduleHover(nil)
        state.scheduleHover(pinA)
        XCTAssertNil(state.activePreview)
        try await Task.sleep(nanoseconds: 90_000_000)
        XCTAssertEqual(state.activePreview, pinA)

        // 4. While already visible (warm), moving directly onto adjacent pinB switches cleanly
        state.scheduleHover(pinB)
        XCTAssertEqual(state.activePreview, pinB)

        // 5. Clearing resets to idle
        state.clear()
        XCTAssertNil(state.activePreview)
    }

    // MARK: - Code Review Regression Tests (#2, #3, #6b, Low #5)

    @MainActor
    func testV2SoftDeletedSelectionIsUnifiedAndJumpDiffTraversesAllDiffsWithoutLooping() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-jump-diff-v2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "第一句")
        _ = try seed.addLabel(pageIndex: 0, x: 0.4, y: 0.4, categoryIndex: 0, translation: "第二句")
        _ = try seed.addLabel(pageIndex: 0, x: 0.6, y: 0.6, categoryIndex: 0, translation: "第三句")
        let lpURL = dir.appendingPathComponent("diff_校对.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: lpURL, referenceURL: nil))

        // Create 3 distinct diffs: soft-delete #1 (index 0), modify #2 (index 1), add #4 (index 3)
        vm.removeLabel(at: 0)
        vm.selectLabel(1)
        vm.updateSelectedTranslation("第二句已改")
        vm.addLabel(x: 0.8, y: 0.8)
        vm.updateSelectedTranslation("新增第四句")

        let page = try XCTUnwrap(vm.currentPage)
        let rows = vm.proofreadTableRows(for: page)
        let deletedRow = try XCTUnwrap(rows.first(where: \.isDeleted))

        // Selecting via table row AND via canvas ghost must both produce the exact same unified state
        vm.selectProofreadRow(deletedRow)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertNil(vm.selectedDeletedReferenceEntry)
        XCTAssertTrue(vm.isProofreadRowSelected(deletedRow))

        let deletedEntry = try XCTUnwrap(vm.currentPageDiff?.entries.first(where: { $0.status == .deleted }))
        vm.selectDeletedReferenceEntry(deletedEntry, centerCanvas: false)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertNil(vm.selectedDeletedReferenceEntry)

        // Starting from deleted slot 0, jumpToNextDiffEntry must visit all 3 diffs cleanly and wrap back to 0
        var visitedForward: [Int] = [try XCTUnwrap(vm.selectedLabelIndex)]
        for _ in 0..<3 {
            vm.jumpToNextDiffEntry()
            XCTAssertNil(vm.selectedDeletedReferenceEntry)
            visitedForward.append(try XCTUnwrap(vm.selectedLabelIndex))
        }
        XCTAssertEqual(visitedForward, [0, 1, 3, 0])

        // Backward traversal must reverse cleanly through all 3 diffs back to 0
        var visitedBackward: [Int] = []
        for _ in 0..<3 {
            vm.jumpToPreviousDiffEntry()
            XCTAssertNil(vm.selectedDeletedReferenceEntry)
            visitedBackward.append(try XCTUnwrap(vm.selectedLabelIndex))
        }
        XCTAssertEqual(visitedBackward, [3, 1, 0])
    }

    @MainActor
    func testV2DeletedSlotZeroIsNeverAutoSelectedOnOpenPageSwitchOrCrossPageStep() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }
        store.newPictureScaleStrategy = .fullSize

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-deleted-slot0-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "P1-被删首条")
        _ = try seed.addLabel(pageIndex: 0, x: 0.5, y: 0.5, categoryIndex: 0, translation: "P1-活跃二条")
        _ = try seed.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "P2-整页全删")
        let lpURL = dir.appendingPathComponent("slot0_校对.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: lpURL, referenceURL: nil))
        let projectURL = try XCTUnwrap(vm.currentFileURL)

        // Soft-delete slot 0 on page 0 and the only label on page 1, then save
        vm.removeLabel(at: 0)
        vm.selectPage(1)
        vm.removeLabel(at: 0)
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))

        // Reopen project: must select active slot 1 on page 0 (NOT soft-deleted slot 0) and apply .fullSize scale
        let vm2 = WorkspaceViewModel(settingsStore: store)
        vm2.canvasScale = 0.5
        XCTAssertTrue(vm2.openProofreadProject(url: projectURL, skipUnsavedCheck: true, promptForBackup: false))
        XCTAssertEqual(vm2.selectedPageIndex, 0)
        XCTAssertEqual(vm2.selectedLabelIndex, 1)
        XCTAssertEqual(vm2.canvasScale, 1.0, accuracy: 0.001)

        // selectPage(0) must skip soft-deleted slot 0 and pick active slot 1
        vm2.selectPage(1)
        XCTAssertNil(vm2.selectedLabelIndex, "Page whose labels are all soft-deleted must select nil, never slot 0")
        vm2.selectPage(0)
        XCTAssertEqual(vm2.selectedLabelIndex, 1)

        // Cross-page next from page 0 (last active label) into page 1 (all soft-deleted) must leave selectedLabelIndex == nil
        vm2.selectNextLabel(crossPage: true)
        XCTAssertEqual(vm2.selectedPageIndex, 1)
        XCTAssertNil(vm2.selectedLabelIndex)

        // Cross-page previous wrapping from page 0 to page 1 (all soft-deleted) must also leave selectedLabelIndex == nil
        vm2.selectPage(0)
        vm2.selectPreviousLabel(crossPage: true)
        XCTAssertEqual(vm2.selectedPageIndex, 1)
        XCTAssertNil(vm2.selectedLabelIndex)

        // Legacy fallback: buildRowsForLegacy with nil pageDiff still shows labels instead of blank list
        let page0 = try XCTUnwrap(vm2.snapshot.pages.first)
        let fallbackRows = ProofreadTableBuilder.buildRowsForLegacy(
            page: page0,
            categories: vm2.snapshot.categories,
            pageDiff: nil,
            completedIDs: [],
            markedLabelIDs: [],
            filter: .all
        )
        XCTAssertEqual(fallbackRows.count, 1)
        XCTAssertEqual(fallbackRows[0].proofreadText, "P1-活跃二条")
    }

    @MainActor
    func testV2MarkAllProjectReviewCompletedUndoesAcrossAllPagesInSingleStep() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-confirm-all-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg", "002.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.2, y: 0.2, categoryIndex: 0, translation: "页1")
        _ = try seed.addLabel(pageIndex: 1, x: 0.3, y: 0.3, categoryIndex: 0, translation: "页2")
        let lpURL = dir.appendingPathComponent("confirm_校对.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: lpURL, referenceURL: nil))

        vm.markAllProjectReviewCompleted()
        XCTAssertEqual(vm.reviewCompletionStats.completed, 2)
        XCTAssertEqual(vm.reviewCompletionStats.total, 2)

        // Single undo reverts ALL pages at once
        vm.undo()
        XCTAssertEqual(vm.reviewCompletionStats.completed, 0)
        XCTAssertFalse(vm.snapshot.isDirty)
    }

    // MARK: - Code Review Regression Tests (R1, R2, R3, R4, R5/R8)

    @MainActor
    func testR1MovedProjectFolderPreservesPortableCompanionAndBlocksOverwritingOriginalTranslation() throws {
        let (store1, suite1) = try makeIsolatedStore()
        defer { cleanupDefaults(suite1) }
        let (store2, suite2) = try makeIsolatedStore() // Simulates a fresh Mac / cleared UserDefaults
        defer { cleanupDefaults(suite2) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-r1-portable-\(UUID().uuidString)", isDirectory: true)
        let folderA = root.appendingPathComponent("第01话", isDirectory: true)
        let folderB = root.appendingPathComponent("NAS同步副本/第01话", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store1.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.25, y: 0.35, categoryIndex: 0, translation: "原始翻译台词")
        let refLPText = seed.exportLpText()

        let origRefURL = folderA.appendingPathComponent("第01话.txt")
        try refLPText.write(to: origRefURL, atomically: true, encoding: .utf8)

        let projectURL = folderA.appendingPathComponent("第01话.proofread.json")
        let companionURL = folderA.appendingPathComponent("第01话_校对.txt")

        let vm = WorkspaceViewModel(settingsStore: store1)
        XCTAssertTrue(vm.createProofreadProject(
            lpText: refLPText,
            proofreadURL: companionURL,
            projectURL: projectURL,
            referenceURL: origRefURL
        ))
        vm.updateSelectedTranslation("校对后新台词")
        XCTAssertTrue(vm.saveDocument(bypassFormatCheck: true))

        // Move the entire folder to a brand-new location and open with a completely empty UserDefaults store!
        try FileManager.default.createDirectory(at: folderB.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folderA, to: folderB)

        let movedRefURL = folderB.appendingPathComponent("第01话.txt")
        let movedProjectURL = folderB.appendingPathComponent("第01话.proofread.json")
        let movedCompanionURL = folderB.appendingPathComponent("第01话_校对.txt")

        let vmFresh = WorkspaceViewModel(settingsStore: store2)
        XCTAssertTrue(vmFresh.openProofreadProject(url: movedProjectURL, skipUnsavedCheck: true, promptForBackup: false))
        XCTAssertNil(vmFresh.pendingAmbiguousCompanion)
        XCTAssertEqual(vmFresh.currentProofreadCompanionLPURL?.standardizedFileURL, movedCompanionURL.standardizedFileURL)
        XCTAssertEqual(vmFresh.referenceTranslationURL?.standardizedFileURL, movedRefURL.standardizedFileURL)
        // Attempting to retarget companion LP onto the protected original translation must fail!
        XCTAssertFalse(vmFresh.retargetProofreadCompanionLP(to: movedRefURL))

        vmFresh.updateSelectedTranslation("异地继续校对")
        XCTAssertTrue(vmFresh.saveDocument(bypassFormatCheck: true))
        XCTAssertTrue(try String(contentsOf: movedCompanionURL, encoding: .utf8).contains("异地继续校对"))
        XCTAssertTrue(try String(contentsOf: movedRefURL, encoding: .utf8).contains("原始翻译台词"))
        XCTAssertFalse(try String(contentsOf: movedRefURL, encoding: .utf8).contains("异地继续校对"))

        // Scenario 2: Cleared UserDefaults AND missing sidecar metadata -> opening project with existing sibling `.txt`
        // must NOT bind or silently overwrite the existing original translation!
        let metaURL = folderB.appendingPathComponent(".\(movedProjectURL.lastPathComponent).meta.json")
        try? FileManager.default.removeItem(at: metaURL)

        let (store3, suite3) = try makeIsolatedStore()
        defer { cleanupDefaults(suite3) }
        let vmNoMeta = WorkspaceViewModel(settingsStore: store3)
        XCTAssertTrue(vmNoMeta.openProofreadProject(url: movedProjectURL, skipUnsavedCheck: true, promptForBackup: false))
        let pending = try XCTUnwrap(vmNoMeta.pendingAmbiguousCompanion)
        XCTAssertEqual(pending.candidateLPURL.standardizedFileURL, movedRefURL.standardizedFileURL)
        XCTAssertTrue(pending.matchesReferenceBaseline)
        XCTAssertNil(vmNoMeta.currentProofreadCompanionLPURL)
        XCTAssertNil(vmNoMeta.activeReconcileReport)
        XCTAssertFalse(vmNoMeta.saveProofreadDocument())
        XCTAssertTrue(try String(contentsOf: movedRefURL, encoding: .utf8).contains("原始翻译台词"))
    }

    @MainActor
    func testR2R3R4StaleLPBlocksAutoRollbackMovedRewrittenNeedsReviewAndTransactionalStaleRevision() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-r234-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = try DocumentSession.withPresetsAndPages(
            presets: store.engineCreationPresets,
            pageNames: ["001.jpg"],
            defaultFormat: .lpText
        )
        _ = try seed.addLabel(pageIndex: 0, x: 0.15, y: 0.20, categoryIndex: 0, translation: "台词A")
        _ = try seed.addLabel(pageIndex: 0, x: 0.80, y: 0.80, categoryIndex: 0, translation: "台词B")

        let lpURL = dir.appendingPathComponent("ep02_校对.txt")
        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.createProofreadProject(lpText: seed.exportLpText(), proofreadURL: lpURL, referenceURL: nil))
        let projectURL = try XCTUnwrap(vm.currentFileURL)
        let oldLPContent = try String(contentsOf: lpURL, encoding: .utf8)

        // R2: Edit JSON to B, save both, then restore old LP to simulate JSON=B while LP stayed at old synced version A
        // (and also test explicit partial save failure by making lp_path unwriteable temporarily)
        vm.updateSelectedTranslation("最新校对内容B")
        try FileManager.default.removeItem(at: lpURL)
        try FileManager.default.createDirectory(at: lpURL, withIntermediateDirectories: true)
        XCTAssertFalse(vm.saveProofreadDocument()) // JSON saved (lp_write_pending = true), LP write failed!
        // Restore old LP file A on disk (as if the prior write failed without touching old LP)
        try FileManager.default.removeItem(at: lpURL)
        try oldLPContent.write(to: lpURL, atomically: true, encoding: .utf8)

        let vmReopen = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vmReopen.openProofreadProject(url: projectURL, skipUnsavedCheck: true, promptForBackup: false))
        let staleReport = try XCTUnwrap(vmReopen.activeReconcileReport)
        XCTAssertEqual(staleReport.status, .staleCompanionLp)
        XCTAssertNotNil(staleReport.staleReason)
        // Must NOT roll back JSON's new edit to old LP!
        XCTAssertEqual(vmReopen.snapshot.pages[0].labels[0].effectiveText, "最新校对内容B")

        // Rebuilding companion LP from project repairs LP to B and clears pending flag
        XCTAssertTrue(vmReopen.rebuildCompanionLPFromProject())
        XCTAssertTrue(try String(contentsOf: lpURL, encoding: .utf8).contains("最新校对内容B"))

        // R3: One label simultaneously moved far AND rewritten -> exceeds match cost -> becomes deleted+added -> MUST require manual review!
        let currentLP = try String(contentsOf: lpURL, encoding: .utf8)
        let movedAndRewrittenLP = currentLP
            .replacingOccurrences(of: "[0.1500,0.2000,1]\n最新校对内容B", with: "[0.9200,0.9400,1]\n完全重写的全新剧情")
        try movedAndRewrittenLP.write(to: lpURL, atomically: true, encoding: .utf8)

        let vmR3 = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vmR3.openProofreadProject(url: projectURL, skipUnsavedCheck: true, promptForBackup: false))
        let reviewReport = try XCTUnwrap(vmR3.activeReconcileReport)
        XCTAssertEqual(reviewReport.status, .needsReview)
        XCTAssertEqual(vmR3.snapshot.pages[0].labels[0].effectiveText, "最新校对内容B")
        XCTAssertFalse(vmR3.snapshot.isDirty)

        // R4a: Applying a report with an invalid second item leaves first item untouched (transactional)
        let validEdit = ReconcileChangeItem(
            id: 1,
            pageIndex: 0,
            pageName: "001.jpg",
            kind: .textModified,
            ambiguous: false,
            matchCost: 0.1,
            existingLabelIndex: 0,
            existingDisplayNumber: 1,
            existingText: "最新校对内容B",
            existingX: 0.15,
            existingY: 0.20,
            existingCategoryIndex: 0,
            existingCategoryName: nil,
            externalDisplayNumber: 1,
            externalText: "第一条不应落盘",
            externalX: 0.15,
            externalY: 0.20,
            externalCategoryIndex: 0,
            externalCategoryName: nil
        )
        let invalidSecond = ReconcileChangeItem(
            id: 2,
            pageIndex: 0,
            pageName: "001.jpg",
            kind: .categoryChanged,
            ambiguous: false,
            matchCost: 0.1,
            existingLabelIndex: 1,
            existingDisplayNumber: 2,
            existingText: "台词B",
            existingX: 0.80,
            existingY: 0.80,
            existingCategoryIndex: 0,
            existingCategoryName: nil,
            externalDisplayNumber: 2,
            externalText: "无效分组",
            externalX: 0.80,
            externalY: 0.80,
            externalCategoryIndex: 999,
            externalCategoryName: nil
        )
        XCTAssertEqual(
            vmR3.applyAcceptedReconcileChanges([validEdit, invalidSecond], expectedRevision: reviewReport.baseRevision),
            0
        )
        XCTAssertEqual(vmR3.snapshot.pages[0].labels[0].effectiveText, "最新校对内容B")
        XCTAssertFalse(vmR3.snapshot.isDirty)

        // R4b: Mutating the project bumps revision -> applying stale report is rejected!
        vmR3.updateSelectedTranslation("本地手动修改")
        XCTAssertEqual(
            vmR3.applyAcceptedReconcileChanges([validEdit], expectedRevision: reviewReport.baseRevision),
            0
        )
        XCTAssertEqual(vmR3.snapshot.pages[0].labels[0].effectiveText, "本地手动修改")
    }

    @MainActor
    func testR5R8SameSourceDuplicateBasenamesAreSelectableIndependentlyAndMergeEfficiently() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-r5-merge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("img".utf8).write(to: dir.appendingPathComponent("001.jpg"))

        // Single translation file contains two different chapters' `001.jpg`!
        let combinedFile = dir.appendingPathComponent("combined.txt")
        let combinedText = """
        \u{FEFF}1,0
        -
        框内
        框外
        -
        合并测试

        >>>>>>>>[chapter01/001.jpg]<<<<<<<<
        ----------------[1]----------------[0.2000,0.3000,1]
        第一章第一页

        >>>>>>>>[chapter02/001.jpg]<<<<<<<<
        ----------------[1]----------------[0.5000,0.6000,2]
        第二章第一页

        """
        try combinedText.write(to: combinedFile, atomically: true, encoding: .utf8)

        let src = try MultiTranslationMergeService.loadSource(from: combinedFile)
        let plan = MultiTranslationMergeService.buildPlan(imagesDirectory: dir, sources: [src])

        XCTAssertEqual(plan.diskSlots.count, 1)
        let slot = plan.diskSlots[0]
        XCTAssertEqual(slot.candidates.count, 2)
        XCTAssertTrue(slot.hasSameSourceMultipleMatches)
        XCTAssertTrue(slot.hasConflict)
        // Distinct page-level IDs even though both come from the exact same source file!
        XCTAssertNotEqual(slot.candidates[0].id, slot.candidates[1].id)
        XCTAssertEqual(slot.candidates[0].pageIndex, 0)
        XCTAssertEqual(slot.candidates[1].pageIndex, 1)

        // Explicitly select the SECOND page (`chapter02/001.jpg`) and verify merge uses its exact page & category!
        let secondChoice = slot.candidates[1].id
        let planSecond = MultiTranslationMergeService.buildPlan(
            imagesDirectory: dir,
            sources: [src],
            existingSelections: ["001.jpg": secondChoice]
        )
        XCTAssertEqual(planSecond.diskSlots[0].selectedCandidateID, secondChoice)

        let mergedSecond = try MultiTranslationMergeService.buildMergedSession(
            plan: planSecond,
            includeUnmatchedDiskImages: true,
            includeExtraNonDiskPages: false,
            presets: store.engineColorMatchingPresets,
            defaultFormat: .lpText
        )
        let snapSecond = mergedSecond.snapshot()
        XCTAssertEqual(snapSecond.pages[0].labels.first?.effectiveText, "第二章第一页")
        XCTAssertEqual(snapSecond.pages[0].labels.first?.categoryIndex, 1) // 框外

        // Explicitly select the FIRST page (`chapter01/001.jpg`) and verify!
        let firstChoice = slot.candidates[0].id
        let planFirst = MultiTranslationMergeService.buildPlan(
            imagesDirectory: dir,
            sources: [src],
            existingSelections: ["001.jpg": firstChoice]
        )
        let mergedFirst = try MultiTranslationMergeService.buildMergedSession(
            plan: planFirst,
            includeUnmatchedDiskImages: true,
            includeExtraNonDiskPages: false,
            presets: store.engineColorMatchingPresets,
            defaultFormat: .lpText
        )
        let snapFirst = mergedFirst.snapshot()
        XCTAssertEqual(snapFirst.pages[0].labels.first?.effectiveText, "第一章第一页")
        XCTAssertEqual(snapFirst.pages[0].labels.first?.categoryIndex, 0) // 框内
    }
}
