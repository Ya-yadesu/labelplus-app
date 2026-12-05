import LabelPlusEngine
import SwiftUI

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
    var showSelectedStroke: Bool = true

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

                if isSelected && showSelectedStroke {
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
            .shadow(color: .black.opacity(isSelected ? 0.34 : 0.2), radius: isSelected ? 4 : 2)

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
