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
    let appearance: DSAppearance
    let metrics: CanvasLayoutMetrics
    let workMode: WorkMode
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
    let selectedHighlightStyle: LabelSelectedHighlightStyle
    let darkModeCanvasDimOpacity: Double
    var hideLabelPins: Bool = false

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

                    // Avoid prematurely plotting pins/overlays on the 720x1000 fallback box while
                    // an uncached page image is still decoding asynchronously.
                    if cachedImage != nil || !isLoadingImage {
                        Group {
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
                            selectedHighlightStyle: selectedHighlightStyle
                        )
                            .position(
                                x: CGFloat(label.x) * metrics.scaledSize.width,
                                y: CGFloat(label.y) * metrics.scaledSize.height
                            )
                        }
                        }
                        .opacity(hideLabelPins ? 0.0 : 1.0)
                        .animation(appearance.reduceMotion ? nil : .easeOut(duration: 0.12), value: hideLabelPins)
                    }
                }
                .frame(width: metrics.scaledSize.width, height: metrics.scaledSize.height)
                .overlay(
                    Rectangle()
                        .strokeBorder(appearance.pageBorderColor, lineWidth: 0.5)
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: usesTiledImageLayer ? .clear : .black.opacity(appearance.pageShadowOpacity),
                    radius: usesTiledImageLayer ? 0 : (appearance.isDarkCanvasStage ? 14 : 10),
                    y: usesTiledImageLayer ? 0 : (appearance.isDarkCanvasStage ? 4 : 3)
                )
                .offset(x: metrics.imageOrigin.x, y: metrics.imageOrigin.y)
            }
        }
        .frame(width: metrics.documentSize.width, height: metrics.documentSize.height, alignment: .topLeading)
    }
}

