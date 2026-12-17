import AppKit
import Combine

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
