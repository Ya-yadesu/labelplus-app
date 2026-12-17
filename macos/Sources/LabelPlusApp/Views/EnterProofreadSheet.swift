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

    private enum LowerSlotStage: Equatable {
        case error(String)
        case createProject
        case readyV2Project
        case readyLegacyPair
        case guidance(String)
    }

    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    private func t(_ key: String) -> String {
        viewModel.settingsStore.t(key)
    }

    @State private var selectedReferenceURL: URL?
    @State private var selectedProofreadURL: URL?
    @State private var autoFilledReferenceFromHistory: Bool
    @State private var currentFileRole: CurrentFileRole
    @State private var inlineErrorMessage: String? = nil
    @State private var selectedProofreadIsProject: Bool
    @State private var customProofreadStem: String
    @State private var useIndependentProjectName: Bool = false
    @State private var customProjectStem: String

    @MainActor
    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel

        var role: CurrentFileRole = .translation
        var refURL: URL? = nil
        var proofURL: URL? = nil
        var proofIsProject = false
        var autoFilled = false

        if let openURL = viewModel.currentFileURL {
            if isProofreadProjectFile(path: openURL.path) {
                role = .proofread
                proofURL = openURL
                proofIsProject = true
            } else if let savedRef = ReviewProgressStore.peekSavedReferenceURL(for: openURL) {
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
            suggestedStem = "未命名翻译_校对"
        }

        self._currentFileRole = State(initialValue: role)
        self._selectedReferenceURL = State(initialValue: refURL)
        self._selectedProofreadURL = State(initialValue: proofURL)
        self._selectedProofreadIsProject = State(initialValue: proofIsProject)
        self._autoFilledReferenceFromHistory = State(initialValue: autoFilled)
        self._customProofreadStem = State(initialValue: suggestedStem)
        self._customProjectStem = State(initialValue: suggestedStem)
    }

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

    private var crossfadeAnimation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.18)
    }

    private var lowerSlotStage: LowerSlotStage {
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

    // MARK: - Body

    var body: some View {
        DSSheetLayout(
            title: t("enter_proofread.title"),
            subtitle: t("enter_proofread.subtitle"),
            widthTier: .medium
        ) {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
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
                                withAnimation(crossfadeAnimation) {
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
                            withAnimation(crossfadeAnimation) {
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
                                    withAnimation(crossfadeAnimation) {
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
                            withAnimation(crossfadeAnimation) {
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

                // Stable-height lower slot: smoothly crossfades in-place with zero Sheet window jump
                ZStack(alignment: .topLeading) {
                    switch lowerSlotStage {
                    case .createProject:
                        createProjectNamingCard
                            .transition(.opacity)
                    case .readyV2Project:
                        readySummaryCard(
                            icon: "checkmark.shield.fill",
                            tint: DS.Colors.proofread,
                            title: t("enter_proofread.start"),
                            detail: t("enter_proofread.v2_detected")
                        )
                        .transition(.opacity)
                    case .readyLegacyPair:
                        readySummaryCard(
                            icon: "doc.on.doc.fill",
                            tint: DS.Colors.confirmed,
                            title: t("enter_proofread.start"),
                            detail: t("proofread.upgrade.panel_message")
                        )
                        .transition(.opacity)
                    case .error(let message):
                        statusCalloutCard(
                            icon: "exclamationmark.triangle.fill",
                            tint: DS.Colors.destructive,
                            message: message
                        )
                        .transition(.opacity)
                    case .guidance(let message):
                        statusCalloutCard(
                            icon: "info.circle",
                            tint: DS.Colors.textSecondary,
                            message: message
                        )
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 168, alignment: .top)
                .clipped()
                .animation(crossfadeAnimation, value: lowerSlotStage)
            }
        } footer: {
            Button(t("common.cancel")) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            HStack(spacing: DS.Spacing.sm) {
                if canUpgradeLegacyPairToV2 {
                    Button(t("proofread.upgrade.short")) {
                        upgradeLegacyPairToV2()
                    }
                    .buttonStyle(.bordered)
                    .transition(.opacity)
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
            .animation(crossfadeAnimation, value: canUpgradeLegacyPairToV2)
            .animation(crossfadeAnimation, value: canCreateCopy)
        }
    }

    private var createProjectNamingCard: some View {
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

            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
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

                Toggle(
                    t("enter_proofread.independent_project_toggle"),
                    isOn: Binding(
                        get: { useIndependentProjectName },
                        set: { next in
                            withAnimation(crossfadeAnimation) {
                                useIndependentProjectName = next
                            }
                        }
                    )
                )
                .font(DS.Typography.callout)
                .padding(.leading, 100)

                HStack(spacing: DS.Spacing.sm) {
                    Text(t("enter_proofread.project_label"))
                        .font(DS.Typography.callout)
                        .foregroundStyle(useIndependentProjectName ? DS.Colors.textSecondary : DS.Colors.textTertiary)
                        .frame(width: 92, alignment: .trailing)
                    TextField(t("enter_proofread.project_placeholder"), text: $customProjectStem)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!useIndependentProjectName)
                    Text(".proofread.json")
                        .font(DS.Typography.codeCaption)
                        .foregroundStyle(useIndependentProjectName ? DS.Colors.textSecondary : DS.Colors.textTertiary)
                }
                .opacity(useIndependentProjectName ? 1.0 : 0.42)
            }
            .padding(DS.Spacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
        )
    }

    private func readySummaryCard(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: DS.Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(title)
                    .font(DS.Typography.sectionTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(detail)
                    .font(DS.Typography.callout)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
        )
    }

    private func statusCalloutCard(icon: String, tint: Color, message: String) -> some View {
        HStack(alignment: .top, spacing: DS.Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
            Text(message)
                .font(DS.Typography.callout)
                .foregroundStyle(tint == DS.Colors.destructive ? DS.Colors.destructive : DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(DS.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(
                    tint == DS.Colors.destructive ? DS.Colors.destructive.opacity(0.35) : ds.subtleSeparator,
                    lineWidth: 0.75
                )
        )
    }

    // MARK: - Actions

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
            autoFilledReferenceFromHistory = false
            refreshDefaultCustomNames()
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

    // MARK: - Grouped macOS Form Row (Fixed 3-line height for zero vertical jitter)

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
                    if let helperText, !helperText.isEmpty {
                        Text(helperText)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.accent)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .transition(.opacity)
                    }
                }
                .frame(height: 18, alignment: .leading)

                if let url = selectedURL {
                    Text(url.lastPathComponent)
                        .font(DS.Typography.bodyMedium)
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(height: 17, alignment: .leading)
                    Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                        .font(DS.Typography.codeCaption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(height: 14, alignment: .leading)
                } else {
                    Text(placeholder)
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textTertiary)
                        .lineLimit(1)
                        .frame(height: 17, alignment: .leading)
                    Text(" ")
                        .font(DS.Typography.codeCaption)
                        .frame(height: 14, alignment: .leading)
                        .accessibilityHidden(true)
                }
            }
            .animation(crossfadeAnimation, value: selectedURL?.path)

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
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.sm + 2)
    }
}
