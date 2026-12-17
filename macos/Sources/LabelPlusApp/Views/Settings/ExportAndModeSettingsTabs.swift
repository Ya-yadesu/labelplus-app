import AppKit
import SwiftUI

struct ExportSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var exportPreviewState: ExportPreviewContextState

    private var previewFileName: String {
        let base = ExportTemplateFormatter.resolveBaseName(
            useTemplate: settingsStore.useExportNameTemplate,
            template: settingsStore.exportNameTemplate,
            currentFileURL: exportPreviewState.currentFileURL ?? URL(fileURLWithPath: "/Manga/Ch01/raw.txt"),
            imagesDirectoryURL: exportPreviewState.imagesDirectoryURL ?? URL(fileURLWithPath: "/Manga/Ch01")
        )
        return "\(base).txt"
    }

    var body: some View {
        Form {
            Section(settingsStore.t("settings.export.sec_template")) {
                Toggle(settingsStore.t("settings.export.use_template"), isOn: $settingsStore.useExportNameTemplate)

                TextField(settingsStore.t("settings.export.template_placeholder"), text: $settingsStore.exportNameTemplate)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!settingsStore.useExportNameTemplate)

                VStack(alignment: .leading, spacing: 4) {
                    Text(settingsStore.t("settings.export.vars_title"))
                        .font(.caption.weight(.semibold))
                    Text(settingsStore.t("settings.export.var_file"))
                    Text(settingsStore.t("settings.export.var_dir"))
                    Text(settingsStore.t("settings.export.var_project"))
                    Text(settingsStore.t("settings.export.illegal_chars"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack {
                    Text(settingsStore.t("settings.export.preview_label"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(previewFileName)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.secondary.opacity(0.12))
                        )
                    Spacer()
                    Button(settingsStore.t("settings.export.reset_template")) {
                        settingsStore.exportNameTemplate = ExportTemplateFormatter.defaultTemplate
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 7. Mode Tab

struct ModeSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore

    var body: some View {
        Form {
            Section(settingsStore.t("settings.mode.sec_view_binding")) {
                Picker(settingsStore.t("settings.mode.input_default"), selection: $settingsStore.inputModeDefaultViewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Text(mode.localizedName(for: settingsStore.appLanguage)).tag(mode)
                    }
                }
                .frame(maxWidth: 320)

                Picker(settingsStore.t("settings.mode.label_default"), selection: $settingsStore.labelModeDefaultViewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Text(mode.localizedName(for: settingsStore.appLanguage)).tag(mode)
                    }
                }
                .frame(maxWidth: 320)
            }

            Section(settingsStore.t("settings.mode.sec_canvas")) {
                Picker(settingsStore.t("settings.mode.new_pic_scale"), selection: $settingsStore.newPictureScaleStrategy) {
                    ForEach(NewPictureScaleStrategy.allCases) { strategy in
                        Text(strategy.localizedName(for: settingsStore.appLanguage)).tag(strategy)
                    }
                }
                .frame(maxWidth: 360)

                Toggle(settingsStore.t("settings.mode.use_wheel_scale"), isOn: $settingsStore.useWheelToScale)
                Text(settingsStore.t("settings.mode.use_wheel_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(settingsStore.t("settings.mode.instant_translate"), isOn: $settingsStore.instantTranslate)
                Text(settingsStore.t("settings.mode.instant_translate_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(settingsStore.t("settings.mode.auto_center"), isOn: $settingsStore.autoCenterLabel)
                Text(settingsStore.t("settings.mode.auto_center_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 8. Label Appearance Tab

