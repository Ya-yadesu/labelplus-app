import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

/// Edge-to-edge manga canvas workspace (D3, D4, §6.5).
/// Zero top or bottom chrome bars: hosts the full-height canvas, left frosted-glass grabber
/// handle when the thumbnail sidebar is collapsed, and corner floating HUD capsules when loaded.
struct CanvasWorkspaceView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Environment(\.dsAppearance) private var ds

    var body: some View {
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
                        viewportState: viewModel.viewportState,
                        viewportWidth: geo.size.width
                    )
                }

                // Left-edge grabber inside canvas:
                // - Collapsed: subtle frosted vertical line; hover reveals right arrow to expand
                // - Expanded: invisible at rest; hover reveals left arrow to collapse (never overlaps sidebar scrollbar)
                HStack {
                    if layoutState.isThumbnailSidebarVisible {
                        CanvasLeftCollapseHandle(
                            helpText: viewModel.settingsStore.f(
                                "sidebar.pages.collapse_help_fmt",
                                viewModel.settingsStore.binding(for: .toggleLeftSidebar).displayString
                            )
                        ) {
                            layoutState.isThumbnailSidebarVisible = false
                        }
                    } else {
                        CanvasLeftGrabberHandle(
                            helpText: viewModel.settingsStore.f(
                                "sidebar.pages.grabber_help_fmt",
                                viewModel.settingsStore.binding(for: .toggleLeftSidebar).displayString
                            )
                        ) {
                            layoutState.isThumbnailSidebarVisible = true
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity, alignment: .center)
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

            CanvasAnchorPickerHost(
                viewportState: viewModel.viewportState,
                settingsStore: settingsStore,
                onCommit: { anchor in
                    viewModel.commitPickedCanvasAnchor(anchor)
                },
                onCancel: {
                    viewModel.cancelCanvasAnchorPicking()
                }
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
