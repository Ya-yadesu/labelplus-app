import AppKit
import SwiftUI

struct GeneralSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var updateState: UpdateCheckState
    let checkForUpdates: @MainActor () async -> Void
    @Environment(\.dsAppearance) private var ds

    private var previewCanvasDimOpacity: Double {
        AppSettingsStore.effectiveCanvasDimOpacity(
            isDarkMode: ds.isDark,
            isEnabled: settingsStore.darkModeCanvasDimEnabled,
            intensity: settingsStore.darkModeCanvasDimOpacity
        )
    }

    var body: some View {
        Form {
            Section(settingsStore.t("settings.general.sec_lang_update")) {
                Picker(settingsStore.t("settings.general.language"), selection: $settingsStore.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.menu)

                Text(settingsStore.t("settings.general.language_hint"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)

                HStack {
                    Toggle(settingsStore.t("settings.general.auto_update"), isOn: $settingsStore.autoCheckUpdate)
                    Spacer()
                    Button(
                        updateState.isCheckingUpdates
                            ? settingsStore.t("settings.general.checking_update")
                            : settingsStore.t("settings.general.check_update_now")
                    ) {
                        Task {
                            await checkForUpdates()
                        }
                    }
                    .controlSize(.small)
                    .disabled(updateState.isCheckingUpdates)
                }
            }

            Section(settingsStore.t("settings.general.sec_file")) {
                Picker(settingsStore.t("settings.general.default_format"), selection: $settingsStore.defaultSaveFormat) {
                    ForEach(DefaultSaveFormat.allCases) { format in
                        Text(format.localizedName(for: settingsStore.appLanguage)).tag(format)
                    }
                }
                .pickerStyle(.menu)

                Toggle(settingsStore.t("settings.general.auto_open_last"), isOn: $settingsStore.autoOpenLastFile)
                Toggle(settingsStore.t("settings.general.auto_backup"), isOn: $settingsStore.autoCheckBackup)
                Toggle(settingsStore.t("settings.general.check_format"), isOn: $settingsStore.checkFormatWhenSave)
            }

            Section(settingsStore.t("settings.general.sec_editor")) {
                // D1: Native macOS Appearance override (System / Light / Dark)
                Picker(
                    settingsStore.t("settings.general.ui_theme"),
                    selection: $settingsStore.appAppearancePreference
                ) {
                    ForEach(DSAppAppearancePreference.allCases) { pref in
                        Text(pref.localizedName(for: settingsStore.appLanguage)).tag(pref)
                    }
                }
                .pickerStyle(.segmented)

                // D1: Independent Canvas Stage Style (Default / Darkroom / Warm Paper)
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    Text(settingsStore.t("menu.view.canvas_stage"))
                        .font(DS.Typography.bodyMedium)
                    CanvasStageStylePickerView(
                        selectedStage: $settingsStore.canvasStageStyle,
                        language: settingsStore.appLanguage,
                        canvasDimOpacity: previewCanvasDimOpacity
                    )
                }
                .padding(.vertical, DS.Spacing.xxs)

                Toggle(
                    settingsStore.t("ds.stage.warm_editor_toggle"),
                    isOn: $settingsStore.warmPaperEditorEnabled
                )
                .disabled(settingsStore.canvasStageStyle != .warmPaper)

                // D2: Unified List & Proofread Table Density (Standard / Compact)
                Picker(
                    settingsStore.t("ds.density.label"),
                    selection: $settingsStore.listDensity
                ) {
                    ForEach(DSListDensity.allCases) { density in
                        Text(density.localizedName(for: settingsStore.appLanguage)).tag(density)
                    }
                }
                .pickerStyle(.segmented)

                Picker(
                    settingsStore.t("ds.label_list_style.label"),
                    selection: $settingsStore.labelListStyle
                ) {
                    ForEach(DSLabelListStyle.allCases) { style in
                        Text(style.localizedName(for: settingsStore.appLanguage)).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Text(settingsStore.t("ds.label_list_style.hint"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)

                Toggle(
                    settingsStore.t("settings.general.canvas_dim_enabled"),
                    isOn: $settingsStore.darkModeCanvasDimEnabled
                )

                HStack(spacing: DS.Spacing.sm) {
                    Text(settingsStore.t("settings.general.canvas_dim_opacity"))
                        .foregroundStyle(settingsStore.darkModeCanvasDimEnabled ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                    Slider(
                        value: $settingsStore.darkModeCanvasDimOpacity,
                        in: AppSettingsStore.darkModeCanvasDimOpacityRange,
                        step: 0.01
                    )
                    .frame(minWidth: 100, maxWidth: 170)
                    .disabled(!settingsStore.darkModeCanvasDimEnabled)
                    Text("\(Int(round(settingsStore.darkModeCanvasDimOpacity * 100)))%")
                        .font(DS.Typography.bodyDigits)
                        .foregroundStyle(settingsStore.darkModeCanvasDimEnabled ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                        .frame(width: 42, alignment: .trailing)
                    Button(settingsStore.t("settings.general.reset")) {
                        settingsStore.darkModeCanvasDimOpacity = AppSettingsStore.defaultDarkModeCanvasDimOpacity
                    }
                    .controlSize(.small)
                    .disabled(!settingsStore.darkModeCanvasDimEnabled)
                }

                Text(settingsStore.t("settings.general.canvas_dim_hint"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)

                HStack(spacing: DS.Spacing.sm) {
                    Text(settingsStore.t("settings.general.font_size"))
                    Slider(
                        value: $settingsStore.editorFontSize,
                        in: DS.ContentTypography.editorFontSizeRange,
                        step: 1
                    )
                    .frame(minWidth: 100, maxWidth: 170)
                    Text("\(Int(round(settingsStore.editorFontSize))) pt")
                        .font(DS.Typography.bodyDigits)
                        .frame(width: 42, alignment: .trailing)
                    Button(settingsStore.t("settings.general.reset")) {
                        settingsStore.editorFontSize = DS.ContentTypography.defaultEditorFontSize
                    }
                    .controlSize(.small)
                }

                Text(settingsStore.t("settings.general.font_hint"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)

                Toggle(settingsStore.t("settings.general.show_stats_bar"), isOn: $settingsStore.showStatsBar)
            }
        }
        .formStyle(.grouped)
    }
}

/// Live mini-canvas swatch picker for the three independent Canvas Stage styles (D1, §2.5).
struct CanvasStageStylePickerView: View {
    @Binding var selectedStage: DSCanvasStageStyle
    let language: AppLanguage
    var canvasDimOpacity: Double = 0.0

    @Environment(\.dsAppearance) private var ds
    @State private var hoveredStage: DSCanvasStageStyle?

    var body: some View {
        HStack(spacing: DS.Spacing.sm + 2) {
            ForEach(DSCanvasStageStyle.allCases) { stage in
                let isSelected = (selectedStage == stage)
                let isHovered = (hoveredStage == stage)
                let stageBG = Color(nsColor: DS.Surface.canvasStageNSColor(style: stage, colorScheme: ds.colorScheme))
                let pageShadow = DS.Surface.pageShadowOpacity(stageStyle: stage, colorScheme: ds.colorScheme)

                Button {
                    withAnimation(ds.fastAnimation) {
                        selectedStage = stage
                    }
                } label: {
                    VStack(alignment: .leading, spacing: DS.Spacing.xs + 2) {
                        ZStack {
                            stageBG
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 28, height: 34)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(Color.black.opacity(canvasDimOpacity))
                                )
                                .overlay(
                                    Circle()
                                        .fill(DS.Colors.destructive)
                                        .frame(width: 6, height: 6)
                                        .offset(x: -5, y: -6)
                                )
                                .shadow(color: .black.opacity(pageShadow), radius: 3, y: 1.5)
                        }
                        .frame(height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                        )

                        HStack(spacing: DS.Spacing.xs) {
                            Text(stage.localizedName(for: language))
                                .font(DS.Typography.calloutMedium)
                                .foregroundStyle(DS.Colors.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: DS.Spacing.xxs)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(DS.Colors.accent)
                            }
                        }

                        Text(stage.localizedSubtitle(for: language))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(DS.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(isSelected ? ds.selectionFill : (isHovered ? ds.hoverFill : ds.elevatedBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .strokeBorder(
                                isSelected ? DS.Colors.accent : ds.subtleSeparator,
                                lineWidth: isSelected ? 1.5 : 0.75
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredStage = hovering ? stage : (hoveredStage == stage ? nil : hoveredStage)
                }
            }
        }
    }
}
