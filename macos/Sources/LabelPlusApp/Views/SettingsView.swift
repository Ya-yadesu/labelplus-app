import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var viewModel: WorkspaceViewModel
    var onSettingsWindowAttached: (@MainActor (NSWindow) -> Void)? = nil

    var body: some View {
        TabView {
            GeneralSettingsTab(settingsStore: settingsStore, viewModel: viewModel)
                .tabItem {
                    Label(settingsStore.t("tab.general"), systemImage: "gearshape")
                }

            GroupSettingsTab(settingsStore: settingsStore, viewModel: viewModel)
                .tabItem {
                    Label(settingsStore.t("tab.group"), systemImage: "paintpalette")
                }

            LigatureSettingsTab(settingsStore: settingsStore)
                .tabItem {
                    Label(settingsStore.t("tab.ligature"), systemImage: "character.textbox")
                }

            QuickInputSettingsTab(settingsStore: settingsStore)
                .tabItem {
                    Label(settingsStore.t("tab.quick_input"), systemImage: "text.append")
                }

            ShortcutSettingsTab(settingsStore: settingsStore)
                .tabItem {
                    Label(settingsStore.t("tab.shortcut"), systemImage: "keyboard")
                }

            ExportSettingsTab(settingsStore: settingsStore, viewModel: viewModel)
                .tabItem {
                    Label(settingsStore.t("tab.export"), systemImage: "square.and.arrow.up")
                }

            ModeSettingsTab(settingsStore: settingsStore)
                .tabItem {
                    Label(settingsStore.t("tab.mode"), systemImage: "slider.horizontal.below.rectangle")
                }

            LabelAppearanceSettingsTab(settingsStore: settingsStore)
                .tabItem {
                    Label(settingsStore.t("tab.label"), systemImage: "mappin.and.ellipse")
                }

            ToolSettingsTab(settingsStore: settingsStore)
                .tabItem {
                    Label(settingsStore.t("tab.tool"), systemImage: "wrench.and.screwdriver")
                }
        }
        .frame(width: 700, height: 500)
        .background(
            SettingsWindowAttachmentAnchor { window in
                onSettingsWindowAttached?(window)
            }
        )
        .onDisappear {
            settingsStore.flushPendingPersistence()
        }
    }
}

private struct SettingsWindowAttachmentAnchor: NSViewRepresentable {
    var onAttached: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onAttached(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onAttached(window)
            }
        }
    }
}

// MARK: - 1. General Tab

private struct GeneralSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var viewModel: WorkspaceViewModel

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
                        language: settingsStore.appLanguage
                    )
                }
                .padding(.vertical, 2)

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

private struct GroupSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var viewModel: WorkspaceViewModel

    private var validationWarning: String? {
        var seen = Set<String>()
        for item in settingsStore.presetGroups {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return settingsStore.t("settings.group.warn_empty")
            }
            if !PresetGroupItem.isValidGroupName(trimmed) {
                return settingsStore.f("settings.group.warn_invalid", trimmed)
            }
            if !seen.insert(trimmed).inserted {
                return settingsStore.f("settings.group.warn_duplicate", trimmed)
            }
        }
        if settingsStore.engineCreationPresets.isEmpty {
            return settingsStore.t("settings.group.warn_none_selected")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(settingsStore.t("settings.group.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            // Header
            HStack(spacing: 12) {
                Text(settingsStore.t("settings.group.col_name"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(settingsStore.t("settings.group.col_color"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 120, alignment: .leading)
                Text(settingsStore.t("settings.group.col_create_on_new"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 100, alignment: .center)
                Text(settingsStore.t("common.actions"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 54, alignment: .center)
            }
            .padding(.horizontal, 20)

            Divider()

            if settingsStore.presetGroups.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(settingsStore.t("settings.group.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List {
                    ForEach($settingsStore.presetGroups) { $item in
                        HStack(spacing: 12) {
                            TextField(settingsStore.t("settings.group.placeholder"), text: $item.name)
                                .textFieldStyle(.roundedBorder)

                            HStack(spacing: 6) {
                                ColorPicker(
                                    "",
                                    selection: Binding(
                                        get: { Color(hex: item.colorHex) },
                                        set: { item.colorHex = $0.toHexString() }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                Text("#\(item.colorHex)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 120, alignment: .leading)

                            Toggle("", isOn: $item.createOnNew)
                                .labelsHidden()
                                .disabled(item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .frame(width: 100, alignment: .center)

                            Button(role: .destructive) {
                                settingsStore.presetGroups.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .frame(width: 54, alignment: .center)
                            .help(settingsStore.t("settings.group.delete_help"))
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            if let warning = validationWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }

            Divider()

            HStack {
                Button(settingsStore.t("common.restore_defaults")) {
                    settingsStore.presetGroups = PresetGroupItem.defaultItems
                }
                Button(settingsStore.t("settings.group.sync_colors")) {
                    viewModel.applyPresetColorsToCurrentSession()
                }
                .help(settingsStore.t("settings.group.sync_colors_help"))

                Spacer()

                Button {
                    let nextIdx = settingsStore.presetGroups.count
                    let defaultHex = PresetGroupItem.defaultPalette[nextIdx % PresetGroupItem.defaultPalette.count]
                    settingsStore.presetGroups.append(
                        PresetGroupItem(
                            name: settingsStore.f("settings.group.default_new_name", nextIdx + 1),
                            colorHex: defaultHex,
                            createOnNew: true
                        )
                    )
                } label: {
                    Label(settingsStore.t("settings.group.add"), systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 3. Ligature Tab

private struct LigatureSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore

    private var shadowWarnings: [LigatureShadowWarning] {
        LigatureEngine.detectPrefixShadowing(in: settingsStore.ligatureRules)
    }

    private var duplicateTriggers: Set<String> {
        LigatureEngine.detectDuplicateTriggers(in: settingsStore.ligatureRules)
    }

    private var shadowedByTrigger: [String: String] {
        Dictionary(
            uniqueKeysWithValues: shadowWarnings.map { ($0.shadowedTrigger, $0.shadowingTrigger) }
        )
    }

    var body: some View {
        let warnings = shadowWarnings
        let duplicates = duplicateTriggers
        let shadowMap = shadowedByTrigger

        VStack(alignment: .leading, spacing: 10) {
            Text(settingsStore.t("settings.ligature.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            if !warnings.isEmpty || !duplicates.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !duplicates.isEmpty {
                        let dupList = duplicates.sorted().prefix(3).map { "\\\($0)" }.joined(separator: ", ")
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.orange)
                            Text(settingsStore.f("settings.ligature.warn_dup_banner", dupList))
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !warnings.isEmpty {
                        let sample = warnings.prefix(2).map { "\\\($0.shadowingTrigger) → \\\($0.shadowedTrigger)" }.joined(separator: ", ")
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.orange)
                            Text(settingsStore.f("settings.ligature.warn_shadow_banner", sample))
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
                )
                .padding(.horizontal, 16)
            }

            HStack(spacing: 12) {
                Text(settingsStore.t("settings.ligature.col_from"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(settingsStore.t("settings.ligature.col_to"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(settingsStore.t("common.actions"))
                    .font(.caption.weight(.semibold))
                    .frame(width: 54, alignment: .center)
            }
            .padding(.horizontal, 20)

            Divider()

            if settingsStore.ligatureRules.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(settingsStore.t("settings.ligature.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List {
                    ForEach($settingsStore.ligatureRules) { $rule in
                        let blocker = shadowMap[rule.trigger]
                        let isDuplicate = duplicates.contains(rule.trigger)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 12) {
                                HStack(spacing: 4) {
                                    Text("\\")
                                        .font(.body.monospaced())
                                        .foregroundStyle(.secondary)
                                    TextField(settingsStore.t("settings.ligature.trigger_placeholder"), text: $rule.trigger)
                                        .textFieldStyle(.roundedBorder)
                                }
                                .frame(maxWidth: .infinity)

                                TextField(settingsStore.t("settings.ligature.replacement_placeholder"), text: $rule.replacement)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: .infinity)

                                Button(role: .destructive) {
                                    settingsStore.ligatureRules.removeAll { $0.id == rule.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .frame(width: 54, alignment: .center)
                            }

                            if isDuplicate {
                                Label(
                                    settingsStore.f("settings.ligature.warn_dup_row", rule.trigger),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                                .padding(.leading, 14)
                            }

                            if let blocker {
                                Label(
                                    settingsStore.f("settings.ligature.warn_shadow_row", blocker, rule.trigger),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                                .padding(.leading, 14)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Button(settingsStore.t("common.restore_defaults")) {
                    settingsStore.ligatureRules = LigatureRuleItem.defaultItems
                }
                Spacer()
                Button {
                    settingsStore.ligatureRules.append(LigatureRuleItem(trigger: "", replacement: ""))
                } label: {
                    Label(settingsStore.t("settings.ligature.add"), systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 4. Quick Input Tab

private struct QuickInputSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(settingsStore.t("settings.quick_input.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            Divider()

            if settingsStore.quickInputItems.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(settingsStore.t("settings.quick_input.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List {
                    ForEach($settingsStore.quickInputItems) { $item in
                        HStack(spacing: 12) {
                            TextField(settingsStore.t("settings.quick_input.placeholder"), text: $item.text)
                                .textFieldStyle(.roundedBorder)

                            Button(role: .destructive) {
                                settingsStore.quickInputItems.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .frame(width: 40, alignment: .center)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Button(settingsStore.t("common.restore_defaults")) {
                    settingsStore.quickInputItems = QuickInputItem.defaultItems
                }
                Spacer()
                Button {
                    settingsStore.quickInputItems.append(QuickInputItem(text: ""))
                } label: {
                    Label(settingsStore.t("settings.quick_input.add"), systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 5. Shortcuts Tab

private struct ShortcutSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @State private var recordingAction: ShortcutActionID?
    @State private var conflictMessages: [String] = []
    @State private var keyMonitor: Any?

    private var globalActions: [ShortcutActionID] {
        ShortcutActionID.allCases.filter { $0.scope == .global }
    }

    private var imageViewActions: [ShortcutActionID] {
        ShortcutActionID.allCases.filter { $0.scope == .imageView }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(settingsStore.t("settings.shortcut.desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)

            List {
                Section(settingsStore.t("settings.shortcut.sec_global")) {
                    ForEach(globalActions) { action in
                        shortcutRow(for: action)
                    }
                }

                Section(settingsStore.t("settings.shortcut.sec_canvas")) {
                    HStack {
                        Text(settingsStore.t("settings.shortcut.digit_switch"))
                        Spacer()
                        Text(settingsStore.t("settings.shortcut.digit_badge"))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Color.secondary.opacity(0.12))
                            )
                    }
                    HStack {
                        Text(settingsStore.t("settings.shortcut.mouse_ops"))
                        Spacer()
                        Text(settingsStore.t("settings.shortcut.mouse_desc"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(imageViewActions) { action in
                        shortcutRow(for: action)
                    }
                }
            }
            .listStyle(.inset)

            if !conflictMessages.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settingsStore.t("settings.shortcut.conflict_header"))
                        .font(.caption.weight(.semibold))
                    ForEach(conflictMessages, id: \.self) { msg in
                        Text("• \(msg)")
                            .font(.caption)
                    }
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 16)
            }

            Divider()

            HStack {
                Button(settingsStore.t("settings.shortcut.reset_all")) {
                    recordingAction = nil
                    conflictMessages = []
                    settingsStore.resetAllShortcuts()
                }
                Spacer()
                if let recordingAction {
                    Text(
                        settingsStore.f(
                            "settings.shortcut.recording_hint",
                            recordingAction.localizedTitle(for: settingsStore.appLanguage)
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .onChange(of: recordingAction) { active in
            updateRecordingMonitor(active: active != nil)
        }
        .onDisappear {
            recordingAction = nil
            updateRecordingMonitor(active: false)
        }
    }

    private func shortcutRow(for action: ShortcutActionID) -> some View {
        let isRecording = recordingAction == action
        let current = settingsStore.binding(for: action)
        let isCustom = current != action.defaultBinding

        return HStack(spacing: 10) {
            Text(action.localizedTitle(for: settingsStore.appLanguage))
            Spacer()

            Button {
                conflictMessages = []
                recordingAction = isRecording ? nil : action
            } label: {
                Text(isRecording ? settingsStore.t("settings.shortcut.press_keys") : current.displayString)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(minWidth: 118)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)

            Button {
                if recordingAction == action {
                    recordingAction = nil
                }
                conflictMessages = []
                settingsStore.resetShortcut(action)
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .disabled(!isCustom)
            .help(settingsStore.f("settings.shortcut.reset_single_help", action.defaultBinding.displayString))
        }
        .padding(.vertical, 1)
    }

    private func updateRecordingMonitor(active: Bool) {
        if let existing = keyMonitor {
            NSEvent.removeMonitor(existing)
            keyMonitor = nil
        }
        guard active else { return }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let targetAction = recordingAction else {
                return event
            }
            // Escape cancels recording; Delete/Backspace resets to default
            if event.keyCode == 53 { // Escape
                recordingAction = nil
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward Delete
                settingsStore.resetShortcut(targetAction)
                conflictMessages = []
                recordingAction = nil
                return nil
            }
            if let captured = KeyBinding.from(event: event) {
                let conflicts = settingsStore.updateShortcut(targetAction, to: captured)
                conflictMessages = conflicts
                recordingAction = nil
                return nil
            }
            return nil
        }
    }
}

// MARK: - 6. Export Tab

private struct ExportSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var viewModel: WorkspaceViewModel

    private var previewFileName: String {
        let base = ExportTemplateFormatter.resolveBaseName(
            useTemplate: settingsStore.useExportNameTemplate,
            template: settingsStore.exportNameTemplate,
            currentFileURL: viewModel.currentFileURL ?? URL(fileURLWithPath: "/Manga/Ch01/raw.txt"),
            imagesDirectoryURL: viewModel.imagesDirectoryURL ?? URL(fileURLWithPath: "/Manga/Ch01")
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

private struct ModeSettingsTab: View {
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

private struct LabelAppearanceSettingsTab: View {
    private enum NumericField: Hashable {
        case radius
        case alpha
    }

    @ObservedObject var settingsStore: AppSettingsStore
    @State private var pinPosition = CGPoint(x: 130, y: 130)
    @State private var radiusText: String = ""
    @State private var hexAlphaText: String = ""
    @FocusState private var focusedField: NumericField?

    private let previewSize: CGFloat = 260

    var body: some View {
        HStack(spacing: 24) {
            // Left interactive preview canvas
            VStack(spacing: 8) {
                ZStack {
                    SampleMangaBackdropView(
                        line1: settingsStore.t("settings.label.sample_line1"),
                        line2: settingsStore.t("settings.label.sample_line2")
                    )
                        .frame(width: previewSize, height: previewSize)

                    LabelPinView(
                        number: 8,
                        color: .red,
                        isSelected: true,
                        displayRadius: CGFloat(settingsStore.labelRadius),
                        colorOpacity: settingsStore.labelColorOpacity,
                        textOpaque: settingsStore.labelTextOpaque,
                        showSelectedStroke: settingsStore.labelSelectedStroke
                    )
                    .position(pinPosition)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let r = CGFloat(settingsStore.labelRadius) + 4
                                pinPosition = CGPoint(
                                    x: min(max(value.location.x, r), previewSize - r),
                                    y: min(max(value.location.y, r), previewSize - r)
                                )
                            }
                    )
                }
                .frame(width: previewSize, height: previewSize)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1.5)
                )

                Text(settingsStore.t("settings.label.preview_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(width: previewSize)
            }

            // Right controls
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(settingsStore.t("settings.label.radius"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        TextField("", text: $radiusText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospacedDigit())
                            .frame(width: 68)
                            .focused($focusedField, equals: .radius)
                            .onSubmit {
                                commitRadiusText()
                            }
                    }
                    Slider(value: $settingsStore.labelRadius, in: 8...48, step: 1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(settingsStore.t("settings.label.alpha"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        TextField("", text: $hexAlphaText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .frame(width: 68)
                            .focused($focusedField, equals: .alpha)
                            .onSubmit {
                                commitAlphaHexText()
                            }
                    }
                    Slider(value: $settingsStore.labelColorOpacity, in: 0.05...1.0)
                }

                Divider()

                Toggle(settingsStore.t("settings.label.text_opaque"), isOn: $settingsStore.labelTextOpaque)
                Toggle(settingsStore.t("settings.label.selected_stroke"), isOn: $settingsStore.labelSelectedStroke)

                Spacer()

                HStack {
                    Spacer()
                    Button(settingsStore.t("settings.label.reset_appearance")) {
                        focusedField = nil
                        settingsStore.labelRadius = 24.0
                        settingsStore.labelColorOpacity = Double(0x80) / 255.0
                        settingsStore.labelTextOpaque = false
                        settingsStore.labelSelectedStroke = true
                        syncTextFields()
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(24)
        .onAppear {
            syncTextFields()
        }
        .onChange(of: focusedField) { newFocus in
            if newFocus != .radius {
                commitRadiusText()
            }
            if newFocus != .alpha {
                commitAlphaHexText()
            }
        }
        .onDisappear {
            commitRadiusText()
            commitAlphaHexText()
        }
        .onChange(of: settingsStore.labelRadius) { newVal in
            radiusText = String(format: "%.1f", newVal)
            let r = CGFloat(newVal) + 4
            pinPosition = CGPoint(
                x: min(max(pinPosition.x, r), previewSize - r),
                y: min(max(pinPosition.y, r), previewSize - r)
            )
        }
        .onChange(of: settingsStore.labelColorOpacity) { newVal in
            let byte = Int(round(newVal * 255.0))
            hexAlphaText = String(format: "0x%02X", min(max(byte, 0), 255))
        }
    }

    private func syncTextFields() {
        radiusText = String(format: "%.1f", settingsStore.labelRadius)
        let byte = Int(round(settingsStore.labelColorOpacity * 255.0))
        hexAlphaText = String(format: "0x%02X", min(max(byte, 0), 255))
    }

    private func commitRadiusText() {
        if let val = Double(radiusText.trimmingCharacters(in: .whitespaces)) {
            settingsStore.labelRadius = min(max(val, 8.0), 48.0)
        }
        syncTextFields()
    }

    private func commitAlphaHexText() {
        let cleaned = hexAlphaText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        if let intVal = Int(cleaned, radix: 16) {
            settingsStore.labelColorOpacity = min(max(Double(intVal) / 255.0, 0.05), 1.0)
        }
        syncTextFields()
    }
}

/// Crisp vector manga speech-bubble & screentone sample backdrop for testing pin legibility.
private struct SampleMangaBackdropView: View {
    let line1: String
    let line2: String

    var body: some View {
        Canvas { context, size in
            // Paper background
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))

            // Screentone diagonal half-dark area
            var darkPanel = Path()
            darkPanel.move(to: CGPoint(x: 0, y: size.height * 0.55))
            darkPanel.addLine(to: CGPoint(x: size.width, y: size.height * 0.35))
            darkPanel.addLine(to: CGPoint(x: size.width, y: size.height))
            darkPanel.addLine(to: CGPoint(x: 0, y: size.height))
            darkPanel.closeSubpath()
            context.fill(darkPanel, with: .color(Color(white: 0.22)))

            // Halftone dots in top-left
            for row in stride(from: 12.0, to: size.height * 0.5, by: 10.0) {
                for col in stride(from: 12.0, to: size.width * 0.5, by: 10.0) {
                    let dot = CGRect(x: col, y: row, width: 2.5, height: 2.5)
                    context.fill(Path(ellipseIn: dot), with: .color(Color(white: 0.72)))
                }
            }

            // Manga panel divider line
            var divider = Path()
            divider.move(to: CGPoint(x: 0, y: size.height * 0.55))
            divider.addLine(to: CGPoint(x: size.width, y: size.height * 0.35))
            context.stroke(divider, with: .color(.black), lineWidth: 3)

            // Speech bubble in center
            let bubbleRect = CGRect(x: 68, y: 46, width: 124, height: 156)
            let bubblePath = Path(ellipseIn: bubbleRect)
            context.fill(bubblePath, with: .color(.white))
            context.stroke(bubblePath, with: .color(.black), lineWidth: 2.2)

            // Sample dialogue lines inside speech bubble
            context.draw(
                Text(line1)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.black.opacity(0.8)),
                at: CGPoint(x: 130, y: 88)
            )
            context.draw(
                Text(line2)
                    .font(.system(size: 12))
                    .foregroundColor(.black.opacity(0.65)),
                at: CGPoint(x: 130, y: 162)
            )
        }
    }
}

// MARK: - 9. Tool Tab (Script Conversion & Keychain Credentials)

private struct ToolSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @State private var baiduAppId: String = ""
    @State private var baiduSecretKey: String = ""
    @State private var credentialStatusMessage: String?

    var body: some View {
        Form {
            Section(settingsStore.t("settings.tool.sec_api")) {
                Picker(settingsStore.t("settings.tool.api_picker"), selection: $settingsStore.selectedTranslationAPI) {
                    ForEach(ScriptConversionAPI.allCases) { api in
                        Text(api.localizedName(for: settingsStore.appLanguage)).tag(api)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 360)

                switch settingsStore.selectedTranslationAPI {
                case .systemLocal:
                    Text(settingsStore.t("settings.tool.desc_local"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .fanhuaji:
                    HStack(spacing: 4) {
                        Text(settingsStore.t("settings.tool.desc_fanhuaji_prefix"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Link(settingsStore.t("settings.tool.desc_fanhuaji_link"), destination: URL(string: "https://zhconvert.org")!)
                            .font(.caption)
                        Text(settingsStore.t("settings.tool.desc_fanhuaji_suffix"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .baiduTranslate:
                    Text(settingsStore.t("settings.tool.desc_baidu"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(settingsStore.t("settings.tool.sec_baidu")) {
                TextField("APP ID", text: $baiduAppId)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settingsStore.selectedTranslationAPI != .baiduTranslate)

                SecureField(settingsStore.t("settings.tool.secret_placeholder"), text: $baiduSecretKey)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settingsStore.selectedTranslationAPI != .baiduTranslate)

                HStack(spacing: 10) {
                    Button(settingsStore.t("settings.tool.save_keychain")) {
                        let ok = settingsStore.saveBaiduCredentials(
                            appId: baiduAppId,
                            secretKey: baiduSecretKey
                        )
                        credentialStatusMessage = ok
                            ? settingsStore.t("settings.tool.keychain_saved")
                            : settingsStore.t("settings.tool.keychain_failed")
                    }
                    .disabled(settingsStore.selectedTranslationAPI != .baiduTranslate)

                    Button(settingsStore.t("settings.tool.clear_keychain"), role: .destructive) {
                        baiduAppId = ""
                        baiduSecretKey = ""
                        settingsStore.clearBaiduCredentials()
                        credentialStatusMessage = settingsStore.t("settings.tool.keychain_cleared")
                    }
                    .disabled(!settingsStore.hasBaiduCredentials)

                    Spacer()

                    if settingsStore.hasBaiduCredentials {
                        Label(settingsStore.t("settings.tool.configured"), systemImage: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                if let msg = credentialStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(settingsStore.t("settings.tool.security_note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            let creds = settingsStore.loadBaiduCredentials()
            baiduAppId = creds.appId
            baiduSecretKey = creds.secretKey
        }
    }
}

/// Interactive 3-theme visual preview card selector for live workspace styling.
private struct UIThemePickerView: View {
    @Binding var selectedTheme: AppUITheme
    let language: AppLanguage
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
