import LabelPlusEngine
import SwiftUI

private struct EditableCategory: Identifiable {
    let category: CategorySnapshot
    var id: UInt32 { category.index }
}

/// Horizontal group bar placed directly above the label canvas (matching legacy CGroupBar).
/// Keeps every group chip and the trailing `+` button in their exact original positions while
/// rendering theme-aware pills/chips, hover feedback, and soft color halos.
struct GroupBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var isCreatingGroup = false
    @State private var editingCategory: EditableCategory?
    @State private var hoveredCategoryIndex: UInt32?
    @State private var isHoveringAddButton = false

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
    }

    var body: some View {
        let p = palette
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                        let isSelected = viewModel.activeCategoryIndex == cat.index
                        let isHovered = hoveredCategoryIndex == cat.index
                        let catColor = Color(hex: cat.colorHex)

                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                viewModel.activeCategoryIndex = cat.index
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(catColor)
                                    .frame(width: 8.5, height: 8.5)
                                    .shadow(color: catColor.opacity(isSelected ? 0.55 : 0.2), radius: isSelected ? 3 : 0)
                                Text(cat.name)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.82))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4.5)
                            .background(
                                RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? catColor.opacity(p.isDark ? 0.24 : 0.14)
                                            : (isHovered ? p.rowHoverFill : p.controlTrayFill.opacity(0.55))
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                    .strokeBorder(
                                        isSelected
                                            ? catColor.opacity(p.isDark ? 0.65 : 0.50)
                                            : (isHovered ? p.controlTrayStroke : p.hairline),
                                        lineWidth: isSelected ? 1.15 : 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredCategoryIndex = hovering ? cat.index : (hoveredCategoryIndex == cat.index ? nil : hoveredCategoryIndex)
                        }
                        .contextMenu {
                            Button(viewModel.settingsStore.t("groupbar.rename_color")) {
                                editingCategory = EditableCategory(category: cat)
                            }
                            .disabled(viewModel.isProofreadSession)
                            Divider()
                            Button(viewModel.settingsStore.t("groupbar.delete"), role: .destructive) {
                                viewModel.removeCategory(index: cat.index)
                            }
                            .disabled(viewModel.isProofreadSession || viewModel.snapshot.categories.count <= 1)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Spacer(minLength: 4)

            Button {
                isCreatingGroup = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isHoveringAddButton ? Color.primary : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: min(p.chipCornerRadius, 12), style: .continuous)
                            .fill(isHoveringAddButton ? p.rowHoverFill : p.controlTrayFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: min(p.chipCornerRadius, 12), style: .continuous)
                            .strokeBorder(p.controlTrayStroke, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHoveringAddButton = hovering
            }
            .disabled(viewModel.isProofreadSession)
            .help(viewModel.settingsStore.t("groupbar.add_help"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(p.toolbarSurface)
        .sheet(isPresented: $isCreatingGroup) {
            CategoryEditorSheet(
                title: viewModel.settingsStore.t("groupbar.add_title"),
                initialName: viewModel.settingsStore.f("groupbar.new_default_name", viewModel.snapshot.categories.count + 1),
                initialColor: Color(hex: "66CCFF"),
                language: viewModel.settingsStore.appLanguage,
                uiTheme: viewModel.settingsStore.uiTheme
            ) { name, colorHex in
                viewModel.addCategory(name: name, colorHex: colorHex)
            }
        }
        .sheet(item: $editingCategory) { item in
            CategoryEditorSheet(
                title: viewModel.settingsStore.t("groupbar.edit_title"),
                initialName: item.category.name,
                initialColor: Color(hex: item.category.colorHex),
                language: viewModel.settingsStore.appLanguage,
                uiTheme: viewModel.settingsStore.uiTheme
            ) { name, colorHex in
                viewModel.updateCategory(index: item.category.index, name: name, colorHex: colorHex)
            }
        }
    }
}

struct CategoryEditorSheet: View {
    let title: String
    let language: AppLanguage
    let uiTheme: AppUITheme
    @State var name: String
    @State var color: Color
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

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
        self.uiTheme = uiTheme
        self._name = State(initialValue: initialName)
        self._color = State(initialValue: initialColor)
        self.onSave = onSave
    }

    var body: some View {
        let p = uiTheme.palette(for: colorScheme)
        VStack(alignment: .leading, spacing: 14) {
            ThemeSheetHeader(
                icon: "paintpalette.fill",
                tint: color,
                title: title,
                subtitle: L10n.t("settings.group.col_name", language: language)
            )

            p.horizontalHairline

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text(L10n.t("settings.group.col_name", language: language))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .frame(width: 76, alignment: .trailing)
                    TextField(L10n.t("groupbar.name_placeholder", language: language), text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 10) {
                    Text(L10n.t("settings.group.col_color", language: language))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .frame(width: 76, alignment: .trailing)
                    ColorPicker("", selection: $color, supportsOpacity: false)
                        .labelsHidden()
                    Text("#\(color.toHexString())")
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(p.controlTrayFill)
                        )
                    Spacer()
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: p.cardCornerRadius, style: .continuous)
                    .fill(p.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.cardCornerRadius, style: .continuous)
                    .strokeBorder(p.hairline, lineWidth: 0.8)
            )

            HStack {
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
        .padding(20)
        .frame(width: 340)
        .background(p.panelBackground)
    }
}
