import Combine
import Foundation
import LabelPlusEngine
import UniformTypeIdentifiers

/// Ephemeral workflow model for `MultiTranslationMergeSheet`.
/// Owns directory scanning cache, source deduplication, per-image candidate selections,
/// and merge execution so SwiftUI view re-evaluations never trigger repeated disk scans.
@MainActor
final class MultiTranslationMergeSheetModel: ObservableObject {
    enum SlotFilter: String, CaseIterable, Identifiable {
        case all
        case unmatched
        case conflicts

        var id: String { rawValue }

        func localizedTitle(for language: AppLanguage) -> String {
            switch self {
            case .all: return L10n.t("merge.filter.all", language: language)
            case .unmatched: return L10n.t("merge.filter.unmatched", language: language)
            case .conflicts: return L10n.t("merge.filter.conflicts", language: language)
            }
        }
    }

    @Published private(set) var imagesDirectory: URL?
    @Published private(set) var sources: [LoadedTranslationSource] = []
    @Published private(set) var plan: MultiTranslationMergePlan?
    @Published var includeUnmatchedDiskImages: Bool = true
    @Published var includeExtraNonDiskPages: Bool = false
    @Published var filter: SlotFilter = .all
    @Published private(set) var inlineError: String?

    private let workspace: WorkspaceViewModel
    private let initialDirectory: URL?
    private let initialFiles: [URL]
    private let scanImages: (URL) -> [String]

    private var diskImages: [String] = []
    private var selectionsByImageName: [String: TranslationCandidateID?] = [:]
    private var hasInitialized: Bool = false

    init(
        workspace: WorkspaceViewModel,
        initialDirectory: URL? = nil,
        initialFiles: [URL] = [],
        scanImages: @escaping (URL) -> [String] = ProjectImageScanner.scanImageFilenames(in:)
    ) {
        self.workspace = workspace
        self.initialDirectory = initialDirectory
        self.initialFiles = initialFiles
        self.scanImages = scanImages
    }

    var filteredDiskSlots: [ImageMergeSlot] {
        guard let plan else { return [] }
        switch filter {
        case .all: return plan.diskSlots
        case .unmatched: return plan.diskSlots.filter { !$0.isMatched }
        case .conflicts: return plan.diskSlots.filter(\.hasConflict)
        }
    }

    var canMerge: Bool {
        guard let plan else { return false }
        let hasDisk = plan.diskSlots.contains { includeUnmatchedDiskImages || $0.isMatched }
        let hasExtra = includeExtraNonDiskPages && plan.extraSlots.contains(where: \.isMatched)
        return (hasDisk || hasExtra) && !sources.isEmpty
    }

    private func t(_ key: String) -> String {
        workspace.settingsStore.t(key)
    }

    private func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: workspace.settingsStore.t(key), arguments: args)
    }

    // MARK: - Lifecycle & Intents

    func initializeIfNeeded() {
        guard !hasInitialized else { return }
        hasInitialized = true

        let resolvedDir = initialDirectory
            ?? initialFiles.first?.deletingLastPathComponent()
            ?? workspace.imagesDirectoryURL
        if let resolvedDir {
            imagesDirectory = resolvedDir
            diskImages = scanImages(resolvedDir)
        }

        if !initialFiles.isEmpty {
            loadAndAppendSources(initialFiles)
        }
        rebuildPlanUsingCachedDiskImages()
    }

    func chooseImageDirectory() {
        if let dir = workspace.dialogs.chooseDirectory(
            title: t("merge.panel.choose_dir.title"),
            prompt: t("merge.panel.choose_dir.prompt"),
            initialDirectory: imagesDirectory ?? workspace.imagesDirectoryURL
        ) {
            setImagesDirectory(dir)
        }
    }

    func setImagesDirectory(_ dir: URL) {
        imagesDirectory = dir
        inlineError = nil
        diskImages = scanImages(dir)
        rebuildPlanUsingCachedDiskImages()
    }

    func refreshImageDirectory() {
        guard let dir = imagesDirectory else { return }
        inlineError = nil
        diskImages = scanImages(dir)
        rebuildPlanUsingCachedDiskImages()
    }

    func addTranslationFiles() {
        let urls = workspace.dialogs.chooseOpenFiles(
            title: t("merge.panel.add_files.title"),
            prompt: t("merge.panel.add_files.prompt"),
            allowedContentTypes: [.plainText, .json],
            initialDirectory: imagesDirectory ?? sources.last?.url.deletingLastPathComponent(),
            allowsMultipleSelection: true
        )
        appendSourceURLs(urls)
    }

    func appendSourceURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        inlineError = nil
        loadAndAppendSources(urls)
        rebuildPlanUsingCachedDiskImages()
    }

    func removeSource(_ id: UUID) {
        sources.removeAll { $0.id == id }
        for (key, value) in selectionsByImageName where value?.sourceID == id {
            selectionsByImageName.removeValue(forKey: key)
        }
        rebuildPlanUsingCachedDiskImages()
    }

    func selectCandidate(_ candidateID: TranslationCandidateID?, for imageName: String) {
        selectionsByImageName[imageName] = candidateID
        plan = plan?.updatingSelection(candidateID, for: imageName)
    }

    @discardableResult
    func mergeIntoEditing() -> Bool {
        guard let plan else { return false }
        inlineError = nil
        let folderStem = plan.imagesDirectory.lastPathComponent
        let suggestedStem = folderStem.isEmpty
            ? t("merge.save.default_stem")
            : f("merge.save.suggested_stem", folderStem)
        guard let picked = workspace.dialogs.chooseNewTranslationDestination(
            initialFormat: workspace.settingsStore.defaultSaveFormat,
            initialDirectory: plan.imagesDirectory,
            title: t("merge.save.title"),
            prompt: t("merge.save.prompt"),
            suggestedStem: suggestedStem,
            message: f("merge.save.message", sources.count)
        ) else { return false }

        let rawURL = picked.rawURL
        let finalURL = picked.finalURL
        let chosenFormat = picked.format

        // Guard against overwriting read-only reference translation file before overwrite prompt
        if workspace.reviewMode.isInProofreadSession,
           let refURL = workspace.referenceTranslationURL,
           finalURL.standardizedFileURL == refURL.standardizedFileURL {
            inlineError = f("merge.error.overwrite_readonly_ref", refURL.lastPathComponent)
            return false
        }

        // Secondary overwrite confirmation if extension normalization changed rawURL to an existing file
        if finalURL.standardizedFileURL != rawURL.standardizedFileURL,
           FileManager.default.fileExists(atPath: finalURL.path) {
            guard workspace.dialogs.confirmBinary(
                title: f("merge.overwrite.title", finalURL.lastPathComponent),
                message: t("merge.overwrite.message"),
                primaryTitle: t("merge.overwrite.confirm"),
                secondaryTitle: t("common.cancel"),
                style: .warning
            ) else { return false }
        }

        do {
            try workspace.mergeAndSaveForEditing(
                plan: plan,
                destinationURL: finalURL,
                format: chosenFormat,
                includeUnmatchedDiskImages: includeUnmatchedDiskImages,
                includeExtraNonDiskPages: includeExtraNonDiskPages,
                sourceCount: sources.count
            )
            return true
        } catch {
            inlineError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func mergeAndCreateProofreadProject() -> Bool {
        guard let plan else { return false }
        inlineError = nil
        do {
            let merged = try MultiTranslationMergeService.buildMergedSession(
                plan: plan,
                includeUnmatchedDiskImages: includeUnmatchedDiskImages,
                includeExtraNonDiskPages: includeExtraNonDiskPages,
                presets: workspace.settingsStore.engineColorMatchingPresets,
                defaultFormat: .lpText
            )
            let lpText = merged.exportLpText()
            let folderStem = plan.imagesDirectory.lastPathComponent
            let suggestedName = "\(folderStem)\(t("merge.default_proofread_suffix"))"
            guard let destination = workspace.dialogs.chooseSaveFile(
                title: t("merge.panel.create_proofread.title"),
                prompt: t("merge.panel.create_proofread.prompt"),
                defaultName: suggestedName,
                initialDirectory: plan.imagesDirectory,
                allowedContentTypes: [.plainText],
                message: f("merge.panel.create_proofread.message", sources.count)
            ) else { return false }

            if workspace.createProofreadProject(
                lpText: lpText,
                proofreadURL: destination,
                referenceURL: nil,
                confirmSwitch: { true }
            ) {
                workspace.imagesDirectoryURL = plan.imagesDirectory
                return true
            } else if let err = workspace.lastErrorMessage {
                inlineError = err
            }
            return false
        } catch {
            inlineError = error.localizedDescription
            return false
        }
    }

    // MARK: - Private Helpers

    private func loadAndAppendSources(_ urls: [URL]) {
        var existingPaths = Set(sources.map { $0.url.standardizedFileURL.path })
        var errors: [String] = []

        for url in urls {
            let key = url.standardizedFileURL.path
            guard !existingPaths.contains(key) else { continue }
            do {
                let loaded = try MultiTranslationMergeService.loadSource(from: url)
                sources.append(loaded)
                existingPaths.insert(key)
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        if !errors.isEmpty {
            inlineError = errors.joined(separator: "；")
        }
    }

    private func rebuildPlanUsingCachedDiskImages() {
        guard let dir = imagesDirectory else {
            plan = nil
            return
        }
        plan = MultiTranslationMergeService.buildPlan(
            imagesDirectory: dir,
            diskImages: diskImages,
            sources: sources,
            existingSelections: selectionsByImageName
        )
    }
}
