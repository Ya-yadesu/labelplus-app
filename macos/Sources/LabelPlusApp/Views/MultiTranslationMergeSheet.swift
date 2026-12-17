import AppKit
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

/// Interactive organizer sheet for loading multiple translator `.txt` / `.json` files against
/// a project image directory, inspecting per-image matches & source provenance, resolving overlaps,
/// and merging into either normal editing or a v2 proofread project.
struct MultiTranslationMergeSheet: View {
    private enum SlotFilter: String, CaseIterable, Identifiable {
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

    @ObservedObject var viewModel: WorkspaceViewModel
    let initialDirectory: URL?
    let initialFiles: [URL]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    @State private var imagesDirectory: URL?
    @State private var sources: [LoadedTranslationSource] = []
    @State private var selectionsByImageName: [String: TranslationCandidateID?] = [:]
    @State private var includeUnmatchedDiskImages: Bool = true
    @State private var includeExtraNonDiskPages: Bool = false
    @State private var filter: SlotFilter = .all
    @State private var inlineError: String?

    private func t(_ key: String) -> String {
        viewModel.settingsStore.t(key)
    }

    private func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: viewModel.settingsStore.t(key), arguments: args)
    }

    private var plan: MultiTranslationMergePlan? {
        guard let dir = imagesDirectory else { return nil }
        return MultiTranslationMergeService.buildPlan(
            imagesDirectory: dir,
            sources: sources,
            existingSelections: selectionsByImageName
        )
    }

    private var filteredDiskSlots: [ImageMergeSlot] {
        guard let plan else { return [] }
        switch filter {
        case .all: return plan.diskSlots
        case .unmatched: return plan.diskSlots.filter { !$0.isMatched }
        case .conflicts: return plan.diskSlots.filter(\.hasConflict)
        }
    }

    private var canMerge: Bool {
        guard let plan else { return false }
        let hasDisk = plan.diskSlots.contains { includeUnmatchedDiskImages || $0.isMatched }
        let hasExtra = includeExtraNonDiskPages && plan.extraSlots.contains(where: \.isMatched)
        return (hasDisk || hasExtra) && !sources.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(t("merge.title"))
                    .font(DS.Typography.sheetTitle)
                Text(t("merge.subtitle"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DSSeparator(.horizontal, weight: .subtle)

            // Step 1: Project image directory picker
            HStack(spacing: DS.Spacing.sm + 2) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(DS.Colors.accent)
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(t("merge.step1.title"))
                        .font(DS.Typography.captionMedium)
                    if let dir = imagesDirectory {
                        Text(dir.path)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(t("merge.step1.unselected"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.warning)
                    }
                }
                Spacer()
                Button(imagesDirectory == nil ? t("merge.step1.choose") : t("merge.step1.change")) {
                    chooseImageDirectory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(DS.Spacing.sm + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )

            // Step 2: Loaded translation source files
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(f("merge.step2.title", sources.count))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button {
                        addTranslationFiles()
                    } label: {
                        Label(t("merge.step2.add"), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if sources.isEmpty {
                    Text(t("merge.step2.empty_hint"))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .padding(.vertical, 4)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(sources) { src in
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .font(.caption2)
                                        .foregroundStyle(Color.accentColor)
                                    Text(src.fileName)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(f("merge.step2.source_stats", src.nonEmptyPageCount, src.totalLabelCount))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(Color.secondary)
                                    Button {
                                        removeSource(src.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, DS.Spacing.sm)
                                .padding(.vertical, DS.Spacing.xs)
                                .background(
                                    Capsule()
                                        .fill(ds.controlSubtleFill)
                                )
                            }
                        }
                    }
                }
            }
            .padding(DS.Spacing.sm + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )

            if let inlineError, !inlineError.isEmpty {
                Label(inlineError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }

            // Step 3: Per-image match status table
            if let plan {
                HStack(spacing: 10) {
                    Text(f("merge.stats.total", plan.totalDiskImages))
                        .font(.caption.weight(.semibold))
                    Label(f("merge.stats.matched", plan.matchedDiskImages), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.green)
                    if plan.unmatchedDiskImages > 0 {
                        Label(f("merge.stats.unmatched", plan.unmatchedDiskImages), systemImage: "circle.dashed")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    if plan.conflictDiskImages > 0 {
                        Label(f("merge.stats.conflicts", plan.conflictDiskImages), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }

                    Spacer()

                    Picker("", selection: $filter) {
                        ForEach(SlotFilter.allCases) { item in
                            Text(item.localizedTitle(for: viewModel.settingsStore.appLanguage)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        if filteredDiskSlots.isEmpty {
                            Text(plan.totalDiskImages == 0 ? t("merge.empty.no_images") : t("merge.empty.filtered"))
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(filteredDiskSlots) { slot in
                                slotRow(slot)
                            }
                        }

                        if !plan.extraSlots.isEmpty && filter == .all {
                            Divider()
                                .padding(.vertical, 4)
                            HStack {
                                Text(f("merge.extra.header", plan.extraSlots.count))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.orange)
                                Spacer()
                                Toggle(t("merge.extra.keep_toggle"), isOn: $includeExtraNonDiskPages)
                                    .font(.caption)
                            }
                            ForEach(plan.extraSlots) { slot in
                                slotRow(slot)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
            } else {
                Spacer()
            }

            Toggle(t("merge.keep_unmatched_toggle"), isOn: $includeUnmatchedDiskImages)
                .font(.caption)

            DSSeparator(.horizontal, weight: .subtle)

            HStack {
                Button(t("common.cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(t("merge.action.edit")) {
                    mergeIntoEditing()
                }
                .buttonStyle(.bordered)
                .disabled(!canMerge)

                Button(t("merge.action.proofread")) {
                    mergeAndCreateProofreadProject()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canMerge)
            }
        }
        .padding(DS.Spacing.xl)
        .frame(width: 740, height: 600)
        .background(ds.panelBackground)
        .onAppear {
            initializeFromInputs()
        }
    }

    private func slotRow(_ slot: ImageMergeSlot) -> some View {
        HStack(spacing: 10) {
            if !slot.isOnDisk {
                Image(systemName: "questionmark.square.dashed")
                    .foregroundStyle(Color.orange)
                    .frame(width: 16)
            } else if slot.hasConflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
                    .frame(width: 16)
            } else if slot.isMatched {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                    .frame(width: 16)
            } else {
                Image(systemName: "circle.dashed")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 16)
            }

            Text(slot.imageName)
                .font(.callout.monospaced())
                .frame(width: 160, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)

            if slot.candidates.isEmpty {
                Text(t("merge.slot.unmatched"))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Spacer()
            } else if slot.candidates.count == 1, let only = slot.candidates.first {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(only.sourceFileName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                        Text(f("merge.slot.label_count", only.labelCount))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                    if !only.firstLinePreview.isEmpty {
                        Text(only.firstLinePreview)
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            } else {
                Picker(
                    "",
                    selection: Binding<TranslationCandidateID?>(
                        get: { slot.selectedCandidateID },
                        set: { selectionsByImageName[slot.imageName] = $0 }
                    )
                ) {
                    ForEach(slot.candidates) { cand in
                        let pathHint = (slot.hasSameSourceMultipleMatches || cand.pageNameInSource != slot.imageName)
                            ? " [\(cand.pageNameInSource)]"
                            : ""
                        let snippet = cand.firstLinePreview.isEmpty ? "" : " · \(cand.firstLinePreview)"
                        Text("\(cand.sourceFileName)\(pathHint)（\(cand.labelCount)条\(snippet)）")
                            .tag(Optional(cand.id))
                    }
                    Text(t("merge.slot.skip")).tag(TranslationCandidateID?.none)
                }
                .labelsHidden()
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs + 2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(
                    slot.hasConflict ? DS.Colors.warning.opacity(0.45) : ds.subtleSeparator,
                    lineWidth: 0.75
                )
        )
    }

    // MARK: - Actions

    private func initializeFromInputs() {
        if imagesDirectory == nil {
            imagesDirectory = initialDirectory
                ?? initialFiles.first?.deletingLastPathComponent()
                ?? viewModel.imagesDirectoryURL
        }
        if sources.isEmpty && !initialFiles.isEmpty {
            appendSourceURLs(initialFiles)
        }
    }

    private func chooseImageDirectory() {
        if let dir = WorkspaceDialogService.chooseDirectory(
            title: "选择项目图片目录",
            prompt: "选择目录",
            initialDirectory: imagesDirectory ?? viewModel.imagesDirectoryURL
        ) {
            imagesDirectory = dir
            inlineError = nil
        }
    }

    private func addTranslationFiles() {
        let urls = WorkspaceDialogService.chooseOpenFiles(
            title: "添加翻译文件（可多选 .txt / .json）",
            prompt: "添加",
            allowedContentTypes: [.plainText, .json],
            initialDirectory: imagesDirectory ?? sources.last?.url.deletingLastPathComponent(),
            allowsMultipleSelection: true
        )
        appendSourceURLs(urls)
    }

    private func appendSourceURLs(_ urls: [URL]) {
        inlineError = nil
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

    private func removeSource(_ id: UUID) {
        sources.removeAll { $0.id == id }
        for (key, value) in selectionsByImageName where value?.sourceID == id {
            selectionsByImageName.removeValue(forKey: key)
        }
    }

    private func mergeIntoEditing() {
        guard let plan else { return }
        inlineError = nil
        let folderStem = plan.imagesDirectory.lastPathComponent
        let suggestedStem = folderStem.isEmpty ? "合并翻译" : "\(folderStem)_合并"
        guard let picked = WorkspaceDialogService.chooseNewTranslationDestination(
            initialFormat: viewModel.settingsStore.defaultSaveFormat,
            initialDirectory: plan.imagesDirectory,
            title: "合并并保存翻译文件",
            prompt: "保存并编辑",
            suggestedStem: suggestedStem,
            message: "将把 \(sources.count) 份翻译文件合并并保存到指定位置后进入编辑。"
        ) else { return }

        let rawURL = picked.rawURL
        let finalURL = picked.finalURL
        let chosenFormat = picked.format

        // Guard against overwriting read-only reference translation file in proofread mode
        if viewModel.reviewMode.isInProofreadSession,
           let refURL = viewModel.referenceTranslationURL,
           finalURL.standardizedFileURL == refURL.standardizedFileURL {
            inlineError = "校对模式下禁止覆盖只读的原翻译稿「\(refURL.lastPathComponent)」。"
            return
        }

        // Secondary overwrite confirmation if extension normalization changed rawURL to an existing file
        if finalURL.standardizedFileURL != rawURL.standardizedFileURL,
           FileManager.default.fileExists(atPath: finalURL.path) {
            guard WorkspaceDialogService.confirmBinary(
                title: "文件「\(finalURL.lastPathComponent)」已存在",
                message: "合并后的翻译将覆盖该已有文件，是否继续？",
                primaryTitle: "覆盖",
                secondaryTitle: "取消",
                style: .warning
            ) else { return }
        }

        do {
            let merged = try MultiTranslationMergeService.buildMergedSession(
                plan: plan,
                includeUnmatchedDiskImages: includeUnmatchedDiskImages,
                includeExtraNonDiskPages: includeExtraNonDiskPages,
                presets: viewModel.settingsStore.engineColorMatchingPresets,
                defaultFormat: chosenFormat.engineFormat
            )
            try merged.saveToFile(path: finalURL.path, format: chosenFormat.engineFormat)
            merged.markSaved()
            viewModel.applyMergedTranslationSession(
                merged,
                fileURL: finalURL,
                imagesDirectory: plan.imagesDirectory,
                sourceCount: sources.count,
                matchedCount: plan.matchedDiskImages
            )
            dismiss()
        } catch {
            inlineError = error.localizedDescription
        }
    }

    private func mergeAndCreateProofreadProject() {
        guard let plan else { return }
        inlineError = nil
        do {
            let merged = try MultiTranslationMergeService.buildMergedSession(
                plan: plan,
                includeUnmatchedDiskImages: includeUnmatchedDiskImages,
                includeExtraNonDiskPages: includeExtraNonDiskPages,
                presets: viewModel.settingsStore.engineColorMatchingPresets,
                defaultFormat: .lpText
            )
            let lpText = merged.exportLpText()
            let folderStem = plan.imagesDirectory.lastPathComponent
            let suggestedName = "\(folderStem)_合并校对.txt"
            guard let destination = WorkspaceDialogService.chooseSaveFile(
                title: "合并并创建校对工程（选择校对稿 .txt）",
                prompt: "创建校对工程",
                defaultName: suggestedName,
                initialDirectory: plan.imagesDirectory,
                allowedContentTypes: [.plainText],
                message: "将把 \(sources.count) 份翻译文件合并为基准层，并立即创建 v2 校对工程。"
            ) else { return }

            if viewModel.createProofreadProject(
                lpText: lpText,
                proofreadURL: destination,
                referenceURL: nil,
                confirmSwitch: { true }
            ) {
                viewModel.imagesDirectoryURL = plan.imagesDirectory
                dismiss()
            } else if let err = viewModel.lastErrorMessage {
                inlineError = err
            }
        } catch {
            inlineError = error.localizedDescription
        }
    }
}
