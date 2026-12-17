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
    private static let editorHeightRatioKey = "LabelPlus.layout.editorHeightRatio"
    private static let proofreadReferenceHeightRatioKey = "LabelPlus.layout.proofreadReferenceHeightRatio"

    static let defaultTranslationRightRatio: Double = 0.34
    static let defaultProofreadRightRatio: Double = 0.44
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

    func resetToDefaultLayout() {
        isThumbnailSidebarVisible = false
        isRightPanelVisible = true
        translationRightRatio = Self.defaultTranslationRightRatio
        proofreadRightRatio = Self.defaultProofreadRightRatio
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
