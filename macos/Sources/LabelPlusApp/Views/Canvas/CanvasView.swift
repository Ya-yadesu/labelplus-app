import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

/// Left main workspace column: GroupBar (top) + Zoomable Free-Pan Canvas (center) + Scale & Page bar (bottom).
struct CanvasWorkspaceView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
    }

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            GroupBarView(viewModel: viewModel)
            p.horizontalHairline
            CanvasView(
                viewModel: viewModel,
                settingsStore: viewModel.settingsStore,
                imageLoader: viewModel.imageLoader
            )
            p.horizontalHairline
            canvasBottomBar(palette: p)
        }
    }

    /// Bottom control bar wrapped in a horizontally-scrollable container so the user can drag
    /// the HSplitView divider arbitrarily narrow without toolbar intrinsic width blocking it.
    /// Keeps every control in its exact original order while grouping them into sleek trays.
    private func canvasBottomBar(palette p: ThemePalette) -> some View {
        GeometryReader { barGeo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // Scale slider + percentage label + 100% / Fit buttons
                    ThemeControlTray(palette: p) {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondary)
                            .padding(.leading, 3)

                        Slider(
                            value: $viewModel.canvasScale,
                            in: CanvasViewportMath.minScale...CanvasViewportMath.maxScale
                        )
                        .controlSize(.small)
                        .frame(width: 112)

                        Text("\(Int(round(viewModel.canvasScale * 100)))%")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.secondary)
                            .frame(width: 40, alignment: .trailing)

                        Rectangle()
                            .fill(p.hairline)
                            .frame(width: 1, height: 14)
                            .padding(.horizontal, 2)

                        Button("100%") {
                            viewModel.canvasScale = 1.0
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(abs(viewModel.canvasScale - 1.0) < 0.01 ? Color.accentColor.opacity(0.16) : Color.clear)
                        )
                        .foregroundStyle(abs(viewModel.canvasScale - 1.0) < 0.01 ? Color.accentColor : Color.primary)
                        .help(viewModel.settingsStore.t("canvas.reset_100_help"))

                        Button(viewModel.settingsStore.t("canvas.fit")) {
                            viewModel.fitCurrentPageToWindow()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(Color.primary)
                        .help(viewModel.settingsStore.t("canvas.fit_help"))
                    }

                    Spacer(minLength: 8)

                    // Picture switcher (< [page dropdown] > [+ picture management menu])
                    ThemeControlTray(palette: p) {
                        Button {
                            viewModel.selectPreviousPage()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(viewModel.snapshot.pages.count <= 1)
                        .help(
                            viewModel.settingsStore.f(
                                "canvas.prev_pic_help",
                                viewModel.settingsStore.binding(for: .picPrevArrow).displayString
                            )
                        )

                        Picker(
                            "",
                            selection: Binding(
                                get: { viewModel.selectedPageIndex ?? -1 },
                                set: { idx in
                                    if idx >= 0 && idx < viewModel.snapshot.pages.count {
                                        viewModel.selectPage(idx)
                                    }
                                }
                            )
                        ) {
                            if viewModel.snapshot.pages.isEmpty {
                                Text(viewModel.settingsStore.t("canvas.no_images")).tag(-1)
                            } else {
                                ForEach(Array(viewModel.snapshot.pages.enumerated()), id: \.offset) { idx, page in
                                    Text("\(page.name) (\(page.labels.count))").tag(idx)
                                }
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                        .controlSize(.small)

                        Button {
                            viewModel.selectNextPage()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(viewModel.snapshot.pages.count <= 1)
                        .help(
                            viewModel.settingsStore.f(
                                "canvas.next_pic_help",
                                viewModel.settingsStore.binding(for: .picNextArrow).displayString
                            )
                        )

                        Rectangle()
                            .fill(p.hairline)
                            .frame(width: 1, height: 14)
                            .padding(.horizontal, 1)

                        let missingCount = viewModel.missingPageCountOnDisk
                        let caps = viewModel.capabilities
                        Menu {
                            Button {
                                viewModel.presentEditProjectPicturesPanel()
                            } label: {
                                Label(viewModel.settingsStore.t("canvas.menu.manage_pics"), systemImage: "photo.stack")
                            }
                            .disabled(!caps.canEditProjectPictures)

                            Button {
                                viewModel.addExternalPicturesPanel()
                            } label: {
                                Label(viewModel.settingsStore.t("canvas.menu.add_external"), systemImage: "photo.badge.plus")
                            }
                            .disabled(!caps.canAddExternalPictures)

                            Divider()

                            Button {
                                viewModel.presentPictureRemapSheet()
                            } label: {
                                Label(
                                    missingCount > 0
                                        ? viewModel.settingsStore.f("canvas.menu.remap_missing", missingCount)
                                        : viewModel.settingsStore.t("canvas.menu.remap_all"),
                                    systemImage: "wand.and.stars"
                                )
                            }
                            .disabled(!caps.canRemapPictures)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .controlSize(.small)
                        .frame(width: 24, height: 20)
                        .disabled(!caps.canEditProjectPictures && !caps.canAddExternalPictures && !caps.canRemapPictures)
                        .help(viewModel.settingsStore.t("canvas.menu.plus_help"))
                    }
                }
                .padding(.horizontal, 10)
                .frame(minWidth: barGeo.size.width, minHeight: 38)
            }
        }
        .frame(height: 38)
        .background(p.toolbarSurface)
    }
}

struct CanvasView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var imageLoader: PageImageLoader
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette {
        settingsStore.uiTheme.palette(for: colorScheme)
    }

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
                palette: palette,
                cachedImage: loadedImageForCurrentPage,
                isLoadingImage: imageLoader.isLoading && currentImageURL != nil,
                baseSize: baseCanvasSize
            )
            .background(Color(nsColor: palette.canvasStageNSColor))

            if viewModel.currentPage == nil {
                CanvasBlankStartView(
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    palette: palette
                )
            }

            CanvasHoverPreviewOverlay(hoverState: viewModel.canvasHoverState)
        }
        .onAppear {
            viewModel.refreshCachedCurrentImageURL()
            imageLoader.load(url: currentImageURL)
        }
        .onChange(of: currentImageURL) { newURL in
            imageLoader.load(url: newURL)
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

