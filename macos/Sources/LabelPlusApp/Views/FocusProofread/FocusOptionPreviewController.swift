import AppKit
import Foundation

/// State machine driving long-press pure `⌥` (Option) temporary raw-manga preview in Focus mode.
///
/// Safety guarantees:
/// - Only arms when pure `.option` is held (zero other modifiers), Focus mode is active, and no
///   CJK IME `markedText` composition is in progress.
/// - Any `keyDown` during hold (e.g. `⌥⌫`, `⌥←/→`, `⌥↑/↓`, `⌥;`, `⌥⌘L`) immediately cancels pending
///   or active preview and suppresses re-triggering until `⌥` is released.
/// - `reset()` cleanly tears down timers and restores visibility on window resign / app switch.
@MainActor
final class FocusOptionPreviewController {
    nonisolated static let defaultHoldDelay: TimeInterval = 0.23

    private let holdDelay: TimeInterval
    private let eligibilityProvider: (@MainActor () -> Bool)?
    private let modifierFlagsProvider: @MainActor () -> NSEvent.ModifierFlags
    private let onPreviewStateChanged: @MainActor (Bool) -> Void

    private(set) var isPreviewActive: Bool = false
    private(set) var isTimerPending: Bool = false
    private var suppressedUntilOptionRelease: Bool = false
    private var pendingWorkItem: DispatchWorkItem?

    init(
        holdDelay: TimeInterval = FocusOptionPreviewController.defaultHoldDelay,
        eligibilityProvider: (@MainActor () -> Bool)? = nil,
        modifierFlagsProvider: @escaping @MainActor () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
        onPreviewStateChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.holdDelay = max(0, holdDelay)
        self.eligibilityProvider = eligibilityProvider
        self.modifierFlagsProvider = modifierFlagsProvider
        self.onPreviewStateChanged = onPreviewStateChanged
    }

    deinit {
        pendingWorkItem?.cancel()
    }

    func handleFlagsChanged(
        modifierFlags: NSEvent.ModifierFlags,
        isEligible: Bool,
        hasActiveMarkedText: Bool
    ) {
        let mods = modifierFlags.intersection([.command, .option, .control, .shift])

        if !mods.contains(.option) {
            suppressedUntilOptionRelease = false
            cancelPendingAndDeactivate()
            return
        }

        // Only PURE Option (no ⌘ / ⌃ / ⇧), eligible Focus workspace, and no active IME composition.
        guard mods == .option, isEligible, !hasActiveMarkedText, !suppressedUntilOptionRelease else {
            cancelPendingAndDeactivate()
            return
        }

        if isPreviewActive || pendingWorkItem != nil {
            return
        }

        if holdDelay == 0 {
            activatePreview()
            return
        }

        isTimerPending = true
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingWorkItem = nil
                self.isTimerPending = false
                let liveMods = self.modifierFlagsProvider().intersection([.command, .option, .control, .shift])
                let stillEligible = self.eligibilityProvider?() ?? true
                guard liveMods == .option, stillEligible, !self.suppressedUntilOptionRelease else {
                    self.cancelPendingAndDeactivate()
                    return
                }
                self.activatePreview()
            }
        }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: workItem)
    }

    /// Cancels any pending or active preview immediately when any key is pressed while `⌥` is held,
    /// preventing flicker on editing shortcuts (`⌥⌫`, `⌥←`, `⌥→`, `⌥↑`, `⌥↓`, `⌥;`, etc.).
    /// Only arms `suppressedUntilOptionRelease` when `.option` is actually held on the event.
    func handleKeyDown(modifierFlags: NSEvent.ModifierFlags) {
        if modifierFlags.contains(.option) {
            suppressedUntilOptionRelease = true
            cancelPendingAndDeactivate()
        } else if isTimerPending || isPreviewActive {
            cancelPendingAndDeactivate()
        }
    }

    /// Cancels pending/active preview on scroll wheel (e.g. `⌥ + scroll` zoom) or mouse press,
    /// suppressing re-trigger while `⌥` stays held.
    func handlePointerOrScrollInterruption(modifierFlags: NSEvent.ModifierFlags) {
        if modifierFlags.contains(.option) {
            suppressedUntilOptionRelease = true
            cancelPendingAndDeactivate()
        } else if isTimerPending || isPreviewActive {
            cancelPendingAndDeactivate()
        }
    }

    /// Forces full state reset on window resign-key, application resign-active, or exiting Focus mode.
    func reset() {
        suppressedUntilOptionRelease = false
        cancelPendingAndDeactivate()
    }

    private func activatePreview() {
        guard !isPreviewActive else { return }
        isPreviewActive = true
        onPreviewStateChanged(true)
    }

    private func cancelPendingAndDeactivate() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        isTimerPending = false
        if isPreviewActive {
            isPreviewActive = false
            onPreviewStateChanged(false)
        }
    }
}
