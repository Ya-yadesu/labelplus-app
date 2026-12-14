import AppKit
import LabelPlusEngine
import QuartzCore
import SwiftUI

// MARK: - SwiftUI Visual Document Layer (Hit-test-free; all input handled by AppKit CanvasDocumentView)

struct CanvasVisualLayer: View {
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
    let darkModeCanvasDimOpacity: Double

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

                        if darkModeCanvasDimOpacity > 0 {
                            Rectangle()
                                .fill(Color.black.opacity(darkModeCanvasDimOpacity))
                                .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                                .allowsHitTesting(false)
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

