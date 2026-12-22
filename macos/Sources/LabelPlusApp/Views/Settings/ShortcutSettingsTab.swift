import AppKit
import SwiftUI

struct ShortcutSettingsTab: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @Environment(\.dsAppearance) private var ds

    @State private var searchQuery: String = ""
    @State private var selectedCategory: ShortcutCategory? = nil
    @State private var recordingAction: ShortcutActionID?
    @State private var conflictMessages: [String] = []
    @State private var keyMonitor: Any?
    @State private var resignKeyObserver: NSObjectProtocol?
    @State private var recordingWindow: NSWindow?

    private var lang: AppLanguage {
        settingsStore.appLanguage
    }

    private var filteredSections: [ShortcutGuideSection] {
        ShortcutGuideCatalog.sections(
            bindings: settingsStore.shortcuts,
            language: lang,
            selectedCategory: selectedCategory,
            searchQuery: searchQuery
        )
    }

    private var customizedCount: Int {
        settingsStore.customizedShortcutCount
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerControls
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            DSSeparator(.horizontal, weight: .subtle)

            if filteredSections.isEmpty {
                emptySearchState
            } else {
                List {
                    ForEach(filteredSections) { section in
                        Section {
                            ForEach(section.entries) { entry in
                                switch entry {
                                case .customizable(let action):
                                    customizableRow(for: action)
                                case .builtIn(let spec):
                                    builtInRow(for: spec)
                                }
                            }
                        } header: {
                            sectionHeader(for: section)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            if !conflictMessages.isEmpty {
                conflictBanner
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }

            DSSeparator(.horizontal, weight: .subtle)

            footerBar
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .onChange(of: recordingAction) { active in
            updateRecordingMonitor(active: active != nil)
        }
        .onChange(of: searchQuery) { _ in
            if recordingAction != nil {
                recordingAction = nil
            }
        }
        .onChange(of: selectedCategory) { _ in
            if recordingAction != nil {
                recordingAction = nil
            }
        }
        .onDisappear {
            recordingAction = nil
            updateRecordingMonitor(active: false)
        }
    }

    // MARK: - Top Search & Category Filter Pills

    private var headerControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.Colors.textTertiary)

                TextField(
                    settingsStore.t("settings.shortcut.search_placeholder"),
                    text: $searchQuery
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help(settingsStore.t("settings.shortcut.clear_search"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(ds.controlSubtleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    categoryFilterPill(
                        title: settingsStore.t("shortcut.chip.all"),
                        systemImage: nil,
                        isSelected: selectedCategory == nil,
                        tint: DS.Colors.accent
                    ) {
                        selectedCategory = nil
                    }

                    ForEach(ShortcutCategory.allCases) { category in
                        categoryFilterPill(
                            title: category.localizedChipTitle(for: lang),
                            systemImage: category.systemImage,
                            isSelected: selectedCategory == category,
                            tint: category == .proofread ? DS.Colors.proofread : DS.Colors.accent
                        ) {
                            selectedCategory = (selectedCategory == category) ? nil : category
                        }
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func categoryFilterPill(
        title: String,
        systemImage: String?,
        isSelected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? tint : DS.Colors.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(isSelected ? tint.opacity(ds.isDark ? 0.24 : 0.14) : ds.controlSubtleFill)
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? tint.opacity(0.45) : Color.clear, lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section Header & Rows

    private func sectionHeader(for section: ShortcutGuideSection) -> some View {
        HStack(spacing: 5) {
            Image(systemName: section.category.systemImage)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(section.category == .proofread ? DS.Colors.proofread : DS.Colors.accent)
            Text(section.category.localizedTitle(for: lang))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer(minLength: 4)
            Text("\(section.entries.count)")
                .font(DS.Typography.microDigits)
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(.vertical, 1)
    }

    private func customizableRow(for action: ShortcutActionID) -> some View {
        let isRecording = recordingAction == action
        let current = settingsStore.binding(for: action)
        let isCustom = current != action.defaultBinding

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    Text(action.localizedTitle(for: lang))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)

                    if let badge = action.contextBadge {
                        contextPill(badge)
                    }

                    if isCustom {
                        Text(settingsStore.t("settings.shortcut.customized_badge"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule()
                                    .fill(DS.Colors.accent.opacity(ds.isDark ? 0.22 : 0.13))
                            )
                    }
                }

                Text(action.localizedDetail(for: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Button {
                    conflictMessages = []
                    if isRecording {
                        recordingAction = nil
                    } else {
                        // Resign search field focus before starting key capture
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        recordingAction = action
                    }
                } label: {
                    Text(isRecording ? settingsStore.t("settings.shortcut.press_keys") : current.displayString)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .frame(minWidth: 92)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(isRecording ? .accentColor : nil)

                Button {
                    if recordingAction == action {
                        recordingAction = nil
                    }
                    conflictMessages = []
                    settingsStore.resetShortcut(action)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10.5))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .disabled(!isCustom)
                .help(settingsStore.f("settings.shortcut.reset_single_help", action.defaultBinding.displayString))
            }
            .fixedSize()
        }
        .padding(.vertical, 4)
    }

    private func builtInRow(for spec: BuiltInShortcutSpec) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    Text(spec.localizedTitle(for: lang))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)

                    if let badge = spec.badge {
                        contextPill(badge)
                    }
                }

                Text(spec.localizedDetail(for: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Text(spec.localizedKeys(for: lang))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ds.controlSubtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.65)
                )
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, 4)
    }

    private func contextPill(_ badge: ShortcutContextBadge) -> some View {
        let tint: Color = badge.isProofreadAccent ? DS.Colors.proofread : DS.Colors.textSecondary
        let fill: Color = badge.isProofreadAccent
            ? DS.Colors.proofread.opacity(ds.isDark ? 0.22 : 0.12)
            : ds.controlSubtleFill

        return Text(badge.localizedTitle(for: lang))
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(fill))
            .fixedSize()
    }

    // MARK: - Empty State, Conflict Banner & Footer

    private var emptySearchState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "magnifyingglass")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(DS.Colors.textTertiary)
            Text(settingsStore.t("settings.shortcut.empty_search"))
                .font(DS.Typography.callout)
                .foregroundStyle(DS.Colors.textSecondary)
            Button(settingsStore.t("settings.shortcut.clear_search")) {
                searchQuery = ""
                selectedCategory = nil
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var conflictBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(DS.Colors.destructive)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(settingsStore.t("settings.shortcut.conflict_header"))
                    .font(.system(size: 11.5, weight: .semibold))
                ForEach(conflictMessages, id: \.self) { msg in
                    Text("• \(msg)")
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(DS.Colors.destructive)

            Spacer(minLength: 4)

            Button {
                conflictMessages = []
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.Colors.destructive.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help(settingsStore.t("settings.shortcut.dismiss_conflict"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(DS.Colors.destructive.opacity(ds.isDark ? 0.16 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(DS.Colors.destructive.opacity(0.35), lineWidth: 0.75)
        )
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button(settingsStore.t("settings.shortcut.reset_all")) {
                recordingAction = nil
                conflictMessages = []
                settingsStore.resetAllShortcuts()
            }
            .controlSize(.small)
            .disabled(customizedCount == 0)

            if customizedCount > 0 && recordingAction == nil {
                Text(settingsStore.f("settings.shortcut.customized_count_fmt", customizedCount))
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colors.accent)
            }

            Spacer(minLength: 6)

            if let recordingAction {
                Text(
                    settingsStore.f(
                        "settings.shortcut.recording_hint_detail",
                        recordingAction.localizedTitle(for: lang)
                    )
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DS.Colors.accent)
                .lineLimit(1)
                .truncationMode(.middle)
            } else {
                Text(settingsStore.t("settings.shortcut.readonly_footer_hint"))
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    // MARK: - Key Recording Monitor

    private func updateRecordingMonitor(active: Bool) {
        if let existing = keyMonitor {
            NSEvent.removeMonitor(existing)
            keyMonitor = nil
        }
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        recordingWindow = nil
        guard active else { return }

        let targetWindow = NSApp?.keyWindow
        recordingWindow = targetWindow

        if let targetWindow {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: targetWindow,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    if recordingAction != nil {
                        recordingAction = nil
                    }
                }
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let targetAction = recordingAction else {
                return event
            }
            // Only capture keystrokes destined for the Settings window while it is key;
            // switching back to the main workspace window immediately cancels recording.
            guard let hostWin = recordingWindow,
                  event.window === hostWin,
                  NSApp?.keyWindow === hostWin else {
                recordingAction = nil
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
