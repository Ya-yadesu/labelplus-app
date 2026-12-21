import AppKit
import SwiftUI

struct ShortcutSettingsTab: View {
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
            .listStyle(.inset(alternatesRowBackgrounds: true))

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
        .padding(.vertical, 2)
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

