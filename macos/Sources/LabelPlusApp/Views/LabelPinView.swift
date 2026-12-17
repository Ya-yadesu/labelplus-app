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

    /// Single lock-on pulse used by the corner-bracket focus frame:
    /// emits only Phase 1a (`0...burst1Duration`) and stops cleanly once the single burst ends.
    static func sampleOneShot(
        elapsed: TimeInterval,
        colorOpacity: Double,
        pinRadius: CGFloat
    ) -> Frame? {
        guard elapsed >= 0, elapsed <= burst1Duration else { return nil }
        return sample(elapsed: elapsed, colorOpacity: colorOpacity, pinRadius: pinRadius)
    }

    static func staticFallbackOpacity(colorOpacity: Double) -> Double {
        let clampedAlpha = min(max(colorOpacity, 0.05), 1.0)
        return min(max(clampedAlpha * 0.60, 0.34), 0.52)
    }
}

/// Camera viewfinder-style four corner brackets framing the selected pin while leaving
/// top, bottom, left, and right cardinal edges open so adjacent manga text stays unobstructed.
private struct LabelSelectionCornerBracketsShape: Shape {
    let cornerRadius: CGFloat
    let armLength: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.width * 0.25, rect.height * 0.25)
        let arm = max(armLength, r + 1.5)
        var path = Path()

        // Top-left bracket
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))

        // Top-right bracket
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(270),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))

        // Bottom-right bracket
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))

        // Bottom-left bracket
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))

        return path
    }
}

/// Non-occluding selection indicator pairing persistent camera-style corner brackets with a
/// single crisp lock-on ripple on selection change (skipped when Reduce Motion is enabled).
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

    private var bracketBoxSide: CGFloat {
        let gap = max(pinRadius * 0.24, 3.5)
        return diameter + gap * 2.0
    }

    private var bracketStrokeWidth: CGFloat {
        min(max(pinRadius * 0.13, 1.8), 2.4)
    }

    private var bracketCornerRadius: CGFloat {
        min(max(pinRadius * 0.30, 4.0), 7.0)
    }

    private var bracketArmLength: CGFloat {
        min(max(bracketBoxSide * 0.22, 5.5), 10.0)
    }

    /// Independent legibility floor so selected pins remain easy to spot even when user pin opacity is low.
    private var bracketOpacity: Double {
        let floorOpacity = controlActiveState == .inactive ? 0.50 : 0.80
        return min(max(colorOpacity, floorOpacity), 0.96)
    }

    var body: some View {
        ZStack {
            // 1. Persistent non-occluding four-corner focus brackets (open N/S/E/W)
            let brackets = LabelSelectionCornerBracketsShape(
                cornerRadius: bracketCornerRadius,
                armLength: bracketArmLength
            )
            brackets
                .stroke(
                    Color.white.opacity(controlActiveState == .inactive ? 0.55 : 0.86),
                    style: StrokeStyle(
                        lineWidth: bracketStrokeWidth + 1.5,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                .shadow(color: .black.opacity(0.42), radius: 1.5, x: 0, y: 0)
                .frame(width: bracketBoxSide, height: bracketBoxSide)

            brackets
                .stroke(
                    color.opacity(bracketOpacity),
                    style: StrokeStyle(
                        lineWidth: bracketStrokeWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                .frame(width: bracketBoxSide, height: bracketBoxSide)

            // 2. Single lock-on ripple pulse on selection/jump, then stops completely (0 idle ticks)
            if shouldAnimate {
                TimelineView(.animation) { context in
                    let elapsed = max(0, context.date.timeIntervalSince(startDate))
                    if let frame = SelectedLabelRippleTimeline.sampleOneShot(
                        elapsed: elapsed,
                        colorOpacity: colorOpacity,
                        pinRadius: pinRadius
                    ) {
                        Circle()
                            .stroke(color.opacity(frame.opacity), lineWidth: frame.lineWidth)
                            .frame(width: diameter * frame.scale, height: diameter * frame.scale)
                    }
                }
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
            let burstNanos = UInt64(SelectedLabelRippleTimeline.burst1Duration * 1_000_000_000)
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
