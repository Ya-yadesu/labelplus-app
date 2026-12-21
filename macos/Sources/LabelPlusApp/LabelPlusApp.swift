import SwiftUI

@main
struct LabelPlusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settingsStore: AppSettingsStore
    @StateObject private var viewModel: WorkspaceViewModel
    @StateObject private var layoutState = WorkspaceLayoutState()
    @ObservedObject private var searchState: SearchReplaceState
    @State private var isEditingComment = false

    init() {
        let store = AppSettingsStore()
        // Sync persisted language into AppleLanguages before AppKit creates menus & panels
        store.appLanguage.applyToAppleLanguages()
        let vm = WorkspaceViewModel(settingsStore: store)
        _settingsStore = StateObject(wrappedValue: store)
        _viewModel = StateObject(wrappedValue: vm)
        _searchState = ObservedObject(wrappedValue: vm.searchState)
    }

    var body: some Scene {
        Window("LabelPlus", id: "main-workspace") {
            ContentView(
                viewModel: viewModel,
                layoutState: layoutState,
                isEditingComment: $isEditingComment,
                onWorkspaceWindowAttached: { window in
                    appDelegate.registerWorkspaceWindow(window)
                }
            )
            .frame(minWidth: DS.Metrics.windowMinWidth, minHeight: DS.Metrics.windowMinHeight)
            .dsAppearanceProvider(
                appearancePreference: settingsStore.appAppearancePreference,
                stageStyle: settingsStore.canvasStageStyle,
                warmPaperEditorEnabled: settingsStore.warmPaperEditorEnabled,
                listDensity: settingsStore.listDensity
            )
            .onAppear {
                appDelegate.bind(to: viewModel)
            }
            .onChange(of: settingsStore.appLanguage) { _ in
                appDelegate.scheduleMenuLocalization()
            }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: DS.Metrics.windowDefaultWidth, height: DS.Metrics.windowDefaultHeight)
        .commands {
            AppMenuCommands(
                settingsStore: settingsStore,
                historyStore: settingsStore.historyStore,
                viewModel: viewModel,
                layoutState: layoutState,
                searchState: searchState,
                isEditingComment: $isEditingComment
            )
        }

        // macOS 原生应用菜单「LabelPlus -> 设置… (⌘,)」
        Settings {
            SettingsView(
                settingsStore: settingsStore,
                updateState: viewModel.updateState,
                exportPreviewState: viewModel.exportPreviewState,
                actions: SettingsActions(
                    checkForUpdates: {
                        await viewModel.checkForUpdates(userInitiated: true)
                    },
                    applyPresetColors: {
                        viewModel.applyPresetColorsToCurrentSession()
                    },
                    beginCanvasAnchorPicking: { target in
                        appDelegate.beginCanvasAnchorPickingFromSettings(target: target)
                    }
                ),
                onSettingsWindowAttached: { window in
                    appDelegate.registerSettingsWindow(window)
                }
            )
            .dsAppearanceProvider(
                appearancePreference: settingsStore.appAppearancePreference,
                stageStyle: settingsStore.canvasStageStyle,
                warmPaperEditorEnabled: settingsStore.warmPaperEditorEnabled,
                listDensity: settingsStore.listDensity
            )
        }
    }
}
