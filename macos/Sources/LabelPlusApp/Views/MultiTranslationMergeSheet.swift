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

        var title: String {
            switch self {
            case .all: return "全部图片"
            case .unmatched: return "未匹配"
            case .conflicts: return "多文件重叠"
            }
        }
    }

    @ObservedObject var viewModel: WorkspaceViewModel
    let initialDirectory: URL?
    let initialFiles: [URL]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var imagesDirectory: URL?
    @State private var sources: [LoadedTranslationSource] = []
    @State private var selectionsByImageName: [String: TranslationCandidateID?] = [:]
    @State private var includeUnmatchedDiskImages: Bool = true
    @State private var includeExtraNonDiskPages: Bool = false
    @State private var filter: SlotFilter = .all
    @State private var inlineError: String?

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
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
        VStack(alignment: .leading, spacing: 14) {
            ThemeSheetHeader(
                icon: "doc.on.doc.fill",
                tint: .accentColor,
                title: "合并多个翻译文件",
                subtitle: "先确定项目图片目录，再载入多位翻译分工产生的 .txt / .json 文件，核对每张图片的匹配来源后一键合并。"
            )

            palette.horizontalHairline

            // Step 1: Project image directory picker
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("1. 项目图片目录")
                        .font(.caption.weight(.semibold))
                    if let dir = imagesDirectory {
                        Text(dir.path)
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("尚未选择项目图片目录")
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                    }
                }
                Spacer()
                Button(imagesDirectory == nil ? "选择目录…" : "更改目录…") {
                    chooseImageDirectory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                    .fill(palette.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                    .strokeBorder(palette.hairline, lineWidth: 0.8)
            )

            // Step 2: Loaded translation source files
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("2. 已载入的翻译文件（\(sources.count) 份）")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button {
                        addTranslationFiles()
                    } label: {
                        Label("添加翻译文件…", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if sources.isEmpty {
                    Text("点击右侧「添加翻译文件…」可一次多选多个 .txt 或 MEO .json 文件。")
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
                                    Text("(\(src.nonEmptyPageCount)页/\(src.totalLabelCount)条)")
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
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(palette.controlTrayFill)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(palette.controlTrayStroke, lineWidth: 0.75)
                                )
                            }
                        }
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                    .fill(palette.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                    .strokeBorder(palette.hairline, lineWidth: 0.8)
            )

            if let inlineError, !inlineError.isEmpty {
                Label(inlineError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }

            // Step 3: Per-image match status table
            if let plan {
                HStack(spacing: 10) {
                    Text("共 \(plan.totalDiskImages) 张图片")
                        .font(.caption.weight(.semibold))
                    Label("已匹配 \(plan.matchedDiskImages)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.green)
                    if plan.unmatchedDiskImages > 0 {
                        Label("未匹配 \(plan.unmatchedDiskImages)", systemImage: "circle.dashed")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    if plan.conflictDiskImages > 0 {
                        Label("多文件重叠 \(plan.conflictDiskImages)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }

                    Spacer()

                    Picker("", selection: $filter) {
                        ForEach(SlotFilter.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        if filteredDiskSlots.isEmpty {
                            Text(plan.totalDiskImages == 0 ? "所选目录中未找到受支持的图片文件。" : "当前筛选条件下没有图片。")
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
                                Text("翻译文件中存在、但当前目录未找到对应图片的页面（\(plan.extraSlots.count) 页）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.orange)
                                Spacer()
                                Toggle("合并时保留这些页面", isOn: $includeExtraNonDiskPages)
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

            Toggle("在合并结果中保留未匹配到翻译的图片页（空白页）", isOn: $includeUnmatchedDiskImages)
                .font(.caption)

            palette.horizontalHairline

            HStack {
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("合并并进入编辑") {
                    mergeIntoEditing()
                }
                .buttonStyle(.bordered)
                .disabled(!canMerge)

                Button("合并并创建校对工程…") {
                    mergeAndCreateProofreadProject()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canMerge)
            }
        }
        .padding(20)
        .frame(width: 740, height: 600)
        .background(palette.panelBackground)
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
                Text("未匹配到翻译")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Spacer()
            } else if slot.candidates.count == 1, let only = slot.candidates.first {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(only.sourceFileName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                        Text("\(only.labelCount) 条标号")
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
                    Text("不采用（留空）").tag(TranslationCandidateID?.none)
                }
                .labelsHidden()
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                .fill(palette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                .strokeBorder(
                    slot.hasConflict ? Color.orange.opacity(0.45) : palette.hairline,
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
        do {
            let merged = try MultiTranslationMergeService.buildMergedSession(
                plan: plan,
                includeUnmatchedDiskImages: includeUnmatchedDiskImages,
                includeExtraNonDiskPages: includeExtraNonDiskPages,
                presets: viewModel.settingsStore.engineColorMatchingPresets,
                defaultFormat: viewModel.settingsStore.defaultSaveFormat.engineFormat
            )
            viewModel.applyMergedTranslationSession(
                merged,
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
