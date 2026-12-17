import SwiftUI

/// One-page entry dialog for Dual-File Proofread / Review Mode.
///
/// Pure presentation layer backed by an ephemeral `EnterProofreadSheetModel`.
struct EnterProofreadSheet: View {
    @ObservedObject private var settingsStore: AppSettingsStore
    @StateObject private var model: EnterProofreadSheetModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    @MainActor
    init(viewModel: WorkspaceViewModel) {
        self._settingsStore = ObservedObject(wrappedValue: viewModel.settingsStore)
        self._model = StateObject(wrappedValue: EnterProofreadSheetModel(workspace: viewModel))
    }

    private func t(_ key: String) -> String {
        settingsStore.t(key)
    }

    private var crossfadeAnimation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.18)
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
                    if model.openDocumentURL != nil {
                        HStack(spacing: DS.Spacing.md) {
                            Text(t("enter_proofread.current_role_label"))
                                .font(DS.Typography.callout)
                                .foregroundStyle(DS.Colors.textSecondary)

                            Spacer()

                            Picker(
                                "",
                                selection: Binding(
                                    get: { model.currentFileRole },
                                    set: { next in
                                        withAnimation(crossfadeAnimation) {
                                            model.setCurrentFileRole(next)
                                        }
                                    }
                                )
                            ) {
                                ForEach(EnterProofreadSheetModel.CurrentFileRole.allCases) { role in
                                    Text(role.localizedTitle(for: settingsStore.appLanguage)).tag(role)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                        }
                        .padding(.horizontal, DS.Spacing.md)
                        .padding(.vertical, DS.Spacing.sm + 2)

                        DSSeparator(.horizontal, weight: .subtle)
                            .padding(.leading, DS.Spacing.md)
                    } else if model.untitledDocumentCanProvideCopy {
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
                        selectedURL: model.selectedReferenceURL,
                        helperText: model.referenceHelperText,
                        trailingSecondaryAction: nil
                    ) {
                        withAnimation(crossfadeAnimation) {
                            model.pickReferenceFile()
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
                        selectedURL: model.selectedProofreadURL,
                        helperText: model.selectedProofreadIsProject ? t("enter_proofread.v2_detected") : nil,
                        trailingSecondaryAction: (
                            title: t("enter_proofread.import_project"),
                            action: {
                                withAnimation(crossfadeAnimation) {
                                    model.importProofreadProject()
                                }
                            }
                        )
                    ) {
                        withAnimation(crossfadeAnimation) {
                            model.pickProofreadFile()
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
                    switch model.lowerSlotStage {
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
                .animation(crossfadeAnimation, value: model.lowerSlotStage)
            }
        } footer: {
            Button(t("common.cancel")) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            HStack(spacing: DS.Spacing.sm) {
                if model.canUpgradeLegacyPairToV2 {
                    Button(t("proofread.upgrade.short")) {
                        if model.upgradeLegacyPairToV2() {
                            dismiss()
                        }
                    }
                    .buttonStyle(.bordered)
                    .transition(.opacity)
                }

                if model.canCreateCopy {
                    Button(t("enter_proofread.create_and_start")) {
                        if model.createProofreadCopy() {
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .transition(.opacity)
                } else {
                    Button(t("enter_proofread.start")) {
                        if model.confirmSelection() {
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canConfirm)
                    .transition(.opacity)
                }
            }
            .animation(crossfadeAnimation, value: model.canUpgradeLegacyPairToV2)
            .animation(crossfadeAnimation, value: model.canCreateCopy)
        }
    }

    private var createProjectNamingCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(t("enter_proofread.new_naming_title"))
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer()
                if settingsStore.useExportNameTemplate {
                    Button(t("enter_proofread.apply_template")) {
                        model.applyExportTemplateToCustomName()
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
                    TextField(t("enter_proofread.proof_lp_placeholder"), text: $model.customProofreadStem)
                        .textFieldStyle(.roundedBorder)
                    Text(".txt")
                        .font(DS.Typography.codeCaption)
                        .foregroundStyle(DS.Colors.textSecondary)
                }

                Toggle(
                    t("enter_proofread.independent_project_toggle"),
                    isOn: Binding(
                        get: { model.useIndependentProjectName },
                        set: { next in
                            withAnimation(crossfadeAnimation) {
                                model.useIndependentProjectName = next
                            }
                        }
                    )
                )
                .font(DS.Typography.callout)
                .padding(.leading, 100)

                HStack(spacing: DS.Spacing.sm) {
                    Text(t("enter_proofread.project_label"))
                        .font(DS.Typography.callout)
                        .foregroundStyle(model.useIndependentProjectName ? DS.Colors.textSecondary : DS.Colors.textTertiary)
                        .frame(width: 92, alignment: .trailing)
                    TextField(t("enter_proofread.project_placeholder"), text: $model.customProjectStem)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!model.useIndependentProjectName)
                    Text(".proofread.json")
                        .font(DS.Typography.codeCaption)
                        .foregroundStyle(model.useIndependentProjectName ? DS.Colors.textSecondary : DS.Colors.textTertiary)
                }
                .opacity(model.useIndependentProjectName ? 1.0 : 0.42)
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
                Button(selectedURL == nil ? t("enter_proofread.action.choose") : t("enter_proofread.action.change"), action: onPick)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.sm + 2)
    }
}
