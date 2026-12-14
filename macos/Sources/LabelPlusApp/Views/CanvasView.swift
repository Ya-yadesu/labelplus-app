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
                        Menu {
                            Button {
                                viewModel.presentEditProjectPicturesPanel()
                            } label: {
                                Label(viewModel.settingsStore.t("canvas.menu.manage_pics"), systemImage: "photo.stack")
                            }
                            .disabled(viewModel.currentFileURL == nil && viewModel.imagesDirectoryURL == nil)

                            Button {
                                viewModel.addExternalPicturesPanel()
                            } label: {
                                Label(viewModel.settingsStore.t("canvas.menu.add_external"), systemImage: "photo.badge.plus")
                            }
                            .disabled(viewModel.currentFileURL == nil && viewModel.imagesDirectoryURL == nil)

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
                            .disabled(viewModel.snapshot.pages.isEmpty || viewModel.imagesDirectoryURL == nil)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .controlSize(.small)
                        .frame(width: 24, height: 20)
                        .disabled(viewModel.isProofreadSession)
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
        InteractiveCanvasRepresentable(
            viewModel: viewModel,
            settingsStore: settingsStore,
            palette: palette,
            cachedImage: loadedImageForCurrentPage,
            isLoadingImage: imageLoader.isLoading && currentImageURL != nil,
            baseSize: baseCanvasSize
        )
        .background(Color(nsColor: palette.canvasStageNSColor))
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

// MARK: - SwiftUI Visual Document Layer (Hit-test-free; all input handled by AppKit CanvasDocumentView)

private struct CanvasVisualLayer: View {
    let page: PageSnapshot?
    let cachedImage: CachedPageImage?
    let usesTiledImageLayer: Bool
    let isLoadingImage: Bool
    let language: AppLanguage
    let palette: ThemePalette
    let metrics: CanvasLayoutMetrics
    let workMode: WorkMode
    let modeToggleHint: String
    let selectedLabelIndex: Int?
    let categoryColorMap: [UInt32: Color]
    let markedLabelIDs: Set<UInt64>
    let showReviewOverlays: Bool
    let completedReviewLabelIDs: Set<UInt64>
    let pageDiff: PageDiffSnapshot?
    let selectedDeletedReferenceIndex: UInt32?
    let effectivePinRadius: CGFloat
    let colorOpacity: Double
    let textOpaque: Bool
    let showSelectedStroke: Bool

    private var diffStatusByCandidateIndex: [UInt32: LabelDiffStatus] {
        guard showReviewOverlays, let pageDiff else { return [:] }
        var map: [UInt32: LabelDiffStatus] = [:]
        for entry in pageDiff.entries {
            if let ci = entry.candidateIndex {
                map[ci] = entry.status
            }
        }
        return map
    }

    private var movedEntries: [LabelDiffEntry] {
        guard showReviewOverlays, let pageDiff else { return [] }
        return pageDiff.entries.filter {
            $0.status == .modified && $0.positionChanged && $0.referenceX != nil && $0.candidateX != nil
        }
    }

    private var deletedEntries: [LabelDiffEntry] {
        guard showReviewOverlays, let pageDiff else { return [] }
        return pageDiff.entries.filter {
            $0.status == .deleted && $0.referenceX != nil && $0.referenceY != nil
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: metrics.documentSize.width, height: metrics.documentSize.height)

            if let page {
                ZStack(alignment: .topLeading) {
                    if let cachedImage {
                        if usesTiledImageLayer {
                            // Rendered on-demand by AppKit `TiledPageImageNSView` (`CATiledLayer`) below `hostingView`.
                            Color.clear
                                .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                        } else {
                            Image(nsImage: cachedImage.image)
                                .resizable()
                                .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .overlay(
                                VStack(spacing: 8) {
                                    if isLoadingImage {
                                        ProgressView()
                                            .controlSize(.regular)
                                        Text(L10n.f("canvas.loading_image", language: language, page.name))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Image(systemName: "photo.badge.exclamationmark")
                                            .font(.system(size: 36))
                                            .foregroundStyle(.secondary)
                                        Text(page.name)
                                            .font(.headline)
                                        Text(L10n.t("canvas.missing_image_hint", language: language))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                .padding(16)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                            )
                            .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                    }

                    // Dual-File Proofread Mode ghost overlays (moved connectors & deleted reference pins)
                    if showReviewOverlays && (!movedEntries.isEmpty || !deletedEntries.isEmpty) {
                        Canvas { ctx, size in
                            let ghostRadius = max(effectivePinRadius * 0.85, 7.0)
                            for entry in movedEntries {
                                guard let rx = entry.referenceX, let ry = entry.referenceY,
                                      let cx = entry.candidateX, let cy = entry.candidateY else { continue }
                                let p1 = CGPoint(x: CGFloat(rx) * size.width, y: CGFloat(ry) * size.height)
                                let p2 = CGPoint(x: CGFloat(cx) * size.width, y: CGFloat(cy) * size.height)
                                var line = Path()
                                line.move(to: p1)
                                line.addLine(to: p2)
                                ctx.stroke(
                                    line,
                                    with: .color(Color.purple.opacity(0.75)),
                                    style: StrokeStyle(lineWidth: 2, dash: [5, 4])
                                )
                                let circleRect = CGRect(
                                    x: p1.x - ghostRadius,
                                    y: p1.y - ghostRadius,
                                    width: ghostRadius * 2,
                                    height: ghostRadius * 2
                                )
                                ctx.fill(Path(ellipseIn: circleRect), with: .color(Color.purple.opacity(0.18)))
                                ctx.stroke(
                                    Path(ellipseIn: circleRect),
                                    with: .color(Color.purple.opacity(0.85)),
                                    style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                                )
                            }
                        }
                        .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                        .allowsHitTesting(false)

                        ForEach(Array(deletedEntries.enumerated()), id: \.offset) { _, entry in
                            if let rx = entry.referenceX, let ry = entry.referenceY {
                                let isGhostSelected = (selectedDeletedReferenceIndex != nil && selectedDeletedReferenceIndex == entry.referenceIndex)
                                let ghostDiameter = max(effectivePinRadius, 7.0) * 2.0
                                ZStack {
                                    Circle()
                                        .fill(Color.red.opacity(isGhostSelected ? 0.28 : 0.14))
                                        .frame(width: ghostDiameter, height: ghostDiameter)
                                    Circle()
                                        .strokeBorder(
                                            Color.red.opacity(0.9),
                                            style: StrokeStyle(lineWidth: isGhostSelected ? 2.5 : 1.6, dash: [4, 3])
                                        )
                                        .frame(width: ghostDiameter, height: ghostDiameter)
                                    Text("-\(Int(entry.referenceIndex ?? 0) + 1)")
                                        .font(.system(size: max(effectivePinRadius * 0.8, 9), weight: .bold, design: .rounded))
                                        .foregroundStyle(Color.red)
                                }
                                .position(
                                    x: CGFloat(rx) * metrics.scaledSize.width,
                                    y: CGFloat(ry) * metrics.scaledSize.height
                                )
                            }
                        }
                    }

                    let diffMap = diffStatusByCandidateIndex
                    let activeLabels = page.labels.enumerated().filter { !$0.element.isDeleted }
                    ForEach(Array(activeLabels.enumerated()), id: \.element.element.runtimeId) { seqIdx, pair in
                        let idx = pair.offset
                        let label = pair.element
                        let isSelected = selectedLabelIndex == idx
                        let color = categoryColorMap[label.categoryIndex] ?? .red
                        let isMarked = markedLabelIDs.contains(label.runtimeId)
                        let isCompleted = showReviewOverlays && completedReviewLabelIDs.contains(label.runtimeId)
                        let diffStatus = showReviewOverlays ? diffMap[UInt32(idx)] : nil

                        LabelPinView(
                            number: seqIdx + 1,
                            color: color,
                            isSelected: isSelected,
                            isMarked: isMarked,
                            isReviewCompleted: isCompleted,
                            reviewDiffStatus: diffStatus,
                            displayRadius: effectivePinRadius,
                            colorOpacity: colorOpacity,
                            textOpaque: textOpaque,
                            showSelectedStroke: showSelectedStroke
                        )
                        .position(
                            x: CGFloat(label.x) * metrics.scaledSize.width,
                            y: CGFloat(label.y) * metrics.scaledSize.height
                        )
                    }
                }
                .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                .overlay(
                    Rectangle()
                        .strokeBorder(palette.pageBorderColor, lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: usesTiledImageLayer ? .clear : .black.opacity(palette.pageShadowOpacity),
                    radius: usesTiledImageLayer ? 0 : 12,
                    y: usesTiledImageLayer ? 0 : 4
                )
                .offset(x: metrics.imageOrigin.x, y: metrics.imageOrigin.y)
            } else {
                CanvasBlankWatermarkView(modeToggleHint: modeToggleHint, language: language, palette: palette)
                    .frame(width: metrics.documentSize.width, height: metrics.documentSize.height)
            }
        }
        .frame(width: metrics.documentSize.width, height: metrics.documentSize.height, alignment: .topLeading)
    }
}

/// Understated watermark-style guide rendered on the empty startup canvas showing
/// common keyboard shortcuts and workflow tips without creating a fake sample document.
private struct CanvasBlankWatermarkView: View {
    let modeToggleHint: String
    let language: AppLanguage
    let palette: ThemePalette

    private var isDarkStage: Bool {
        palette.isDark || palette.theme == .darkroomFocus
    }

    private var fgPrimary: Color {
        isDarkStage ? Color.white : Color.primary
    }

    private var shortcutRows: [(key: String, desc: String)] {
        [
            ("⌘N", L10n.t("menu.new", language: language)),
            ("⌘O", L10n.t("menu.open", language: language)),
            (modeToggleHint, L10n.t("menu.tools.toggle_work_mode", language: language)),
            ("Q / W", "\(L10n.t("menu.tools.prev_pic", language: language)) / \(L10n.t("menu.tools.next_pic", language: language))"),
            ("1 – 9 / 0xx", L10n.t("settings.shortcut.digit_switch", language: language)),
            ("⌘F", L10n.t("menu.edit.find_replace", language: language)),
            ("⌘↩", L10n.t("menu.tools.next_label_cross", language: language)),
            ("⌘,", L10n.t("tab.general", language: language)),
        ]
    }

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                if let logoURL = Bundle.module.url(forResource: "AppLogo", withExtension: "png"),
                   let logoImage = NSImage(contentsOf: logoURL) {
                    Image(nsImage: logoImage)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 50, height: 50)
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.34 : 0.24))
                } else {
                    Image(systemName: "text.bubble.fill")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(fgPrimary.opacity(0.28))
                }
                Text("LabelPlus")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.58 : 0.45))
                Text(L10n.t("canvas.blank.subtitle", language: language))
                    .font(.system(size: 13))
                    .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.52 : 0.58))
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(shortcutRows, id: \.key) { row in
                    HStack(spacing: 14) {
                        Text(row.key)
                            .font(.system(size: 11.5, weight: .medium).monospaced())
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.78 : 0.72))
                            .frame(width: 92, alignment: .trailing)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(fgPrimary.opacity(isDarkStage ? 0.11 : 0.07))
                            )
                        Text(row.desc)
                            .font(.system(size: 12))
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.68 : 0.68))
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: 420)
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous)
                    .fill(isDarkStage ? Color.white.opacity(0.06) : palette.cardBackground.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous)
                    .strokeBorder(fgPrimary.opacity(isDarkStage ? 0.12 : 0.10), lineWidth: 1)
            )

            VStack(spacing: 4) {
                Text(L10n.t("canvas.blank.tip1", language: language))
                Text(L10n.t("canvas.blank.tip2", language: language))
            }
            .font(.caption)
            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.46 : 0.50))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
        }
        .padding(32)
        .allowsHitTesting(false)
    }
}

// MARK: - AppKit Native Free-Pan & Cursor-Anchored Zoom Viewport

private struct InteractiveCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    let palette: ThemePalette
    let cachedImage: CachedPageImage?
    let isLoadingImage: Bool
    let baseSize: CGSize

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel, settingsStore: settingsStore, palette: palette)
    }

    func makeNSView(context: Context) -> InteractiveCanvasScrollView {
        let scrollView = InteractiveCanvasScrollView()
        let coordinator = context.coordinator
        coordinator.scrollView = scrollView
        scrollView.coordinator = coordinator

        scrollView.drawsBackground = true
        scrollView.backgroundColor = palette.canvasStageNSColor
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.allowsMagnification = false // We implement exact cursor-anchored zoom directly

        let clipView = FlippedClipView()
        clipView.drawsBackground = true
        clipView.backgroundColor = palette.canvasStageNSColor
        scrollView.contentView = clipView

        let docView = CanvasDocumentNSView()
        docView.coordinator = coordinator
        scrollView.documentView = docView
        coordinator.documentView = docView

        coordinator.syncFromSwiftUI(
            viewModel: viewModel,
            settingsStore: settingsStore,
            palette: palette,
            cachedImage: cachedImage,
            isLoadingImage: isLoadingImage,
            baseSize: baseSize
        )
        return scrollView
    }

    func updateNSView(_ nsView: InteractiveCanvasScrollView, context: Context) {
        if nsView.backgroundColor != palette.canvasStageNSColor {
            nsView.backgroundColor = palette.canvasStageNSColor
            nsView.contentView.backgroundColor = palette.canvasStageNSColor
        }
        context.coordinator.syncFromSwiftUI(
            viewModel: viewModel,
            settingsStore: settingsStore,
            palette: palette,
            cachedImage: cachedImage,
            isLoadingImage: isLoadingImage,
            baseSize: baseSize
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var scrollView: InteractiveCanvasScrollView?
        weak var documentView: CanvasDocumentNSView?

        var viewModel: WorkspaceViewModel
        var settingsStore: AppSettingsStore
        var palette: ThemePalette
        var cachedImage: CachedPageImage?
        var isLoadingImage: Bool = false
        var baseSize: CGSize = CGSize(width: 720, height: 1000)

        var currentScale: Double = 0.8
        var currentMetrics: CanvasLayoutMetrics = CanvasViewportMath.layoutMetrics(
            baseSize: CGSize(width: 720, height: 1000),
            scale: 0.8,
            viewportSize: CGSize(width: 600, height: 600)
        )
        var lastHandledCenterToken: Int?
        var lastReportedViewportSize: CGSize = .zero
        var isSpacePressed: Bool = false

        private var pendingContextMenuLabelIndex: Int?
        private var pendingRestoreDeletedEntry: LabelDiffEntry?

        init(viewModel: WorkspaceViewModel, settingsStore: AppSettingsStore, palette: ThemePalette) {
            self.viewModel = viewModel
            self.settingsStore = settingsStore
            self.palette = palette
            self.currentScale = viewModel.canvasScale
        }

        var viewportSize: CGSize {
            let size = scrollView?.contentView.bounds.size ?? .zero
            if size.width > 1, size.height > 1 {
                return size
            }
            return viewModel.canvasViewportSize.width > 1
                ? viewModel.canvasViewportSize
                : CGSize(width: 600, height: 600)
        }

        var effectivePinRadius: CGFloat {
            CGFloat(settingsStore.labelRadius * currentScale)
        }

        func handleViewportResize(_ newSize: CGSize) {
            guard newSize.width > 1, newSize.height > 1 else { return }
            let changed = abs(newSize.width - lastReportedViewportSize.width) > 0.5
                || abs(newSize.height - lastReportedViewportSize.height) > 0.5
            guard changed else { return }
            lastReportedViewportSize = newSize

            updateDocumentLayout(preservingOrigin: scrollView?.contentView.bounds.origin)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.viewModel.canvasViewportSize != newSize {
                    self.viewModel.canvasViewportSize = newSize
                }
            }
        }

        func syncFromSwiftUI(
            viewModel: WorkspaceViewModel,
            settingsStore: AppSettingsStore,
            palette: ThemePalette,
            cachedImage: CachedPageImage?,
            isLoadingImage: Bool,
            baseSize: CGSize
        ) {
            self.viewModel = viewModel
            self.settingsStore = settingsStore
            self.palette = palette
            self.cachedImage = cachedImage
            self.isLoadingImage = isLoadingImage

            let oldScale = currentScale
            let newScale = viewModel.canvasScale
            let oldBaseSize = self.baseSize
            self.baseSize = baseSize

            var targetOrigin: CGPoint?
            if abs(newScale - oldScale) > 0.0001 {
                // External scale change (slider, 100%, Fit): zoom smoothly around the center of viewport
                let vp = viewportSize
                let clipOrigin = scrollView?.contentView.bounds.origin ?? .zero
                let anchor = CGPoint(x: vp.width * 0.5, y: vp.height * 0.5)
                targetOrigin = CanvasViewportMath.zoomAnchoredOrigin(
                    oldScale: oldScale,
                    newScale: newScale,
                    oldBaseSize: oldBaseSize,
                    newBaseSize: baseSize,
                    viewportSize: vp,
                    currentClipOrigin: clipOrigin,
                    anchorInViewport: anchor
                )
                currentScale = newScale
            }

            updateDocumentLayout(preservingOrigin: targetOrigin)

            if let req = viewModel.canvasCenterRequest,
               req.token != lastHandledCenterToken {
                lastHandledCenterToken = req.token
                centerOnNormalizedPoint(x: req.x, y: req.y, animated: req.animated)
            }
        }

        func cancelOngoingClipAnimation() {
            guard let clipView = scrollView?.contentView else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                ctx.allowsImplicitAnimation = false
                clipView.animator().setBoundsOrigin(clipView.bounds.origin)
            }
        }

        func applyCursorAnchoredZoom(to rawNewScale: Double, anchorInViewport: CGPoint) {
            let newScale = CanvasViewportMath.clampScale(rawNewScale)
            guard abs(newScale - currentScale) > 0.0001 else { return }

            cancelOngoingClipAnimation()
            let vp = viewportSize
            let clipOrigin = scrollView?.contentView.bounds.origin ?? .zero
            let nextOrigin = CanvasViewportMath.zoomAnchoredOrigin(
                oldScale: currentScale,
                newScale: newScale,
                oldBaseSize: baseSize,
                newBaseSize: baseSize,
                viewportSize: vp,
                currentClipOrigin: clipOrigin,
                anchorInViewport: anchorInViewport
            )

            currentScale = newScale
            updateDocumentLayout(preservingOrigin: nextOrigin)

            if abs(viewModel.canvasScale - newScale) > 0.0001 {
                viewModel.canvasScale = newScale
            }
        }

        func centerOnNormalizedPoint(x: Double, y: Double, animated: Bool) {
            guard let scrollView, let clipView = scrollView.contentView as? FlippedClipView else { return }
            let vp = viewportSize
            guard vp.width > 10, vp.height > 10 else { return }

            let targetOrigin = CanvasViewportMath.centeredClipOrigin(
                normalizedX: x,
                normalizedY: y,
                baseSize: baseSize,
                scale: currentScale,
                viewportSize: vp
            )

            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    ctx.allowsImplicitAnimation = true
                    clipView.animator().setBoundsOrigin(targetOrigin)
                } completionHandler: { [weak scrollView, weak clipView] in
                    Task { @MainActor in
                        if let scrollView, let clipView {
                            scrollView.reflectScrolledClipView(clipView)
                        }
                    }
                }
            } else {
                cancelOngoingClipAnimation()
                clipView.setBoundsOrigin(targetOrigin)
                scrollView.reflectScrolledClipView(clipView)
            }
        }

        func updateDocumentLayout(preservingOrigin desiredOrigin: CGPoint?) {
            guard let scrollView, let docView = documentView else { return }
            let vp = viewportSize
            let metrics = CanvasViewportMath.layoutMetrics(
                baseSize: baseSize,
                scale: currentScale,
                viewportSize: vp
            )
            currentMetrics = metrics

            if docView.frame.size != metrics.documentSize {
                docView.frame = CGRect(origin: .zero, size: metrics.documentSize)
            }

            let categoryColors: [UInt32: Color] = Dictionary(
                uniqueKeysWithValues: viewModel.snapshot.categories.map {
                    ($0.index, Color(hex: $0.colorHex))
                }
            )
            let usesTiled = cachedImage.map {
                CachedPageImage.shouldUseTiledRendering(
                    pixelSize: $0.pixelSize,
                    scaledSize: metrics.scaledSize
                )
            } ?? false

            let visual = CanvasVisualLayer(
                page: viewModel.currentPage,
                cachedImage: cachedImage,
                usesTiledImageLayer: usesTiled,
                isLoadingImage: isLoadingImage,
                language: settingsStore.appLanguage,
                palette: palette,
                metrics: metrics,
                workMode: viewModel.workMode,
                modeToggleHint: settingsStore.binding(for: .modeToggle).displayString,
                selectedLabelIndex: viewModel.selectedLabelIndex,
                categoryColorMap: categoryColors,
                markedLabelIDs: viewModel.markedLabelIDs,
                showReviewOverlays: viewModel.reviewMode.showsDualReviewUI,
                completedReviewLabelIDs: viewModel.completedReviewLabelIDs,
                pageDiff: viewModel.currentPageDiff,
                selectedDeletedReferenceIndex: viewModel.selectedDeletedReferenceEntry?.referenceIndex
                    ?? (viewModel.currentLabel?.isDeleted == true ? viewModel.currentLabel?.originIndex : nil),
                effectivePinRadius: effectivePinRadius,
                colorOpacity: settingsStore.labelColorOpacity,
                textOpaque: settingsStore.labelTextOpaque,
                showSelectedStroke: settingsStore.labelSelectedStroke
            )
            docView.updateHostedView(rootView: visual, size: metrics.documentSize)
            docView.updateTiledImageLayer(
                cgImage: usesTiled ? cachedImage?.cgImage : nil,
                frame: CGRect(origin: metrics.imageOrigin, size: metrics.scaledSize),
                isVisible: usesTiled && viewModel.currentPage != nil
            )

            if let desiredOrigin {
                let clamped = CanvasViewportMath.clampedClipOrigin(
                    desiredOrigin,
                    documentSize: metrics.documentSize,
                    viewportSize: vp
                )
                scrollView.contentView.setBoundsOrigin(clamped)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            } else {
                let current = scrollView.contentView.bounds.origin
                let clamped = CanvasViewportMath.clampedClipOrigin(
                    current,
                    documentSize: metrics.documentSize,
                    viewportSize: vp
                )
                if abs(current.x - clamped.x) > 0.5 || abs(current.y - clamped.y) > 0.5 {
                    scrollView.contentView.setBoundsOrigin(clamped)
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
            }
        }

        // MARK: - Pointer & Context Menu Actions

        func hitTestLabel(atDocumentPoint point: CGPoint) -> Int? {
            guard let page = viewModel.currentPage else { return nil }
            return CanvasViewportMath.hitTestLabelIndex(
                atDocumentPoint: point,
                labels: page.labels,
                metrics: currentMetrics,
                effectivePinRadius: effectivePinRadius
            )
        }

        func hitTestDeletedGhost(atDocumentPoint point: CGPoint) -> LabelDiffEntry? {
            guard viewModel.reviewMode.showsDualReviewUI,
                  let pageDiff = viewModel.currentPageDiff else {
                return nil
            }
            let hitRadius = max(effectivePinRadius, 7.0) + 4.0
            let hitRadiusSq = hitRadius * hitRadius
            for entry in pageDiff.entries.reversed() where entry.status == .deleted {
                guard let rx = entry.referenceX, let ry = entry.referenceY else { continue }
                let cx = currentMetrics.imageOrigin.x + CGFloat(rx) * currentMetrics.scaledSize.width
                let cy = currentMetrics.imageOrigin.y + CGFloat(ry) * currentMetrics.scaledSize.height
                let dx = point.x - cx
                let dy = point.y - cy
                if dx * dx + dy * dy <= hitRadiusSq {
                    return entry
                }
            }
            return nil
        }

        func handleDeletedGhostSelected(_ entry: LabelDiffEntry, clickCount: Int) {
            if clickCount >= 2 {
                viewModel.restoreDeletedReferenceLabel(entry)
            } else {
                // Direct click on canvas ghost should not jump the viewport away from cursor
                viewModel.selectDeletedReferenceEntry(entry, centerCanvas: false)
            }
        }

        func handlePinSelected(_ index: Int) {
            // Clicking directly on a pin on the canvas should never jump the viewport away from the cursor
            viewModel.selectLabel(index, focusEditor: viewModel.workMode == .input, centerCanvas: false)
        }

        func handlePinDragged(_ index: Int, documentPoint: CGPoint, coalesce: Bool) {
            let imgRect = currentMetrics.imageRect
            guard imgRect.width > 1, imgRect.height > 1 else { return }
            let nx = Double((documentPoint.x - imgRect.minX) / imgRect.width)
            let ny = Double((documentPoint.y - imgRect.minY) / imgRect.height)
            viewModel.selectedLabelIndex = index
            viewModel.moveLabel(labelIndex: index, x: nx, y: ny, coalesce: coalesce)
        }

        func handleCanvasClick(atDocumentPoint point: CGPoint, clickCount: Int, modifiers: NSEvent.ModifierFlags) {
            guard viewModel.currentPage != nil else { return }
            let imgRect = currentMetrics.imageRect
            guard imgRect.contains(point), imgRect.width > 1, imgRect.height > 1 else { return }

            let cmdPressed = modifiers.contains(.command)
            let shouldAdd: Bool
            if viewModel.workMode == .label {
                shouldAdd = (clickCount == 1)
            } else {
                shouldAdd = (cmdPressed && clickCount == 1) || (!cmdPressed && clickCount == 2)
            }
            guard shouldAdd else { return }

            let nx = Double((point.x - imgRect.minX) / imgRect.width)
            let ny = Double((point.y - imgRect.minY) / imgRect.height)
            viewModel.addLabel(x: nx, y: ny)
        }

        func handleSecondaryClick(atDocumentPoint point: CGPoint, event: NSEvent, in view: NSView) {
            guard let page = viewModel.currentPage else { return }

            if let idx = hitTestLabel(atDocumentPoint: point), idx < page.labels.count {
                if viewModel.workMode == .label && !viewModel.reviewMode.showsDualReviewUI {
                    viewModel.removeLabel(at: idx)
                    return
                }

                // Input mode or Dual-File Proofread Mode: native context menu on label pin
                let label = page.labels[idx]
                let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
                pendingContextMenuLabelIndex = idx

                let menu = NSMenu(title: "标号操作")

                if viewModel.reviewMode.showsDualReviewUI {
                    let isDone = viewModel.isLabelReviewCompleted(runtimeID: label.runtimeId)
                    let doneItem = NSMenuItem(
                        title: isDone ? "取消校对完成 ✓" : "标记为校对完成 ✓",
                        action: #selector(contextMenuToggleReviewCompleted(_:)),
                        keyEquivalent: ""
                    )
                    doneItem.target = self
                    menu.addItem(doneItem)

                    if let diff = viewModel.diffEntry(forCandidateLabelIndex: idx),
                       diff.referenceIndex != nil,
                       diff.textChanged {
                        let revertItem = NSMenuItem(
                            title: "还原为原翻译稿文本",
                            action: #selector(contextMenuRevertToReference(_:)),
                            keyEquivalent: ""
                        )
                        revertItem.target = self
                        menu.addItem(revertItem)
                    }
                    menu.addItem(NSMenuItem.separator())
                }

                let markItem = NSMenuItem(
                    title: isMarked ? "取消标记" : "标记标号",
                    action: #selector(contextMenuToggleMark(_:)),
                    keyEquivalent: ""
                )
                markItem.target = self
                menu.addItem(markItem)

                let groupMenu = NSMenu(title: "移动到分组")
                for cat in viewModel.snapshot.categories {
                    let item = NSMenuItem(
                        title: cat.name,
                        action: #selector(contextMenuChangeGroup(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.tag = Int(cat.index)
                    item.state = (label.categoryIndex == cat.index) ? .on : .off
                    groupMenu.addItem(item)
                }
                let groupParent = NSMenuItem(title: "移动到分组", action: nil, keyEquivalent: "")
                groupParent.submenu = groupMenu
                menu.addItem(groupParent)

                menu.addItem(NSMenuItem.separator())

                let displayNum = viewModel.displayNumber(forRawLabelIndex: idx, in: page) ?? (idx + 1)

                let deleteItem = NSMenuItem(
                    title: "删除标号 #\(displayNum)",
                    action: #selector(contextMenuDeleteLabel(_:)),
                    keyEquivalent: ""
                )
                deleteItem.target = self
                menu.addItem(deleteItem)

                NSMenu.popUpContextMenu(menu, with: event, for: view)
                return
            }

            // Secondary click on a red dashed deleted ghost -> offer one-click restore
            if let deletedGhost = hitTestDeletedGhost(atDocumentPoint: point) {
                pendingRestoreDeletedEntry = deletedGhost
                let menu = NSMenu(title: "原翻译稿标号")
                let restoreItem = NSMenuItem(
                    title: "从原翻译稿恢复标号 #\(Int(deletedGhost.referenceIndex ?? 0) + 1)",
                    action: #selector(contextMenuRestoreDeletedGhost(_:)),
                    keyEquivalent: ""
                )
                restoreItem.target = self
                menu.addItem(restoreItem)
                NSMenu.popUpContextMenu(menu, with: event, for: view)
            }
        }

        @objc private func contextMenuToggleReviewCompleted(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex,
                  let page = viewModel.currentPage,
                  idx < page.labels.count else { return }
            viewModel.toggleReviewCompleted(runtimeID: page.labels[idx].runtimeId)
        }

        @objc private func contextMenuRevertToReference(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex else { return }
            viewModel.selectLabel(idx, focusEditor: false, centerCanvas: false)
            viewModel.revertSelectedLabelToReference()
        }

        @objc private func contextMenuRestoreDeletedGhost(_ sender: NSMenuItem) {
            guard let entry = pendingRestoreDeletedEntry else { return }
            viewModel.restoreDeletedReferenceLabel(entry)
        }

        @objc private func contextMenuToggleMark(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex,
                  let page = viewModel.currentPage,
                  idx < page.labels.count else { return }
            let displayNum = viewModel.displayNumber(forRawLabelIndex: idx, in: page) ?? (idx + 1)
            viewModel.toggleMark(label: page.labels[idx], displayNumber: displayNum)
        }

        @objc private func contextMenuChangeGroup(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex else { return }
            viewModel.updateLabelCategory(labelIndex: idx, categoryIndex: UInt32(sender.tag))
        }

        @objc private func contextMenuDeleteLabel(_ sender: NSMenuItem) {
            guard let idx = pendingContextMenuLabelIndex else { return }
            viewModel.removeLabel(at: idx)
        }

        func updateHoverCoords(atDocumentPoint point: CGPoint?) {
            guard let point, viewModel.currentPage != nil else {
                viewModel.hudState.cursorCoords = nil
                return
            }
            let imgRect = currentMetrics.imageRect
            guard imgRect.contains(point), imgRect.width > 1, imgRect.height > 1 else {
                viewModel.hudState.cursorCoords = nil
                return
            }
            let nx = min(max(Double((point.x - imgRect.minX) / imgRect.width), 0), 1)
            let ny = min(max(Double((point.y - imgRect.minY) / imgRect.height), 0), 1)
            viewModel.hudState.cursorCoords = (nx, ny)
        }
    }
}

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

private final class InteractiveCanvasScrollView: NSScrollView {
    weak var coordinator: InteractiveCanvasRepresentable.Coordinator?
    private var scrollGestureResolver = CanvasScrollGestureResolver()

    override func layout() {
        super.layout()
        coordinator?.handleViewportResize(contentView.bounds.size)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let coordinator else {
            super.scrollWheel(with: event)
            return
        }
        coordinator.cancelOngoingClipAnimation()

        let modifierPressed = !event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        let action = scrollGestureResolver.resolve(
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            modifierPressed: modifierPressed,
            useWheelToScale: coordinator.settingsStore.useWheelToScale
        )

        switch action {
        case .pan:
            // Native NSScrollView handles 360° diagonal trackpad two-finger scrolling without axis locking
            super.scrollWheel(with: event)
            return
        case .ignore:
            return
        case .zoom:
            let rawDelta = event.hasPreciseScrollingDeltas
                ? Double(event.scrollingDeltaY) * 0.006
                : (event.scrollingDeltaY > 0 ? 0.08 : (event.scrollingDeltaY < 0 ? -0.08 : 0))
            let speedMultiplier = event.modifierFlags.contains(.shift) ? 2.0 : 1.0
            guard abs(rawDelta) > 0.0001 else { return }

            let anchor = viewportAnchor(for: event)
            coordinator.applyCursorAnchoredZoom(
                to: coordinator.currentScale + rawDelta * speedMultiplier,
                anchorInViewport: anchor
            )
        }
    }

    override func magnify(with event: NSEvent) {
        guard let coordinator else {
            super.magnify(with: event)
            return
        }
        let anchor = viewportAnchor(for: event)
        let nextScale = coordinator.currentScale * (1.0 + Double(event.magnification))
        coordinator.applyCursorAnchoredZoom(to: nextScale, anchorInViewport: anchor)
    }

    private func viewportAnchor(for event: NSEvent) -> CGPoint {
        guard let docView = documentView else {
            let vp = contentView.bounds.size
            return CGPoint(x: vp.width * 0.5, y: vp.height * 0.5)
        }
        let docPoint = docView.convert(event.locationInWindow, from: nil)
        let origin = contentView.bounds.origin
        return CGPoint(x: docPoint.x - origin.x, y: docPoint.y - origin.y)
    }
}

private final class CanvasDocumentNSView: NSView {
    private enum DragMode {
        case none
        case panningCanvas(startWin: NSPoint, initialOrigin: CGPoint)
        case potentialClickOrPan(
            startWin: NSPoint,
            startDoc: CGPoint,
            initialOrigin: CGPoint,
            clickCount: Int,
            modifiers: NSEvent.ModifierFlags,
            isPanning: Bool
        )
        case draggingPin(index: Int, startWin: NSPoint, didDrag: Bool)
    }

    weak var coordinator: InteractiveCanvasRepresentable.Coordinator?
    private var tiledImageView: TiledPageImageNSView?
    private var hostingView: NSHostingView<CanvasVisualLayer>?
    private var dragMode: DragMode = .none
    private var trackingArea: NSTrackingArea?
    private var spaceKeyMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?
    private var isPointerInside: Bool = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    func updateHostedView(rootView: CanvasVisualLayer, size: CGSize) {
        if let hostingView {
            hostingView.rootView = rootView
            if hostingView.frame.size != size {
                hostingView.frame = CGRect(origin: .zero, size: size)
            }
        } else {
            let host = NSHostingView(rootView: rootView)
            host.translatesAutoresizingMaskIntoConstraints = true
            host.autoresizingMask = [.width, .height]
            if #available(macOS 13.0, *) {
                host.sizingOptions = []
            }
            host.frame = CGRect(origin: .zero, size: size)
            addSubview(host)
            self.hostingView = host
        }
    }

    func updateTiledImageLayer(cgImage: CGImage?, frame: CGRect, isVisible: Bool) {
        guard isVisible, let cgImage else {
            if let tiledImageView {
                tiledImageView.isHidden = true
                tiledImageView.update(cgImage: nil, frame: .zero)
            }
            return
        }
        let tiledView: TiledPageImageNSView
        if let existing = tiledImageView {
            tiledView = existing
        } else {
            let created = TiledPageImageNSView(frame: frame)
            if let hostingView {
                addSubview(created, positioned: .below, relativeTo: hostingView)
            } else {
                addSubview(created)
            }
            tiledImageView = created
            tiledView = created
        }
        tiledView.isHidden = false
        tiledView.update(cgImage: cgImage, frame: frame)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installSpaceMonitorIfNeeded()
        } else {
            removeSpaceMonitor()
        }
    }

    deinit {
        if let spaceKeyMonitor {
            NSEvent.removeMonitor(spaceKeyMonitor)
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
    }

    private func installSpaceMonitorIfNeeded() {
        if resignKeyObserver == nil, let window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.coordinator?.isSpacePressed = false
                    self?.refreshCursor(forDocPoint: nil)
                }
            }
        }
        guard spaceKeyMonitor == nil else { return }
        spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self,
                  let coordinator = self.coordinator,
                  event.keyCode == 49 else { // Spacebar
                return event
            }

            // Always clear Space pan state on keyUp even if focus moved to a text field or sheet opened
            if event.type == .keyUp {
                if coordinator.isSpacePressed {
                    coordinator.isSpacePressed = false
                    self.refreshCursor(forDocPoint: nil)
                }
                return event
            }

            // Ignore modified Space shortcuts (⌃Space / ⌘Space / ⌥Space / ⇧Space)
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty,
                  let window = self.window,
                  event.window === window,
                  window === NSApp.keyWindow,
                  window.attachedSheet == nil,
                  !(window.firstResponder is NSText) else {
                return event
            }

            // Do not hijack Spacebar when another interactive control (button/picker/slider) holds focus
            let responderIsCanvas = (window.firstResponder === self)
            let responderIsInteractiveControl = (window.firstResponder is NSControl)
            guard responderIsCanvas || (self.isPointerInside && !responderIsInteractiveControl) else {
                return event
            }

            if !coordinator.isSpacePressed {
                coordinator.isSpacePressed = true
                self.refreshCursor(forDocPoint: nil)
            }
            return nil
        }
    }

    private func removeSpaceMonitor() {
        if let spaceKeyMonitor {
            NSEvent.removeMonitor(spaceKeyMonitor)
            self.spaceKeyMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        coordinator?.isSpacePressed = false
    }

    // MARK: - Mouse Hover

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        let docPoint = convert(event.locationInWindow, from: nil)
        coordinator?.updateHoverCoords(atDocumentPoint: docPoint)
        refreshCursor(forDocPoint: docPoint)
    }

    override func mouseMoved(with event: NSEvent) {
        isPointerInside = true
        let docPoint = convert(event.locationInWindow, from: nil)
        coordinator?.updateHoverCoords(atDocumentPoint: docPoint)
        refreshCursor(forDocPoint: docPoint)
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        coordinator?.updateHoverCoords(atDocumentPoint: nil)
        if case .none = dragMode {
            NSCursor.arrow.set()
        }
    }

    // MARK: - Left Click / Label Drag / Three-Finger & Space Canvas Pan

    override func mouseDown(with event: NSEvent) {
        guard let coordinator, let scrollView = coordinator.scrollView else { return }

        // Focus canvas so canvas keyboard shortcuts (Tab / Q / W / 1-9 / Space) activate immediately
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }

        let docPoint = convert(event.locationInWindow, from: nil)

        // Ctrl + Left Click acts as secondary click on macOS
        if event.modifierFlags.contains(.control) {
            coordinator.handleSecondaryClick(atDocumentPoint: docPoint, event: event, in: self)
            return
        }

        if coordinator.isSpacePressed {
            dragMode = .panningCanvas(
                startWin: event.locationInWindow,
                initialOrigin: scrollView.contentView.bounds.origin
            )
            NSCursor.closedHand.set()
            return
        }

        if let hitIdx = coordinator.hitTestLabel(atDocumentPoint: docPoint) {
            coordinator.handlePinSelected(hitIdx)
            dragMode = .draggingPin(index: hitIdx, startWin: event.locationInWindow, didDrag: false)
            return
        }

        if let deletedGhost = coordinator.hitTestDeletedGhost(atDocumentPoint: docPoint) {
            coordinator.handleDeletedGhostSelected(deletedGhost, clickCount: event.clickCount)
            return
        }

        dragMode = .potentialClickOrPan(
            startWin: event.locationInWindow,
            startDoc: docPoint,
            initialOrigin: scrollView.contentView.bounds.origin,
            clickCount: event.clickCount,
            modifiers: event.modifierFlags,
            isPanning: false
        )
    }

    override func mouseDragged(with event: NSEvent) {
        guard let coordinator else { return }
        let currentWin = event.locationInWindow

        switch dragMode {
        case .none:
            break

        case .panningCanvas(let startWin, let initialOrigin):
            panCanvas(from: startWin, to: currentWin, initialOrigin: initialOrigin)

        case .potentialClickOrPan(let startWin, let startDoc, let initialOrigin, let clickCount, let modifiers, let isPanning):
            let dx = currentWin.x - startWin.x
            let dy = currentWin.y - startWin.y
            let movedEnough = isPanning || hypot(dx, dy) >= 4.0
            if movedEnough {
                if !isPanning {
                    dragMode = .potentialClickOrPan(
                        startWin: startWin,
                        startDoc: startDoc,
                        initialOrigin: initialOrigin,
                        clickCount: clickCount,
                        modifiers: modifiers,
                        isPanning: true
                    )
                    NSCursor.closedHand.set()
                }
                panCanvas(from: startWin, to: currentWin, initialOrigin: initialOrigin)
            }

        case .draggingPin(let index, let startWin, let didDrag):
            let dx = currentWin.x - startWin.x
            let dy = currentWin.y - startWin.y
            if didDrag || hypot(dx, dy) >= 2.0 {
                let docPoint = convert(currentWin, from: nil)
                coordinator.handlePinDragged(index, documentPoint: docPoint, coalesce: didDrag)
                if !didDrag {
                    dragMode = .draggingPin(index: index, startWin: startWin, didDrag: true)
                }
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragMode = .none
            let docPoint = convert(event.locationInWindow, from: nil)
            refreshCursor(forDocPoint: docPoint)
        }
        guard let coordinator else { return }

        if case .potentialClickOrPan(_, let startDoc, _, let clickCount, let modifiers, let isPanning) = dragMode,
           !isPanning {
            coordinator.handleCanvasClick(
                atDocumentPoint: startDoc,
                clickCount: clickCount,
                modifiers: modifiers
            )
        }
    }

    // MARK: - Middle Mouse Button Pan

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, let scrollView = coordinator?.scrollView else {
            super.otherMouseDown(with: event)
            return
        }
        dragMode = .panningCanvas(
            startWin: event.locationInWindow,
            initialOrigin: scrollView.contentView.bounds.origin
        )
        NSCursor.closedHand.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2,
              case .panningCanvas(let startWin, let initialOrigin) = dragMode else {
            super.otherMouseDragged(with: event)
            return
        }
        panCanvas(from: startWin, to: event.locationInWindow, initialOrigin: initialOrigin)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseUp(with: event)
            return
        }
        dragMode = .none
        refreshCursor(forDocPoint: convert(event.locationInWindow, from: nil))
    }

    // MARK: - Right Click

    override func rightMouseDown(with event: NSEvent) {
        guard let coordinator else { return }
        let docPoint = convert(event.locationInWindow, from: nil)
        coordinator.handleSecondaryClick(atDocumentPoint: docPoint, event: event, in: self)
    }

    // MARK: - Helpers

    private func panCanvas(from startWin: NSPoint, to currentWin: NSPoint, initialOrigin: CGPoint) {
        guard let coordinator, let scrollView = coordinator.scrollView else { return }
        coordinator.cancelOngoingClipAnimation()
        // Window Y increases upward while flipped clipView origin Y increases downward.
        let dx = currentWin.x - startWin.x
        let dy = currentWin.y - startWin.y
        let rawOrigin = CGPoint(x: initialOrigin.x - dx, y: initialOrigin.y + dy)
        let clamped = CanvasViewportMath.clampedClipOrigin(
            rawOrigin,
            documentSize: coordinator.currentMetrics.documentSize,
            viewportSize: coordinator.viewportSize
        )
        scrollView.contentView.setBoundsOrigin(clamped)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func refreshCursor(forDocPoint docPoint: CGPoint?) {
        switch dragMode {
        case .panningCanvas:
            NSCursor.closedHand.set()
            return
        case .potentialClickOrPan(_, _, _, _, _, let isPanning) where isPanning:
            NSCursor.closedHand.set()
            return
        default:
            break
        }

        if coordinator?.isSpacePressed == true {
            NSCursor.openHand.set()
            return
        }

        if let docPoint,
           coordinator?.hitTestLabel(atDocumentPoint: docPoint) != nil
            || coordinator?.hitTestDeletedGhost(atDocumentPoint: docPoint) != nil {
            NSCursor.pointingHand.set()
            return
        }

        NSCursor.arrow.set()
    }
}

// MARK: - On-Demand CATiledLayer Renderer for Ultra-Tall Webtoons (>8192pt / >16384px)

private final class InstantTiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval {
        0.0
    }
}

private final class TiledPageImageLayerDelegate: NSObject, CALayerDelegate {
    private let lock = NSLock()
    private var currentImage: CGImage?

    func setImage(_ image: CGImage?) {
        lock.lock()
        currentImage = image
        lock.unlock()
    }

    func draw(_ layer: CALayer, in ctx: CGContext) {
        lock.lock()
        let image = currentImage
        lock.unlock()
        guard let image else { return }

        let layerBounds = layer.bounds
        guard layerBounds.width > 0, layerBounds.height > 0 else { return }

        let dirtyRect = ctx.boundingBoxOfClipPath.intersection(layerBounds)
        guard !dirtyRect.isNull, dirtyRect.width > 0, dirtyRect.height > 0 else { return }

        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        let scaleX = imgW / layerBounds.width
        let scaleY = imgH / layerBounds.height

        // `layer.isGeometryFlipped == true`, so y=0 is top of image matching CGImage cropping coords.
        let cropX = max(floor(dirtyRect.minX * scaleX), 0)
        let cropY = max(floor(dirtyRect.minY * scaleY), 0)
        let cropMaxX = min(ceil(dirtyRect.maxX * scaleX), imgW)
        let cropMaxY = min(ceil(dirtyRect.maxY * scaleY), imgH)
        let cropRect = CGRect(
            x: cropX,
            y: cropY,
            width: max(cropMaxX - cropX, 1),
            height: max(cropMaxY - cropY, 1)
        )

        guard let tile = image.cropping(to: cropRect) else { return }

        let destRect = CGRect(
            x: cropRect.minX / scaleX,
            y: cropRect.minY / scaleY,
            width: cropRect.width / scaleX,
            height: cropRect.height / scaleY
        )

        ctx.saveGState()
        ctx.interpolationQuality = .high
        // Compensate for flipped context so CGContext.draw renders right-side-up in flipped coordinates.
        ctx.translateBy(x: 0, y: destRect.minY + destRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(tile, in: destRect)
        ctx.restoreGState()
    }
}

/// Hosts an `InstantTiledLayer` whose `bounds` stays fixed at the image's natural pixel dimensions
/// while zoom is applied via `CATransform3DMakeScale`. Continuous pinch/wheel zooming therefore
/// scales existing tiles smoothly on the GPU without ever clearing contents or flashing blank.
private final class TiledPageImageNSView: NSView {
    private let tileDelegate = TiledPageImageLayerDelegate()
    private let tiledLayer: InstantTiledLayer = {
        let tiled = InstantTiledLayer()
        tiled.tileSize = CGSize(width: 512, height: 512)
        tiled.levelsOfDetail = 5
        tiled.levelsOfDetailBias = 2
        tiled.isGeometryFlipped = true
        tiled.anchorPoint = CGPoint(x: 0, y: 0)
        tiled.position = .zero
        tiled.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        return tiled
    }()
    private var lastImageIdentity: ObjectIdentifier?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        tiledLayer.delegate = tileDelegate
        layer?.addSublayer(tiledLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        tileDelegate.setImage(nil)
        tiledLayer.delegate = nil
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let scale = window?.backingScaleFactor {
            tiledLayer.contentsScale = scale
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil // All pointer input is handled by parent `CanvasDocumentNSView`.
    }

    func update(cgImage: CGImage?, frame newFrame: CGRect) {
        let newIdentity = cgImage.map { ObjectIdentifier($0) }
        let imageChanged = newIdentity != lastImageIdentity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if frame != newFrame {
            frame = newFrame
        }

        guard let cgImage else {
            if imageChanged {
                lastImageIdentity = nil
                tileDelegate.setImage(nil)
                tiledLayer.contents = nil
                tiledLayer.bounds = .zero
                tiledLayer.transform = CATransform3DIdentity
            }
            return
        }

        let naturalSize = CGSize(width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        if imageChanged {
            lastImageIdentity = newIdentity
            tileDelegate.setImage(cgImage)
            tiledLayer.contents = nil
            tiledLayer.bounds = CGRect(origin: .zero, size: naturalSize)
            tiledLayer.position = .zero
            tiledLayer.setNeedsDisplay()
        } else if tiledLayer.bounds.size != naturalSize {
            tiledLayer.bounds = CGRect(origin: .zero, size: naturalSize)
        }

        let scaleX = naturalSize.width > 0 ? newFrame.width / naturalSize.width : 1.0
        let scaleY = naturalSize.height > 0 ? newFrame.height / naturalSize.height : 1.0
        tiledLayer.transform = CATransform3DMakeScale(scaleX, scaleY, 1.0)
    }
}
