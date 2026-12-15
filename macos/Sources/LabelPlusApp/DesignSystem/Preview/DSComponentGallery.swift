#if DEBUG
import SwiftUI

/// Interactive Design System gallery for Debug builds and Xcode Previews (§8).
/// Uses fixed sample fixtures, performs zero disk I/O, and never appears in release menus.
struct DSComponentGalleryView: View {
    @State private var appearancePreference: DSAppAppearancePreference = .system
    @State private var stageStyle: DSCanvasStageStyle = .default
    @State private var warmPaperEditor: Bool = false
    @State private var listDensity: DSListDensity = .standard
    @State private var sampleLanguage: AppLanguage = .zhHans
    @State private var selectedRowIndex: Int = 1

    private let trickyCategoryHexes: [(String, String)] = [
        ("纯白 #FFFFFF", "FFFFFF"),
        ("纯黑 #000000", "000000"),
        ("浅黄 #FFF59D", "FFF59D"),
        ("荧光绿 #39FF14", "39FF14"),
        ("深蓝 #0D1B4C", "0D1B4C"),
        ("强调蓝 #007AFF", "007AFF"),
        ("框内红 #FF3B30", "FF3B30"),
        ("框外青 #30B0C7", "30B0C7"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            galleryControls
            DSSeparator(.horizontal, weight: .panel)

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.xxl) {
                    typographySection
                    categoryContrastSection
                    listAndProofreadSection
                    floatingHUDSection
                }
                .padding(DS.Spacing.xl)
            }
            .background(DS.Colors.panelBackground)
        }
        .frame(minWidth: 760, minHeight: 620)
        .dsAppearanceProvider(
            appearancePreference: appearancePreference,
            stageStyle: stageStyle,
            warmPaperEditorEnabled: warmPaperEditor,
            listDensity: listDensity
        )
    }

    private var galleryControls: some View {
        HStack(spacing: DS.Spacing.md) {
            Picker("外观", selection: $appearancePreference) {
                ForEach(DSAppAppearancePreference.allCases) { item in
                    Text(item.localizedName(for: sampleLanguage)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 210)

            Picker("舞台", selection: $stageStyle) {
                ForEach(DSCanvasStageStyle.allCases) { item in
                    Text(item.localizedName(for: sampleLanguage)).tag(item)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 130)

            Picker("密度", selection: $listDensity) {
                ForEach(DSListDensity.allCases) { item in
                    Text(item.localizedName(for: sampleLanguage)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 150)

            Toggle("暖色编辑区", isOn: $warmPaperEditor)
                .disabled(stageStyle != .warmPaper)

            Spacer()

            Picker("语言", selection: $sampleLanguage) {
                Text("简中").tag(AppLanguage.zhHans)
                Text("繁中").tag(AppLanguage.zhHant)
                Text("EN").tag(AppLanguage.english)
            }
            .pickerStyle(.segmented)
            .frame(width: 130)
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(height: 40)
        .background(DS.Colors.panelBackground)
    }

    private var typographySection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Typography Scale (7 UI Levels)")
                .font(DS.Typography.sectionTitle)
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text("Display 22pt Semibold — LabelPlus").font(DS.Typography.display)
                Text("Sheet Title 15pt Semibold — 进入校对模式").font(DS.Typography.sheetTitle)
                Text("Section Title 13pt Semibold — 02.jpg · 14 条标号").font(DS.Typography.sectionTitle)
                Text("Body 13pt Regular — 「你在看什么呢？」译文列表预览正文").font(DS.Typography.body)
                Text("Callout 12pt Medium — 工具栏与分组芯片标签").font(DS.Typography.calloutMedium)
                Text("Caption 11pt Digits — 12 / 48 · 00:42:18 · 1,284 字").font(DS.Typography.captionDigits).foregroundStyle(DS.Colors.textSecondary)
                Text("Micro 10pt Semibold — ⌘⇧O · #14 · 修改").font(DS.Typography.micro).foregroundStyle(DS.Colors.textSecondary)
            }
            .padding(DS.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).fill(DS.Colors.controlBackground))
        }
    }

    private var categoryContrastSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Category Badge Contrast Matrix (WCAG >= 4.5:1)")
                .font(DS.Typography.sectionTitle)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: DS.Spacing.sm)], spacing: DS.Spacing.sm) {
                ForEach(trickyCategoryHexes, id: \.1) { name, hex in
                    HStack(spacing: DS.Spacing.sm) {
                        DSNumberBadge(text: "12", categoryHex: hex, isSelected: false)
                        DSNumberBadge(text: "12", categoryHex: hex, isSelected: true)
                        Text(name)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(DS.Spacing.sm)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous).fill(DS.Colors.controlBackground))
                }
            }
        }
    }

    private var listAndProofreadSection: some View {
        DSGalleryListPreview(selectedRowIndex: $selectedRowIndex)
    }

    private var floatingHUDSection: some View {
        DSGalleryCanvasStagePreview()
    }
}

private struct DSGalleryListPreview: View {
    @Binding var selectedRowIndex: Int
    @Environment(\.dsAppearance) private var ds

    private let rows: [(Int, String, String, Bool, Bool)] = [
        (1, "FF3B30", "「早安！今天天气真不错。」", false, false),
        (2, "007AFF", "（心里默念）这一句在校对时被修改过，并带有书签和已确认状态", true, true),
        (3, "39FF14", "（已删除示例行）原本的台词会被加上删除线并允许恢复", false, false),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("List & Status States (Density: \(ds.listDensity.rawValue))")
                .font(DS.Typography.sectionTitle)

            VStack(spacing: DS.Spacing.xxs) {
                ForEach(rows, id: \.0) { idx, hex, text, modified, bookmarked in
                    let isSelected = selectedRowIndex == idx
                    let isDeleted = idx == 3
                    HStack(spacing: DS.Spacing.sm) {
                        DSNumberBadge(text: "\(idx)", categoryHex: hex, isSelected: isSelected, isDeleted: isDeleted)
                        if bookmarked {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(DS.Colors.bookmark)
                        }
                        Text(text)
                            .font(ds.rowFont)
                            .strikethrough(isDeleted)
                            .foregroundStyle(isDeleted ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        if modified {
                            DSStatusIndicator(title: "修改", systemImage: "pencil", tint: DS.Colors.diffModified)
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(DS.Colors.confirmed)
                        }
                    }
                    .padding(.horizontal, DS.Spacing.sm)
                    .padding(.vertical, ds.rowVerticalInset)
                    .frame(minHeight: ds.rowMinHeight)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .fill(isSelected ? ds.selectionFill : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { selectedRowIndex = idx }
                }
            }
            .padding(DS.Spacing.xs)
            .background(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).fill(DS.Colors.controlBackground))
        }
    }
}

private struct DSGalleryCanvasStagePreview: View {
    @Environment(\.dsAppearance) private var ds

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Canvas Stage (L0) & Corner Floating HUD (L4)")
                .font(DS.Typography.sectionTitle)

            ZStack {
                ds.canvasStageColor

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white)
                    .frame(width: 140, height: 180)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(ds.pageBorderColor, lineWidth: 0.5))
                    .shadow(color: .black.opacity(ds.pageShadowOpacity), radius: 10, y: 3)

                VStack {
                    Spacer()
                    HStack {
                        DSFloatingSurface(isCapsule: true) {
                            HStack(spacing: DS.Spacing.sm) {
                                DSIconButton(systemImage: "minus", accessibilityLabel: "Zoom Out", size: 22, iconSize: 11) {}
                                Text("100%")
                                    .font(DS.Typography.captionMediumDigits)
                                DSIconButton(systemImage: "plus", accessibilityLabel: "Zoom In", size: 22, iconSize: 11) {}
                            }
                            .padding(.horizontal, DS.Spacing.sm)
                            .padding(.vertical, DS.Spacing.xs)
                        }

                        Spacer()

                        DSFloatingSurface(isCapsule: true) {
                            HStack(spacing: DS.Spacing.xs) {
                                DSIconButton(systemImage: "chevron.left", accessibilityLabel: "Previous Page", size: 22, iconSize: 11) {}
                                Text("02.jpg (14)")
                                    .font(DS.Typography.captionMediumDigits)
                                    .padding(.horizontal, DS.Spacing.xs)
                                DSIconButton(systemImage: "chevron.right", accessibilityLabel: "Next Page", size: 22, iconSize: 11) {}
                            }
                            .padding(.horizontal, DS.Spacing.sm)
                            .padding(.vertical, DS.Spacing.xs)
                        }
                    }
                    .padding(DS.Spacing.md)
                }
            }
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        }
    }
}

#Preview("LabelPlus Design System Gallery") {
    DSComponentGalleryView()
}
#endif
