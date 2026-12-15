import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

/// Edge-to-edge manga canvas workspace (D3, D4, §6.5).
/// Hosts the collapsible left thumbnail sidebar INSIDE the left split pane (outside `HSplitView`)
/// so expanding/collapsing thumbnails slides smoothly without mutating `NSSplitView` subviews,
/// corrupting split autosave ratios, or shifting the right panel.
struct CanvasWorkspaceView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Environment(\.dsAppearance) private var ds

    private var sidebarContainerWidth: CGFloat {
        layoutState.isThumbnailSidebarVisible ? (DS.Metrics.sidebarIdealWidth + 1) : 0
    }

    var body: some View {
        HStack(spacing: 0) {
            // Smoothly sliding thumbnail sidebar decoupled from NSSplitView
            HStack(spacing: 0) {
                PageThumbnailSidebarView(
                    viewModel: viewModel,
                    layoutState: layoutState
                )
                .frame(width: DS.Metrics.sidebarIdealWidth)

                DSSeparator(.vertical, weight: .panel)
            }
            .frame(width: sidebarContainerWidth, alignment: .trailing)
            .clipped()
            .opacity(layoutState.isThumbnailSidebarVisible ? 1 : 0)
            .allowsHitTesting(layoutState.isThumbnailSidebarVisible)
            .animation(ds.standardAnimation, value: layoutState.isThumbnailSidebarVisible)

            // Full-height canvas stage + corner floating HUDs + left edge grabber
            GeometryReader { geo in
                ZStack {
                    CanvasView(
                        viewModel: viewModel,
                        settingsStore: viewModel.settingsStore,
                        imageLoader: viewModel.imageLoader
                    )

                    // Floating mode, zoom & page switcher corner capsules (hidden on blank startup)
                    if viewModel.currentPage != nil {
                        CanvasCornerHUDLayer(
                            viewModel: viewModel,
                            viewportWidth: geo.size.width
                        )
                    }

                    // Subtle Apple-style frosted-glass left grabber when thumbnail sidebar is collapsed
                    if !layoutState.isThumbnailSidebarVisible {
                        HStack {
                            CanvasLeftGrabberHandle(
                                helpText: viewModel.settingsStore.t("sidebar.pages.grabber_help")
                            ) {
                                layoutState.isThumbnailSidebarVisible = true
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxHeight: .infinity, alignment: .center)
                    }
                }
            }
        }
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
