import AppKit
import CoreGraphics
import Foundation
import LabelPlusEngine

struct CanvasStageInsets: Equatable {
    let top: CGFloat
    let leading: CGFloat
    let bottom: CGFloat
    let trailing: CGFloat

    static let standard = CanvasStageInsets(all: CanvasViewportMath.defaultCanvasPadding)

    init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    init(all padding: CGFloat) {
        self.top = padding
        self.leading = padding
        self.bottom = padding
        self.trailing = padding
    }
}

struct CanvasViewportAnchor: Equatable, Codable {
    var x: Double
    var y: Double

    static let center = CanvasViewportAnchor(x: 0.5, y: 0.5)
    static let clampedRange: ClosedRange<Double> = 0.15...0.85

    var clamped: CanvasViewportAnchor {
        let safeX = x.isFinite ? x : Self.center.x
        let safeY = y.isFinite ? y : Self.center.y
        return CanvasViewportAnchor(
            x: min(max(safeX, Self.clampedRange.lowerBound), Self.clampedRange.upperBound),
            y: min(max(safeY, Self.clampedRange.lowerBound), Self.clampedRange.upperBound)
        )
    }

    var isCenter: Bool {
        abs(x - 0.5) < 0.001 && abs(y - 0.5) < 0.001
    }
}

struct CanvasLayoutMetrics: Equatable {
    let scaledSize: CGSize
    let documentSize: CGSize
    let imageOrigin: CGPoint

    var imageRect: CGRect {
        CGRect(origin: imageOrigin, size: scaledSize)
    }
}

/// Pure geometry engine for the free-pan / cursor-anchored-zoom / overscroll-stage / anchored canvas viewport.
/// All coordinates assume a flipped top-left origin `(0, 0)` matching SwiftUI and flipped AppKit views.
enum CanvasViewportMath {
    static let defaultCanvasPadding: CGFloat = 24.0
    static let minScaledWidth: CGFloat = 120.0
    static let minScaledHeight: CGFloat = 160.0
    static let minScale: Double = 0.1
    static let maxScale: Double = 4.0

    static func clampScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return 0.8 }
        return min(max(scale, minScale), maxScale)
    }

    /// Computes asymmetric stage insets so any image point `(nx, ny) ∈ [0, 1]²` can be pushed
    /// cleanly to `anchor` in `viewportSize` without hitting scroll bounds when overscroll is enabled.
    static func stageInsets(
        viewportSize: CGSize,
        anchor: CanvasViewportAnchor = .center,
        overscrollEnabled: Bool,
        basePadding: CGFloat = defaultCanvasPadding
    ) -> CanvasStageInsets {
        guard overscrollEnabled, viewportSize.width > 1, viewportSize.height > 1 else {
            return CanvasStageInsets(all: basePadding)
        }
        let a = anchor.clamped
        return CanvasStageInsets(
            top: max(basePadding, viewportSize.height * CGFloat(a.y)),
            leading: max(basePadding, viewportSize.width * CGFloat(a.x)),
            bottom: max(basePadding, viewportSize.height * CGFloat(1.0 - a.y)),
            trailing: max(basePadding, viewportSize.width * CGFloat(1.0 - a.x))
        )
    }

    static func layoutMetrics(
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        stageInsets: CanvasStageInsets
    ) -> CanvasLayoutMetrics {
        let safeScale = clampScale(scale)
        let safeBaseW = (baseSize.width.isFinite && baseSize.width > 0) ? baseSize.width : 720.0
        let safeBaseH = (baseSize.height.isFinite && baseSize.height > 0) ? baseSize.height : 1000.0
        let safeVpW = (viewportSize.width.isFinite && viewportSize.width > 0) ? viewportSize.width : 0.0
        let safeVpH = (viewportSize.height.isFinite && viewportSize.height > 0) ? viewportSize.height : 0.0
        let scaledW = max(safeBaseW * CGFloat(safeScale), minScaledWidth)
        let scaledH = max(safeBaseH * CGFloat(safeScale), minScaledHeight)
        let scaledSize = CGSize(width: scaledW, height: scaledH)

        let minDocW = scaledW + stageInsets.leading + stageInsets.trailing
        let minDocH = scaledH + stageInsets.top + stageInsets.bottom
        let docW = max(safeVpW, minDocW)
        let docH = max(safeVpH, minDocH)
        let docSize = CGSize(width: docW, height: docH)

        let extraW = max(0.0, docW - minDocW)
        let extraH = max(0.0, docH - minDocH)
        let origin = CGPoint(
            x: stageInsets.leading + extraW * 0.5,
            y: stageInsets.top + extraH * 0.5
        )
        return CanvasLayoutMetrics(scaledSize: scaledSize, documentSize: docSize, imageOrigin: origin)
    }

    static func layoutMetrics(
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        padding: CGFloat = defaultCanvasPadding
    ) -> CanvasLayoutMetrics {
        layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewportSize,
            stageInsets: CanvasStageInsets(all: padding)
        )
    }

    static func clampedClipOrigin(
        _ rawOrigin: CGPoint,
        documentSize: CGSize,
        viewportSize: CGSize
    ) -> CGPoint {
        let safeX = rawOrigin.x.isFinite ? rawOrigin.x : 0.0
        let safeY = rawOrigin.y.isFinite ? rawOrigin.y : 0.0
        let maxX = max(0.0, documentSize.width - viewportSize.width)
        let maxY = max(0.0, documentSize.height - viewportSize.height)
        return CGPoint(
            x: min(max(safeX, 0.0), maxX),
            y: min(max(safeY, 0.0), maxY)
        )
    }

    /// Computes the natural initial clip origin for an uncentered page (e.g. blank page with zero labels
    /// or initial load before any label centering request) so overscroll stage insets never push the page
    /// into the bottom-right corner on frame 1:
    /// - Horizontally centered in the viewport.
    /// - Vertically centered when the full page fits, otherwise aligned with a comfortable top margin.
    static func initialPageClipOrigin(
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        stageInsets: CanvasStageInsets,
        topMargin: CGFloat = defaultCanvasPadding
    ) -> CGPoint {
        let metrics = layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewportSize,
            stageInsets: stageInsets
        )
        let centeredX = metrics.imageOrigin.x + (metrics.scaledSize.width - viewportSize.width) * 0.5
        let targetY: CGFloat
        if metrics.scaledSize.height + topMargin * 2 <= viewportSize.height {
            targetY = metrics.imageOrigin.y + (metrics.scaledSize.height - viewportSize.height) * 0.5
        } else {
            targetY = metrics.imageOrigin.y - topMargin
        }
        return clampedClipOrigin(
            CGPoint(x: centeredX, y: targetY),
            documentSize: metrics.documentSize,
            viewportSize: viewportSize
        )
    }

    /// Computes the exact new clip origin after zooming from `oldScale` to `newScale`
    /// (and optionally changing base size or stage insets) so the image pixel
    /// underneath `anchorInViewport` remains stationary on screen.
    static func zoomAnchoredOrigin(
        oldScale: Double,
        newScale: Double,
        oldBaseSize: CGSize,
        newBaseSize: CGSize? = nil,
        viewportSize: CGSize,
        currentClipOrigin: CGPoint,
        anchorInViewport: CGPoint,
        oldStageInsets: CanvasStageInsets,
        newStageInsets: CanvasStageInsets
    ) -> CGPoint {
        let oldMetrics = layoutMetrics(
            baseSize: oldBaseSize,
            scale: oldScale,
            viewportSize: viewportSize,
            stageInsets: oldStageInsets
        )
        let newMetrics = layoutMetrics(
            baseSize: newBaseSize ?? oldBaseSize,
            scale: newScale,
            viewportSize: viewportSize,
            stageInsets: newStageInsets
        )

        let docPointBefore = CGPoint(
            x: currentClipOrigin.x + anchorInViewport.x,
            y: currentClipOrigin.y + anchorInViewport.y
        )
        let u = (docPointBefore.x - oldMetrics.imageOrigin.x) / max(oldMetrics.scaledSize.width, 1.0)
        let v = (docPointBefore.y - oldMetrics.imageOrigin.y) / max(oldMetrics.scaledSize.height, 1.0)

        let docPointAfter = CGPoint(
            x: newMetrics.imageOrigin.x + u * newMetrics.scaledSize.width,
            y: newMetrics.imageOrigin.y + v * newMetrics.scaledSize.height
        )
        let rawOrigin = CGPoint(
            x: docPointAfter.x - anchorInViewport.x,
            y: docPointAfter.y - anchorInViewport.y
        )
        return clampedClipOrigin(
            rawOrigin,
            documentSize: newMetrics.documentSize,
            viewportSize: viewportSize
        )
    }

    static func zoomAnchoredOrigin(
        oldScale: Double,
        newScale: Double,
        oldBaseSize: CGSize,
        newBaseSize: CGSize? = nil,
        viewportSize: CGSize,
        currentClipOrigin: CGPoint,
        anchorInViewport: CGPoint,
        padding: CGFloat = defaultCanvasPadding
    ) -> CGPoint {
        let insets = CanvasStageInsets(all: padding)
        return zoomAnchoredOrigin(
            oldScale: oldScale,
            newScale: newScale,
            oldBaseSize: oldBaseSize,
            newBaseSize: newBaseSize,
            viewportSize: viewportSize,
            currentClipOrigin: currentClipOrigin,
            anchorInViewport: anchorInViewport,
            oldStageInsets: insets,
            newStageInsets: insets
        )
    }

    /// Computes a stable clip origin across viewport size changes (window resize / sidebar toggle)
    /// so the image pixel at the viewport center stays anchored even when asymmetric stage insets change.
    static func viewportResizeAnchoredOrigin(
        oldViewportSize: CGSize,
        newViewportSize: CGSize,
        baseSize: CGSize,
        scale: Double,
        currentClipOrigin: CGPoint,
        oldStageInsets: CanvasStageInsets,
        newStageInsets: CanvasStageInsets
    ) -> CGPoint {
        let oldMetrics = layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: oldViewportSize,
            stageInsets: oldStageInsets
        )
        let newMetrics = layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: newViewportSize,
            stageInsets: newStageInsets
        )

        let oldCenter = CGPoint(x: oldViewportSize.width * 0.5, y: oldViewportSize.height * 0.5)
        let newCenter = CGPoint(x: newViewportSize.width * 0.5, y: newViewportSize.height * 0.5)
        let u = (currentClipOrigin.x + oldCenter.x - oldMetrics.imageOrigin.x) / max(oldMetrics.scaledSize.width, 1.0)
        let v = (currentClipOrigin.y + oldCenter.y - oldMetrics.imageOrigin.y) / max(oldMetrics.scaledSize.height, 1.0)

        let rawOrigin = CGPoint(
            x: newMetrics.imageOrigin.x + u * newMetrics.scaledSize.width - newCenter.x,
            y: newMetrics.imageOrigin.y + v * newMetrics.scaledSize.height - newCenter.y
        )
        return clampedClipOrigin(
            rawOrigin,
            documentSize: newMetrics.documentSize,
            viewportSize: newViewportSize
        )
    }

    /// Computes the clip origin that places the normalized image point `(nx, ny)` at `anchorInViewport`
    /// (normalized `[0.15, 0.85]²` viewport ratio) inside `viewportSize`.
    static func anchoredClipOrigin(
        normalizedX: Double,
        normalizedY: Double,
        anchorInViewport: CanvasViewportAnchor,
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        stageInsets: CanvasStageInsets
    ) -> CGPoint {
        let metrics = layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewportSize,
            stageInsets: stageInsets
        )
        let a = anchorInViewport.clamped
        let targetX = metrics.imageOrigin.x + CGFloat(normalizedX) * metrics.scaledSize.width
        let targetY = metrics.imageOrigin.y + CGFloat(normalizedY) * metrics.scaledSize.height
        let rawOrigin = CGPoint(
            x: targetX - viewportSize.width * CGFloat(a.x),
            y: targetY - viewportSize.height * CGFloat(a.y)
        )
        return clampedClipOrigin(
            rawOrigin,
            documentSize: metrics.documentSize,
            viewportSize: viewportSize
        )
    }

    /// Computes the clip origin that places the normalized image point `(nx, ny)` at the center of `viewportSize`.
    static func centeredClipOrigin(
        normalizedX: Double,
        normalizedY: Double,
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        padding: CGFloat = defaultCanvasPadding
    ) -> CGPoint {
        anchoredClipOrigin(
            normalizedX: normalizedX,
            normalizedY: normalizedY,
            anchorInViewport: .center,
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewportSize,
            stageInsets: CanvasStageInsets(all: padding)
        )
    }

    /// Hit-tests label pins from top-most (highest index) down, returning the matched label index if within radius.
    static func hitTestLabelIndex(
        atDocumentPoint point: CGPoint,
        labels: [LabelSnapshot],
        metrics: CanvasLayoutMetrics,
        effectivePinRadius: CGFloat,
        extraHitSlop: CGFloat = 4.0
    ) -> Int? {
        let hitRadius = max(effectivePinRadius, 7.0) + extraHitSlop
        let hitRadiusSq = hitRadius * hitRadius
        for idx in labels.indices.reversed() where !labels[idx].isDeleted {
            let label = labels[idx]
            let cx = metrics.imageOrigin.x + CGFloat(label.x) * metrics.scaledSize.width
            let cy = metrics.imageOrigin.y + CGFloat(label.y) * metrics.scaledSize.height
            let dx = point.x - cx
            let dy = point.y - cy
            if dx * dx + dy * dy <= hitRadiusSq {
                return idx
            }
        }
        return nil
    }
}

/// Resolves whether a scroll-wheel event should pan, zoom, or be ignored (e.g. momentum tail after zoom),
/// locking trackpad gesture mode at `.began` so pressing ⌘/⌥ during momentum glide never triggers runaway zoom.
struct CanvasScrollGestureResolver {
    enum Action: Equatable {
        case pan
        case zoom
        case ignore
    }

    private var activeTrackpadAction: Action?
    private var lastTrackpadAction: Action?

    mutating func resolve(
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        modifierPressed: Bool,
        useWheelToScale: Bool
    ) -> Action {
        let desired: Action = (useWheelToScale ? !modifierPressed : modifierPressed) ? .zoom : .pan

        // Momentum inertia after trackpad fingers lifted: never switch pan into zoom on late modifier presses
        if !momentumPhase.isEmpty {
            let locked = lastTrackpadAction ?? .pan
            if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) {
                lastTrackpadAction = nil
            }
            return locked == .zoom ? .ignore : .pan
        }

        // Active trackpad touch sequence
        if !phase.isEmpty {
            if phase.contains(.began) || activeTrackpadAction == nil {
                activeTrackpadAction = desired
                lastTrackpadAction = desired
            }
            let current = activeTrackpadAction ?? desired
            if phase.contains(.ended) || phase.contains(.cancelled) {
                activeTrackpadAction = nil
            }
            return current
        }

        // Discrete mouse wheel tick (no trackpad phases)
        activeTrackpadAction = nil
        lastTrackpadAction = nil
        return desired
    }
}
