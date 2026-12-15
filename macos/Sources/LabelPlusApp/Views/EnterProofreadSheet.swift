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

        func localizedTitle(for language: AppLanguage) -> String {
            switch self {
            case .translation: return L10n.t("enter_proofread.role.translation", language: language)
            case .proofread: return L10n.t("enter_proofread.role.proofread", language: language)
            }
        }
    }

    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    private func t(_ key: String) -> String {
        viewModel.settingsStore.t(key)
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
            return t("enter_proofread.ref_auto_history")
        }
        if let ref = selectedReferenceURL,
           ref.standardizedFileURL == openDocumentURL?.standardizedFileURL {
            return t("enter_proofread.ref_auto_current")
        }
        return nil
    }

    private var canUpgradeLegacyPairToV2: Bool {
        canConfirm
            && !proofreadIsProject
            && selectedReferenceURL != nil
            && selectedProofreadURL?.pathExtension.lowercased() == "txt"
    }

    private var stateAnimation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.22)
    }

    private var validationMessage: (text: String, isError: Bool)? {
        if isSameFileSelected {
            return (t("enter_proofread.error_same_file"), true)
        }
        if let message = inlineErrorMessage, !message.isEmpty {
            return (message, true)
        }
        if selectedReferenceURL != nil && selectedProofreadURL == nil {
            return (t("enter_proofread.need_proofread_hint"), false)
        }
        if selectedReferenceURL == nil && selectedProofreadURL != nil && !proofreadIsProject {
            return (t("enter_proofread.need_ref_hint"), false)
        }
        return nil
    }

    // MARK: - Body

    var body: some View {
        DSSheetLayout(
            title: t("enter_proofread.title"),
            subtitle: t("enter_proofread.subtitle"),
            widthTier: .medium
        ) {
            VStack(alignment: .leading, spacing: 0) {
                // Grouped native macOS form card: Role + Reference + Proofread slots
                VStack(spacing: 0) {
                    if openDocumentURL != nil {
                        HStack(spacing: DS.Spacing.md) {
                            Text(t("enter_proofread.current_role_label"))
                                .font(DS.Typography.callout)
                                .foregroundStyle(DS.Colors.textSecondary)

                            Spacer()

                            Picker("", selection: $currentFileRole) {
                                ForEach(CurrentFileRole.allCases) { role in
                                    Text(role.localizedTitle(for: viewModel.settingsStore.appLanguage)).tag(role)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                            .onChange(of: currentFileRole) { _ in
                                withAnimation(stateAnimation) {
                                    applyCurrentFileRole()
                                    inlineErrorMessage = nil
                                }
                            }
                        }
                        .padding(.horizontal, DS.Spacing.md)
                        .padding(.vertical, DS.Spacing.sm + 2)

                        DSSeparator(.horizontal, weight: .subtle)
                            .padding(.leading, DS.Spacing.md)
                    } else if untitledDocumentCanProvideCopy {
                        HStack(spacing: DS.Spacing.sm) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(DS.Colors.textSecondary)
                            Text(t("enter_proofread.untitled_hint"))
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, DS.Spacing.md)
                        .padding(.vertical, DS.Spacing.sm + 2)

                        DSSeparator(.horizontal, weight: .subtle)
                            .padding(.leading, DS.Spacing.md)
                    }

                    fileSelectionRow(
                        roleTitle: t("enter_proofread.role.translation"),
                        roleBadge: t("enter_proofread.ref_badge"),
                        badgeColor: DS.Colors.accent,
                        icon: "doc.text",
                        placeholder: t("enter_proofread.ref_placeholder"),
                        selectedURL: selectedReferenceURL,
                        helperText: referenceHelperText,
                        trailingSecondaryAction: nil
                    ) {
                        if let url = pickTranslationOrProofreadFile(
                            title: t("enter_proofread.ref_placeholder"),
                            initialDirectory: selectedReferenceURL?.deletingLastPathComponent()
                                ?? selectedProofreadURL?.deletingLastPathComponent()
                                ?? openDocumentURL?.deletingLastPathComponent()
                                ?? viewModel.imagesDirectoryURL
                        ) {
                            withAnimation(stateAnimation) {
                                selectedReferenceURL = url
                                autoFilledReferenceFromHistory = false
                                inlineErrorMessage = nil
                                refreshDefaultCustomNames()
                            }
                        }
                    }

                    DSSeparator(.horizontal, weight: .subtle)
                        .padding(.leading, DS.Spacing.md)

                    fileSelectionRow(
                        roleTitle: t("enter_proofread.role.proofread"),
                        roleBadge: t("enter_proofread.proof_badge"),
                        badgeColor: DS.Colors.proofread,
                        icon: "doc.text.magnifyingglass",
                        placeholder: t("enter_proofread.proof_placeholder"),
                        selectedURL: selectedProofreadURL,
                        helperText: selectedProofreadIsProject ? t("enter_proofread.v2_detected") : nil,
                        trailingSecondaryAction: (
                            title: t("enter_proofread.import_project"),
                            action: {
                                if let url = pickProofreadProjectFile() {
                                    withAnimation(stateAnimation) {
                                        selectedProofreadURL = url
                                        selectedProofreadIsProject = true
                                        autoFilledReferenceFromHistory = false
                                        inlineErrorMessage = nil
                                    }
                                }
                            }
                        )
                    ) {
                        if let url = pickTranslationOrProofreadFile(
                            title: t("enter_proofread.proof_placeholder"),
                            initialDirectory: selectedProofreadURL?.deletingLastPathComponent()
                                ?? selectedReferenceURL?.deletingLastPathComponent()
                                ?? openDocumentURL?.deletingLastPathComponent()
                                ?? viewModel.imagesDirectoryURL
                        ) {
                            withAnimation(stateAnimation) {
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
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(ds.elevatedBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                )

                // Smoothly collapsible validation / contextual guidance line
                DSCollapsibleContainer(isExpanded: validationMessage != nil, topSpacing: DS.Spacing.md) {
                    if let notice = validationMessage {
                        if notice.isError {
                            Label(notice.text, systemImage: "exclamationmark.triangle.fill")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.destructive)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(notice.text)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                // Smoothly collapsible grouped naming section when creating a new v2 proofread project
                DSCollapsibleContainer(isExpanded: canCreateCopy, topSpacing: DS.Spacing.md) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(t("enter_proofread.new_naming_title"))
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(DS.Colors.textSecondary)
                            Spacer()
                            if viewModel.settingsStore.useExportNameTemplate {
                                Button(t("enter_proofread.apply_template")) {
                                    applyExportTemplateToCustomName()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, DS.Spacing.md)
                        .padding(.vertical, DS.Spacing.sm)

                        DSSeparator(.horizontal, weight: .subtle)
                            .padding(.leading, DS.Spacing.md)

                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: DS.Spacing.sm) {
                                Text(t("enter_proofread.proof_lp_label"))
                                    .font(DS.Typography.callout)
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .frame(width: 92, alignment: .trailing)
                                TextField(t("enter_proofread.proof_lp_placeholder"), text: $customProofreadStem)
                                    .textFieldStyle(.roundedBorder)
                                Text(".txt")
                                    .font(DS.Typography.codeCaption)
                                    .foregroundStyle(DS.Colors.textSecondary)
                            }

                            Toggle(t("enter_proofread.independent_project_toggle"), isOn: $useIndependentProjectName)
                                .font(DS.Typography.callout)
                                .padding(.leading, 100)
                                .padding(.top, DS.Spacing.sm + 2)

                            DSCollapsibleContainer(isExpanded: useIndependentProjectName, topSpacing: DS.Spacing.sm + 2) {
                                HStack(spacing: DS.Spacing.sm) {
                                    Text(t("enter_proofread.project_label"))
                                        .font(DS.Typography.callout)
                                        .foregroundStyle(DS.Colors.textSecondary)
                                        .frame(width: 92, alignment: .trailing)
                                    TextField(t("enter_proofread.project_placeholder"), text: $customProjectStem)
                                        .textFieldStyle(.roundedBorder)
                                    Text(".proofread.json")
                                        .font(DS.Typography.codeCaption)
                                        .foregroundStyle(DS.Colors.textSecondary)
                                }
                            }
                        }
                        .padding(DS.Spacing.md)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(ds.elevatedBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                    )
                }
            }
        } footer: {
            Button(t("common.cancel")) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            if canUpgradeLegacyPairToV2 {
                Button(t("proofread.upgrade.short")) {
                    upgradeLegacyPairToV2()
                }
                .buttonStyle(.bordered)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if canCreateCopy {
                Button(t("enter_proofread.create_and_start")) {
                    createProofreadCopy()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .transition(.opacity)
            } else {
                Button(t("enter_proofread.start")) {
                    confirmSelection()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
                .transition(.opacity)
            }
        }
        .animation(stateAnimation, value: canUpgradeLegacyPairToV2)
        .animation(stateAnimation, value: canCreateCopy)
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

    private func upgradeLegacyPairToV2() {
        guard let ref = selectedReferenceURL,
              let proof = selectedProofreadURL,
              !proofreadIsProject else { return }
        inlineErrorMessage = nil
        let defaultName = "\(proof.deletingPathExtension().lastPathComponent).proofread.json"
        let panel = NSSavePanel()
        panel.title = t("proofread.upgrade.panel_title")
        panel.message = t("proofread.upgrade.panel_message")
        panel.nameFieldStringValue = defaultName
        panel.directoryURL = proof.deletingLastPathComponent()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let rawURL = panel.url else { return }

        let projectURL = rawURL.lastPathComponent.lowercased().hasSuffix(".proofread.json")
            ? rawURL
            : rawURL.deletingPathExtension().appendingPathExtension("proofread.json")
        let overwrite = FileManager.default.fileExists(atPath: projectURL.path)
        if viewModel.upgradeLegacyDualFileToV2ProofreadProject(
            referenceURL: ref,
            proofreadURL: proof,
            projectURL: projectURL,
            overwrite: overwrite
        ) {
            dismiss()
        } else if let message = viewModel.lastErrorMessage, !message.isEmpty {
            inlineErrorMessage = message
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

    // MARK: - Grouped macOS Form Row

    private func fileSelectionRow(
        roleTitle: String,
        roleBadge: String,
        badgeColor: Color,
        icon: String,
        placeholder: String,
        selectedURL: URL?,
        helperText: String?,
        trailingSecondaryAction: (title: String, action: () -> Void)?,
        onPick: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(alignment: .center, spacing: DS.Spacing.sm + 2) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(badgeColor)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    HStack(spacing: DS.Spacing.xs + 2) {
                        Text(roleTitle)
                            .font(DS.Typography.sectionTitle)
                            .foregroundStyle(DS.Colors.textPrimary)
                        DSStatusIndicator(title: roleBadge, tint: badgeColor)
                    }

                    if let url = selectedURL {
                        Text(url.lastPathComponent)
                            .font(DS.Typography.bodyMedium)
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                            .font(DS.Typography.codeCaption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(placeholder)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }

                Spacer(minLength: DS.Spacing.sm)

                HStack(spacing: DS.Spacing.xs + 2) {
                    if let secondary = trailingSecondaryAction {
                        Button(secondary.title, action: secondary.action)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Button(selectedURL == nil ? "选择…" : "更改…", action: onPick)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            DSCollapsibleContainer(isExpanded: helperText != nil && !(helperText?.isEmpty ?? true), topSpacing: DS.Spacing.xs) {
                if let helperText, !helperText.isEmpty {
                    Text(helperText)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.accent)
                        .padding(.leading, 32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.sm + 2)
        .animation(stateAnimation, value: selectedURL?.path)
    }
}
