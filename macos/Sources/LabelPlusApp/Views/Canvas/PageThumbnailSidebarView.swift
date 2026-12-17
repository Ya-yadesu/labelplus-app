import AppKit
import ImageIO
import LabelPlusEngine
import SwiftUI

/// Lightweight async thumbnail cache backed by `NSCache` & `CGImageSourceCreateThumbnailAtIndex`
/// so scrolling 50+ high-resolution manga pages stays fluid with minimal memory footprint.
@MainActor
final class PageThumbnailCache: ObservableObject {
    static let shared = PageThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 160
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    private var inFlight: Set<String> = []
    @Published private(set) var revision: Int = 0

    func cachedThumbnail(for url: URL) -> NSImage? {
        cache.object(forKey: url.path as NSString)
    }

    func requestThumbnail(for url: URL, maxPixelSize: Int = 260) {
        let key = url.path
        if cache.object(forKey: key as NSString) != nil || inFlight.contains(key) {
            return
        }
        inFlight.insert(key)
        Task { [weak self] in
            let cgImage = await Task.detached(priority: .utility) {
                Self.decodeThumbnailCGImage(at: url, maxPixelSize: maxPixelSize)
            }.value
            guard let self else { return }
            self.inFlight.remove(key)
            if let cgImage {
                let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                let cost = max(cgImage.width * cgImage.height * 4, 1)
                self.cache.setObject(image, forKey: key as NSString, cost: cost)
                self.revision &+= 1
            }
        }
    }

    private nonisolated static func decodeThumbnailCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Native AppKit `NSVisualEffectView` wrapper providing authentic macOS `.sidebar` Vibrancy (L1).
struct SidebarMaterialBackground: NSViewRepresentable {
    var reduceTransparency: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = reduceTransparency ? .inactive : .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.blendingMode = .behindWindow
        nsView.state = reduceTransparency ? .inactive : .followsWindowActiveState
    }
}

/// Collapsible macOS-native left page thumbnail sidebar (D3, §2.1 L1).
/// Collapsed by default on launch; revealed via the left frosted-glass grabber handle or `⌃⌘S`.
struct PageThumbnailSidebarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @ObservedObject private var thumbnailCache = PageThumbnailCache.shared
    @Environment(\.dsAppearance) private var ds
    @State private var hoveredPageIndex: Int?

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact sidebar header
            HStack(spacing: DS.Spacing.xs) {
                Text(settingsStore.t("sidebar.pages.title"))
                    .font(DS.Typography.sectionTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)

                if !viewModel.snapshot.pages.isEmpty {
                    Text("\(viewModel.snapshot.pages.count)")
                        .font(DS.Typography.microDigits)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                        .padding(.vertical, DS.Metrics.badgeVerticalInset)
                        .background(Capsule().fill(ds.controlSubtleFill))
                }

                Spacer(minLength: DS.Spacing.xs)
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(height: DS.Metrics.subBarHeight)

            DSSeparator(.horizontal, weight: .subtle)

            if viewModel.snapshot.pages.isEmpty {
                VStack(spacing: DS.Spacing.sm) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(DS.Colors.textTertiary)
                    Text(settingsStore.t("sidebar.pages.empty"))
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: DS.Spacing.sm) {
                            ForEach(Array(viewModel.snapshot.pages.enumerated()), id: \.offset) { idx, page in
                                thumbnailCard(index: idx, page: page)
                                    .id(idx)
                            }
                        }
                        .padding(DS.Spacing.sm)
                    }
                    .onChange(of: viewModel.selectedPageIndex) { newIdx in
                        if let newIdx {
                            withAnimation(ds.fastAnimation) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }
            }

            DSSeparator(.horizontal, weight: .subtle)

            // Bottom picture management footer
            HStack(spacing: DS.Spacing.xs) {
                let caps = viewModel.capabilities
                let missingCount = viewModel.missingPageCountOnDisk
                Menu {
                    Button {
                        viewModel.presentEditProjectPicturesPanel()
                    } label: {
                        Label(settingsStore.t("canvas.menu.manage_pics"), systemImage: "photo.stack")
                    }
                    .disabled(!caps.canEditProjectPictures)

                    Button {
                        viewModel.addExternalPicturesPanel()
                    } label: {
                        Label(settingsStore.t("canvas.menu.add_external"), systemImage: "photo.badge.plus")
                    }
                    .disabled(!caps.canAddExternalPictures)

                    Divider()

                    Button {
                        viewModel.presentPictureRemapSheet()
                    } label: {
                        Label(
                            missingCount > 0
                                ? settingsStore.f("canvas.menu.remap_missing", missingCount)
                                : settingsStore.t("canvas.menu.remap_all"),
                            systemImage: "wand.and.stars"
                        )
                    }
                    .disabled(!caps.canRemapPictures)
                } label: {
                    HStack(spacing: DS.Spacing.xs) {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 11, weight: .medium))
                        Text(settingsStore.t("canvas.menu.manage_pics"))
                            .font(DS.Typography.captionMedium)
                            .lineLimit(1)
                    }
                    .foregroundStyle(DS.Colors.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .disabled(!caps.canEditProjectPictures && !caps.canAddExternalPictures && !caps.canRemapPictures)

                Spacer()
            }
            .padding(.horizontal, DS.Spacing.sm)
            .frame(height: DS.Metrics.statusBarHeight + 4)
        }
        .background {
            if ds.reduceTransparency {
                ds.panelBackground
            } else {
                SidebarMaterialBackground(reduceTransparency: ds.reduceTransparency)
            }
        }
    }

    private func thumbnailCard(index: Int, page: PageSnapshot) -> some View {
        let isSelected = viewModel.selectedPageIndex == index
        let isHovered = hoveredPageIndex == index
        let imageURL = viewModel.imageURL(forPageName: page.name)
        let activeLabelCount = page.labels.filter { !$0.isDeleted }.count
        let pageDiff = viewModel.reviewMode.isInProofreadSession ? viewModel.diffCacheByPageName[page.name] : nil
        let diffChanges = Int((pageDiff?.modifiedCount ?? 0) + (pageDiff?.addedCount ?? 0) + (pageDiff?.deletedCount ?? 0))

        return Button {
            viewModel.selectPage(index)
        } label: {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                // Thumbnail preview surface
                ZStack {
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(ds.canvasStageColor)

                    if let imageURL {
                        let _ = thumbnailCache.revision
                        if let thumb = thumbnailCache.cachedThumbnail(for: imageURL) {
                            Image(nsImage: thumb)
                                .resizable()
                                .scaledToFit()
                                .padding(DS.Spacing.xs)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .onAppear {
                                    thumbnailCache.requestThumbnail(for: imageURL)
                                }
                        }
                    } else {
                        VStack(spacing: DS.Spacing.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(DS.Colors.warning)
                            Text(settingsStore.t("sidebar.pages.missing_image"))
                                .font(DS.Typography.micro)
                                .foregroundStyle(DS.Colors.warning)
                        }
                    }

                    // Top-left page number overlay pill
                    VStack {
                        HStack {
                            Text("\(index + 1)")
                                .font(DS.Typography.microDigits)
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? (ds.isWindowKey ? DS.Colors.accent : DS.Colors.textSecondary)
                                                : Color.black.opacity(0.62)
                                        )
                                )
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(DS.Spacing.xs)
                }
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                )

                // Metadata row
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(page.name)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(isSelected ? DS.Colors.textPrimary : DS.Colors.textPrimary.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: DS.Spacing.xs) {
                        if viewModel.reviewMode.isInProofreadSession {
                            let pageStats = viewModel.reviewStats(for: page)
                            if pageStats.total == 0 {
                                Text(settingsStore.t("sidebar.pages.proofread_empty"))
                                    .font(DS.Typography.microDigits)
                                    .foregroundStyle(DS.Colors.textTertiary)
                            } else if pageStats.completed == pageStats.total {
                                HStack(spacing: 2.5) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(settingsStore.t("sidebar.pages.proofread_done"))
                                        .font(DS.Typography.microDigits)
                                }
                                .foregroundStyle(DS.Colors.confirmed)
                            } else {
                                Text(settingsStore.f("sidebar.pages.proofread_progress", pageStats.completed, pageStats.total))
                                    .font(DS.Typography.microDigits)
                                    .foregroundStyle(pageStats.completed > 0 ? DS.Colors.proofread : DS.Colors.textSecondary)
                            }
                        } else {
                            Text(settingsStore.f("panel.label_count", activeLabelCount))
                                .font(DS.Typography.microDigits)
                                .foregroundStyle(DS.Colors.textSecondary)
                        }

                        if diffChanges > 0 {
                            DSStatusIndicator(
                                title: settingsStore.f("sidebar.pages.diff_short", diffChanges),
                                systemImage: "pencil",
                                tint: DS.Colors.diffModified
                            )
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, DS.Spacing.xxs)
            }
            .padding(DS.Spacing.xs)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(isSelected ? ds.cardSelectionFill : (isHovered ? ds.hoverFill : Color.clear))
            )
            .overlay {
                if let border = ds.selectionBorder, isSelected {
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                hoveredPageIndex = hovering ? index : (hoveredPageIndex == index ? nil : hoveredPageIndex)
            }
        }
    }
}
