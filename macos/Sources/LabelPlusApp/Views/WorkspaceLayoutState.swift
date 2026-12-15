import Combine
import Foundation
import SwiftUI

/// Pure UI layout state for the main workspace window (D3, §4.4).
/// Keeps zero business logic and persists sidebar/inspector visibility across launches.
@MainActor
final class WorkspaceLayoutState: ObservableObject {
    private static let sidebarVisibleKey = "LabelPlus.layout.thumbnailSidebarVisible"
    private static let rightPanelVisibleKey = "LabelPlus.layout.rightPanelVisible"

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

    /// Incrementing token notifying split views to reset to default proportions.
    @Published private(set) var layoutResetToken: Int = 0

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
        userDefaults.removeObject(forKey: "NSSplitView Subview Frames LabelPlusMainHSplit")
        userDefaults.removeObject(forKey: "NSSplitView Subview Frames LabelPlusRightVSplit")
        layoutResetToken += 1
    }
}
