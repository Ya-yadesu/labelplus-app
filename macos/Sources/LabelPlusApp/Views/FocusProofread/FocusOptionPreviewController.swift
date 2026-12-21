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
    private let onPreviewStateChanged: @MainActor (Bool) -> Void

    private(set) var isPreviewActive: Bool = false
    private(set) var isTimerPending: Bool = false
    private var suppressedUntilOptionRelease: Bool = false
    private var pendingWorkItem: DispatchWorkItem?

    init(
        holdDelay: TimeInterval = FocusOptionPreviewController.defaultHoldDelay,
        onPreviewStateChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.holdDelay = max(0, holdDelay)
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
                self.activatePreview()
            }
        }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: workItem)
    }

    /// Cancels any pending or active preview immediately when any key is pressed while `⌥` is held,
    /// preventing flicker on editing shortcuts (`⌥⌫`, `⌥←`, `⌥→`, `⌥↑`, `⌥↓`, `⌥;`, etc.).
    func handleKeyDown(modifierFlags: NSEvent.ModifierFlags) {
        if modifierFlags.contains(.option) || isTimerPending || isPreviewActive {
            suppressedUntilOptionRelease = true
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
