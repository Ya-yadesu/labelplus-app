import Combine
import Foundation
import SwiftUI

/// Pure UI layout state for the main workspace window (D3, §4.4).
/// Keeps zero business logic and persists sidebar/inspector visibility plus separate
/// horizontal split ratios for Translation vs Proofread modes and editor vertical ratio.
@MainActor
final class WorkspaceLayoutState: ObservableObject {
    private static let sidebarVisibleKey = "LabelPlus.layout.thumbnailSidebarVisible"
    private static let rightPanelVisibleKey = "LabelPlus.layout.rightPanelVisible"
    private static let translationRightRatioKey = "LabelPlus.layout.translationRightRatio"
    private static let proofreadRightRatioKey = "LabelPlus.layout.proofreadRightRatio"
    private static let focusRightRatioKey = "LabelPlus.layout.focusRightRatio"
    private static let editorHeightRatioKey = "LabelPlus.layout.editorHeightRatio"
    private static let proofreadReferenceHeightRatioKey = "LabelPlus.layout.proofreadReferenceHeightRatio"
    private static let focusCardSideKey = "LabelPlus.layout.focusCardSide"
    private static let focusCardCustomOffsetXKey = "LabelPlus.layout.focusCardCustomOffsetX"
    private static let focusCardCustomOffsetYKey = "LabelPlus.layout.focusCardCustomOffsetY"

    static let defaultTranslationRightRatio: Double = 0.34
    static let defaultProofreadRightRatio: Double = 0.44
    static let defaultFocusRightRatio: Double = 0.34
    static let defaultEditorHeightRatio: Double = 0.34
    static let defaultProofreadReferenceHeightRatio: Double = 0.30

    @Published var isThumbnailSidebarVisible: Bool {
        didSet {
            userDefaults.set(isThumbnailSidebarVisible, forKey: Self.sidebarVisibleKey)
        }
    }

    @Published var isRightPanelVisible: Bool {
        didSet {
            userDefaults.set(isRightPanelVisible, forKey: Self.rightPanelVisibleKey)
        }
    }

    /// Focus Proofreading side panels (default collapsed; proportionally yield canvas width when expanded).
    @Published var isFocusLeftDrawerVisible: Bool = false
    @Published var isFocusRightDrawerVisible: Bool = false
    /// Tracks whether `isFocusRightDrawerVisible` was auto-opened by `⌘F` so toggling `⌘F` off collapses it cleanly.
    var focusRightDrawerOpenedBySearch: Bool = false

    /// Preferred horizontal side of the floating Focus card relative to the canvas anchor.
    @Published var focusCardSide: FocusCardSide {
        didSet {
            userDefaults.set(focusCardSide.rawValue, forKey: Self.focusCardSideKey)
        }
    }

    /// Optional user-dragged offset of the floating Focus card's top-left corner relative to the
    /// canvas label anchor point `(viewportWidth * anchor.x, viewportHeight * anchor.y)`.
    /// Persisted so switching labels, resizing windows, or relaunching remembers the chosen relative placement.
    @Published var focusCardCustomOffset: CGSize? {
        didSet {
            if let offset = focusCardCustomOffset {
                userDefaults.set(Double(offset.width), forKey: Self.focusCardCustomOffsetXKey)
                userDefaults.set(Double(offset.height), forKey: Self.focusCardCustomOffsetYKey)
            } else {
                userDefaults.removeObject(forKey: Self.focusCardCustomOffsetXKey)
                userDefaults.removeObject(forKey: Self.focusCardCustomOffsetYKey)
            }
        }
    }

    /// Remembered right-panel share of main area width in Translation / Single-Hidden mode.
    @Published var translationRightRatio: Double {
        didSet {
            let clamped = Self.clampRightRatio(translationRightRatio)
            if clamped != translationRightRatio {
                translationRightRatio = clamped
                return
            }
            userDefaults.set(translationRightRatio, forKey: Self.translationRightRatioKey)
        }
    }

    /// Remembered right-panel share of main area width in Dual Proofread mode (§4.4).
    @Published var proofreadRightRatio: Double {
        didSet {
            let clamped = Self.clampRightRatio(proofreadRightRatio)
            if clamped != proofreadRightRatio {
                proofreadRightRatio = clamped
                return
            }
            userDefaults.set(proofreadRightRatio, forKey: Self.proofreadRightRatioKey)
        }
    }

    /// Remembered right-panel share of main area width when expanded in Focus Proofreading mode.
    @Published var focusRightRatio: Double {
        didSet {
            let clamped = Self.clampRightRatio(focusRightRatio)
            if clamped != focusRightRatio {
                focusRightRatio = clamped
                return
            }
            userDefaults.set(focusRightRatio, forKey: Self.focusRightRatioKey)
        }
    }

    /// Remembered editor section share of right-panel height when expanded.
    @Published var editorHeightRatio: Double {
        didSet {
            let clamped = Self.clampEditorRatio(editorHeightRatio)
            if clamped != editorHeightRatio {
                editorHeightRatio = clamped
                return
            }
            userDefaults.set(editorHeightRatio, forKey: Self.editorHeightRatioKey)
        }
    }

    /// Remembered original-reference share of proofread editor height (above MacTextEditor).
    @Published var proofreadReferenceHeightRatio: Double {
        didSet {
            let clamped = Self.clampProofreadReferenceRatio(proofreadReferenceHeightRatio)
            if clamped != proofreadReferenceHeightRatio {
                proofreadReferenceHeightRatio = clamped
                return
            }
            userDefaults.set(proofreadReferenceHeightRatio, forKey: Self.proofreadReferenceHeightRatioKey)
        }
    }

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        // D3: Double-column by default (canvas + right panel); left thumbnail sidebar collapsed on first launch.
        if userDefaults.object(forKey: Self.sidebarVisibleKey) != nil {
            self.isThumbnailSidebarVisible = userDefaults.bool(forKey: Self.sidebarVisibleKey)
        } else {
            self.isThumbnailSidebarVisible = false
        }
        if userDefaults.object(forKey: Self.rightPanelVisibleKey) != nil {
            self.isRightPanelVisible = userDefaults.bool(forKey: Self.rightPanelVisibleKey)
        } else {
            self.isRightPanelVisible = true
        }
        if userDefaults.object(forKey: Self.translationRightRatioKey) != nil {
            self.translationRightRatio = Self.clampRightRatio(userDefaults.double(forKey: Self.translationRightRatioKey))
        } else {
            self.translationRightRatio = Self.defaultTranslationRightRatio
        }
        if userDefaults.object(forKey: Self.proofreadRightRatioKey) != nil {
            self.proofreadRightRatio = Self.clampRightRatio(userDefaults.double(forKey: Self.proofreadRightRatioKey))
        } else {
            self.proofreadRightRatio = Self.defaultProofreadRightRatio
        }
        if userDefaults.object(forKey: Self.focusRightRatioKey) != nil {
            self.focusRightRatio = Self.clampRightRatio(userDefaults.double(forKey: Self.focusRightRatioKey))
        } else {
            self.focusRightRatio = Self.defaultFocusRightRatio
        }
        if userDefaults.object(forKey: Self.editorHeightRatioKey) != nil {
            self.editorHeightRatio = Self.clampEditorRatio(userDefaults.double(forKey: Self.editorHeightRatioKey))
        } else {
            self.editorHeightRatio = Self.defaultEditorHeightRatio
        }
        if userDefaults.object(forKey: Self.proofreadReferenceHeightRatioKey) != nil {
            self.proofreadReferenceHeightRatio = Self.clampProofreadReferenceRatio(
                userDefaults.double(forKey: Self.proofreadReferenceHeightRatioKey)
            )
        } else {
            self.proofreadReferenceHeightRatio = Self.defaultProofreadReferenceHeightRatio
        }
        if let rawSide = userDefaults.string(forKey: Self.focusCardSideKey),
           let parsedSide = FocusCardSide(rawValue: rawSide) {
            self.focusCardSide = parsedSide
        } else {
            self.focusCardSide = .trailing
        }
        if userDefaults.object(forKey: Self.focusCardCustomOffsetXKey) != nil,
           userDefaults.object(forKey: Self.focusCardCustomOffsetYKey) != nil {
            self.focusCardCustomOffset = CGSize(
                width: userDefaults.double(forKey: Self.focusCardCustomOffsetXKey),
                height: userDefaults.double(forKey: Self.focusCardCustomOffsetYKey)
            )
        } else {
            self.focusCardCustomOffset = nil
        }
    }

    func activeRightRatio(isProofreadDual: Bool) -> Double {
        isProofreadDual ? proofreadRightRatio : translationRightRatio
    }

    func setActiveRightRatio(_ ratio: Double, isProofreadDual: Bool) {
        if isProofreadDual {
            proofreadRightRatio = Self.clampRightRatio(ratio)
        } else {
            translationRightRatio = Self.clampRightRatio(ratio)
        }
    }

    func defaultRightRatio(isProofreadDual: Bool) -> Double {
        isProofreadDual ? Self.defaultProofreadRightRatio : Self.defaultTranslationRightRatio
    }

    func toggleThumbnailSidebar() {
        isThumbnailSidebarVisible.toggle()
    }

    func toggleRightPanel() {
        isRightPanelVisible.toggle()
    }

    func toggleLeftPanel(isFocusMode: Bool) {
        if isFocusMode {
            isFocusLeftDrawerVisible.toggle()
        } else {
            isThumbnailSidebarVisible.toggle()
        }
    }

    func toggleRightPanel(isFocusMode: Bool) {
        if isFocusMode {
            focusRightDrawerOpenedBySearch = false
            isFocusRightDrawerVisible.toggle()
        } else {
            isRightPanelVisible.toggle()
        }
    }

    func isLeftPanelVisible(isFocusMode: Bool) -> Bool {
        isFocusMode ? isFocusLeftDrawerVisible : isThumbnailSidebarVisible
    }

    func isRightPanelVisible(isFocusMode: Bool) -> Bool {
        isFocusMode ? isFocusRightDrawerVisible : isRightPanelVisible
    }

    func toggleFocusCardSide(cardWidth: CGFloat = FocusProofreadLayout.defaultCardWidth) {
        if let customOffset = focusCardCustomOffset {
            let mirrored = FocusProofreadLayout.mirroredRelativeOffset(customOffset, cardWidth: cardWidth)
            focusCardCustomOffset = mirrored
            focusCardSide = (mirrored.width + cardWidth * 0.5 >= 0) ? .trailing : .leading
        } else {
            focusCardSide = focusCardSide.mirrored
        }
    }

    func resetFocusCardOffset() {
        focusCardCustomOffset = nil
    }

    func resetToDefaultLayout() {
        isThumbnailSidebarVisible = false
        isRightPanelVisible = true
        isFocusLeftDrawerVisible = false
        isFocusRightDrawerVisible = false
        focusRightDrawerOpenedBySearch = false
        focusCardSide = .trailing
        focusCardCustomOffset = nil
        translationRightRatio = Self.defaultTranslationRightRatio
        proofreadRightRatio = Self.defaultProofreadRightRatio
        focusRightRatio = Self.defaultFocusRightRatio
        editorHeightRatio = Self.defaultEditorHeightRatio
        proofreadReferenceHeightRatio = Self.defaultProofreadReferenceHeightRatio
    }

    nonisolated static func clampRightRatio(_ value: Double) -> Double {
        min(max(value, 0.22), 0.65)
    }

    nonisolated static func clampEditorRatio(_ value: Double) -> Double {
        min(max(value, 0.18), 0.72)
    }

    nonisolated static func clampProofreadReferenceRatio(_ value: Double) -> Double {
        min(max(value, 0.16), 0.65)
    }
}
