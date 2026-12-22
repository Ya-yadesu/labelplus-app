import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var windowResignKeyObserver: NSObjectProtocol?
    private var appResignActiveObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    private var pointerScrollMonitor: Any?
    private var languageChangeCancellable: AnyCancellable?
    private var menuRefreshScheduled: Bool = false
    private var digitSequencer = CanvasDigitGroupSequencer()
    private lazy var optionPreviewController = FocusOptionPreviewController(
        eligibilityProvider: { [weak self] in
            self?.isOptionPreviewEligible() ?? false
        },
        onPreviewStateChanged: { [weak self] active in
            guard let self, let viewModel = self.viewModel else { return }
            if active {
                viewModel.canvasHoverState.clear()
            }
            viewModel.viewportState.setRawImagePreviewActive(active)
        }
    )
    private let workspaceWindows = NSHashTable<NSWindow>.weakObjects()
    private let settingsWindows = NSHashTable<NSWindow>.weakObjects()
    private let auxiliaryWindows = NSHashTable<NSWindow>.weakObjects()
    private var hiddenSettingsDuringAnchorPick: [NSWindow] = []
    private var anchorPickResignObserver: NSObjectProtocol?
    private var hasConfirmedWorkspaceCloseForTermination = false
    /// Overridable termination hook for unit tests; defaults to `NSApp?.terminate(nil)`.
    var onTerminateAfterLastWorkspaceWindowClosed: (@MainActor () -> Void)? = nil
    weak var viewModel: WorkspaceViewModel?

    func bind(to viewModel: WorkspaceViewModel) {
        guard self.viewModel !== viewModel || languageChangeCancellable == nil else {
            return
        }
        self.viewModel = viewModel
        viewModel.onAnchorPickingEnded = { [weak self] in
            self?.restoreSettingsAfterAnchorPicking()
        }
        viewModel.onResetOptionPreview = { [weak self] in
            self?.optionPreviewController.reset()
        }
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
        hasConfirmedWorkspaceCloseForTermination = false
        if !workspaceWindows.contains(window) {
            workspaceWindows.add(window)
        }
    }

    func registerSettingsWindow(_ window: NSWindow) {
        if !settingsWindows.contains(window) {
            settingsWindows.add(window)
        }
        let minContentSize = NSSize(width: 560, height: 500)
        let maxContentSize = NSSize(width: 640, height: 820)
        window.contentMinSize = minContentSize
        window.contentMaxSize = maxContentSize

        // Synchronously clamp both width & height (converting content -> frame via frameRect)
        // and keep the window inside the visible screen area so legacy oversized autosaved
        // frames (e.g. 800pt width) never flash or clip off-screen.
        let currentFrame = window.frame
        let currentContentSize = window.contentRect(forFrameRect: currentFrame).size
        let clampedContentSize = NSSize(
            width: min(max(currentContentSize.width, minContentSize.width), maxContentSize.width),
            height: min(max(currentContentSize.height, minContentSize.height), maxContentSize.height)
        )
        let targetFrameSize = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: clampedContentSize)
        ).size

        var targetFrame = NSRect(
            x: currentFrame.origin.x + (currentFrame.width - targetFrameSize.width) * 0.5,
            y: currentFrame.maxY - targetFrameSize.height,
            width: targetFrameSize.width,
            height: targetFrameSize.height
        )

        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            if targetFrame.width > visible.width {
                targetFrame.size.width = visible.width
            }
            if targetFrame.height > visible.height {
                targetFrame.size.height = visible.height
            }
            targetFrame.origin.x = min(max(targetFrame.origin.x, visible.minX), visible.maxX - targetFrame.width)
            targetFrame.origin.y = min(max(targetFrame.origin.y, visible.minY), visible.maxY - targetFrame.height)
        }

        let needsResize = abs(targetFrame.width - currentFrame.width) > 0.5
            || abs(targetFrame.height - currentFrame.height) > 0.5
            || abs(targetFrame.origin.x - currentFrame.origin.x) > 0.5
            || abs(targetFrame.origin.y - currentFrame.origin.y) > 0.5
        if needsResize {
            window.setFrame(targetFrame, display: true, animate: false)
        }
    }

    func registerAuxiliaryWindow(_ window: NSWindow) {
        if !auxiliaryWindows.contains(window) {
            auxiliaryWindows.add(window)
        }
    }

    func isWorkspaceWindow(_ window: NSWindow) -> Bool {
        guard !Self.isSettingsWindowIdentifier(window),
              !settingsWindows.contains(window),
              !auxiliaryWindows.contains(window) else {
            return false
        }
        return workspaceWindows.contains(window)
    }

    private static func isSettingsWindowIdentifier(_ window: NSWindow) -> Bool {
        guard let rawID = window.identifier?.rawValue else { return false }
        return rawID == "com_apple_SwiftUI_Settings_window"
            || rawID.localizedCaseInsensitiveContains("settings")
    }

    func beginCanvasAnchorPickingFromSettings(target: CanvasAnchorTarget = .classic) {
        guard let viewModel else { return }
        guard let mainWindow = workspaceWindows.allObjects.first(where: { $0.isVisible || $0.isMiniaturized }),
              mainWindow.attachedSheet == nil else {
            return
        }

        optionPreviewController.reset()

        // Collect all visible settings windows and fade them out non-destructively (Full-Screen Space safe).
        var visibleSettings: [NSWindow] = settingsWindows.allObjects.filter { $0.isVisible }
        for win in NSApp.windows where Self.isSettingsWindowIdentifier(win) && win.isVisible {
            if !visibleSettings.contains(where: { $0 === win }) {
                visibleSettings.append(win)
            }
        }
        hiddenSettingsDuringAnchorPick = visibleSettings
        for win in visibleSettings {
            win.alphaValue = 0.0
            win.ignoresMouseEvents = true
        }

        viewModel.beginCanvasAnchorPicking(target: target)

        if mainWindow.isMiniaturized {
            mainWindow.deminiaturize(nil)
        }
        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if let anchorPickResignObserver {
            NotificationCenter.default.removeObserver(anchorPickResignObserver)
        }
        anchorPickResignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: mainWindow,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.viewModel?.viewportState.isPickingAnchor == true else { return }
                self.viewModel?.cancelCanvasAnchorPicking()
            }
        }
    }

    func restoreSettingsAfterAnchorPicking() {
        if let anchorPickResignObserver {
            NotificationCenter.default.removeObserver(anchorPickResignObserver)
            self.anchorPickResignObserver = nil
        }
        let toRestore = hiddenSettingsDuringAnchorPick
        hiddenSettingsDuringAnchorPick.removeAll()
        for win in toRestore {
            win.alphaValue = 1.0
            win.ignoresMouseEvents = false
            if win.isVisible {
                win.makeKeyAndOrderFront(nil)
            }
        }
    }

    func hasRemainingWorkspaceWindow(excluding closingWindow: NSWindow? = nil) -> Bool {
        workspaceWindows.allObjects.contains { win in
            win !== closingWindow && (win.isVisible || win.isMiniaturized)
        }
    }

    @discardableResult
    func closeSettingsWindowsIfNoWorkspaceRemains(excluding closingWindow: NSWindow? = nil) -> Bool {
        guard !hasRemainingWorkspaceWindow(excluding: closingWindow) else { return false }

        viewModel?.persistCurrentFileProgress()
        viewModel?.settingsStore.flushPendingPersistence()

        var toClose: [NSWindow] = settingsWindows.allObjects + auxiliaryWindows.allObjects
        for win in NSApp?.windows ?? [] where Self.isSettingsWindowIdentifier(win) {
            if !toClose.contains(where: { $0 === win }) {
                toClose.append(win)
            }
        }
        for win in toClose where win !== closingWindow && (win.isVisible || win.isMiniaturized) {
            win.close()
        }
        return true
    }

    func scheduleTerminationAfterLastWorkspaceClosed(excluding closingWindow: NSWindow? = nil) {
        hasConfirmedWorkspaceCloseForTermination = true
        if let hook = onTerminateAfterLastWorkspaceWindowClosed {
            hook()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.hasRemainingWorkspaceWindow(excluding: closingWindow) else { return }
            NSApp?.terminate(nil)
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
                guard let self else { return }
                self.optionPreviewController.reset()
                guard let trackedMenu = notification.object as? NSMenu,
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
                if self.viewModel?.viewportState.isPickingAnchor == true {
                    self.viewModel?.cancelCanvasAnchorPicking()
                }
                self.optionPreviewController.reset()
                if self.closeSettingsWindowsIfNoWorkspaceRemains(excluding: closingWindow) {
                    self.scheduleTerminationAfterLastWorkspaceClosed(excluding: closingWindow)
                }
            }
        }

        windowResignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let window = notification.object as? NSWindow,
                      self.isWorkspaceWindow(window) else {
                    return
                }
                self.optionPreviewController.reset()
            }
        }

        appResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.optionPreviewController.reset()
            }
        }

        // Long-press pure `⌥` (Option) temporary raw-manga preview in Focus proofreading mode
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self else {
                return event
            }
            let hasMarkedText = (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
            self.optionPreviewController.handleFlagsChanged(
                modifierFlags: event.modifierFlags,
                isEligible: self.isOptionPreviewEligible(),
                hasActiveMarkedText: hasMarkedText
            )
            return event
        }

        // Cancel pending/active Option preview on scroll wheel (e.g. `⌥ + scroll` zoom) or mouse clicks
        pointerScrollMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            self?.optionPreviewController.handlePointerOrScrollInterruption(modifierFlags: event.modifierFlags)
            return event
        }

        // Dispatch anchor-pick modal isolation, ⌘+1~8 quick category switching, and canvas-scoped shortcuts
        // strictly inside registered workspace windows when no sheet/panel/alert is active.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.optionPreviewController.handleKeyDown(modifierFlags: event.modifierFlags)
            guard let self,
                  let viewModel = self.viewModel,
                  let window = event.window,
                  self.isWorkspaceWindow(window),
                  window === NSApp.keyWindow,
                  window.sheetParent == nil,
                  window.attachedSheet == nil,
                  !(window is NSPanel) else {
                self?.digitSequencer.reset()
                return event
            }

            // 0a. Active canvas anchor picking isolates ALL keyboard input (Esc cancels, other keys swallowed)
            if viewModel.viewportState.isPickingAnchor {
                self.digitSequencer.reset()
                if event.keyCode == 53 {
                    viewModel.cancelCanvasAnchorPicking()
                }
                return nil
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // 0b. `⌘ + 1~8` quick category switching (works while typing in the translation editor,
            // skips Search/Replace inputs, and never hijacks `⌘9` Zoom-to-Fit).
            if flags == .command,
               !viewModel.searchState.isInputFocused,
               let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let digit = Int(chars),
               (1...8).contains(digit),
               digit <= viewModel.snapshot.categories.count {
                if viewModel.applyCategoryToSelectedLabelOrActive(byNumber: digit) {
                    return nil
                }
            }

            guard !(window.firstResponder is NSText) else {
                self.digitSequencer.reset()
                return event
            }

            let store = viewModel.settingsStore

            // 1. Digit group switching (1-9 direct, 0xx multi-digit with timeout) when no modifier is held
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

            // 2. Work mode toggle (disabled in Focus mode where HUD is hidden) & canvas page keys
            let modeBinding = store.binding(for: .modeToggle)
            if !modeBinding.isSafeForGlobalMenu && modeBinding.matches(event: event) {
                if !viewModel.isFocusProofreadActive {
                    viewModel.toggleWorkMode()
                }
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let viewModel else { return .terminateNow }
        viewModel.persistCurrentFileProgress()
        if hasConfirmedWorkspaceCloseForTermination && !hasRemainingWorkspaceWindow() {
            return .terminateNow
        }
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
        if let windowResignKeyObserver {
            NotificationCenter.default.removeObserver(windowResignKeyObserver)
            self.windowResignKeyObserver = nil
        }
        if let appResignActiveObserver {
            NotificationCenter.default.removeObserver(appResignActiveObserver)
            self.appResignActiveObserver = nil
        }
        if let anchorPickResignObserver {
            NotificationCenter.default.removeObserver(anchorPickResignObserver)
            self.anchorPickResignObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let pointerScrollMonitor {
            NSEvent.removeMonitor(pointerScrollMonitor)
            self.pointerScrollMonitor = nil
        }
        optionPreviewController.reset()
    }

    private func isOptionPreviewEligible() -> Bool {
        guard let viewModel,
              let win = NSApp.keyWindow,
              isWorkspaceWindow(win),
              win.sheetParent == nil,
              win.attachedSheet == nil,
              !(win is NSPanel),
              viewModel.isFocusProofreadActive,
              !viewModel.snapshot.pages.isEmpty else {
            return false
        }
        switch viewModel.viewportState.interactionMode {
        case .idle, .rawImagePreview:
            break
        case .pickingAnchor, .draggingFocusCard:
            return false
        }
        if let textView = win.firstResponder as? NSTextView, textView.hasMarkedText() {
            return false
        }
        return true
    }

    deinit {
        languageChangeCancellable?.cancel()
        if let menuObserver {
            NotificationCenter.default.removeObserver(menuObserver)
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
        if let windowResignKeyObserver {
            NotificationCenter.default.removeObserver(windowResignKeyObserver)
        }
        if let appResignActiveObserver {
            NotificationCenter.default.removeObserver(appResignActiveObserver)
        }
        if let anchorPickResignObserver {
            NotificationCenter.default.removeObserver(anchorPickResignObserver)
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
        if let pointerScrollMonitor {
            NSEvent.removeMonitor(pointerScrollMonitor)
        }
    }

    func localizeMainMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let language = viewModel?.settingsStore.appLanguage ?? .system
        AppMenuLocalizer.localizeMainMenu(mainMenu, language: language)
    }
}
