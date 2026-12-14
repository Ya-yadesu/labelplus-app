import AppKit
import SwiftUI

struct GeneralSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var previewCanvasDimOpacity: Double {
        AppSettingsStore.effectiveCanvasDimOpacity(
            isDarkMode: colorScheme == .dark,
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
                .frame(maxWidth: 340)

                Text(settingsStore.t("settings.general.language_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Toggle(settingsStore.t("settings.general.auto_update"), isOn: $settingsStore.autoCheckUpdate)
                    Spacer()
                    Button(
                        viewModel.isCheckingUpdates
                            ? settingsStore.t("settings.general.checking_update")
                            : settingsStore.t("settings.general.check_update_now")
                    ) {
                        Task {
                            await viewModel.checkForUpdates(userInitiated: true)
                        }
                    }
                    .controlSize(.small)
                    .disabled(viewModel.isCheckingUpdates)
                }
            }

            Section(settingsStore.t("settings.general.sec_file")) {
                Picker(settingsStore.t("settings.general.default_format"), selection: $settingsStore.defaultSaveFormat) {
                    ForEach(DefaultSaveFormat.allCases) { format in
                        Text(format.localizedName(for: settingsStore.appLanguage)).tag(format)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 360)

                Toggle(settingsStore.t("settings.general.auto_open_last"), isOn: $settingsStore.autoOpenLastFile)
                Toggle(settingsStore.t("settings.general.auto_backup"), isOn: $settingsStore.autoCheckBackup)
                Toggle(settingsStore.t("settings.general.check_format"), isOn: $settingsStore.checkFormatWhenSave)
            }

            Section(settingsStore.t("settings.general.sec_editor")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(settingsStore.t("settings.general.ui_theme"))
                        .font(.subheadline.weight(.medium))
                    UIThemePickerView(
                        selectedTheme: $settingsStore.uiTheme,
                        language: settingsStore.appLanguage,
                        canvasDimOpacity: previewCanvasDimOpacity
                    )
                }
                .padding(.vertical, 2)

                Toggle(
                    settingsStore.t("settings.general.canvas_dim_enabled"),
                    isOn: $settingsStore.darkModeCanvasDimEnabled
                )

                HStack(spacing: 12) {
                    Text(settingsStore.t("settings.general.canvas_dim_opacity"))
                        .foregroundStyle(settingsStore.darkModeCanvasDimEnabled ? .primary : .secondary)
                    Slider(
                        value: $settingsStore.darkModeCanvasDimOpacity,
                        in: AppSettingsStore.darkModeCanvasDimOpacityRange,
                        step: 0.01
                    )
                    .frame(width: 200)
                    .disabled(!settingsStore.darkModeCanvasDimEnabled)
                    Text("\(Int(round(settingsStore.darkModeCanvasDimOpacity * 100)))%")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(settingsStore.darkModeCanvasDimEnabled ? .primary : .secondary)
                        .frame(width: 48, alignment: .trailing)
                    Button(settingsStore.t("settings.general.reset")) {
                        settingsStore.darkModeCanvasDimOpacity = AppSettingsStore.defaultDarkModeCanvasDimOpacity
                    }
                    .controlSize(.small)
                    .disabled(!settingsStore.darkModeCanvasDimEnabled)
                }

                Text(settingsStore.t("settings.general.canvas_dim_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Text(settingsStore.t("settings.general.font_size"))
                    Slider(value: $settingsStore.editorFontSize, in: 12...36, step: 1)
                        .frame(width: 200)
                    Text("\(Int(round(settingsStore.editorFontSize))) pt")
                        .font(.body.monospacedDigit())
                        .frame(width: 48, alignment: .trailing)
                    Button(settingsStore.t("settings.general.reset")) {
                        settingsStore.editorFontSize = 16.0
                    }
                    .controlSize(.small)
                }

                Text(settingsStore.t("settings.general.font_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(settingsStore.t("settings.general.show_stats_bar"), isOn: $settingsStore.showStatsBar)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 2. Group Presets Tab


struct UIThemePickerView: View {
    @Binding var selectedTheme: AppUITheme
    let language: AppLanguage
    var canvasDimOpacity: Double = 0.0
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredTheme: AppUITheme?

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppUITheme.allCases) { theme in
                let isSelected = (selectedTheme == theme)
                let isHovered = (hoveredTheme == theme)
                let preview = theme.palette(for: colorScheme)

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        selectedTheme = theme
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        // Mini live workspace preview swatch
                        VStack(spacing: 0) {
                            // Mini top bar
                            HStack(spacing: 3) {
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.75))
                                    .frame(width: 18, height: 5)
                                Capsule()
                                    .fill(Color.secondary.opacity(0.35))
                                    .frame(width: 14, height: 5)
                                Spacer()
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 12)
                            .background(preview.toolbarFill)

                            // Mini split: canvas stage + sidebar
                            HStack(spacing: 0) {
                                ZStack {
                                    Color(nsColor: preview.canvasStageNSColor)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Color.white)
                                        .frame(width: 24, height: 30)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 2)
                                                .fill(Color.black.opacity(canvasDimOpacity))
                                        )
                                        .overlay(
                                            Circle()
                                                .fill(Color.red.opacity(0.85))
                                                .frame(width: 6, height: 6)
                                                .offset(x: -4, y: -5)
                                        )
                                        .shadow(color: .black.opacity(preview.pageShadowOpacity), radius: 2, y: 1)
                                }
                                .frame(maxWidth: .infinity)

                                Rectangle()
                                    .fill(preview.hairline)
                                    .frame(width: 1)

                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(preview.rowSelectedFill)
                                        .frame(height: 7)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Color.secondary.opacity(0.16))
                                        .frame(height: 5)
                                    Spacer()
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Color(nsColor: preview.editorBackgroundNSColor))
                                        .frame(height: 12)
                                }
                                .padding(4)
                                .frame(width: 44)
                                .background(preview.panelBackground)
                            }
                            .frame(height: 44)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(preview.hairline, lineWidth: 0.8)
                        )

                        HStack(spacing: 4) {
                            Text(theme.localizedName(for: language))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }

                        Text(theme.localizedSubtitle(for: language))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                isSelected
                                    ? Color.accentColor.opacity(0.10)
                                    : (isHovered ? Color.secondary.opacity(0.07) : Color(nsColor: .controlBackgroundColor))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor : Color.secondary.opacity(isHovered ? 0.35 : 0.20),
                                lineWidth: isSelected ? 1.5 : 0.8
                            )
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredTheme = hovering ? theme : (hoveredTheme == theme ? nil : hoveredTheme)
                }
            }
        }
    }
}
