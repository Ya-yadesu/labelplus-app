import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

/// Single source of truth for the canvas stage Z-order shared by BOTH Classic and Focus workspaces:
///   Layer 0: Canvas content (interactive AppKit viewport + blank start + hover preview)
///   Layer 1: Symmetric Left & Right edge grabber/collapse handles (auto-hidden during anchor pick / `⌥` preview)
///   Layer 2: Corner HUD capsules (including Full-Screen Floating Toolbar Capsule; fades during `⌥` preview)
///   Layer 3: Optional floating overlay (e.g. Focus Proofreading floating card — strictly above edge handles)
///   Layer 4: Full-canvas custom anchor picker overlay (strictly topmost, never covered by HUD or handles)
struct CanvasStageShellView<FloatingOverlay: View>: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    let isLeftPanelVisible: Bool
    let isRightPanelVisible: Bool
    let leftGrabberHelp: String
    let leftCollapseHelp: String
    let rightGrabberHelp: String
    let rightCollapseHelp: String
    let showsWorkModeCapsule: Bool
    let coordinateSpaceName: String?
    let onExpandLeft: () -> Void
    let onCollapseLeft: () -> Void
    let onExpandRight: () -> Void
    let onCollapseRight: () -> Void
    @ViewBuilder let floatingOverlay: (_ viewportSize: CGSize) -> FloatingOverlay

    var body: some View {
        GeometryReader { geo in
            let stage = ZStack(alignment: .topLeading) {
                // Layer 0: Canvas content
                CanvasView(
                    viewModel: viewModel,
                    settingsStore: viewModel.settingsStore,
                    imageLoader: viewModel.imageLoader
                )
                .frame(width: geo.size.width, height: geo.size.height)

                // Layer 1: Symmetric Left & Right Edge Handles (strictly below HUD, Focus Card & Anchor Picker)
                CanvasEdgeHandlesLayer(
                    viewportState: viewModel.viewportState,
                    isLeftPanelVisible: isLeftPanelVisible,
                    isRightPanelVisible: isRightPanelVisible,
                    leftGrabberHelp: leftGrabberHelp,
                    leftCollapseHelp: leftCollapseHelp,
                    rightGrabberHelp: rightGrabberHelp,
                    rightCollapseHelp: rightCollapseHelp,
                    onExpandLeft: onExpandLeft,
                    onCollapseLeft: onCollapseLeft,
                    onExpandRight: onExpandRight,
                    onCollapseRight: onCollapseRight
                )
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)

                // Layer 2: Corner HUD capsules (WorkMode, Full-Screen Toolbar Capsule, Zoom, Page Switcher)
                CanvasCornerHUDLayer(
                    viewModel: viewModel,
                    viewportState: viewModel.viewportState,
                    viewportWidth: geo.size.width,
                    showsWorkModeCapsule: showsWorkModeCapsule
                )
                .frame(width: geo.size.width, height: geo.size.height)

                // Layer 3: Mode-specific floating overlay (FocusProofreadCard in Focus mode)
                floatingOverlay(geo.size)

                // Layer 4: Full-canvas anchor picker overlay (always strictly topmost)
                CanvasAnchorPickerHost(
                    viewportState: viewModel.viewportState,
                    settingsStore: viewModel.settingsStore,
                    onCommit: { anchor in
                        viewModel.commitPickedCanvasAnchor(anchor)
                    },
                    onCancel: {
                        viewModel.cancelCanvasAnchorPicking()
                    }
                )
                .frame(width: geo.size.width, height: geo.size.height)
            }

            if let spaceName = coordinateSpaceName {
                stage.coordinateSpace(name: spaceName)
            } else {
                stage
            }
        }
    }
}

/// Isolated observer for edge grabber/collapse handles so `.pickingAnchor` and `.rawImagePreview`
/// hide & disable handles without redrawing the surrounding canvas shell.
private struct CanvasEdgeHandlesLayer: View {
    @ObservedObject var viewportState: CanvasViewportState
    let isLeftPanelVisible: Bool
    let isRightPanelVisible: Bool
    let leftGrabberHelp: String
    let leftCollapseHelp: String
    let rightGrabberHelp: String
    let rightCollapseHelp: String
    let onExpandLeft: () -> Void
    let onCollapseLeft: () -> Void
    let onExpandRight: () -> Void
    let onCollapseRight: () -> Void

    @Environment(\.dsAppearance) private var ds

    private var shouldHideHandles: Bool {
        viewportState.isPickingAnchor || viewportState.isRawImagePreviewActive
    }

    var body: some View {
        HStack(spacing: 0) {
            if isLeftPanelVisible {
                CanvasLeftCollapseHandle(helpText: leftCollapseHelp, onCollapse: onCollapseLeft)
            } else {
                CanvasLeftGrabberHandle(helpText: leftGrabberHelp, onExpand: onExpandLeft)
            }

            Spacer(minLength: 0)

            if isRightPanelVisible {
                CanvasRightCollapseHandle(helpText: rightCollapseHelp, onCollapse: onCollapseRight)
            } else {
                CanvasRightGrabberHandle(helpText: rightGrabberHelp, onExpand: onExpandRight)
            }
        }
        .opacity(shouldHideHandles ? 0.0 : 1.0)
        .allowsHitTesting(!shouldHideHandles)
        .animation(ds.reduceMotion ? nil : .easeOut(duration: 0.12), value: shouldHideHandles)
    }
}

/// Edge-to-edge manga canvas workspace for Standard / Classic mode (D3, D4, §6.5).
/// Shares `CanvasStageShellView` with Focus mode and provides symmetric left & right edge handles.
struct CanvasWorkspaceView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        let leftShortcut = settingsStore.binding(for: .toggleLeftSidebar).displayString
        let rightShortcut = settingsStore.binding(for: .toggleRightPanel).displayString
        CanvasStageShellView(
            viewModel: viewModel,
            isLeftPanelVisible: layoutState.isThumbnailSidebarVisible,
            isRightPanelVisible: layoutState.isRightPanelVisible,
            leftGrabberHelp: settingsStore.f("sidebar.pages.grabber_help_fmt", leftShortcut),
            leftCollapseHelp: settingsStore.f("sidebar.pages.collapse_help_fmt", leftShortcut),
            rightGrabberHelp: settingsStore.f("panel.right.grabber_help_fmt", rightShortcut),
            rightCollapseHelp: settingsStore.f("panel.right.collapse_help_fmt", rightShortcut),
            showsWorkModeCapsule: true,
            coordinateSpaceName: nil,
            onExpandLeft: { layoutState.isThumbnailSidebarVisible = true },
            onCollapseLeft: { layoutState.isThumbnailSidebarVisible = false },
            onExpandRight: { layoutState.isRightPanelVisible = true },
            onCollapseRight: { layoutState.isRightPanelVisible = false },
            floatingOverlay: { _ in EmptyView() }
        )
    }
}

struct CanvasView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var imageLoader: PageImageLoader
    @Environment(\.dsAppearance) private var ds

    private var currentImageURL: URL? {
        viewModel.cachedCurrentImageURL
    }

    private var loadedImageForCurrentPage: CachedPageImage? {
        guard let url = currentImageURL, imageLoader.currentURL == url else { return nil }
        return imageLoader.loadedImage
    }

    private var baseCanvasSize: CGSize {
        if let cached = loadedImageForCurrentPage,
           cached.pixelSize.width > 0,
           cached.pixelSize.height > 0 {
            return cached.pixelSize
        }
        return CGSize(width: 720, height: 1000)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            InteractiveCanvasRepresentable(
                viewModel: viewModel,
                viewportState: viewModel.viewportState,
                settingsStore: settingsStore,
                appearance: ds,
                cachedImage: loadedImageForCurrentPage,
                isLoadingImage: imageLoader.isLoading && currentImageURL != nil,
                baseSize: baseCanvasSize
            )
            .background(ds.canvasStageColor)

            if viewModel.currentPage == nil {
                CanvasBlankStartView(
                    viewModel: viewModel,
                    settingsStore: settingsStore
                )
            }

            CanvasHoverPreviewOverlay(
                hoverState: viewModel.canvasHoverState,
                language: settingsStore.appLanguage
            )
        }
        .onAppear {
            viewModel.refreshCachedCurrentImageURL()
        }
        .onChange(of: imageLoader.isLoading) { loading in
            if !loading,
               let url = currentImageURL,
               imageLoader.currentURL == url {
                viewModel.handlePageImageLoadFinished(pixelSize: imageLoader.loadedImage?.pixelSize)
            }
        }
        .onChange(of: imageLoader.loadedImage.map(ObjectIdentifier.init)) { _ in
            if let url = currentImageURL,
               imageLoader.currentURL == url,
               !imageLoader.isLoading {
                viewModel.handlePageImageLoadFinished(pixelSize: imageLoader.loadedImage?.pixelSize)
            }
        }
    }
}
