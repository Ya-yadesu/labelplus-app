import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class MultiTranslationMergeSheetModelTests: XCTestCase {
    @MainActor
    private func makeIsolatedWorkspace() throws -> (WorkspaceViewModel, StubWorkspaceDialogs, AppSettingsStore, String) {
        let suiteName = "com.labelplus.merge_sheet_model.\(UUID().uuidString)"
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

    private func writeTranslationFile(
        to url: URL,
        presets: [CategoryPreset],
        pages: [(name: String, text: String)]
    ) throws {
        let session = try DocumentSession.withPresetsAndPages(
            presets: presets,
            pageNames: pages.map(\.name),
            defaultFormat: .lpText
        )
        for (idx, item) in pages.enumerated() {
            if !item.text.isEmpty {
                _ = try session.addLabel(
                    pageIndex: UInt32(idx),
                    x: 0.3,
                    y: 0.4,
                    categoryIndex: 0,
                    translation: item.text
                )
            }
        }
        try session.saveToFile(path: url.path, format: .lpText)
    }

    // MARK: - P0: Directory Scan Caching & Zero Redundant Scans

    @MainActor
    func testInitializeScansDirectoryOnlyOnceAndFilterOrCandidateChangesDoNotRescan() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-merge-scan")
        defer { try? FileManager.default.removeItem(at: root) }
        let imagesDir = root.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: imagesDir.appendingPathComponent("001.jpg"))
        try Data("b".utf8).write(to: imagesDir.appendingPathComponent("002.jpg"))
        try Data("c".utf8).write(to: imagesDir.appendingPathComponent("003.jpg"))

        let srcA = root.appendingPathComponent("translator_a.txt")
        let srcB = root.appendingPathComponent("translator_b.txt")
        try writeTranslationFile(to: srcA, presets: store.engineCreationPresets, pages: [("001.jpg", "A版第一页")])
        try writeTranslationFile(to: srcB, presets: store.engineCreationPresets, pages: [("001.jpg", "B版第一页"), ("002.jpg", "B版第二页")])

        var scanCount = 0
        let model = MultiTranslationMergeSheetModel(
            workspace: vm,
            initialDirectory: imagesDir,
            initialFiles: [srcA, srcB],
            scanImages: { dir in
                scanCount += 1
                return ProjectImageScanner.scanImageFilenames(in: dir)
            }
        )

        model.initializeIfNeeded()
        model.initializeIfNeeded() // idempotent second call
        XCTAssertEqual(scanCount, 1)
        XCTAssertEqual(model.plan?.totalDiskImages, 3)
        XCTAssertEqual(model.plan?.conflictDiskImages, 1)

        // Switching filters must NOT trigger disk rescans
        model.filter = .conflicts
        XCTAssertEqual(model.filteredDiskSlots.map(\.imageName), ["001.jpg"])
        model.filter = .unmatched
        XCTAssertEqual(model.filteredDiskSlots.map(\.imageName), ["003.jpg"])
        model.filter = .all
        XCTAssertEqual(model.filteredDiskSlots.count, 3)
        XCTAssertEqual(scanCount, 1)

        // Selecting an alternative candidate or explicitly choosing "Skip" (nil) must NOT rescan
        let slot1 = try XCTUnwrap(model.plan?.diskSlots.first(where: { $0.imageName == "001.jpg" }))
        XCTAssertEqual(slot1.candidates.count, 2)
        let secondCandidateID = slot1.candidates[1].id

        model.selectCandidate(secondCandidateID, for: "001.jpg")
        XCTAssertEqual(model.plan?.diskSlots.first(where: { $0.imageName == "001.jpg" })?.selectedCandidateID, secondCandidateID)

        model.selectCandidate(nil, for: "001.jpg")
        XCTAssertNil(model.plan?.diskSlots.first(where: { $0.imageName == "001.jpg" })?.selectedCandidateID)
        XCTAssertEqual(scanCount, 1)

        // Explicit refresh rescans directory and picks up newly added Finder images
        try Data("d".utf8).write(to: imagesDir.appendingPathComponent("004.jpg"))
        model.refreshImageDirectory()
        XCTAssertEqual(scanCount, 2)
        XCTAssertEqual(model.plan?.totalDiskImages, 4)
        // Explicit "Skip" selection is preserved across rebuild
        XCTAssertNil(model.plan?.diskSlots.first(where: { $0.imageName == "001.jpg" })?.selectedCandidateID)
    }

    // MARK: - P0: Source Deduplication, Partial Failure & Removal Cleanup

    @MainActor
    func testAppendSourcesDeduplicatesRetainsValidOnPartialFailureAndRemoveClearsSelections() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-merge-sources")
        defer { try? FileManager.default.removeItem(at: root) }
        let imagesDir = root.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: imagesDir.appendingPathComponent("001.jpg"))

        let srcA = root.appendingPathComponent("a.txt")
        let srcB = root.appendingPathComponent("b.txt")
        let missingFile = root.appendingPathComponent("does_not_exist.txt")
        try writeTranslationFile(to: srcA, presets: store.engineCreationPresets, pages: [("001.jpg", "甲译文")])
        try writeTranslationFile(to: srcB, presets: store.engineCreationPresets, pages: [("001.jpg", "乙译文")])

        var scanCount = 0
        let model = MultiTranslationMergeSheetModel(
            workspace: vm,
            initialDirectory: imagesDir,
            initialFiles: [srcA],
            scanImages: { dir in
                scanCount += 1
                return ProjectImageScanner.scanImageFilenames(in: dir)
            }
        )
        model.initializeIfNeeded()
        XCTAssertEqual(scanCount, 1)
        XCTAssertEqual(model.sources.count, 1)

        // Append duplicate srcA + valid srcB + invalid missingFile
        model.appendSourceURLs([srcA, srcB, missingFile])
        XCTAssertEqual(scanCount, 1, "Appending sources must not rescan images directory")
        XCTAssertEqual(model.sources.count, 2, "Duplicate srcA deduplicated; valid srcB retained despite missingFile failure")
        XCTAssertNotNil(model.inlineError)

        // Select srcB's candidate, then remove srcB -> selection must fall back cleanly to srcA
        let srcBLoaded = try XCTUnwrap(model.sources.first(where: { $0.url.standardizedFileURL == srcB.standardizedFileURL }))
        let slotBefore = try XCTUnwrap(model.plan?.diskSlots.first)
        let candB = try XCTUnwrap(slotBefore.candidates.first(where: { $0.sourceID == srcBLoaded.id }))
        model.selectCandidate(candB.id, for: "001.jpg")
        XCTAssertEqual(model.plan?.diskSlots.first?.selectedCandidateID, candB.id)

        model.removeSource(srcBLoaded.id)
        XCTAssertEqual(scanCount, 1, "Removing a source must not rescan images directory")
        XCTAssertEqual(model.sources.count, 1)
        let selectedAfterRemove = try XCTUnwrap(model.plan?.diskSlots.first?.selectedCandidateID)
        XCTAssertNotEqual(selectedAfterRemove.sourceID, srcBLoaded.id)
    }

    // MARK: - P0/P1: Merge Execution, Cancellation, Overwrite Guard & Proofread Project

    @MainActor
    func testMergeIntoEditingCancelAndRejectOverwriteKeepWorkspaceAndExistingFileIntact() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-merge-exec")
        defer { try? FileManager.default.removeItem(at: root) }
        let imagesDir = root.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: imagesDir.appendingPathComponent("001.jpg"))

        let existingDoc = root.appendingPathComponent("existing.txt")
        try writeTranslationFile(to: existingDoc, presets: store.engineCreationPresets, pages: [("001.jpg", "现有文档")])
        let existingBytes = try Data(contentsOf: existingDoc)

        vm.openFile(url: existingDoc, skipUnsavedCheck: true, promptForBackup: false)

        let src1 = root.appendingPathComponent("src1.txt")
        try writeTranslationFile(to: src1, presets: store.engineCreationPresets, pages: [("001.jpg", "合并新内容")])

        let model = MultiTranslationMergeSheetModel(
            workspace: vm,
            initialDirectory: imagesDir,
            initialFiles: [src1]
        )
        model.initializeIfNeeded()

        // 1. Cancelling save panel returns false and does not replace workspace
        dialogs.newTranslationResults = [nil]
        XCTAssertFalse(model.mergeIntoEditing())
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, existingDoc.standardizedFileURL)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "现有文档")

        // 2. Rejecting secondary overwrite confirmation keeps existing file bytes untouched
        let rawJson = root.appendingPathComponent("existing.json")
        dialogs.newTranslationResults = [(rawURL: rawJson, finalURL: existingDoc, format: .lpText)]
        dialogs.binaryDecisions = [false]
        XCTAssertFalse(model.mergeIntoEditing())
        XCTAssertEqual(dialogs.binaryConfirmationCount, 1)
        XCTAssertEqual(try Data(contentsOf: existingDoc), existingBytes)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "现有文档")
    }

    @MainActor
    func testMergeAndCreateProofreadProjectUpdatesWorkspaceSession() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-merge-proofread")
        defer { try? FileManager.default.removeItem(at: root) }
        let imagesDir = root.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: imagesDir.appendingPathComponent("001.jpg"))

        let src1 = root.appendingPathComponent("part1.txt")
        try writeTranslationFile(to: src1, presets: store.engineCreationPresets, pages: [("001.jpg", "校对基准译文")])

        let model = MultiTranslationMergeSheetModel(
            workspace: vm,
            initialDirectory: imagesDir,
            initialFiles: [src1]
        )
        model.initializeIfNeeded()

        let proofDest = imagesDir.appendingPathComponent("chapter_合并校对.txt")
        dialogs.saveFileResults = [proofDest]

        XCTAssertTrue(model.mergeAndCreateProofreadProject())
        XCTAssertTrue(vm.isProofreadSession)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.imagesDirectoryURL?.standardizedFileURL, imagesDir.standardizedFileURL)
        XCTAssertEqual(vm.snapshot.pages.first?.labels.first?.translation, "校对基准译文")
    }

    @MainActor
    func testUpdatingSelectionTargetsDiskExtraAndUnknownSlotsAccurately() throws {
        let (_, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-merge-o1-select")
        defer { try? FileManager.default.removeItem(at: root) }
        let srcA = root.appendingPathComponent("a.txt")
        let srcB = root.appendingPathComponent("b.txt")
        try writeTranslationFile(to: srcA, presets: store.engineCreationPresets, pages: [("001.jpg", "A1"), ("extra.jpg", "AE")])
        try writeTranslationFile(to: srcB, presets: store.engineCreationPresets, pages: [("001.jpg", "B1"), ("extra.jpg", "BE")])

        let loadedA = try MultiTranslationMergeService.loadSource(from: srcA)
        let loadedB = try MultiTranslationMergeService.loadSource(from: srcB)
        let plan = MultiTranslationMergeService.buildPlan(
            imagesDirectory: root,
            diskImages: ["001.jpg", "002.jpg"],
            sources: [loadedA, loadedB]
        )

        let diskSlot = try XCTUnwrap(plan.diskSlots.first(where: { $0.imageName == "001.jpg" }))
        let extraSlot = try XCTUnwrap(plan.extraSlots.first(where: { $0.imageName == "extra.jpg" }))
        let diskAlt = try XCTUnwrap(diskSlot.candidates.last?.id)
        let extraAlt = try XCTUnwrap(extraSlot.candidates.last?.id)

        let updatedDiskPlan = plan.updatingSelection(diskAlt, for: "001.jpg")
        XCTAssertEqual(updatedDiskPlan.diskSlots.first(where: { $0.imageName == "001.jpg" })?.selectedCandidateID, diskAlt)
        XCTAssertEqual(updatedDiskPlan.diskSlots.first(where: { $0.imageName == "002.jpg" })?.selectedCandidateID, nil)

        let updatedExtraPlan = updatedDiskPlan.updatingSelection(extraAlt, for: "extra.jpg")
        XCTAssertEqual(updatedExtraPlan.extraSlots.first(where: { $0.imageName == "extra.jpg" })?.selectedCandidateID, extraAlt)

        let unchanged = updatedExtraPlan.updatingSelection(nil, for: "does_not_exist.jpg")
        XCTAssertEqual(unchanged.diskSlots.first(where: { $0.imageName == "001.jpg" })?.selectedCandidateID, diskAlt)
        XCTAssertEqual(unchanged.extraSlots.first(where: { $0.imageName == "extra.jpg" })?.selectedCandidateID, extraAlt)
    }
}
