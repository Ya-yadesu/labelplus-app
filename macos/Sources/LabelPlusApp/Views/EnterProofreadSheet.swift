import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Entry dialog for starting Dual-File Proofread / Review Mode with strict translation-vs-proofread isolation.
struct EnterProofreadSheet: View {
    private enum SheetStep {
        case chooseEntry
        case pickDualFiles
    }

    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var step: SheetStep = .chooseEntry
    @State private var selectedReferenceURL: URL?
    @State private var selectedProofreadURL: URL?
    @State private var autoFilledReferenceFromHistory: Bool = false
    @State private var inlineErrorMessage: String?

    private var suggestedCopyName: String {
        if let url = viewModel.currentFileURL {
            return ReviewProgressStore.suggestedProofreadCopyURL(for: url).lastPathComponent
        }
        let ext = viewModel.settingsStore.defaultSaveFormat == .lpText ? "txt" : "json"
        return "未命名翻译_校对.\(ext)"
    }

    private var isSameFileSelected: Bool {
        guard let ref = selectedReferenceURL, let proof = selectedProofreadURL else {
            return false
        }
        return ref.standardizedFileURL == proof.standardizedFileURL
    }

    private var canConfirmDualPair: Bool {
        guard let ref = selectedReferenceURL, let proof = selectedProofreadURL else {
            return false
        }
        return ref.standardizedFileURL != proof.standardizedFileURL
            && FileManager.default.fileExists(atPath: ref.path)
            && FileManager.default.fileExists(atPath: proof.path)
    }

    var body: some View {
        Group {
            switch step {
            case .chooseEntry:
                chooseEntryView
            case .pickDualFiles:
                pickDualFilesView
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    // MARK: - Step 1: Entry Options

    private var chooseEntryView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("进入双文件审阅校对模式")
                        .font(.headline)
                    Text("原翻译稿将锁定为只读参照，一切编辑、保存与自动备份仅作用于校对稿。")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }

            Divider()

            VStack(spacing: 10) {
                if let savedRef = viewModel.savedReviewReferenceURLForCurrentFile {
                    optionCard(
                        icon: "arrow.counterclockwise.circle.fill",
                        tint: .green,
                        title: "一键恢复上次校对会话",
                        subtitle: "继续以「\(savedRef.lastPathComponent)」作为只读原翻译稿对照审阅，并自动恢复已完成的勾选进度。",
                        buttonTitle: "恢复上次校对",
                        isProminent: true
                    ) {
                        if viewModel.enterProofreadModeWithReference(referenceURL: savedRef) {
                            dismiss()
                        }
                    }
                }

                optionCard(
                    icon: "doc.badge.plus",
                    tint: .accentColor,
                    title: "基于当前翻译稿新建校对副本（立即落盘）",
                    subtitle: viewModel.hasOpenDocumentForProofread
                        ? (viewModel.currentFileURL != nil
                            ? "将在同目录直接创建「\(suggestedCopyName)」并切入双文件校对，原翻译稿保持只读。"
                            : "当前文档尚未保存，点击后将先选择校对稿保存位置并立即落盘。")
                        : "当前尚未打开翻译文档，请先打开文档或使用下方入口手动选择翻译与校对文件。",
                    buttonTitle: "创建并开始校对",
                    isDisabled: !viewModel.hasOpenDocumentForProofread
                ) {
                    if viewModel.enterProofreadModeByCloningCurrentDocument() {
                        dismiss()
                    }
                }

                optionCard(
                    icon: "arrow.left.arrow.right.square",
                    tint: .purple,
                    title: "打开已有校对稿，与翻译稿对照审阅",
                    subtitle: "手动选择只读原翻译稿与已有的 .txt / .json 校对稿，确认后载入双文件对照审阅。",
                    buttonTitle: "选择文件…",
                    isProminent: !viewModel.hasOpenDocumentForProofread
                ) {
                    openDualFilePickerStep()
                }

                optionCard(
                    icon: "text.book.closed",
                    tint: .orange,
                    title: "当前文件已是校对稿，加载只读翻译稿作参照",
                    subtitle: viewModel.hasOpenDocumentForProofread
                        ? "保留当前文档作为可编辑校对稿，另外指定一份只读初翻稿进行坐标+文本智能对比。"
                        : "当前尚未打开校对文档，请先打开文档或使用上方入口手动选择两个文件。",
                    buttonTitle: "选择翻译稿…",
                    isDisabled: !viewModel.hasOpenDocumentForProofread
                ) {
                    if viewModel.enterProofreadModeByChoosingReferencePanel() {
                        dismiss()
                    }
                }
            }

            HStack {
                Text("提示：校对完成勾选进度保存在 backup/review_progress/，不修改 .txt 格式。")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
    }

    // MARK: - Step 2: Manual Dual-File Picker (Translation + Proofread)

    private var pickDualFilesView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.left.arrow.right.square.fill")
                    .font(.title2)
                    .foregroundStyle(Color.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("选择翻译文件与校对文件")
                        .font(.headline)
                    Text("请分别指定只读参照的原翻译稿与可编辑的校对稿，确认后进入双文件校对模式。")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }

            Divider()

            VStack(spacing: 10) {
                fileSelectionCard(
                    roleTitle: "原翻译稿",
                    roleBadge: "只读参照",
                    badgeColor: .blue,
                    icon: "doc.text",
                    placeholder: "请选择原翻译文件（.txt / .json）",
                    selectedURL: selectedReferenceURL,
                    helperText: autoFilledReferenceFromHistory
                        ? "已根据校对历史自动关联原翻译稿，可点击右侧按钮更改。"
                        : (selectedReferenceURL != nil && selectedReferenceURL == viewModel.currentFileURL
                            ? "已默认填入当前打开的翻译文件，可点击右侧按钮更改。"
                            : nil)
                ) {
                    if let url = pickTranslationOrProofreadFile(
                        title: "选择原翻译稿文件（只读参照）",
                        initialDirectory: selectedReferenceURL?.deletingLastPathComponent()
                            ?? selectedProofreadURL?.deletingLastPathComponent()
                            ?? viewModel.currentFileURL?.deletingLastPathComponent()
                            ?? viewModel.imagesDirectoryURL
                    ) {
                        selectedReferenceURL = url
                        autoFilledReferenceFromHistory = false
                        inlineErrorMessage = nil
                    }
                }

                HStack {
                    Spacer()
                    Button {
                        let tmp = selectedReferenceURL
                        selectedReferenceURL = selectedProofreadURL
                        selectedProofreadURL = tmp
                        autoFilledReferenceFromHistory = false
                        inlineErrorMessage = nil
                    } label: {
                        Label("互换翻译稿与校对稿", systemImage: "arrow.up.arrow.down")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .disabled(selectedReferenceURL == nil && selectedProofreadURL == nil)
                    Spacer()
                }
                .padding(.vertical, -4)

                fileSelectionCard(
                    roleTitle: "校对稿",
                    roleBadge: "可编辑",
                    badgeColor: .purple,
                    icon: "doc.text.magnifyingglass",
                    placeholder: "请选择已有的校对文件（.txt / .json）",
                    selectedURL: selectedProofreadURL,
                    helperText: nil
                ) {
                    if let url = pickTranslationOrProofreadFile(
                        title: "选择已有的校对稿文件（可编辑）",
                        initialDirectory: selectedProofreadURL?.deletingLastPathComponent()
                            ?? selectedReferenceURL?.deletingLastPathComponent()
                            ?? viewModel.currentFileURL?.deletingLastPathComponent()
                            ?? viewModel.imagesDirectoryURL
                    ) {
                        selectedProofreadURL = url
                        inlineErrorMessage = nil
                        if selectedReferenceURL == nil,
                           let savedRef = ReviewProgressStore.peekSavedReferenceURL(for: url) {
                            selectedReferenceURL = savedRef
                            autoFilledReferenceFromHistory = true
                        }
                    }
                }
            }

            if isSameFileSelected {
                Label("原翻译稿与校对稿不能是同一个文件，请重新选择。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            } else if let errorMsg = inlineErrorMessage, !errorMsg.isEmpty {
                Label(errorMsg, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }

            Divider()

            HStack {
                Button {
                    step = .chooseEntry
                    inlineErrorMessage = nil
                } label: {
                    Label("返回", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("确认进入校对") {
                    confirmDualPairSelection()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirmDualPair)
            }
        }
    }

    // MARK: - Actions & Helpers

    private func openDualFilePickerStep() {
        selectedReferenceURL = viewModel.currentFileURL
        selectedProofreadURL = nil
        autoFilledReferenceFromHistory = false
        inlineErrorMessage = nil
        step = .pickDualFiles
    }

    private func confirmDualPairSelection() {
        guard let refURL = selectedReferenceURL, let proofURL = selectedProofreadURL else {
            return
        }
        inlineErrorMessage = nil
        if viewModel.enterProofreadModeWithPair(referenceURL: refURL, proofreadURL: proofURL) {
            dismiss()
        } else if let err = viewModel.lastErrorMessage, !err.isEmpty {
            inlineErrorMessage = err
        }
    }

    private func pickTranslationOrProofreadFile(title: String, initialDirectory: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .json]
        panel.title = title
        if let dir = initialDirectory {
            panel.directoryURL = dir
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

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
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    selectedURL != nil ? badgeColor.opacity(0.4) : Color.secondary.opacity(0.22),
                    lineWidth: 1
                )
        )
    }

    private func optionCard(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        buttonTitle: String,
        isProminent: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(isDisabled ? Color.secondary : tint)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDisabled ? Color.secondary : Color.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if isProminent && !isDisabled {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                    .controlSize(.small)
            } else {
                Button(buttonTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isDisabled)
            }
        }
        .padding(12)
        .opacity(isDisabled ? 0.65 : 1.0)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isProminent && !isDisabled ? tint.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    isProminent && !isDisabled ? tint.opacity(0.45) : Color.secondary.opacity(0.22),
                    lineWidth: 1
                )
        )
    }
}
