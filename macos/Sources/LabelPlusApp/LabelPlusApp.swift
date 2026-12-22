import SwiftUI

@main
struct LabelPlusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settingsStore: AppSettingsStore
    @StateObject private var viewModel: WorkspaceViewModel
    @StateObject private var layoutState = WorkspaceLayoutState()
    @StateObject private var auxWindowState = AuxiliaryWindowState()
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
                auxWindowState: auxWindowState,
                isEditingComment: $isEditingComment
            )
        }

        // macOS 原生「关于 LabelPlus」窗口（含版本、开源许可与第三方致谢）
        Window(settingsStore.t("about.window_title"), id: "about-labelplus") {
            AboutLabelPlusView(
                settingsStore: settingsStore,
                updateState: viewModel.updateState,
                auxWindowState: auxWindowState,
                checkForUpdates: {
                    await viewModel.checkForUpdates(userInitiated: true)
                },
                onWindowAttached: { window in
                    appDelegate.registerAuxiliaryWindow(window)
                }
            )
            .dsAppearanceProvider(
                appearancePreference: settingsStore.appAppearancePreference,
                stageStyle: settingsStore.canvasStageStyle,
                warmPaperEditorEnabled: settingsStore.warmPaperEditorEnabled,
                listDensity: settingsStore.listDensity
            )
        }
        .defaultSize(width: 560, height: 560)

        // macOS 原生「帮助 (Help)」使用指南窗口
        Window(settingsStore.t("help.window_title"), id: "help-guide") {
            HelpGuideWindowView(
                settingsStore: settingsStore,
                auxWindowState: auxWindowState,
                onWindowAttached: { window in
                    appDelegate.registerAuxiliaryWindow(window)
                }
            )
            .dsAppearanceProvider(
                appearancePreference: settingsStore.appAppearancePreference,
                stageStyle: settingsStore.canvasStageStyle,
                warmPaperEditorEnabled: settingsStore.warmPaperEditorEnabled,
                listDensity: settingsStore.listDensity
            )
        }
        .defaultSize(width: 840, height: 620)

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
