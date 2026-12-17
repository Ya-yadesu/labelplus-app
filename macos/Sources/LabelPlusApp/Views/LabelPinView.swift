import LabelPlusEngine
import SwiftUI

/// Pure timeline model for the hybrid single-ring selection ripple:
/// 1) On selection, emits a clear initial ring (plus a softer echo ring) for instant spatial lock-on.
/// 2) Then settles into a calm, slow ambient single-ring pulse with generous quiet intervals.
struct SelectedLabelRippleTimeline {
    struct Frame: Equatable {
        let scale: CGFloat
        let opacity: Double
        let lineWidth: CGFloat
    }

    static let burst1Duration: TimeInterval = 0.85
    static let burst2Start: TimeInterval = 0.98
    static let burst2Duration: TimeInterval = 0.90
    static let ambientStart: TimeInterval = 2.03
    static let ambientWaveDuration: TimeInterval = 0.90
    static let ambientCycleDuration: TimeInterval = 1.05

    static func sample(
        elapsed: TimeInterval,
        colorOpacity: Double,
        pinRadius: CGFloat
    ) -> Frame? {
        let t = max(0, elapsed)
        let clampedAlpha = min(max(colorOpacity, 0.05), 1.0)
        let widthFactor = min(max(pinRadius / 22.0, 0.85), 1.25)

        // Phase 1a: Primary crisp selection ring
        if t <= burst1Duration {
            let p = t / burst1Duration
            let easeOut = 1.0 - pow(1.0 - p, 3.0)
            let fadeIn = min(p / 0.06, 1.0)
            let fadeOut = pow(1.0 - p, 1.75)
            let peakOpacity = min(max(clampedAlpha + 0.15, 0.56), 0.82)
            return Frame(
                scale: 1.0 + 1.25 * CGFloat(easeOut),
                opacity: peakOpacity * fadeIn * fadeOut,
                lineWidth: (2.2 - 1.5 * CGFloat(easeOut)) * widthFactor
            )
        }

        // Phase 1b: Softer secondary echo ring
        if t >= burst2Start && t <= (burst2Start + burst2Duration) {
            let p = (t - burst2Start) / burst2Duration
            let easeOut = 1.0 - pow(1.0 - p, 3.0)
            let fadeIn = min(p / 0.06, 1.0)
            let fadeOut = pow(1.0 - p, 1.75)
            let peakOpacity = min(max(clampedAlpha + 0.15, 0.56), 0.82) * 0.78
            return Frame(
                scale: 1.0 + 1.15 * CGFloat(easeOut),
                opacity: peakOpacity * fadeIn * fadeOut,
                lineWidth: (1.85 - 1.2 * CGFloat(easeOut)) * widthFactor
            )
        }

        // Settle pause between initial burst and ambient breathing
        if t < ambientStart {
            return nil
        }

        // Phase 2: Slow, subtle ambient single-ring pulse with quiet rest
        let localT = (t - ambientStart).truncatingRemainder(dividingBy: ambientCycleDuration)
        guard localT <= ambientWaveDuration else {
            return nil
        }

        let p = localT / ambientWaveDuration
        let easeOut = 1.0 - pow(1.0 - p, 2.6)
        let fadeIn = min(p / 0.10, 1.0)
        let fadeOut = pow(1.0 - p, 1.65)
        let peakOpacity = min(max(clampedAlpha * 0.65, 0.30), 0.44)
        return Frame(
            scale: 1.0 + 1.05 * CGFloat(easeOut),
            opacity: peakOpacity * fadeIn * fadeOut,
            lineWidth: (1.6 - 1.0 * CGFloat(easeOut)) * widthFactor
        )
    }

    static func staticFallbackOpacity(colorOpacity: Double) -> Double {
        let clampedAlpha = min(max(colorOpacity, 0.05), 1.0)
        return min(max(clampedAlpha * 0.60, 0.34), 0.52)
    }
}

/// Isolated animated ripple ring that plays the selection lock-on bursts and then settles
/// into a static non-occluding halo so idle sessions do not keep TimelineView ticking continuously.
private struct LabelSelectionRippleView: View {
    let color: Color
    let diameter: CGFloat
    let pinRadius: CGFloat
    let colorOpacity: Double
    let replayTrigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var startDate = Date()
    @State private var isBurstActive = false

    private var shouldAnimate: Bool {
        !reduceMotion && controlActiveState != .inactive && isBurstActive
    }

    var body: some View {
        Group {
            if shouldAnimate {
                TimelineView(.animation) { context in
                    let elapsed = max(0, context.date.timeIntervalSince(startDate))
                    if let frame = SelectedLabelRippleTimeline.sample(
                        elapsed: elapsed,
                        colorOpacity: colorOpacity,
                        pinRadius: pinRadius
                    ) {
                        Circle()
                            .stroke(color.opacity(frame.opacity), lineWidth: frame.lineWidth)
                            .frame(width: diameter * frame.scale, height: diameter * frame.scale)
                    }
                }
            } else {
                // Static non-occluding detached halo once the initial burst finishes,
                // when Reduce Motion is enabled, or when the window is inactive.
                let haloDiameter = diameter + max(pinRadius * 0.45, 6.0)
                Circle()
                    .stroke(
                        color.opacity(SelectedLabelRippleTimeline.staticFallbackOpacity(colorOpacity: colorOpacity)),
                        lineWidth: 1.4
                    )
                    .frame(width: haloDiameter, height: haloDiameter)
            }
        }
        .allowsHitTesting(false)
        .task(id: replayTrigger) {
            guard !reduceMotion, controlActiveState != .inactive else {
                isBurstActive = false
                return
            }
            startDate = Date()
            isBurstActive = true
            let burstNanos = UInt64(SelectedLabelRippleTimeline.ambientStart * 1_000_000_000)
            try? await Task.sleep(nanoseconds: burstNanos)
            guard !Task.isCancelled else { return }
            isBurstActive = false
        }
    }
}

/// Shared label pin component rendered on both the main manga canvas and the Settings preview pane.
struct LabelPinView: View {
    let number: Int
    let color: Color
    let isSelected: Bool
    var isMarked: Bool = false
    /// Only enabled when Dual-File Proofread Mode is active.
    var isReviewCompleted: Bool = false
    /// Optional diff status badge shown only in Dual-File Proofread Mode.
    var reviewDiffStatus: LabelDiffStatus? = nil
    var displayRadius: CGFloat = 14.0
    var colorOpacity: Double = 0.8
    var textOpaque: Bool = false
    var selectedHighlightStyle: LabelSelectedHighlightStyle = .ripple
    var rippleReplayTrigger: Int = 0

    private var clampedRadius: CGFloat {
        max(displayRadius, 7.0)
    }

    private var diameter: CGFloat {
        clampedRadius * 2.0
    }

    private var fontSize: CGFloat {
        let ratio: CGFloat = number < 10 ? 1.15 : (number < 100 ? 0.92 : 0.74)
        return max(clampedRadius * ratio, 9.0)
    }

    private var badgeSize: CGFloat {
        max(clampedRadius * 0.65, 11.0)
    }

    private var showsClassicStroke: Bool {
        isSelected && selectedHighlightStyle == .stroke
    }

    private var showsRipple: Bool {
        isSelected && selectedHighlightStyle == .ripple
    }

    private var pinShadowOpacity: Double {
        if showsClassicStroke {
            return 0.34
        }
        return 0.2 * colorOpacity
    }

    var body: some View {
        ZStack {
            ZStack {
                // Circle with optional knockout text matching legacy CLabelSkin
                ZStack {
                    Circle()
                        .fill(color.opacity(colorOpacity))
                        .frame(width: diameter, height: diameter)

                    if !textOpaque {
                        labelNumberText
                            .foregroundStyle(.black)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()

                labelNumberText
                    .foregroundStyle(.white.opacity(textOpaque ? 1.0 : min(max(colorOpacity + 0.15, 0.25), 1.0)))
                    .shadow(color: textOpaque ? .black.opacity(0.35) : .clear, radius: 1, x: 0, y: 0.5)

                if showsClassicStroke {
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 2.5)
                        .frame(width: diameter + 3, height: diameter + 3)
                    Circle()
                        .strokeBorder(Color.black.opacity(min(colorOpacity + 0.25, 0.9)), lineWidth: 1.5)
                        .frame(width: diameter + 6, height: diameter + 6)
                } else {
                    Circle()
                        .strokeBorder(Color.black.opacity(0.28 * colorOpacity), lineWidth: 1)
                        .frame(width: diameter, height: diameter)
                }
            }
            .shadow(color: .black.opacity(pinShadowOpacity), radius: showsClassicStroke ? 4 : 2)
            .background {
                if showsRipple {
                    LabelSelectionRippleView(
                        color: color,
                        diameter: diameter,
                        pinRadius: clampedRadius,
                        colorOpacity: colorOpacity,
                        replayTrigger: rippleReplayTrigger
                    )
                }
            }

            // Top-right badge: green checkmark in active Proofread Mode, or orange bookmark dot
            if isReviewCompleted {
                Circle()
                    .fill(Color.green)
                    .frame(width: badgeSize, height: badgeSize)
                    .overlay(
                        Image(systemName: "checkmark")
                            .font(.system(size: max(badgeSize * 0.58, 7), weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 1.2)
                    )
                    .offset(x: clampedRadius * 0.72, y: -clampedRadius * 0.72)
            } else if isMarked {
                Circle()
                    .fill(Color.orange)
                    .frame(width: max(clampedRadius * 0.55, 8), height: max(clampedRadius * 0.55, 8))
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 1.2)
                    )
                    .offset(x: clampedRadius * 0.72, y: -clampedRadius * 0.72)
            }

            // Top-left bookmark dot when both completed checkmark and bookmark are active
            if isReviewCompleted && isMarked {
                Circle()
                    .fill(Color.orange)
                    .frame(width: max(clampedRadius * 0.5, 8), height: max(clampedRadius * 0.5, 8))
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 1.2)
                    )
                    .offset(x: -clampedRadius * 0.72, y: -clampedRadius * 0.72)
            }

            // Bottom-right diff indicator (only shown in Dual-File Proofread Mode for Added / Modified)
            if reviewDiffStatus == .added {
                Circle()
                    .fill(Color.teal)
                    .frame(width: max(badgeSize * 0.88, 10), height: max(badgeSize * 0.88, 10))
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: max(badgeSize * 0.52, 6.5), weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1))
                    .offset(x: clampedRadius * 0.72, y: clampedRadius * 0.72)
            } else if reviewDiffStatus == .modified {
                Circle()
                    .fill(Color.orange)
                    .frame(width: max(clampedRadius * 0.48, 8), height: max(clampedRadius * 0.48, 8))
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1))
                    .offset(x: clampedRadius * 0.72, y: clampedRadius * 0.72)
            }
        }
    }

    private var labelNumberText: some View {
        Text("\(number)")
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
    }
}
