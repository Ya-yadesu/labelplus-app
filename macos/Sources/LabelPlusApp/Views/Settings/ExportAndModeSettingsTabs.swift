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
    var beginCanvasAnchorPicking: @MainActor (CanvasAnchorTarget) -> Void = { _ in }

    var body: some View {
        Form {
            Section(settingsStore.t("settings.mode.sec_view_binding")) {
                Picker(settingsStore.t("settings.mode.input_default"), selection: $settingsStore.inputModeDefaultViewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Text(mode.localizedName(for: settingsStore.appLanguage)).tag(mode)
                    }
                }

                Picker(settingsStore.t("settings.mode.label_default"), selection: $settingsStore.labelModeDefaultViewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Text(mode.localizedName(for: settingsStore.appLanguage)).tag(mode)
                    }
                }
            }

            Section(settingsStore.t("settings.mode.sec_canvas")) {
                Picker(settingsStore.t("settings.mode.new_pic_scale"), selection: $settingsStore.newPictureScaleStrategy) {
                    ForEach(NewPictureScaleStrategy.allCases) { strategy in
                        Text(strategy.localizedName(for: settingsStore.appLanguage)).tag(strategy)
                    }
                }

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

                Toggle(settingsStore.t("settings.mode.overscroll_stage"), isOn: $settingsStore.overscrollStageEnabled)
                Text(settingsStore.t("settings.mode.overscroll_stage_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(settingsStore.t("settings.mode.focus_auto_confirm"), isOn: $settingsStore.focusAutoConfirmOnNext)
                Text(settingsStore.t("settings.mode.focus_auto_confirm_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settingsStore.t("settings.mode.custom_anchor"))
                        Text(anchorSummaryText(for: settingsStore.classicCanvasAnchor))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(settingsStore.t("settings.mode.pick_anchor")) {
                        beginCanvasAnchorPicking(.classic)
                    }
                    .controlSize(.small)

                    Button(settingsStore.t("settings.mode.reset_anchor")) {
                        settingsStore.resetClassicCanvasAnchor()
                    }
                    .controlSize(.small)
                    .disabled(settingsStore.classicCanvasAnchor.isCenter)
                }

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settingsStore.t("settings.mode.focus_custom_anchor"))
                        Text(anchorSummaryText(for: settingsStore.focusCanvasAnchor))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(settingsStore.t("settings.mode.pick_anchor")) {
                        beginCanvasAnchorPicking(.focus)
                    }
                    .controlSize(.small)

                    Button(settingsStore.t("settings.mode.reset_anchor")) {
                        settingsStore.resetFocusCanvasAnchor()
                    }
                    .controlSize(.small)
                    .disabled(settingsStore.focusCanvasAnchor.isCenter)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func anchorSummaryText(for a: CanvasViewportAnchor) -> String {
        let xPct = Int((a.x * 100).rounded())
        let yPct = Int((a.y * 100).rounded())
        if a.isCenter {
            return settingsStore.f("settings.mode.anchor_center_fmt", xPct, yPct)
        }
        return settingsStore.f("settings.mode.anchor_custom_fmt", xPct, yPct)
    }
}

// MARK: - 8. Label Appearance Tab

