import AppKit
import LabelPlusEngine
import SwiftUI
import UniformTypeIdentifiers

/// One-page entry dialog for Dual-File Proofread / Review Mode.
///
/// The page always shows both sides of the pair: a read-only translation reference and the
/// editable proofread file. When a document is already open the user tells us which role that
/// document plays, so its slot is filled without browsing the disk again. When only the
/// translation side is known, a copy button creates the _校对 sibling and starts the session.
struct EnterProofreadSheet: View {
    private enum CurrentFileRole: String, CaseIterable, Identifiable, Hashable {
        case translation
        case proofread

        var id: String { rawValue }

        var title: String {
            switch self {
            case .translation: return "翻译文件"
            case .proofread: return "校对文件"
            }
        }
    }

    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
    }

    @State private var selectedReferenceURL: URL?
    @State private var selectedProofreadURL: URL?
    @State private var autoFilledReferenceFromHistory = false
    @State private var currentFileRole: CurrentFileRole = .translation
    @State private var inlineErrorMessage: String?
    @State private var selectedProofreadIsProject = false
    @State private var customProofreadStem: String = ""
    @State private var useIndependentProjectName = false
    @State private var customProjectStem: String = ""

    // MARK: - Derived state

    private var openDocumentURL: URL? {
        viewModel.currentFileURL
    }

    private var untitledDocumentCanProvideCopy: Bool {
        openDocumentURL == nil && viewModel.hasOpenDocumentForProofread
    }

    private var isSameFileSelected: Bool {
        guard let ref = selectedReferenceURL, let proof = selectedProofreadURL else {
            return false
        }
        return ref.standardizedFileURL == proof.standardizedFileURL
    }

    private var proofreadIsProject: Bool {
        selectedProofreadIsProject
    }

    private var canConfirm: Bool {
        guard let proof = selectedProofreadURL else { return false }
        if proofreadIsProject {
            return FileManager.default.fileExists(atPath: proof.path)
        }
        guard let ref = selectedReferenceURL else { return false }
        return ref.standardizedFileURL != proof.standardizedFileURL
            && FileManager.default.fileExists(atPath: ref.path)
            && FileManager.default.fileExists(atPath: proof.path)
    }

    private var canCreateCopy: Bool {
        selectedProofreadURL == nil && (selectedReferenceURL != nil || untitledDocumentCanProvideCopy)
    }

    private var referenceHelperText: String? {
        if autoFilledReferenceFromHistory {
            return "已根据校对历史自动关联原翻译稿，可点击右侧按钮更改。"
        }
        if let ref = selectedReferenceURL,
           ref.standardizedFileURL == openDocumentURL?.standardizedFileURL {
            return "已默认填入当前打开的翻译文件，可点击右侧按钮更改。"
        }
        return nil
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ThemeSheetHeader(
                icon: "doc.on.doc.fill",
                tint: .accentColor,
                title: "进入双文件审阅校对模式",
                subtitle: "原翻译稿锁定为只读参照；也可以直接导入 .proofread.json 校对工程。"
            )

            palette.horizontalHairline

            if openDocumentURL != nil {
                HStack(spacing: 10) {
                    Text("当前打开的文档是")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)

                    Picker("", selection: $currentFileRole) {
                        ForEach(CurrentFileRole.allCases) { role in
                            Text(role.title).tag(role)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .onChange(of: currentFileRole) { _ in
                        applyCurrentFileRole()
                        inlineErrorMessage = nil
                    }

                    Spacer()
                }
            } else if untitledDocumentCanProvideCopy {
                Text("当前文档尚未保存；创建副本时会先选择保存位置。")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }

            fileSelectionCard(
                roleTitle: "翻译文件",
                roleBadge: "只读参照",
                badgeColor: .blue,
                icon: "doc.text",
                placeholder: "请选择原翻译文件（.txt / .json）",
                selectedURL: selectedReferenceURL,
                helperText: referenceHelperText
            ) {
                if let url = pickTranslationOrProofreadFile(
                    title: "选择原翻译稿文件（只读参照）",
                    initialDirectory: selectedReferenceURL?.deletingLastPathComponent()
                        ?? selectedProofreadURL?.deletingLastPathComponent()
                        ?? openDocumentURL?.deletingLastPathComponent()
                        ?? viewModel.imagesDirectoryURL
                ) {
                    selectedReferenceURL = url
                    autoFilledReferenceFromHistory = false
                    inlineErrorMessage = nil
                    refreshDefaultCustomNames()
                }
            }

            fileSelectionCard(
                roleTitle: "校对文件",
                roleBadge: "可编辑",
                badgeColor: .purple,
                icon: "doc.text.magnifyingglass",
                placeholder: "选择校对文件（.txt），或导入 .proofread.json 工程",
                selectedURL: selectedProofreadURL,
                helperText: nil
            ) {
                if let url = pickTranslationOrProofreadFile(
                    title: "选择已有的校对稿文件（可编辑）",
                    initialDirectory: selectedProofreadURL?.deletingLastPathComponent()
                        ?? selectedReferenceURL?.deletingLastPathComponent()
                        ?? openDocumentURL?.deletingLastPathComponent()
                        ?? viewModel.imagesDirectoryURL
                ) {
                    selectedProofreadURL = url
                    selectedProofreadIsProject = isProofreadProjectFile(path: url.path)
                    inlineErrorMessage = nil
                    if selectedReferenceURL == nil,
                       let savedRef = ReviewProgressStore.peekSavedReferenceURL(for: url) {
                        selectedReferenceURL = savedRef
                        autoFilledReferenceFromHistory = true
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    if let url = pickProofreadProjectFile() {
                        selectedProofreadURL = url
                        selectedProofreadIsProject = true
                        autoFilledReferenceFromHistory = false
                        inlineErrorMessage = nil
                    }
                } label: {
                    Label("导入校对工程…", systemImage: "doc.badge.gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if selectedProofreadIsProject {
                    Text("已识别为 v2 校对工程：JSON 为真源，保存时同时写回压平 LP。")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text("支持 .proofread.json（schema_version 2）")
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
            }
            .padding(.leading, 34)

            if isSameFileSelected {
                Label("翻译文件与校对文件不能是同一个文件，请重新选择。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            } else if let message = inlineErrorMessage, !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            } else if selectedReferenceURL != nil && selectedProofreadURL == nil {
                Text("还需要选择校对文件；没有校对文件时，可以先创建校对工程。")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            } else if selectedReferenceURL == nil && selectedProofreadURL != nil && !proofreadIsProject {
                Text("还需要选择翻译文件；校对工程（.proofread.json）可以直接打开。")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }

            if canCreateCopy {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("新建校对工程命名")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                        Spacer()
                        if viewModel.settingsStore.useExportNameTemplate {
                            Button("套用导出命名模板") {
                                applyExportTemplateToCustomName()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }

                    HStack(spacing: 8) {
                        Text("校对稿 (.txt)")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                            .frame(width: 96, alignment: .trailing)
                        TextField("输入自定义校对稿文件名", text: $customProofreadStem)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Text(".txt")
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.secondary)
                    }

                    Toggle("工程文件（.proofread.json）单独命名", isOn: $useIndependentProjectName)
                        .font(.caption)
                        .padding(.leading, 104)

                    if useIndependentProjectName {
                        HStack(spacing: 8) {
                            Text("工程文件")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .frame(width: 96, alignment: .trailing)
                            TextField("输入自定义工程文件名", text: $customProjectStem)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            Text(".proofread.json")
                                .font(.caption.monospaced())
                                .foregroundStyle(Color.secondary)
                        }
                    }

                    HStack {
                        Button {
                            createProofreadCopy()
                        } label: {
                            Label("创建校对工程并开始校对", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                        .fill(palette.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 0.8)
                )
            }

            Divider()

            HStack {
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("开始校对") {
                    confirmSelection()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(palette.panelBackground)
        .onAppear {
            prepareInitialState()
        }
    }

    // MARK: - Actions

    private func prepareInitialState() {
        guard let url = openDocumentURL else { return }
        if isProofreadProjectFile(path: url.path) {
            currentFileRole = .proofread
        } else if ReviewProgressStore.peekSavedReferenceURL(for: url) != nil {
            currentFileRole = .proofread
        }
        applyCurrentFileRole()
        refreshDefaultCustomNames()
    }

    private func refreshDefaultCustomNames() {
        let suggested: String
        if let ref = selectedReferenceURL {
            suggested = ReviewProgressStore.suggestedProofreadCopyURL(for: ref)
                .deletingPathExtension()
                .lastPathComponent
        } else {
            suggested = "未命名翻译_校对"
        }
        customProofreadStem = suggested
        if customProjectStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            customProjectStem = suggested
        }
    }

    private func applyExportTemplateToCustomName() {
        let refDir = selectedReferenceURL?.deletingLastPathComponent() ?? viewModel.imagesDirectoryURL
        let resolved = ExportTemplateFormatter.resolveBaseName(
            useTemplate: true,
            template: viewModel.settingsStore.exportNameTemplate,
            currentFileURL: selectedReferenceURL ?? openDocumentURL,
            imagesDirectoryURL: refDir
        )
        customProofreadStem = resolved
    }

    private func applyCurrentFileRole() {
        guard let url = openDocumentURL else { return }
        if selectedReferenceURL?.standardizedFileURL == url.standardizedFileURL {
            selectedReferenceURL = nil
        }
        if selectedProofreadURL?.standardizedFileURL == url.standardizedFileURL {
            selectedProofreadURL = nil
            selectedProofreadIsProject = false
        }

        switch currentFileRole {
        case .translation:
            selectedReferenceURL = url
        case .proofread:
            selectedProofreadURL = url
            selectedProofreadIsProject = isProofreadProjectFile(path: url.path)
            if selectedReferenceURL == nil,
               let savedRef = ReviewProgressStore.peekSavedReferenceURL(for: url) {
                selectedReferenceURL = savedRef
                autoFilledReferenceFromHistory = true
            }
        }
    }

    private func confirmSelection() {
        guard let proof = selectedProofreadURL else { return }
        inlineErrorMessage = nil

        if proofreadIsProject {
            if viewModel.openProofreadProject(url: proof) {
                dismiss()
            } else if let message = viewModel.lastErrorMessage, !message.isEmpty {
                inlineErrorMessage = message
            }
            return
        }

        guard let ref = selectedReferenceURL else { return }
        let projectURL = proof.deletingPathExtension().appendingPathExtension("proofread.json")
        if FileManager.default.fileExists(atPath: projectURL.path) {
            inlineErrorMessage = "发现同名校对工程「" + projectURL.lastPathComponent + "」，请直接打开工程。"
            return
        }

        let entered: Bool
        if proof.standardizedFileURL == openDocumentURL?.standardizedFileURL {
            entered = viewModel.enterProofreadModeWithReference(referenceURL: ref)
        } else {
            entered = viewModel.enterProofreadModeWithPair(referenceURL: ref, proofreadURL: proof)
        }

        if entered {
            dismiss()
        } else if let message = viewModel.lastErrorMessage, !message.isEmpty {
            inlineErrorMessage = message
        }
    }

    private func createProofreadCopy() {
        inlineErrorMessage = nil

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
            defaultDirectory = viewModel.imagesDirectoryURL
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            fallbackStem = "未命名翻译_校对"
        }
        let chosenStem = sanitizedProofStem.isEmpty ? fallbackStem : sanitizedProofStem

        guard let destination = WorkspaceDialogService.chooseSaveFile(
            title: "创建校对工程（选择校对稿 .txt 位置）",
            prompt: "创建校对工程",
            defaultName: "\(chosenStem).txt",
            initialDirectory: defaultDirectory,
            allowedContentTypes: [.plainText],
            message: "可自由指定校对稿文件名；工程 .proofread.json 将保存在同目录。已有文件不会被覆盖。"
        ) else { return }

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
            guard ref.pathExtension.lowercased() != "json" else {
                inlineErrorMessage = "校对工程以 LP 文本为基准，请先把 MEO 翻译导出为 .txt。"
                return
            }
            if ref.standardizedFileURL == openDocumentURL?.standardizedFileURL {
                lpText = viewModel.currentLpText()
            } else {
                do {
                    lpText = try String(contentsOf: ref, encoding: .utf8)
                } catch {
                    inlineErrorMessage = error.localizedDescription
                    return
                }
            }
        } else if untitledDocumentCanProvideCopy {
            lpText = viewModel.currentLpText()
        } else {
            return
        }

        if viewModel.createProofreadProject(
            lpText: lpText,
            proofreadURL: destination,
            projectURL: projectURL,
            referenceURL: selectedReferenceURL
        ) {
            dismiss()
        } else if let message = viewModel.lastErrorMessage, !message.isEmpty {
            inlineErrorMessage = message
        }
    }

    private func pickProofreadProjectFile() -> URL? {
        let dir = selectedProofreadURL?.deletingLastPathComponent()
            ?? openDocumentURL?.deletingLastPathComponent()
            ?? viewModel.imagesDirectoryURL
        guard let url = WorkspaceDialogService.chooseOpenFile(
            title: "选择校对工程（.proofread.json）",
            allowedContentTypes: [.json],
            initialDirectory: dir
        ) else { return nil }
        guard isProofreadProjectFile(path: url.path) else {
            inlineErrorMessage = "「" + url.lastPathComponent + "」不是 v2 校对工程（schema_version 2）。"
            return nil
        }
        return url
    }

    private func pickTranslationOrProofreadFile(title: String, initialDirectory: URL?) -> URL? {
        WorkspaceDialogService.chooseOpenFile(
            title: title,
            allowedContentTypes: [.plainText, .json],
            initialDirectory: initialDirectory
        )
    }

    // MARK: - Shared card

    private func fileSelectionCard(
        roleTitle: String,
        roleBadge: String,
        badgeColor: Color,
        icon: String,
        placeholder: String,
        selectedURL: URL?,
        helperText: String?,
        onPick: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(badgeColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(roleTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(roleBadge)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(badgeColor.opacity(0.14)))
                            .foregroundStyle(badgeColor)
                    }

                    if let url = selectedURL {
                        Text(url.lastPathComponent)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(url.deletingLastPathComponent().path)
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    } else {
                        Text(placeholder)
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                }

                Spacer(minLength: 8)

                Button(selectedURL == nil ? "选择…" : "更改…", action: onPick)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            if let helperText, !helperText.isEmpty {
                Text(helperText)
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .padding(.leading, 34)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                .fill(palette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    selectedURL != nil ? badgeColor.opacity(0.45) : palette.hairline,
                    lineWidth: selectedURL != nil ? 1.1 : 0.8
                )
        )
    }
}
