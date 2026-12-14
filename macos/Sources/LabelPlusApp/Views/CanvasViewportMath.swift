import AppKit
import CoreGraphics
import Foundation
import LabelPlusEngine

struct CanvasLayoutMetrics: Equatable {
    let scaledSize: CGSize
    let documentSize: CGSize
    let imageOrigin: CGPoint

    var imageRect: CGRect {
        CGRect(origin: imageOrigin, size: scaledSize)
    }
}

/// Pure geometry engine for the free-pan / cursor-anchored-zoom / auto-center canvas viewport.
/// All coordinates assume a flipped top-left origin `(0, 0)` matching SwiftUI and flipped AppKit views.
enum CanvasViewportMath {
    static let defaultCanvasPadding: CGFloat = 24.0
    static let minScaledWidth: CGFloat = 120.0
    static let minScaledHeight: CGFloat = 160.0
    static let minScale: Double = 0.1
    static let maxScale: Double = 4.0

    static func clampScale(_ scale: Double) -> Double {
        min(max(scale, minScale), maxScale)
    }

    static func layoutMetrics(
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        padding: CGFloat = defaultCanvasPadding
    ) -> CanvasLayoutMetrics {
        let safeBaseW = baseSize.width > 0 ? baseSize.width : 720.0
        let safeBaseH = baseSize.height > 0 ? baseSize.height : 1000.0
        let scaledW = max(safeBaseW * CGFloat(scale), minScaledWidth)
        let scaledH = max(safeBaseH * CGFloat(scale), minScaledHeight)
        let scaledSize = CGSize(width: scaledW, height: scaledH)

        let docW = max(viewportSize.width, scaledW + padding * 2.0)
        let docH = max(viewportSize.height, scaledH + padding * 2.0)
        let docSize = CGSize(width: docW, height: docH)

        let origin = CGPoint(
            x: (docW - scaledW) * 0.5,
            y: (docH - scaledH) * 0.5
        )
        return CanvasLayoutMetrics(scaledSize: scaledSize, documentSize: docSize, imageOrigin: origin)
    }

    static func clampedClipOrigin(
        _ rawOrigin: CGPoint,
        documentSize: CGSize,
        viewportSize: CGSize
    ) -> CGPoint {
        let maxX = max(0.0, documentSize.width - viewportSize.width)
        let maxY = max(0.0, documentSize.height - viewportSize.height)
        return CGPoint(
            x: min(max(rawOrigin.x, 0.0), maxX),
            y: min(max(rawOrigin.y, 0.0), maxY)
        )
    }

    /// Computes the exact new clip origin after zooming from `oldScale` to `newScale`
    /// (and optionally changing `oldBaseSize` to `newBaseSize`) so the image pixel
    /// underneath `anchorInViewport` remains stationary on screen.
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
        let oldMetrics = layoutMetrics(
            baseSize: oldBaseSize,
            scale: oldScale,
            viewportSize: viewportSize,
            padding: padding
        )
        let newMetrics = layoutMetrics(
            baseSize: newBaseSize ?? oldBaseSize,
            scale: newScale,
            viewportSize: viewportSize,
            padding: padding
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

    /// Computes the clip origin that places the normalized image point `(nx, ny)` at the center of `viewportSize`.
    static func centeredClipOrigin(
        normalizedX: Double,
        normalizedY: Double,
        baseSize: CGSize,
        scale: Double,
        viewportSize: CGSize,
        padding: CGFloat = defaultCanvasPadding
    ) -> CGPoint {
        let metrics = layoutMetrics(
            baseSize: baseSize,
            scale: scale,
            viewportSize: viewportSize,
            padding: padding
        )
        let targetX = metrics.imageOrigin.x + CGFloat(normalizedX) * metrics.scaledSize.width
        let targetY = metrics.imageOrigin.y + CGFloat(normalizedY) * metrics.scaledSize.height
        let rawOrigin = CGPoint(
            x: targetX - viewportSize.width * 0.5,
            y: targetY - viewportSize.height * 0.5
        )
        return clampedClipOrigin(
            rawOrigin,
            documentSize: metrics.documentSize,
            viewportSize: viewportSize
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
