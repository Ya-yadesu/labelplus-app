import Combine
import CoreGraphics
import Foundation
import LabelPlusEngine

/// Isolated observable state for the non-blocking inline Search & Replace bar (`⌘F`).
/// Keeping these properties off `WorkspaceViewModel` prevents typing search queries or
/// refreshing match lists from triggering canvas or label-tree redraws.
@MainActor
final class SearchReplaceState: ObservableObject {
    @Published var isShowing: Bool = false
    @Published var searchQuery: String = ""
    @Published var replaceQuery: String = ""
    @Published var ignoreCase: Bool = true
    @Published var wrapAround: Bool = true
    @Published var useRegex: Bool = false
    @Published var focusTrigger: Int = 0
    @Published var matches: [SearchMatch] = [] {
        didSet {
            rebuildLookupCaches()
        }
    }
    @Published var currentMatchIndex: Int?
    @Published var regexError: String?
    /// Tracks whether either Find or Replace text field in `SearchReplaceBarView` holds keyboard focus,
    /// so global `⌘+1~8` category switching never hijacks search input focus.
    var isInputFocused: Bool = false

    /// Cached runtime IDs that contain at least one search match (O(1) lookup for label list rows).
    private(set) var matchedRuntimeIDs: Set<UInt64> = []
    /// Cached UTF-16 match ranges grouped by label runtimeId (O(1) lookup for MacTextEditor).
    private(set) var matchRangesByRuntimeID: [UInt64: [NSRange]] = [:]

    var isHighlightActive: Bool {
        isShowing && !searchQuery.isEmpty && !matches.isEmpty
    }

    var currentMatch: SearchMatch? {
        guard let idx = currentMatchIndex, idx >= 0, idx < matches.count else { return nil }
        return matches[idx]
    }

    func containsMatch(runtimeId: UInt64) -> Bool {
        guard isHighlightActive else { return false }
        return matchedRuntimeIDs.contains(runtimeId)
    }

    func isCurrentMatch(runtimeId: UInt64) -> Bool {
        guard isHighlightActive, let current = currentMatch else { return false }
        return current.runtimeId == runtimeId
    }

    func matchRanges(for runtimeId: UInt64) -> [NSRange] {
        guard isHighlightActive else { return [] }
        return matchRangesByRuntimeID[runtimeId] ?? []
    }

    func activeMatchRange(for runtimeId: UInt64) -> NSRange? {
        guard isHighlightActive, let current = currentMatch, current.runtimeId == runtimeId else {
            return nil
        }
        return current.utf16Range
    }

    private func rebuildLookupCaches() {
        var ids = Set<UInt64>()
        var grouped: [UInt64: [NSRange]] = [:]
        ids.reserveCapacity(matches.count)
        for match in matches {
            ids.insert(match.runtimeId)
            grouped[match.runtimeId, default: []].append(match.utf16Range)
        }
        matchedRuntimeIDs = ids
        matchRangesByRuntimeID = grouped
    }
}

/// Isolated observable state for workspace modal sheets, alerts, and format-checker results.
/// Keeps modal routing changes isolated from the main document workspace views.
@MainActor
final class WorkspaceSheetRouter: ObservableObject {
    @Published var formatCheckerIssues: [FormatIssue] = []
    @Published var isShowingFormatChecker: Bool = false
    @Published var projectPicturesSheetMode: ProjectPicturesSheetMode?
    @Published var activeImageConflict: PendingImageConflict?
    @Published var isShowingPictureRemapSheet: Bool = false
    @Published var isShowingEnterProofreadSheet: Bool = false
    @Published var activeReconcileReport: ReconcileReport?
    @Published var isShowingMultiMergeSheet: Bool = false
    @Published var multiMergeInitialDirectory: URL?
    @Published var multiMergeInitialFiles: [URL] = []
    @Published var lastErrorMessage: String?
}

/// Isolated observable state for manual/automatic update checks so toggling the
/// checking indicator never invalidates the main document workspace.
@MainActor
final class UpdateCheckState: ObservableObject {
    @Published var isCheckingUpdates: Bool = false
}

/// Lightweight observable file/directory context for the Export Settings template preview.
/// Synced only when the active file URL or images directory changes, keeping Settings
/// completely decoupled from `WorkspaceViewModel.objectWillChange`.
@MainActor
final class ExportPreviewContextState: ObservableObject {
    @Published var currentFileURL: URL?
    @Published var imagesDirectoryURL: URL?
}

/// Identifies which canvas anchor slot is targeted during one-shot canvas anchor picking.
enum CanvasAnchorTarget: Equatable {
    case classic
    case focus
}

/// Single mutually-exclusive interaction overlay mode on the canvas so anchor picking,
/// long-press `⌥` raw-manga preview, and floating card dragging can never overlap or race.
enum CanvasInteractionOverlayMode: Equatable {
    case idle
    case pickingAnchor(CanvasAnchorTarget)
    case rawImagePreview
    case draggingFocusCard
}

/// Narrow action closures injected into `SettingsView` so Settings tabs never depend
/// directly on `WorkspaceViewModel`.
struct SettingsActions {
    let checkForUpdates: @MainActor () async -> Void
    let applyPresetColors: @MainActor () -> Void
    let beginCanvasAnchorPicking: @MainActor (CanvasAnchorTarget) -> Void

    init(
        checkForUpdates: @escaping @MainActor () async -> Void,
        applyPresetColors: @escaping @MainActor () -> Void,
        beginCanvasAnchorPicking: @escaping @MainActor (CanvasAnchorTarget) -> Void = { _ in }
    ) {
        self.checkForUpdates = checkForUpdates
        self.applyPresetColors = applyPresetColors
        self.beginCanvasAnchorPicking = beginCanvasAnchorPicking
    }
}

/// Isolated high-frequency canvas viewport state (zoom scale, viewport size, and
/// one-shot auto-center requests) so pinch/wheel zooming and pane resizing only update
/// the canvas representable and corner zoom HUD instead of invalidating the entire workspace.
@MainActor
final class CanvasViewportState: ObservableObject {
    @Published var scale: Double = 0.8
    @Published var viewportSize: CGSize = .zero
    @Published var centerRequest: CanvasCenterRequest?
    /// Single source of truth for mutually-exclusive canvas interaction overlays.
    @Published var interactionMode: CanvasInteractionOverlayMode = .idle
    /// Effective anchor computed by `FocusProofreadLayout` (e.g. shifted to `y = 0.32` on narrow bottom-dock).
    @Published var focusEffectiveAnchor: CanvasViewportAnchor?
    /// True while the hosting macOS workspace window is in native full-screen mode (toolbar auto-hidden).
    @Published var isWindowFullScreen: Bool = false

    var isPickingAnchor: Bool {
        if case .pickingAnchor = interactionMode { return true }
        return false
    }

    var pickingAnchorTarget: CanvasAnchorTarget {
        if case .pickingAnchor(let target) = interactionMode { return target }
        return .classic
    }

    /// True while user long-presses pure `⌥` in Focus mode to temporarily fade floating card & pins.
    var isRawImagePreviewActive: Bool {
        interactionMode == .rawImagePreview
    }

    var isDraggingFocusCard: Bool {
        interactionMode == .draggingFocusCard
    }

    func enterAnchorPicking(_ target: CanvasAnchorTarget) {
        interactionMode = .pickingAnchor(target)
    }

    func exitAnchorPicking() {
        if isPickingAnchor {
            interactionMode = .idle
        }
    }

    func setRawImagePreviewActive(_ active: Bool) {
        if active {
            guard interactionMode == .idle else { return }
            interactionMode = .rawImagePreview
        } else if interactionMode == .rawImagePreview {
            interactionMode = .idle
        }
    }

    func setDraggingFocusCard(_ dragging: Bool) {
        if dragging {
            guard !isPickingAnchor else { return }
            interactionMode = .draggingFocusCard
        } else if interactionMode == .draggingFocusCard {
            interactionMode = .idle
        }
    }

    func resetInteractionMode() {
        if interactionMode != .idle {
            interactionMode = .idle
        }
    }
}
