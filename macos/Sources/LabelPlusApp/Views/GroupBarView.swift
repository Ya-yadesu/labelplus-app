import LabelPlusEngine
import SwiftUI

private struct EditableCategory: Identifiable {
    let category: CategorySnapshot
    var id: UInt32 { category.index }
}

/// Horizontal category brush bar mounted at the top of the right workspace panel (D4, §6.5).
/// Controls `viewModel.activeCategoryIndex` (the group assigned to newly placed canvas labels)
/// without accidentally mutating the currently selected label.
struct GroupBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dsAppearance) private var ds
    @Namespace private var viewModeNamespace
    @State private var isCreatingGroup = false
    @State private var editingCategory: EditableCategory?
    @State private var hoveredCategoryIndex: UInt32?
    @State private var isHoveringViewMode = false

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            // Left: Single-click sliding ViewMode toggle (Index / Group) placed directly above the list
            Button {
                withAnimation(ds.reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                    viewModel.toggleViewMode()
                }
            } label: {
                HStack(spacing: DS.Spacing.xxs) {
                    viewModeIconSegment(mode: .index, systemImage: "list.number")
                    viewModeIconSegment(mode: .group, systemImage: "folder")
                }
                .padding(2)
                .background(
                    Capsule()
                        .fill(isHoveringViewMode ? ds.hoverFill : ds.controlSubtleFill)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(ds.fastAnimation) {
                    isHoveringViewMode = hovering
                }
            }
            .accessibilityLabel(Text(viewModel.viewMode.localizedName(for: settingsStore.appLanguage)))
            .help("\(viewModel.viewMode.localizedName(for: settingsStore.appLanguage)) — \(settingsStore.t("panel.toggle_view_mode_help"))")

            DSSeparator(.vertical, weight: .subtle)
                .frame(height: 14)

            // Center/Right: Category brush chips (shifted right to make room for ViewMode toggle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Spacing.xs) {
                    ForEach(Array(viewModel.snapshot.categories.enumerated()), id: \.element.index) { offset, cat in
                        let isSelected = viewModel.activeCategoryIndex == cat.index
                        let isHovered = hoveredCategoryIndex == cat.index
                        let resolved = ds.categoryStyle(hex: cat.colorHex, isSelected: false)
                        let shortcutHint = offset < 9 ? " (\(offset + 1))" : ""

                        Button {
                            withAnimation(ds.fastAnimation) {
                                viewModel.activeCategoryIndex = cat.index
                            }
                        } label: {
                            HStack(spacing: DS.Spacing.xs + 2) {
                                Circle()
                                    .fill(resolved.dotColor)
                                    .frame(width: 8, height: 8)
                                Text(cat.name)
                                    .font(isSelected ? DS.Typography.calloutMedium : DS.Typography.callout)
                                    .foregroundStyle(isSelected ? resolved.foreground : DS.Colors.textPrimary.opacity(0.85))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, DS.Spacing.sm + 2)
                            .padding(.vertical, DS.Spacing.xs)
                            .background(
                                Capsule()
                                    .fill(isSelected ? resolved.background : (isHovered ? ds.hoverFill : Color.clear))
                            )
                            .overlay {
                                if isSelected, let border = resolved.border ?? (ds.increaseContrast ? resolved.dotColor.opacity(0.55) : nil) {
                                    Capsule().strokeBorder(border, lineWidth: 0.75)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("\(cat.name)\(shortcutHint)")
                        .onHover { hovering in
                            withAnimation(ds.fastAnimation) {
                                hoveredCategoryIndex = hovering ? cat.index : (hoveredCategoryIndex == cat.index ? nil : hoveredCategoryIndex)
                            }
                        }
                        .contextMenu {
                            Button(settingsStore.t("groupbar.rename_color")) {
                                editingCategory = EditableCategory(category: cat)
                            }
                            .disabled(!viewModel.capabilities.canEditCategories)
                            Divider()
                            Button(settingsStore.t("groupbar.delete"), role: .destructive) {
                                viewModel.removeCategory(index: cat.index)
                            }
                            .disabled(!viewModel.capabilities.canDeleteCategory)
                        }
                    }
                }
                .padding(.vertical, DS.Spacing.xxs)
            }

            Spacer(minLength: DS.Spacing.xs)

            DSIconButton(
                systemImage: "plus",
                accessibilityLabel: settingsStore.t("groupbar.add_title"),
                helpText: settingsStore.t("groupbar.add_help"),
                size: 24,
                iconSize: 11.5,
                isDisabled: !viewModel.capabilities.canEditCategories
            ) {
                isCreatingGroup = true
            }
        }
        .padding(.horizontal, DS.Spacing.sm)
        .frame(height: DS.Metrics.subBarHeight)
        .background(ds.panelBackground)
        .sheet(isPresented: $isCreatingGroup) {
            CategoryEditorSheet(
                title: settingsStore.t("groupbar.add_title"),
                initialName: settingsStore.f("groupbar.new_default_name", viewModel.snapshot.categories.count + 1),
                initialColor: Color(hex: "66CCFF"),
                language: settingsStore.appLanguage
            ) { name, colorHex in
                viewModel.addCategory(name: name, colorHex: colorHex)
            }
        }
        .sheet(item: $editingCategory) { item in
            CategoryEditorSheet(
                title: settingsStore.t("groupbar.edit_title"),
                initialName: item.category.name,
                initialColor: Color(hex: item.category.colorHex),
                language: settingsStore.appLanguage
            ) { name, colorHex in
                viewModel.updateCategory(index: item.category.index, name: name, colorHex: colorHex)
            }
        }
    }

    private func viewModeIconSegment(mode: ViewMode, systemImage: String) -> some View {
        let isSelected = viewModel.viewMode == mode
        return Image(systemName: systemImage)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
            .frame(width: 24, height: 20)
            .background {
                if isSelected {
                    Capsule()
                        .fill(DS.Colors.accent.opacity(ds.isDark ? 0.24 : 0.14))
                        .matchedGeometryEffect(id: "rightPanelViewModeActivePill", in: viewModeNamespace)
                }
            }
    }
}

struct CategoryEditorSheet: View {
    let title: String
    let language: AppLanguage
    @State var name: String
    @State var color: Color
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    init(
        title: String,
        initialName: String,
        initialColor: Color,
        language: AppLanguage = .system,
        uiTheme: AppUITheme = .nativeStudio,
        onSave: @escaping (String, String) -> Void
    ) {
        self.title = title
        self.language = language
        self._name = State(initialValue: initialName)
        self._color = State(initialValue: initialColor)
        self.onSave = onSave
    }

    var body: some View {
        DSSheetLayout(
            title: title,
            subtitle: L10n.t("settings.group.col_name", language: language),
            widthTier: .compact
        ) {
            VStack(spacing: DS.Spacing.md) {
                HStack(spacing: DS.Spacing.sm) {
                    Text(L10n.t("settings.group.col_name", language: language))
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(width: 72, alignment: .trailing)
                    TextField(L10n.t("groupbar.name_placeholder", language: language), text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: DS.Spacing.sm) {
                    Text(L10n.t("settings.group.col_color", language: language))
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(width: 72, alignment: .trailing)
                    ColorPicker("", selection: $color, supportsOpacity: false)
                        .labelsHidden()
                    Text("#\(color.toHexString())")
                        .font(DS.Typography.codeCaption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                        .padding(.vertical, DS.Metrics.badgeVerticalInset)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                .fill(ds.controlSubtleFill)
                        )
                    Spacer()
                }
            }
            .padding(DS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )
        } footer: {
            Spacer()
            Button(L10n.t("common.cancel", language: language)) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button(L10n.t("common.ok", language: language)) {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    onSave(trimmed, color.toHexString())
                }
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
