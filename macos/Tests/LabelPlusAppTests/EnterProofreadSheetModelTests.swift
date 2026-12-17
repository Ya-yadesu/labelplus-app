import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class EnterProofreadSheetModelTests: XCTestCase {
    @MainActor
    private func makeIsolatedWorkspace() throws -> (WorkspaceViewModel, StubWorkspaceDialogs, AppSettingsStore, String) {
        let suiteName = "com.labelplus.enter_proofread_model.\(UUID().uuidString)"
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

    // MARK: - P0: Initial State & Cached File Existence (Zero Disk I/O in Computed Properties)

    @MainActor
    func testInitWithOpenTranslationFileDefaultsToTranslationRoleAndCreateProjectStage() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-init-tr")
        defer { try? FileManager.default.removeItem(at: root) }
        let transURL = root.appendingPathComponent("chapter01.txt")
        try writeTranslationFile(to: transURL, presets: store.engineCreationPresets, pages: [("001.jpg", "初翻")])

        vm.openFile(url: transURL, skipUnsavedCheck: true, promptForBackup: false)

        let model = EnterProofreadSheetModel(
            workspace: vm,
            peekSavedReference: { _ in nil }
        )

        XCTAssertEqual(model.currentFileRole, .translation)
        XCTAssertEqual(model.selectedReferenceURL?.standardizedFileURL, transURL.standardizedFileURL)
        XCTAssertNil(model.selectedProofreadURL)
        XCTAssertFalse(model.selectedProofreadIsProject)
        XCTAssertFalse(model.autoFilledReferenceFromHistory)
        XCTAssertTrue(model.canCreateCopy)
        XCTAssertFalse(model.canConfirm)
        XCTAssertEqual(model.lowerSlotStage, .createProject)
        XCTAssertEqual(model.customProofreadStem, "chapter01_校对")
    }

    @MainActor
    func testInitWithSavedReferenceHistoryAutoFillsLegacyPair() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-init-history")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ch01.txt")
        let proofURL = root.appendingPathComponent("ch01_校对.txt")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])
        try writeTranslationFile(to: proofURL, presets: store.engineCreationPresets, pages: [("001.jpg", "校对")])

        vm.openFile(url: proofURL, skipUnsavedCheck: true, promptForBackup: false)

        let model = EnterProofreadSheetModel(
            workspace: vm,
            peekSavedReference: { url in
                url.standardizedFileURL == proofURL.standardizedFileURL ? refURL : nil
            }
        )

        XCTAssertEqual(model.currentFileRole, .proofread)
        XCTAssertEqual(model.selectedProofreadURL?.standardizedFileURL, proofURL.standardizedFileURL)
        XCTAssertEqual(model.selectedReferenceURL?.standardizedFileURL, refURL.standardizedFileURL)
        XCTAssertTrue(model.autoFilledReferenceFromHistory)
        XCTAssertFalse(model.selectedProofreadIsProject)
        XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(model.canUpgradeLegacyPairToV2)
        XCTAssertEqual(model.lowerSlotStage, .readyLegacyPair)
    }

    @MainActor
    func testInitWithV2ProofreadProjectSelectsReadyV2ProjectStage() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-init-v2")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ch01.txt")
        let proofURL = root.appendingPathComponent("ch01_校对.txt")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])
        let lpText = try String(contentsOf: refURL, encoding: .utf8)
        XCTAssertTrue(vm.createProofreadProject(lpText: lpText, proofreadURL: proofURL, projectURL: nil, referenceURL: refURL))
        let projectURL = proofURL.deletingPathExtension().appendingPathExtension("proofread.json")

        let model = EnterProofreadSheetModel(
            workspace: vm,
            isProofreadProject: { path in
                URL(fileURLWithPath: path).standardizedFileURL == projectURL.standardizedFileURL
            },
            peekSavedReference: { _ in nil }
        )

        // Even if currentFileURL is the companion .txt, selecting the v2 project sets readyV2Project.
        model.setProofreadURL(projectURL)
        XCTAssertTrue(model.selectedProofreadIsProject)
        XCTAssertTrue(model.canConfirm)
        XCTAssertFalse(model.canUpgradeLegacyPairToV2)
        XCTAssertEqual(model.lowerSlotStage, .readyV2Project)
    }

    @MainActor
    func testDerivedPropertiesDoNotTriggerRepeatedFileExistsChecks() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-file-exists")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ref.txt")
        let proofURL = root.appendingPathComponent("proof.txt")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])
        try writeTranslationFile(to: proofURL, presets: store.engineCreationPresets, pages: [("001.jpg", "校对")])

        var fileExistsCalls = 0
        let model = EnterProofreadSheetModel(
            workspace: vm,
            fileExists: { path in
                fileExistsCalls += 1
                return FileManager.default.fileExists(atPath: path)
            },
            peekSavedReference: { _ in nil }
        )
        XCTAssertEqual(fileExistsCalls, 0)

        model.setReferenceURL(refURL)
        model.setProofreadURL(proofURL)
        XCTAssertEqual(fileExistsCalls, 2)

        // Repeated SwiftUI body reads must perform ZERO filesystem calls.
        for _ in 0..<25 {
            XCTAssertTrue(model.canConfirm)
            XCTAssertTrue(model.canUpgradeLegacyPairToV2)
            XCTAssertEqual(model.lowerSlotStage, .readyLegacyPair)
        }
        XCTAssertEqual(fileExistsCalls, 2)
    }

    // MARK: - P0: Role Switching, Validation & Guards

    @MainActor
    func testRoleSwitchingMovesOpenFileBetweenSlotsAndPeeksHistory() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-role")
        defer { try? FileManager.default.removeItem(at: root) }
        let openURL = root.appendingPathComponent("doc.txt")
        let historyRefURL = root.appendingPathComponent("orig.txt")
        try writeTranslationFile(to: openURL, presets: store.engineCreationPresets, pages: [("001.jpg", "文本")])
        try writeTranslationFile(to: historyRefURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])

        vm.openFile(url: openURL, skipUnsavedCheck: true, promptForBackup: false)

        let model = EnterProofreadSheetModel(
            workspace: vm,
            peekSavedReference: { url in
                url.standardizedFileURL == openURL.standardizedFileURL ? historyRefURL : nil
            }
        )

        // Initially auto-detected as proofread with history reference
        XCTAssertEqual(model.currentFileRole, .proofread)
        XCTAssertEqual(model.selectedProofreadURL?.standardizedFileURL, openURL.standardizedFileURL)
        XCTAssertEqual(model.selectedReferenceURL?.standardizedFileURL, historyRefURL.standardizedFileURL)

        // Switch to translation: openURL moves to reference, proofread cleared
        model.setCurrentFileRole(.translation)
        XCTAssertEqual(model.currentFileRole, .translation)
        XCTAssertEqual(model.selectedReferenceURL?.standardizedFileURL, openURL.standardizedFileURL)
        XCTAssertNil(model.selectedProofreadURL)
        XCTAssertFalse(model.autoFilledReferenceFromHistory)
        XCTAssertTrue(model.canCreateCopy)

        // Switch back to proofread: openURL moves to proofread, history ref auto-filled again
        model.setCurrentFileRole(.proofread)
        XCTAssertEqual(model.currentFileRole, .proofread)
        XCTAssertEqual(model.selectedProofreadURL?.standardizedFileURL, openURL.standardizedFileURL)
        XCTAssertEqual(model.selectedReferenceURL?.standardizedFileURL, historyRefURL.standardizedFileURL)
        XCTAssertTrue(model.autoFilledReferenceFromHistory)
    }

    @MainActor
    func testSameFileSelectionProducesErrorAndDisablesConfirm() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-same-file")
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("same.txt")
        try writeTranslationFile(to: fileURL, presets: store.engineCreationPresets, pages: [("001.jpg", "同文件")])

        let model = EnterProofreadSheetModel(workspace: vm, peekSavedReference: { _ in nil })
        model.setReferenceURL(fileURL)
        model.setProofreadURL(fileURL)

        XCTAssertTrue(model.isSameFileSelected)
        XCTAssertFalse(model.canConfirm)
        XCTAssertEqual(model.lowerSlotStage, .error(store.t("enter_proofread.error_same_file")))
    }

    @MainActor
    func testImportNonV2ProjectFileSetsInlineErrorAndPreservesPreviousSelection() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-bad-v2")
        defer { try? FileManager.default.removeItem(at: root) }
        let fakeJSON = root.appendingPathComponent("not_v2.json")
        try Data("{\"hello\": 1}".utf8).write(to: fakeJSON)

        dialogs.openFileResults = [fakeJSON]

        let model = EnterProofreadSheetModel(
            workspace: vm,
            isProofreadProject: { _ in false },
            peekSavedReference: { _ in nil }
        )
        model.importProofreadProject()

        XCTAssertEqual(dialogs.openFileCount, 1)
        XCTAssertNil(model.selectedProofreadURL)
        XCTAssertFalse(model.selectedProofreadIsProject)
        XCTAssertEqual(model.inlineErrorMessage, String(format: store.t("enter_proofread.error.invalid_v2_project"), "not_v2.json"))
        if case .error(let msg) = model.lowerSlotStage {
            XCTAssertTrue(msg.contains("not_v2.json"))
        } else {
            XCTFail("Expected error lowerSlotStage, got \(model.lowerSlotStage)")
        }
    }

    // MARK: - P0/P1: Confirm Selection, Create Proofread Copy & Legacy Upgrade

    @MainActor
    func testConfirmLegacyPairBlockedWhenSiblingProofreadProjectExists() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-sibling-block")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ch01.txt")
        let proofURL = root.appendingPathComponent("ch01_校对.txt")
        let siblingProjectURL = root.appendingPathComponent("ch01_校对.proofread.json")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])
        try writeTranslationFile(to: proofURL, presets: store.engineCreationPresets, pages: [("001.jpg", "校对")])
        try Data("{}".utf8).write(to: siblingProjectURL)

        let model = EnterProofreadSheetModel(
            workspace: vm,
            isProofreadProject: { _ in false },
            peekSavedReference: { _ in nil }
        )
        model.setReferenceURL(refURL)
        model.setProofreadURL(proofURL)

        let entered = model.confirmSelection()
        XCTAssertFalse(entered)
        XCTAssertFalse(vm.isProofreadSession)
        XCTAssertEqual(model.inlineErrorMessage, String(format: store.t("enter_proofread.error.sibling_project_exists"), "ch01_校对.proofread.json"))
    }

    @MainActor
    func testConfirmLegacyPairEntersDualProofreadModeWhenNoSiblingProjectExists() throws {
        let (vm, _, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-legacy-ok")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ch01.txt")
        let proofURL = root.appendingPathComponent("ch01_校对.txt")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])
        try writeTranslationFile(to: proofURL, presets: store.engineCreationPresets, pages: [("001.jpg", "校对")])

        let model = EnterProofreadSheetModel(
            workspace: vm,
            isProofreadProject: { _ in false },
            peekSavedReference: { _ in nil }
        )
        model.setReferenceURL(refURL)
        model.setProofreadURL(proofURL)

        let entered = model.confirmSelection()
        XCTAssertTrue(entered)
        XCTAssertEqual(vm.reviewMode, .proofreadDual)
        XCTAssertEqual(vm.referenceTranslationURL?.standardizedFileURL, refURL.standardizedFileURL)
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, proofURL.standardizedFileURL)
        XCTAssertNil(model.inlineErrorMessage)
    }

    @MainActor
    func testCreateProofreadCopyRejectsJsonReferenceWithoutOpeningSaveDialog() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-reject-json")
        defer { try? FileManager.default.removeItem(at: root) }
        let meoURL = root.appendingPathComponent("ch01.json")
        try Data("{}".utf8).write(to: meoURL)

        let model = EnterProofreadSheetModel(workspace: vm, peekSavedReference: { _ in nil })
        model.setReferenceURL(meoURL)

        let created = model.createProofreadCopy()
        XCTAssertFalse(created)
        XCTAssertEqual(dialogs.saveFileCount, 0)
        XCTAssertEqual(model.inlineErrorMessage, store.t("enter_proofread.error.json_reference_unsupported"))
    }

    @MainActor
    func testCreateProofreadCopyWithIndependentProjectNameCreatesBothFiles() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-create-v2")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ch01.txt")
        let destTxt = root.appendingPathComponent("ch01_proof.txt")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译内容")])

        dialogs.saveFileResults = [destTxt]

        let model = EnterProofreadSheetModel(workspace: vm, peekSavedReference: { _ in nil })
        model.setReferenceURL(refURL)
        model.customProofreadStem = "ch01_proof.txt"
        model.useIndependentProjectName = true
        model.customProjectStem = "custom_proj.proofread.json"

        let created = model.createProofreadCopy()
        XCTAssertTrue(created)
        XCTAssertEqual(dialogs.saveFileCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destTxt.path))
        let expectedProject = root.appendingPathComponent("custom_proj.proofread.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedProject.path))
        XCTAssertTrue(vm.isProofreadSession)
    }

    @MainActor
    func testUpgradeLegacyPairToV2UsesInjectedSaveDialogAndHandlesCancelAndSuccess() throws {
        let (vm, dialogs, store, suiteName) = try makeIsolatedWorkspace()
        defer { cleanupDefaults(suiteName) }

        let root = try makeTempDirectory(prefix: "lp-enter-upgrade-v2")
        defer { try? FileManager.default.removeItem(at: root) }
        let refURL = root.appendingPathComponent("ch01.txt")
        let proofURL = root.appendingPathComponent("ch01_校对.txt")
        let targetRawURL = root.appendingPathComponent("upgraded.json")
        try writeTranslationFile(to: refURL, presets: store.engineCreationPresets, pages: [("001.jpg", "原译")])
        try writeTranslationFile(to: proofURL, presets: store.engineCreationPresets, pages: [("001.jpg", "校对版")])

        let model = EnterProofreadSheetModel(
            workspace: vm,
            isProofreadProject: { _ in false },
            peekSavedReference: { _ in nil }
        )
        model.setReferenceURL(refURL)
        model.setProofreadURL(proofURL)

        // 1. User cancels save dialog
        dialogs.saveFileResults = [nil]
        XCTAssertFalse(model.upgradeLegacyPairToV2())
        XCTAssertEqual(dialogs.saveFileCount, 1)
        XCTAssertFalse(vm.isProofreadSession)

        // 2. User chooses target URL (normalized to .proofread.json)
        dialogs.saveFileResults = [targetRawURL]
        XCTAssertTrue(model.upgradeLegacyPairToV2())
        XCTAssertEqual(dialogs.saveFileCount, 2)
        let expectedProject = root.appendingPathComponent("upgraded.proofread.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedProject.path))
        XCTAssertTrue(vm.isProofreadSession)
    }
}
