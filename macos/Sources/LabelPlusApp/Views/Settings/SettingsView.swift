import AppKit
import SwiftUI

enum SettingsSectionID: String, CaseIterable, Identifiable {
    case general
    case group
    case labelAppearance
    case ligature
    case shortcut
    case export
    case mode
    case tool

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .group: return "paintpalette"
        case .labelAppearance: return "mappin.and.ellipse"
        case .ligature: return "character.textbox"
        case .shortcut: return "keyboard"
        case .export: return "square.and.arrow.up"
        case .mode: return "slider.horizontal.below.rectangle"
        case .tool: return "wrench.and.screwdriver"
        }
    }

    @MainActor
    func title(using store: AppSettingsStore) -> String {
        switch self {
        case .general: return store.t("tab.general")
        case .group: return store.t("tab.group")
        case .labelAppearance: return store.t("tab.label")
        case .ligature: return store.t("tab.ligature")
        case .shortcut: return store.t("tab.shortcut")
        case .export: return store.t("tab.export")
        case .mode: return store.t("tab.mode")
        case .tool: return store.t("tab.tool")
        }
    }
}

/// Modern macOS System-Settings-style preferences window with native `.sidebar` navigation
/// replacing the crowded legacy 9-tab horizontal bar (§6.4).
struct SettingsView: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var updateState: UpdateCheckState
    @ObservedObject var exportPreviewState: ExportPreviewContextState
    let actions: SettingsActions
    var onSettingsWindowAttached: (@MainActor (NSWindow) -> Void)? = nil

    @Environment(\.dsAppearance) private var ds
    @State private var selectedSection: SettingsSectionID = .general
    @State private var hoveredSection: SettingsSectionID?

    var body: some View {
        HStack(spacing: 0) {
            // Left native .sidebar navigation rail
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    ForEach(SettingsSectionID.allCases) { section in
                        sidebarRow(for: section)
                    }
                }
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, DS.Spacing.md)
            }
            .frame(width: 154)
            .background {
                if ds.reduceTransparency {
                    ds.panelBackground
                } else {
                    SidebarMaterialBackground(reduceTransparency: ds.reduceTransparency)
                }
            }

            DSSeparator(.vertical, weight: .panel)

            // Right detail pane
            Group {
                switch selectedSection {
                case .general:
                    GeneralSettingsTab(
                        settingsStore: settingsStore,
                        updateState: updateState,
                        checkForUpdates: actions.checkForUpdates
                    )
                case .group:
                    GroupSettingsTab(
                        settingsStore: settingsStore,
                        applyPresetColors: actions.applyPresetColors
                    )
                case .labelAppearance:
                    LabelAppearanceSettingsTab(settingsStore: settingsStore)
                case .ligature:
                    LigatureSettingsTab(settingsStore: settingsStore)
                case .shortcut:
                    ShortcutSettingsTab(settingsStore: settingsStore)
                case .export:
                    ExportSettingsTab(
                        settingsStore: settingsStore,
                        exportPreviewState: exportPreviewState
                    )
                case .mode:
                    ModeSettingsTab(
                        settingsStore: settingsStore,
                        beginCanvasAnchorPicking: actions.beginCanvasAnchorPicking
                    )
                case .tool:
                    ToolSettingsTab(settingsStore: settingsStore)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ds.panelBackground)
        }
        .frame(minWidth: 560, idealWidth: 580, maxWidth: 640, minHeight: 500, idealHeight: 560)
        .background(
            SettingsWindowAttachmentAnchor { window in
                onSettingsWindowAttached?(window)
            }
        )
        .onDisappear {
            settingsStore.flushPendingPersistence()
        }
    }

    private func sidebarRow(for section: SettingsSectionID) -> some View {
        let isSelected = selectedSection == section
        let isHovered = hoveredSection == section

        return Button {
            selectedSection = section
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
                    .frame(width: 18, alignment: .center)

                Text(section.title(using: settingsStore))
                    .font(isSelected ? DS.Typography.bodyMedium : DS.Typography.body)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.xs + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(isSelected ? ds.selectionFill : (isHovered ? ds.hoverFill : Color.clear))
            )
            .overlay {
                if isSelected, let border = ds.selectionBorder {
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredSection = hovering ? section : (hoveredSection == section ? nil : hoveredSection)
        }
    }
}

private struct SettingsWindowAttachmentAnchor: NSViewRepresentable {
    var onAttached: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> SettingsWindowObserverNSView {
        let view = SettingsWindowObserverNSView()
        view.onAttached = onAttached
        return view
    }

    func updateNSView(_ nsView: SettingsWindowObserverNSView, context: Context) {
        nsView.onAttached = onAttached
        nsView.notifyIfNeeded()
    }

    final class SettingsWindowObserverNSView: NSView {
        var onAttached: (@MainActor (NSWindow) -> Void)?
        private weak var lastAttachedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            notifyIfNeeded()
        }

        func notifyIfNeeded() {
            guard let window, window !== lastAttachedWindow else { return }
            lastAttachedWindow = window
            onAttached?(window)
        }
    }
}
