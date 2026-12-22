import AppKit
import SwiftUI

/// Isolated host that only observes `CanvasViewportState.interactionMode` so normal canvas
/// interactions incur zero SwiftUI invalidations when anchor picking is inactive.
struct CanvasAnchorPickerHost: View {
    @ObservedObject var viewportState: CanvasViewportState
    @ObservedObject var settingsStore: AppSettingsStore
    let onCommit: @MainActor (CanvasViewportAnchor) -> Void
    let onCancel: @MainActor () -> Void

    var body: some View {
        if case .pickingAnchor(let target) = viewportState.interactionMode {
            let initialAnchor = (target == .focus)
                ? settingsStore.focusCanvasAnchor
                : settingsStore.classicCanvasAnchor
            CanvasAnchorPickerOverlay(
                initialAnchor: initialAnchor,
                settingsStore: settingsStore,
                onCommit: onCommit,
                onCancel: onCancel
            )
            .transition(.opacity)
        }
    }
}

/// Interactive Excel-style one-shot canvas anchor picker overlay:
/// displays clamped `[15%, 85%]²` safe bounds, live crosshair, percentage readout,
/// and a faint dashed simulated manga speech-bubble outline at the lower-left of the crosshair.
struct CanvasAnchorPickerOverlay: View {
    let initialAnchor: CanvasViewportAnchor
    @ObservedObject var settingsStore: AppSettingsStore
    let onCommit: @MainActor (CanvasViewportAnchor) -> Void
    let onCancel: @MainActor () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var hoverAnchor: CanvasViewportAnchor?

    private var activeAnchor: CanvasViewportAnchor {
        (hoverAnchor ?? initialAnchor).clamped
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let minRatio = CGFloat(CanvasViewportAnchor.clampedRange.lowerBound)
            let maxRatio = CGFloat(CanvasViewportAnchor.clampedRange.upperBound)
            let safeRect = CGRect(
                x: size.width * minRatio,
                y: size.height * minRatio,
                width: size.width * (maxRatio - minRatio),
                height: size.height * (maxRatio - minRatio)
            )
            let currentPoint = CGPoint(
                x: size.width * CGFloat(activeAnchor.x),
                y: size.height * CGFloat(activeAnchor.y)
            )
            let savedPoint = CGPoint(
                x: size.width * CGFloat(initialAnchor.clamped.x),
                y: size.height * CGFloat(initialAnchor.clamped.y)
            )

            ZStack(alignment: .topLeading) {
                // Subtle translucent backdrop intercepting canvas pointer events while picking
                Color.black.opacity(ds.isDark ? 0.24 : 0.14)

                // Safe-zone `[15%, 85%]²` dashed boundary frame
                Path { path in
                    path.addRoundedRect(in: safeRect, cornerSize: CGSize(width: 8, height: 8))
                }
                .stroke(
                    Color.white.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 5])
                )
                .allowsHitTesting(false)

                // Saved anchor ghost ring when pointer has moved elsewhere
                if hoverAnchor != nil {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
                        .frame(width: 14, height: 14)
                        .position(savedPoint)
                        .allowsHitTesting(false)
                }

                // Live crosshair lines + faint simulated speech-bubble outline at lower-left
                Canvas { ctx, canvasSize in
                    // Guide lines
                    var hPath = Path()
                    hPath.move(to: CGPoint(x: 0, y: currentPoint.y))
                    hPath.addLine(to: CGPoint(x: canvasSize.width, y: currentPoint.y))
                    ctx.stroke(
                        hPath,
                        with: .color(DS.Colors.accent.opacity(0.65)),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )

                    var vPath = Path()
                    vPath.move(to: CGPoint(x: currentPoint.x, y: 0))
                    vPath.addLine(to: CGPoint(x: currentPoint.x, y: canvasSize.height))
                    ctx.stroke(
                        vPath,
                        with: .color(DS.Colors.accent.opacity(0.65)),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )

                    // Faint dashed simulated manga speech-bubble outline at lower-left of crosshair
                    let bubbleSize = CGSize(width: 108, height: 144)
                    let bubbleOrigin = CGPoint(
                        x: currentPoint.x - bubbleSize.width + 14,
                        y: currentPoint.y - 10
                    )
                    let bubbleRect = CGRect(origin: bubbleOrigin, size: bubbleSize)
                    let bubblePath = Path(ellipseIn: bubbleRect)
                    ctx.fill(bubblePath, with: .color(DS.Colors.accent.opacity(0.08)))
                    ctx.stroke(
                        bubblePath,
                        with: .color(Color.white.opacity(0.75)),
                        style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                    )

                    // Subtle vertical reading lines inside simulated bubble to illustrate Japanese/Chinese vertical text
                    for col in 0..<3 {
                        let lx = bubbleRect.maxX - 28 - CGFloat(col) * 24
                        var line = Path()
                        line.move(to: CGPoint(x: lx, y: bubbleRect.minY + 30))
                        line.addLine(to: CGPoint(x: lx, y: bubbleRect.maxY - 30))
                        ctx.stroke(
                            line,
                            with: .color(Color.white.opacity(0.32)),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 5])
                        )
                    }

                    // Crosshair center pin ring
                    let ringRect = CGRect(
                        x: currentPoint.x - 9,
                        y: currentPoint.y - 9,
                        width: 18,
                        height: 18
                    )
                    ctx.fill(Path(ellipseIn: ringRect), with: .color(DS.Colors.accent.opacity(0.28)))
                    ctx.stroke(Path(ellipseIn: ringRect), with: .color(.white), lineWidth: 2)
                    ctx.stroke(Path(ellipseIn: ringRect.insetBy(dx: 1.5, dy: 1.5)), with: .color(DS.Colors.accent), lineWidth: 1.5)
                }
                .allowsHitTesting(false)

                // Live percentage coordinate readout pill near crosshair
                let xPct = Int((activeAnchor.x * 100).rounded())
                let yPct = Int((activeAnchor.y * 100).rounded())
                let readoutOffsetX: CGFloat = currentPoint.x > size.width * 0.72 ? -64 : 64
                let readoutOffsetY: CGFloat = currentPoint.y < 84 ? 32 : -26
                Text("X \(xPct)% · Y \(yPct)%")
                    .font(DS.Typography.captionDigits.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.black.opacity(0.78))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
                    )
                    .position(
                        x: min(max(currentPoint.x + readoutOffsetX, 64), max(64, size.width - 64)),
                        y: min(max(currentPoint.y + readoutOffsetY, 58), max(58, size.height - 24))
                    )
                    .allowsHitTesting(false)

                // Full-area hover & single-click capture layer
                Color.clear
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard size.width > 1, size.height > 1 else { return }
                            let raw = CanvasViewportAnchor(
                                x: Double(loc.x / size.width),
                                y: Double(loc.y / size.height)
                            )
                            hoverAnchor = raw.clamped
                        case .ended:
                            break
                        }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard size.width > 1, size.height > 1 else { return }
                                let loc = value.location
                                hoverAnchor = CanvasViewportAnchor(
                                    x: Double(loc.x / size.width),
                                    y: Double(loc.y / size.height)
                                ).clamped
                            }
                            .onEnded { value in
                                guard size.width > 1, size.height > 1 else { return }
                                let loc = value.location
                                let picked = CanvasViewportAnchor(
                                    x: Double(loc.x / size.width),
                                    y: Double(loc.y / size.height)
                                ).clamped
                                onCommit(picked)
                            }
                    )

                // Top instruction banner with explicit Cancel button (absorbs clicks so tapping banner never commits)
                HStack(spacing: DS.Spacing.sm) {
                    Image(systemName: "scope")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.accent)
                    Text(settingsStore.t("canvas.anchor_picker.banner"))
                        .font(DS.Typography.callout.weight(.medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Button(settingsStore.t("common.cancel")) {
                        onCancel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.xs + 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(.regularMaterial)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(DS.Colors.accent.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0).onEnded { _ in })
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.top, DS.Spacing.md)
            }
        }
    }
}
