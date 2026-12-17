import AppKit
import Combine
import LabelPlusEngine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var languageChangeCancellable: AnyCancellable?
    private var menuRefreshScheduled: Bool = false
    private var digitSequencer = CanvasDigitGroupSequencer()
    private let workspaceWindows = NSHashTable<NSWindow>.weakObjects()
    private let settingsWindows = NSHashTable<NSWindow>.weakObjects()
    weak var viewModel: WorkspaceViewModel?

    func bind(to viewModel: WorkspaceViewModel) {
        guard self.viewModel !== viewModel || languageChangeCancellable == nil else {
            return
        }
        self.viewModel = viewModel
        languageChangeCancellable = viewModel.settingsStore.$appLanguage
            .dropFirst()
            .sink { [weak self] _ in
                self?.scheduleMenuLocalization()
            }
        scheduleMenuLocalization()
    }

    func scheduleMenuLocalization() {
        guard !menuRefreshScheduled else { return }
        menuRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.menuRefreshScheduled = false
            self.localizeMainMenu()
        }
    }

    func registerWorkspaceWindow(_ window: NSWindow) {
        guard !Self.isSettingsWindowIdentifier(window) else { return }
        if !workspaceWindows.contains(window) {
            workspaceWindows.add(window)
        }
    }

    func registerSettingsWindow(_ window: NSWindow) {
        if !settingsWindows.contains(window) {
            settingsWindows.add(window)
        }
    }

    func isWorkspaceWindow(_ window: NSWindow) -> Bool {
        guard !Self.isSettingsWindowIdentifier(window),
              !settingsWindows.contains(window) else {
            return false
        }
        return workspaceWindows.contains(window)
    }

    private static func isSettingsWindowIdentifier(_ window: NSWindow) -> Bool {
        guard let rawID = window.identifier?.rawValue else { return false }
        return rawID == "com_apple_SwiftUI_Settings_window"
            || rawID.localizedCaseInsensitiveContains("settings")
    }

    func closeSettingsWindowsIfNoWorkspaceRemains(excluding closingWindow: NSWindow? = nil) {
        let remainingWorkspace = workspaceWindows.allObjects.contains { win in
            win !== closingWindow && win.isVisible
        }
        guard !remainingWorkspace else { return }

        viewModel?.persistCurrentFileProgress()
        viewModel?.settingsStore.flushPendingPersistence()

        var toClose: [NSWindow] = settingsWindows.allObjects
        for win in NSApp.windows where Self.isSettingsWindowIdentifier(win) {
            if !toClose.contains(where: { $0 === win }) {
                toClose.append(win)
            }
        }
        for win in toClose where win !== closingWindow && (win.isVisible || win.isMiniaturized) {
            win.close()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure keyboard focus, Dock icon, and menu bar work even when launched via `swift run`.
        NSApplication.shared.setActivationPolicy(.regular)
        if let iconURL = Bundle.module.url(forResource: "AppIcon", withExtension: "icns")
            ?? Bundle.module.url(forResource: "AppLogo", withExtension: "png"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = iconImage
        }
        NSApplication.shared.activate(ignoringOtherApps: true)

        DispatchQueue.main.async { [weak self] in
            self?.localizeMainMenu()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.localizeMainMenu()
        }

        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let trackedMenu = notification.object as? NSMenu,
                      AppMenuLocalizer.isMenuOwnedByMainMenu(trackedMenu, mainMenu: NSApp.mainMenu) else {
                    return
                }
                self.localizeMainMenu()
            }
        }

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let closingWindow = notification.object as? NSWindow,
                      self.isWorkspaceWindow(closingWindow) else {
                    return
                }
                self.closeSettingsWindowsIfNoWorkspaceRemains(excluding: closingWindow)
            }
        }

        // Dispatch canvas-scoped & non-menu shortcuts strictly inside registered workspace windows
        // when focus is NOT in any text input and no sheet/panel/alert is active.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let viewModel = self.viewModel,
                  let window = event.window,
                  self.isWorkspaceWindow(window),
                  window === NSApp.keyWindow,
                  window.sheetParent == nil,
                  window.attachedSheet == nil,
                  !(window is NSPanel),
                  !(window.firstResponder is NSText) else {
                self?.digitSequencer.reset()
                return event
            }

            let store = viewModel.settingsStore

            // 1. Digit group switching (1-9 direct, 0xx multi-digit with timeout) when no modifier is held
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty,
               let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let digit = Int(chars),
               (0...9).contains(digit) {
                let count = viewModel.snapshot.categories.count
                if let groupNum = self.digitSequencer.receiveDigit(digit, maxGroupCount: count) {
                    _ = viewModel.selectCategoryByNumber(groupNum)
                    return nil
                }
                if digit == 0 || !self.digitSequencer.buffer.isEmpty {
                    return nil
                }
                return event
            } else {
                self.digitSequencer.reset()
            }

            // 2. Work mode toggle (when bound to a non-menu shortcut like bare Tab) & canvas page keys
            let modeBinding = store.binding(for: .modeToggle)
            if !modeBinding.isSafeForGlobalMenu && modeBinding.matches(event: event) {
                viewModel.toggleWorkMode()
                return nil
            }

            let prevCanvasBinding = store.binding(for: .picPrevCanvas)
            if prevCanvasBinding.matches(event: event) {
                viewModel.selectPreviousPage()
                return nil
            }

            let nextCanvasBinding = store.binding(for: .picNextCanvas)
            if nextCanvasBinding.matches(event: event) {
                viewModel.selectNextPage()
                return nil
            }

            return event
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let viewModel else { return .terminateNow }
        viewModel.persistCurrentFileProgress()
        return viewModel.confirmDiscardUnsavedChanges(actionDescription: "退出应用")
            ? .terminateNow
            : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.persistCurrentFileProgress()
        languageChangeCancellable?.cancel()
        languageChangeCancellable = nil
        if let menuObserver {
            NotificationCenter.default.removeObserver(menuObserver)
            self.menuObserver = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    deinit {
        languageChangeCancellable?.cancel()
        if let menuObserver {
            NotificationCenter.default.removeObserver(menuObserver)
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    func localizeMainMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let language = viewModel?.settingsStore.appLanguage ?? .system
        AppMenuLocalizer.localizeMainMenu(mainMenu, language: language)
    }
}

private extension View {
    @ViewBuilder
    func configuredShortcut(_ binding: KeyBinding) -> some View {
        let pair = binding.swiftUIShortcut
        self.keyboardShortcut(pair.key, modifiers: pair.modifiers)
    }
}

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
            // 应用菜单「检查更新…」
            CommandGroup(after: .appInfo) {
                CheckForUpdatesMenuButton(
                    settingsStore: settingsStore,
                    updateState: viewModel.updateState
                ) {
                    await viewModel.checkForUpdates(userInitiated: true)
                }
            }

            // 文件菜单（以图片目录与翻译文件为核心，自动按文件所在目录加载图片）
            CommandGroup(replacing: .newItem) {
                Button(settingsStore.t("menu.new")) {
                    viewModel.presentNewTranslationPanel()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(settingsStore.t("menu.open")) {
                    viewModel.openDocumentPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(settingsStore.t("menu.open_multiple")) {
                    viewModel.openMultipleTranslationFilesPanel()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Menu(settingsStore.t("menu.recent")) {
                    if settingsStore.recentFiles.isEmpty {
                        Button(settingsStore.t("menu.recent.empty")) {}
                            .disabled(true)
                    } else {
                        ForEach(settingsStore.recentFiles) { entry in
                            Button(entry.displayName) {
                                viewModel.openRecentFile(entry)
                            }
                        }
                        Divider()
                        Button(settingsStore.t("menu.recent.clear")) {
                            settingsStore.clearRecentFiles()
                        }
                    }
                }

                Divider()

                Button(settingsStore.t("menu.save")) {
                    viewModel.saveDocument()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button(settingsStore.t("menu.save_as")) {
                    viewModel.saveDocumentAs(
                        format: viewModel.currentFileURL != nil
                            ? viewModel.snapshot.sourceFormat
                            : settingsStore.defaultSaveFormat.engineFormat,
                        useExportTemplate: false
                    )
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!viewModel.capabilities.canSaveAs)

                Divider()

                Button(settingsStore.t("menu.recover_backup")) {
                    viewModel.recoverFromBackupPanel()
                }
            }

            // 编辑菜单
            CommandGroup(replacing: .undoRedo) {
                let caps = viewModel.capabilities
                Button(
                    viewModel.localizedUndoDescription.map {
                        L10n.formatParen(
                            settingsStore.t("menu.edit.undo"),
                            detail: $0,
                            language: settingsStore.appLanguage
                        )
                    } ?? settingsStore.t("menu.edit.undo")
                ) {
                    viewModel.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!viewModel.snapshot.canUndo)

                Button(
                    viewModel.localizedRedoDescription.map {
                        L10n.formatParen(
                            settingsStore.t("menu.edit.redo"),
                            detail: $0,
                            language: settingsStore.appLanguage
                        )
                    } ?? settingsStore.t("menu.edit.redo")
                ) {
                    viewModel.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!viewModel.snapshot.canRedo)

                Divider()

                Button(settingsStore.t("menu.edit.project_pics")) {
                    viewModel.presentEditProjectPicturesPanel()
                }
                .disabled(!caps.canEditProjectPictures)

                Button(settingsStore.t("menu.edit.add_external_pics")) {
                    viewModel.addExternalPicturesPanel()
                }
                .disabled(!caps.canAddExternalPictures)

                Button(settingsStore.t("menu.edit.remap_pics")) {
                    viewModel.presentPictureRemapSheet()
                }
                .disabled(!caps.canRemapPictures)

                Button(settingsStore.t("menu.edit.comment")) {
                    isEditingComment = true
                }
                .disabled(!caps.canEditComment)

                Button(settingsStore.t("menu.edit.toggle_mark")) {
                    viewModel.toggleMarkOnSelectedLabel()
                }
                .configuredShortcut(settingsStore.binding(for: .labelMarkToggle))
                .disabled(!caps.canEditSelectedLabel)

                Divider()

                Button(settingsStore.t("menu.edit.move_index_prev")) {
                    viewModel.moveSelectedLabelIndex(delta: -1)
                }
                .configuredShortcut(settingsStore.binding(for: .labelIndexPrev))
                .disabled(!caps.canMoveSelectedLabelUp)

                Button(settingsStore.t("menu.edit.move_index_next")) {
                    viewModel.moveSelectedLabelIndex(delta: 1)
                }
                .configuredShortcut(settingsStore.binding(for: .labelIndexNext))
                .disabled(!caps.canMoveSelectedLabelDown)

                Button(settingsStore.t("menu.edit.cycle_group_prev")) {
                    viewModel.cycleSelectedLabelCategory(delta: -1)
                }
                .configuredShortcut(settingsStore.binding(for: .labelGroupPrev))
                .disabled(!caps.canCycleSelectedLabelCategory)

                Button(settingsStore.t("menu.edit.cycle_group_next")) {
                    viewModel.cycleSelectedLabelCategory(delta: 1)
                }
                .configuredShortcut(settingsStore.binding(for: .labelGroupNext))
                .disabled(!caps.canCycleSelectedLabelCategory)

                Divider()

                Button(settingsStore.t("menu.edit.delete_label")) {
                    viewModel.removeSelectedLabel()
                }
                .disabled(!caps.canDeleteSelectedLabel)

                Button(settingsStore.t("menu.edit.remove_page")) {
                    viewModel.removeSelectedPage()
                }
                .disabled(!caps.canRemovePage)
            }

            // 替换系统默认查找子菜单，使 ⌘F 直接唤起全项目查找与替换栏
            CommandGroup(replacing: .textEditing) {
                Button(settingsStore.t("menu.edit.find_replace")) {
                    viewModel.openSearchReplaceBar()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button(settingsStore.t("snr.find_next")) {
                    viewModel.findNextSearchMatch()
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(searchState.matches.isEmpty)

                Button(settingsStore.t("snr.find_prev")) {
                    viewModel.findPreviousSearchMatch()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(searchState.matches.isEmpty)
            }

            // 原生「显示 (View)」菜单：侧栏、右侧工作区、密度、画布舞台、缩放与状态栏
            CommandGroup(replacing: .sidebar) {
                Button(
                    layoutState.isThumbnailSidebarVisible
                        ? settingsStore.t("menu.view.hide_thumbnails")
                        : settingsStore.t("menu.view.toggle_thumbnails")
                ) {
                    layoutState.toggleThumbnailSidebar()
                }
                .keyboardShortcut("s", modifiers: [.control, .command])

                Button(
                    layoutState.isRightPanelVisible
                        ? settingsStore.t("menu.view.hide_inspector")
                        : settingsStore.t("menu.view.toggle_inspector")
                ) {
                    layoutState.toggleRightPanel()
                }
                .keyboardShortcut("s", modifiers: [.option, .command])

                Button(settingsStore.t("menu.view.reset_layout")) {
                    layoutState.resetToDefaultLayout()
                }

                Divider()

                Picker(settingsStore.t("menu.view.list_density"), selection: $settingsStore.listDensity) {
                    ForEach(DSListDensity.allCases) { density in
                        Text(density.localizedName(for: settingsStore.appLanguage)).tag(density)
                    }
                }

                Picker(settingsStore.t("menu.view.canvas_stage"), selection: $settingsStore.canvasStageStyle) {
                    ForEach(DSCanvasStageStyle.allCases) { style in
                        Text(style.localizedName(for: settingsStore.appLanguage)).tag(style)
                    }
                }

                Divider()

                Button(settingsStore.t("menu.view.zoom_100")) {
                    viewModel.canvasScale = 1.0
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(viewModel.currentPage == nil)

                Button(settingsStore.t("menu.view.zoom_fit")) {
                    viewModel.fitCurrentPageToWindow()
                }
                .keyboardShortcut("9", modifiers: .command)
                .disabled(viewModel.currentPage == nil)

                Divider()

                Toggle(settingsStore.t("menu.tools.stats_bar"), isOn: $settingsStore.showStatsBar)
            }

            // 导出菜单
            CommandMenu(settingsStore.t("menu.export")) {
                let caps = viewModel.capabilities
                Button(settingsStore.t("menu.export.lp")) {
                    viewModel.saveDocumentAs(format: .lpText)
                }
                .keyboardShortcut("e", modifiers: .command)

                if viewModel.isProofreadSession {
                    Button(settingsStore.t("menu.export.retarget_proofread_lp")) {
                        viewModel.presentRetargetProofreadCompanionLPPanel()
                    }
                }

                Button(settingsStore.t("menu.export.lp_page")) {
                    viewModel.exportCurrentPageAsLP()
                }
                .configuredShortcut(settingsStore.binding(for: .exportCurrentPageLP))
                .disabled(!caps.canExportSinglePage)

                Divider()

                Button(settingsStore.t("menu.export.meo")) {
                    viewModel.saveDocumentAs(format: .meoJson)
                }
                .disabled(!caps.canSaveAs)
            }

            // 导航与工具菜单（对齐旧版快捷键）
            CommandMenu(settingsStore.t("menu.tools")) {
                let caps = viewModel.capabilities
                let workModeTitle = L10n.formatParen(
                    settingsStore.t("menu.tools.toggle_work_mode"),
                    detail: viewModel.workMode.localizedName(for: settingsStore.appLanguage),
                    language: settingsStore.appLanguage
                )
                let viewModeTitle = L10n.formatParen(
                    settingsStore.t("menu.tools.toggle_view_mode"),
                    detail: viewModel.viewMode.localizedName(for: settingsStore.appLanguage),
                    language: settingsStore.appLanguage
                )

                if settingsStore.binding(for: .modeToggle).isSafeForGlobalMenu {
                    Button(workModeTitle) {
                        viewModel.toggleWorkMode()
                    }
                    .configuredShortcut(settingsStore.binding(for: .modeToggle))
                } else {
                    Button(workModeTitle) {
                        viewModel.toggleWorkMode()
                    }
                    .configuredShortcut(ShortcutActionID.modeToggleFallbackBinding)
                }

                Button(viewModeTitle) {
                    viewModel.toggleViewMode()
                }

                Divider()

                Button(settingsStore.t("menu.tools.cht2zh")) {
                    Task {
                        await viewModel.convertAllTranslations(direction: .toSimplified)
                    }
                }
                .disabled(!caps.canConvertScript)

                Button(settingsStore.t("menu.tools.zh2cht")) {
                    Task {
                        await viewModel.convertAllTranslations(direction: .toTraditional)
                    }
                }
                .disabled(!caps.canConvertScript)

                Button(settingsStore.t("menu.tools.format_check")) {
                    viewModel.runManualFormatCheck()
                }
                .disabled(viewModel.snapshot.pages.isEmpty)

                Divider()

                // 双文件审阅校对操作与高频快捷键
                if viewModel.reviewMode == .translation {
                    Button(settingsStore.t("menu.review.enter")) {
                        viewModel.isShowingEnterProofreadSheet = true
                    }
                } else {
                    if viewModel.reviewMode == .proofreadDual {
                        Button(settingsStore.t("menu.review.hide_ref")) {
                            viewModel.switchProofreadViewToSingleColumn()
                        }
                    } else {
                        Button(settingsStore.t("menu.review.resume_dual")) {
                            viewModel.resumeDualProofreadMode()
                        }
                    }

                    Button(settingsStore.t("menu.review.toggle_done")) {
                        viewModel.toggleReviewCompletedOnSelectedLabel()
                    }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
                    .disabled(!caps.canToggleSelectedLabelReviewDone)

                    Button(settingsStore.t("menu.review.prev_diff")) {
                        viewModel.jumpToPreviousDiffEntry()
                    }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    .disabled(!caps.canJumpDiff)

                    Button(settingsStore.t("menu.review.next_diff")) {
                        viewModel.jumpToNextDiffEntry()
                    }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    .disabled(!caps.canJumpDiff)

                    Button(settingsStore.t("menu.review.revert_ref")) {
                        viewModel.revertSelectedLabelToReference()
                    }
                    .keyboardShortcut("r", modifiers: [.control, .option])
                    .disabled(!caps.canRevertSelectedLabel)

                    if caps.canExitProofreadMode {
                        Divider()
                        Button(settingsStore.t("menu.review.upgrade_v2")) {
                            viewModel.presentUpgradeLegacyDualFileToV2Panel()
                        }
                        Button(settingsStore.t("menu.review.exit")) {
                            viewModel.exitProofreadMode()
                        }
                    }
                }

                Divider()

                Button(settingsStore.t("menu.tools.prev_label")) {
                    viewModel.selectPreviousLabel(crossPage: false)
                }
                .configuredShortcut(settingsStore.binding(for: .labelPrev))

                Button(settingsStore.t("menu.tools.next_label")) {
                    viewModel.selectNextLabel(crossPage: false)
                }
                .configuredShortcut(settingsStore.binding(for: .labelNext))

                Button(
                    viewModel.reviewMode == .proofreadDual
                        ? settingsStore.t("menu.review.confirm_next")
                        : settingsStore.t("menu.tools.next_label_cross")
                ) {
                    if viewModel.reviewMode == .proofreadDual {
                        viewModel.confirmAndJumpToNextUnreviewed()
                    } else {
                        viewModel.selectNextLabel(crossPage: true)
                    }
                }
                .configuredShortcut(settingsStore.binding(for: .labelNextCross))

                Button(settingsStore.t("menu.tools.prev_label_cross")) {
                    viewModel.selectPreviousLabel(crossPage: true)
                }
                .configuredShortcut(settingsStore.binding(for: .labelPrevCross))

                Divider()

                Button(settingsStore.t("menu.tools.prev_pic")) {
                    viewModel.selectPreviousPage()
                }
                .configuredShortcut(settingsStore.binding(for: .picPrevArrow))

                Button(settingsStore.t("menu.tools.next_pic")) {
                    viewModel.selectNextPage()
                }
                .configuredShortcut(settingsStore.binding(for: .picNextArrow))

                Divider()

                Toggle(settingsStore.t("menu.tools.stats_bar"), isOn: $settingsStore.showStatsBar)
            }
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

private struct CheckForUpdatesMenuButton: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var updateState: UpdateCheckState
    let action: @MainActor () async -> Void

    var body: some View {
        Button(settingsStore.t("menu.check_update")) {
            Task {
                await action()
            }
        }
        .disabled(updateState.isCheckingUpdates)
    }
}
