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

