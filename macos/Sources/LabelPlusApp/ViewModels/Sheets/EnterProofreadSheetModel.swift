import Combine
import Foundation
import LabelPlusEngine
import UniformTypeIdentifiers

/// Ephemeral workflow model for `EnterProofreadSheet`.
/// Owns file slot state, cached file-existence flags, role switching, naming/template resolution,
/// and proofread entry/creation/upgrade orchestration so SwiftUI view evaluations perform zero disk I/O.
@MainActor
final class EnterProofreadSheetModel: ObservableObject {
    enum CurrentFileRole: String, CaseIterable, Identifiable, Hashable {
        case translation
        case proofread

        var id: String { rawValue }

        func localizedTitle(for language: AppLanguage) -> String {
            switch self {
            case .translation: return L10n.t("enter_proofread.role.translation", language: language)
            case .proofread: return L10n.t("enter_proofread.role.proofread", language: language)
            }
        }
    }

    enum LowerSlotStage: Equatable {
        case error(String)
        case createProject
        case readyV2Project
        case readyLegacyPair
        case guidance(String)
    }

    @Published private(set) var selectedReferenceURL: URL?
    @Published private(set) var selectedProofreadURL: URL?
    @Published private(set) var autoFilledReferenceFromHistory: Bool
    @Published private(set) var currentFileRole: CurrentFileRole
    @Published private(set) var inlineErrorMessage: String?
    @Published private(set) var selectedProofreadIsProject: Bool
    @Published var customProofreadStem: String
    @Published var useIndependentProjectName: Bool = false
    @Published var customProjectStem: String

    @Published private(set) var referenceFileExists: Bool
    @Published private(set) var proofreadFileExists: Bool

    private let workspace: WorkspaceViewModel
    private let fileExists: (String) -> Bool
    private let isProofreadProject: (String) -> Bool
    private let peekSavedReference: (URL) -> URL?

    init(
        workspace: WorkspaceViewModel,
        fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        isProofreadProject: @escaping (String) -> Bool = isProofreadProjectFile(path:),
        peekSavedReference: @escaping (URL) -> URL? = ReviewProgressStore.peekSavedReferenceURL(for:)
    ) {
        self.workspace = workspace
        self.fileExists = fileExists
        self.isProofreadProject = isProofreadProject
        self.peekSavedReference = peekSavedReference

        var role: CurrentFileRole = .translation
        var refURL: URL? = nil
        var proofURL: URL? = nil
        var proofIsProject = false
        var autoFilled = false

        if let openURL = workspace.currentFileURL {
            if isProofreadProject(openURL.path) {
                role = .proofread
                proofURL = openURL
                proofIsProject = true
            } else if let savedRef = peekSavedReference(openURL) {
                role = .proofread
                proofURL = openURL
                refURL = savedRef
                autoFilled = true
            } else {
                role = .translation
                refURL = openURL
            }
        }

        let suggestedStem: String
        if let ref = refURL {
            suggestedStem = ReviewProgressStore.suggestedProofreadCopyURL(for: ref)
                .deletingPathExtension()
                .lastPathComponent
        } else {
            suggestedStem = workspace.settingsStore.t("enter_proofread.default_untitled_stem")
        }

        self.currentFileRole = role
        self.selectedReferenceURL = refURL
        self.selectedProofreadURL = proofURL
        self.selectedProofreadIsProject = proofIsProject
        self.autoFilledReferenceFromHistory = autoFilled
        self.customProofreadStem = suggestedStem
        self.customProjectStem = suggestedStem
        self.referenceFileExists = refURL.map { fileExists($0.path) } ?? false
        self.proofreadFileExists = proofURL.map { fileExists($0.path) } ?? false
    }

    // MARK: - Derived State (Pure — Zero Disk I/O)

    private func t(_ key: String) -> String {
        workspace.settingsStore.t(key)
    }

    private func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: workspace.settingsStore.t(key), arguments: args)
    }

    var openDocumentURL: URL? {
        workspace.currentFileURL
    }

    var untitledDocumentCanProvideCopy: Bool {
        openDocumentURL == nil && workspace.hasOpenDocumentForProofread
    }

    var isSameFileSelected: Bool {
        guard let ref = selectedReferenceURL, let proof = selectedProofreadURL else {
            return false
        }
        return ref.standardizedFileURL == proof.standardizedFileURL
    }

    var proofreadIsProject: Bool {
        selectedProofreadIsProject
    }

    var canConfirm: Bool {
        guard let proof = selectedProofreadURL, proofreadFileExists else { return false }
        if proofreadIsProject {
            return true
        }
        guard let ref = selectedReferenceURL else { return false }
        return ref.standardizedFileURL != proof.standardizedFileURL && referenceFileExists
    }

    var canCreateCopy: Bool {
        selectedProofreadURL == nil && (selectedReferenceURL != nil || untitledDocumentCanProvideCopy)
    }

    var referenceHelperText: String? {
        if autoFilledReferenceFromHistory {
            return t("enter_proofread.ref_auto_history")
        }
        if let ref = selectedReferenceURL,
           ref.standardizedFileURL == openDocumentURL?.standardizedFileURL {
            return t("enter_proofread.ref_auto_current")
        }
        return nil
    }

    var canUpgradeLegacyPairToV2: Bool {
        canConfirm
            && !proofreadIsProject
            && selectedReferenceURL != nil
            && selectedProofreadURL?.pathExtension.lowercased() == "txt"
    }

    var lowerSlotStage: LowerSlotStage {
        if isSameFileSelected {
            return .error(t("enter_proofread.error_same_file"))
        }
        if let message = inlineErrorMessage, !message.isEmpty {
            return .error(message)
        }
        if canCreateCopy {
            return .createProject
        }
        if canConfirm {
            return proofreadIsProject ? .readyV2Project : .readyLegacyPair
        }
        if selectedReferenceURL == nil && selectedProofreadURL != nil && !proofreadIsProject {
            return .guidance(t("enter_proofread.need_ref_hint"))
        }
        return .guidance(t("enter_proofread.need_proofread_hint"))
    }

    // MARK: - Selection & Role Intents

    func setCurrentFileRole(_ role: CurrentFileRole) {
        currentFileRole = role
        inlineErrorMessage = nil

        guard let url = openDocumentURL else { return }
        if selectedReferenceURL?.standardizedFileURL == url.standardizedFileURL {
            updateReferenceURL(nil)
        }
        if selectedProofreadURL?.standardizedFileURL == url.standardizedFileURL {
            updateProofreadURL(nil, isProject: false)
        }

        switch role {
        case .translation:
            updateReferenceURL(url)
            autoFilledReferenceFromHistory = false
            refreshDefaultCustomNames()
        case .proofread:
            updateProofreadURL(url, isProject: isProofreadProject(url.path))
            if selectedReferenceURL == nil,
               let savedRef = peekSavedReference(url) {
                updateReferenceURL(savedRef)
                autoFilledReferenceFromHistory = true
            }
        }
    }

    func pickReferenceFile() {
        let initialDir = selectedReferenceURL?.deletingLastPathComponent()
            ?? selectedProofreadURL?.deletingLastPathComponent()
            ?? openDocumentURL?.deletingLastPathComponent()
            ?? workspace.imagesDirectoryURL
        guard let url = pickTranslationOrProofreadFile(
            title: t("enter_proofread.ref_placeholder"),
            initialDirectory: initialDir
        ) else { return }
        setReferenceURL(url)
    }

    func setReferenceURL(_ url: URL) {
        updateReferenceURL(url)
        autoFilledReferenceFromHistory = false
        inlineErrorMessage = nil
        refreshDefaultCustomNames()
    }

    func pickProofreadFile() {
        let initialDir = selectedProofreadURL?.deletingLastPathComponent()
            ?? selectedReferenceURL?.deletingLastPathComponent()
            ?? openDocumentURL?.deletingLastPathComponent()
            ?? workspace.imagesDirectoryURL
        guard let url = pickTranslationOrProofreadFile(
            title: t("enter_proofread.proof_placeholder"),
            initialDirectory: initialDir
        ) else { return }
        setProofreadURL(url)
    }

    func setProofreadURL(_ url: URL) {
        updateProofreadURL(url, isProject: isProofreadProject(url.path))
        inlineErrorMessage = nil
        if selectedReferenceURL == nil,
           let savedRef = peekSavedReference(url) {
            updateReferenceURL(savedRef)
            autoFilledReferenceFromHistory = true
        }
    }

    func importProofreadProject() {
        let dir = selectedProofreadURL?.deletingLastPathComponent()
            ?? openDocumentURL?.deletingLastPathComponent()
            ?? workspace.imagesDirectoryURL
        guard let url = workspace.dialogs.chooseOpenFile(
            title: t("enter_proofread.panel.import_project.title"),
            allowedContentTypes: [.json],
            initialDirectory: dir
        ) else { return }

        guard isProofreadProject(url.path) else {
            inlineErrorMessage = f("enter_proofread.error.invalid_v2_project", url.lastPathComponent)
            return
        }

        updateProofreadURL(url, isProject: true)
        autoFilledReferenceFromHistory = false
        inlineErrorMessage = nil
    }

    func applyExportTemplateToCustomName() {
        let refDir = selectedReferenceURL?.deletingLastPathComponent() ?? workspace.imagesDirectoryURL
        let resolved = ExportTemplateFormatter.resolveBaseName(
            useTemplate: true,
            template: workspace.settingsStore.exportNameTemplate,
            currentFileURL: selectedReferenceURL ?? openDocumentURL,
            imagesDirectoryURL: refDir
        )
        customProofreadStem = resolved
    }

    // MARK: - Execution Intents (Return true on success so View handles dismiss)

    @discardableResult
    func upgradeLegacyPairToV2() -> Bool {
        guard let ref = selectedReferenceURL,
              let proof = selectedProofreadURL,
              !proofreadIsProject else { return false }
        inlineErrorMessage = nil

        let defaultName = "\(proof.deletingPathExtension().lastPathComponent).proofread.json"
        guard let rawURL = workspace.dialogs.chooseSaveFile(
            title: t("proofread.upgrade.panel_title"),
            defaultName: defaultName,
            initialDirectory: proof.deletingLastPathComponent(),
            allowedContentTypes: [.json],
            message: t("proofread.upgrade.panel_message"),
            canCreateDirectories: true
        ) else { return false }

        let projectURL = rawURL.lastPathComponent.lowercased().hasSuffix(".proofread.json")
            ? rawURL
            : rawURL.deletingPathExtension().appendingPathExtension("proofread.json")
        let overwrite = fileExists(projectURL.path)

        if workspace.upgradeLegacyDualFileToV2ProofreadProject(
            referenceURL: ref,
            proofreadURL: proof,
            projectURL: projectURL,
            overwrite: overwrite
        ) {
            return true
        }
        if let message = workspace.lastErrorMessage, !message.isEmpty {
            inlineErrorMessage = message
        }
        return false
    }

    @discardableResult
    func confirmSelection() -> Bool {
        guard let proof = selectedProofreadURL else { return false }
        inlineErrorMessage = nil

        if proofreadIsProject {
            if workspace.openProofreadProject(url: proof) {
                return true
            }
            if let message = workspace.lastErrorMessage, !message.isEmpty {
                inlineErrorMessage = message
            }
            return false
        }

        guard let ref = selectedReferenceURL else { return false }
        let projectURL = proof.deletingPathExtension().appendingPathExtension("proofread.json")
        if fileExists(projectURL.path) {
            inlineErrorMessage = f("enter_proofread.error.sibling_project_exists", projectURL.lastPathComponent)
            return false
        }

        let entered: Bool
        if proof.standardizedFileURL == openDocumentURL?.standardizedFileURL {
            entered = workspace.enterProofreadModeWithReference(referenceURL: ref)
        } else {
            entered = workspace.enterProofreadModeWithPair(referenceURL: ref, proofreadURL: proof)
        }

        if entered {
            return true
        }
        if let message = workspace.lastErrorMessage, !message.isEmpty {
            inlineErrorMessage = message
        }
        return false
    }

    @discardableResult
    func createProofreadCopy() -> Bool {
        inlineErrorMessage = nil

        if let ref = selectedReferenceURL, ref.pathExtension.lowercased() == "json" {
            inlineErrorMessage = t("enter_proofread.error.json_reference_unsupported")
            return false
        }
        guard selectedReferenceURL != nil || untitledDocumentCanProvideCopy else {
            return false
        }

        let sanitizedProofStem = ExportTemplateFormatter
            .sanitizeTemplate(customProofreadStem)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ".txt", with: "", options: [.caseInsensitive, .anchored, .backwards])
        let defaultDirectory: URL
        let fallbackStem: String
        if let ref = selectedReferenceURL {
            let suggested = ReviewProgressStore.suggestedProofreadCopyURL(for: ref)
            defaultDirectory = suggested.deletingLastPathComponent()
            fallbackStem = suggested.deletingPathExtension().lastPathComponent
        } else {
            defaultDirectory = workspace.imagesDirectoryURL
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            fallbackStem = t("enter_proofread.default_untitled_stem")
        }
        let chosenStem = sanitizedProofStem.isEmpty ? fallbackStem : sanitizedProofStem

        guard let destination = workspace.dialogs.chooseSaveFile(
            title: t("enter_proofread.panel.create_project.title"),
            prompt: t("enter_proofread.panel.create_project.prompt"),
            defaultName: "\(chosenStem).txt",
            initialDirectory: defaultDirectory,
            allowedContentTypes: [.plainText],
            message: t("enter_proofread.panel.create_project.message")
        ) else { return false }

        let projectURL: URL?
        if useIndependentProjectName {
            let rawProj = ExportTemplateFormatter
                .sanitizeTemplate(customProjectStem)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let strippedProj: String
            if rawProj.lowercased().hasSuffix(".proofread.json") {
                strippedProj = String(rawProj.dropLast(".proofread.json".count))
            } else if rawProj.lowercased().hasSuffix(".json") {
                strippedProj = String(rawProj.dropLast(".json".count))
            } else {
                strippedProj = rawProj
            }
            if !strippedProj.isEmpty {
                projectURL = destination
                    .deletingLastPathComponent()
                    .appendingPathComponent("\(strippedProj).proofread.json")
            } else {
                projectURL = nil
            }
        } else {
            projectURL = nil
        }

        let lpText: String
        if let ref = selectedReferenceURL {
            if ref.standardizedFileURL == openDocumentURL?.standardizedFileURL {
                lpText = workspace.currentLpText()
            } else {
                do {
                    lpText = try String(contentsOf: ref, encoding: .utf8)
                } catch {
                    inlineErrorMessage = error.localizedDescription
                    return false
                }
            }
        } else {
            lpText = workspace.currentLpText()
        }

        if workspace.createProofreadProject(
            lpText: lpText,
            proofreadURL: destination,
            projectURL: projectURL,
            referenceURL: selectedReferenceURL
        ) {
            return true
        }
        if let message = workspace.lastErrorMessage, !message.isEmpty {
            inlineErrorMessage = message
        }
        return false
    }

    // MARK: - Private Helpers

    private func updateReferenceURL(_ url: URL?) {
        selectedReferenceURL = url
        referenceFileExists = url.map { fileExists($0.path) } ?? false
    }

    private func updateProofreadURL(_ url: URL?, isProject: Bool) {
        selectedProofreadURL = url
        selectedProofreadIsProject = isProject
        proofreadFileExists = url.map { fileExists($0.path) } ?? false
    }

    private func refreshDefaultCustomNames() {
        let suggested: String
        if let ref = selectedReferenceURL {
            suggested = ReviewProgressStore.suggestedProofreadCopyURL(for: ref)
                .deletingPathExtension()
                .lastPathComponent
        } else {
            suggested = t("enter_proofread.default_untitled_stem")
        }
        customProofreadStem = suggested
        if customProjectStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            customProjectStem = suggested
        }
    }

    private func pickTranslationOrProofreadFile(title: String, initialDirectory: URL?) -> URL? {
        workspace.dialogs.chooseOpenFile(
            title: title,
            allowedContentTypes: [.plainText, .json],
            initialDirectory: initialDirectory
        )
    }
}
