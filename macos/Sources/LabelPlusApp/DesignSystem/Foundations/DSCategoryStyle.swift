import AppKit
import SwiftUI

/// WCAG 2.1 contrast-aware styling resolver for user-defined category colors and status badges (§6.2).
/// Guarantees small-text readability (>= 4.5:1 target) across arbitrary user hex colors
/// (white, black, pale yellow, neon green, deep blue, accent-matching) in both light and dark modes.
extension DS {
    enum CategoryStyle {
        static let minimumTextContrastRatio: Double = 4.5
        static let increasedContrastTargetRatio: Double = 7.0

        struct RGB: Equatable {
            let r: Double
            let g: Double
            let b: Double

            var color: Color {
                Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
            }

            func color(opacity: Double) -> Color {
                Color(.sRGB, red: r, green: g, blue: b, opacity: opacity)
            }

            /// WCAG 2.1 relative luminance in linear sRGB space.
            var relativeLuminance: Double {
                func linearize(_ c: Double) -> Double {
                    c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
            }

            /// Alpha-composites `self` (with `alpha`) over opaque `backdrop`.
            func composited(alpha: Double, over backdrop: RGB) -> RGB {
                let a = min(max(alpha, 0), 1)
                return RGB(
                    r: r * a + backdrop.r * (1 - a),
                    g: g * a + backdrop.g * (1 - a),
                    b: b * a + backdrop.b * (1 - a)
                )
            }

            /// Linearly mixes toward `other` by `amount` in [0, 1].
            func mixed(with other: RGB, amount: Double) -> RGB {
                let t = min(max(amount, 0), 1)
                return RGB(
                    r: r + (other.r - r) * t,
                    g: g + (other.g - g) * t,
                    b: b + (other.b - b) * t
                )
            }

            static let pureWhite = RGB(r: 1, g: 1, b: 1)
            static let pureBlack = RGB(r: 0, g: 0, b: 0)
            static let lightPanelBackdrop = RGB(r: 0.965, g: 0.965, blue: 0.969)
            static let darkPanelBackdrop = RGB(r: 0.118, g: 0.118, blue: 0.125)
            static let lightNeutralChip = RGB(r: 0.92, g: 0.925, blue: 0.935)
            static let darkNeutralChip = RGB(r: 0.21, g: 0.215, blue: 0.23)

            init(r: Double, g: Double, b: Double) {
                self.r = min(max(r, 0), 1)
                self.g = min(max(g, 0), 1)
                self.b = min(max(b, 0), 1)
            }

            init(r: Double, g: Double, blue: Double) {
                self.init(r: r, g: g, b: blue)
            }
        }

        struct Resolved: Equatable {
            /// Original user category color for the 8pt color dot.
            let dotColor: Color
            /// Badge/chip background color.
            let background: Color
            /// Contrast-guaranteed text/icon foreground color.
            let foreground: Color
            /// Optional border when contrast or increased-contrast preference requires an edge.
            let border: Color?
            /// Effective computed WCAG 2.1 contrast ratio between `foreground` and composited `background`.
            let contrastRatio: Double
            /// True when the resolver fell back to an opaque neutral chip surface (preserving color in `dotColor`).
            let usedNeutralFallback: Bool
        }

        static func contrastRatio(between lhs: RGB, and rhs: RGB) -> Double {
            let l1 = lhs.relativeLuminance
            let l2 = rhs.relativeLuminance
            let lighter = max(l1, l2)
            let darker = min(l1, l2)
            return (lighter + 0.05) / (darker + 0.05)
        }

        static func parseHex(_ hex: String) -> RGB {
            let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\n\r"))
            var value: UInt64 = 0
            guard !cleaned.isEmpty, Scanner(string: cleaned).scanHexInt64(&value) else {
                return RGB(r: 0.0, g: 0.478, b: 1.0) // Safe system-blue fallback
            }
            if cleaned.count == 8 {
                let r = Double((value >> 24) & 0xFF) / 255.0
                let g = Double((value >> 16) & 0xFF) / 255.0
                let b = Double((value >> 8) & 0xFF) / 255.0
                return RGB(r: r, g: g, b: b)
            } else {
                let r = Double((value >> 16) & 0xFF) / 255.0
                let g = Double((value >> 8) & 0xFF) / 255.0
                let b = Double(value & 0xFF) / 255.0
                return RGB(r: r, g: g, b: b)
            }
        }

        static func rgb(from nsColor: NSColor, isDark: Bool) -> RGB {
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            var resolvedColor = nsColor
            if let appearance {
                appearance.performAsCurrentDrawingAppearance {
                    resolvedColor = nsColor.usingColorSpace(.sRGB) ?? nsColor
                }
            } else {
                resolvedColor = nsColor.usingColorSpace(.sRGB) ?? nsColor
            }
            guard let srgb = resolvedColor.usingColorSpace(.sRGB) else {
                return isDark ? .darkPanelBackdrop : .lightPanelBackdrop
            }
            return RGB(
                r: Double(srgb.redComponent),
                g: Double(srgb.greenComponent),
                b: Double(srgb.blueComponent)
            )
        }

        /// Resolves accessible badge/chip styling for a category hex color.
        /// Composites against the effective row surface (including selected row tint) before measuring contrast.
        static func resolve(
            hex: String,
            colorScheme: ColorScheme,
            isSelected: Bool,
            increaseContrast: Bool = false
        ) -> Resolved {
            let source = parseHex(hex)
            return resolve(
                rgb: source,
                colorScheme: colorScheme,
                isSelected: isSelected,
                increaseContrast: increaseContrast
            )
        }

        static func resolve(
            hex: String,
            appearance: DSAppearance,
            isSelected: Bool,
            increaseContrast: Bool? = nil
        ) -> Resolved {
            resolve(
                hex: hex,
                colorScheme: appearance.colorScheme,
                isSelected: isSelected,
                increaseContrast: increaseContrast ?? appearance.increaseContrast
            )
        }

        static func resolve(
            rgb source: RGB,
            colorScheme: ColorScheme,
            isSelected: Bool,
            increaseContrast: Bool = false
        ) -> Resolved {
            let isDark = (colorScheme == .dark)
            let targetRatio = increaseContrast ? increasedContrastTargetRatio : minimumTextContrastRatio

            // Estimate underlying row backdrop (including selection highlight tint when selected).
            let basePanel = isDark ? RGB.darkPanelBackdrop : RGB.lightPanelBackdrop
            let accentEstimate = RGB(r: 0.0, g: 0.478, b: 1.0)
            let rowBackdrop = isSelected
                ? accentEstimate.composited(alpha: isDark ? 0.24 : 0.14, over: basePanel)
                : basePanel

            if isSelected {
                // Selected badge prefers solid category fill with optimal high-contrast white/black text.
                let whiteRatio = contrastRatio(between: .pureWhite, and: source)
                let blackRatio = contrastRatio(between: .pureBlack, and: source)
                let bestBW: (RGB, Double) = whiteRatio >= blackRatio
                    ? (.pureWhite, whiteRatio)
                    : (.pureBlack, blackRatio)

                // Check if solid fill itself needs a subtle edge against the row backdrop
                let bgVsRow = contrastRatio(between: source, and: rowBackdrop)
                let needsBorder = increaseContrast || bgVsRow < 1.35

                if bestBW.1 >= targetRatio {
                    let borderColor: Color? = needsBorder
                        ? (isDark ? Color.white.opacity(0.32) : Color.black.opacity(0.24))
                        : nil
                    return Resolved(
                        dotColor: source.color,
                        background: source.color,
                        foreground: bestBW.0.color,
                        border: borderColor,
                        contrastRatio: bestBW.1,
                        usedNeutralFallback: false
                    )
                }

                // Fallback to opaque high-contrast neutral chip while keeping original color in dotColor
                let neutralBg = isDark ? RGB.darkNeutralChip : RGB.lightNeutralChip
                let neutralFg = isDark ? RGB.pureWhite : RGB.pureBlack
                let ratio = contrastRatio(between: neutralFg, and: neutralBg)
                return Resolved(
                    dotColor: source.color,
                    background: neutralBg.color,
                    foreground: neutralFg.color,
                    border: isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20),
                    contrastRatio: ratio,
                    usedNeutralFallback: true
                )
            } else {
                // Unselected badge prefers soft category tint (14% light / 22% dark).
                let tintAlpha = isDark ? 0.22 : 0.14
                let effectiveBg = source.composited(alpha: tintAlpha, over: rowBackdrop)

                // 1. Try source color directly if readable
                let rawRatio = contrastRatio(between: source, and: effectiveBg)
                if rawRatio >= targetRatio {
                    let borderColor: Color? = increaseContrast
                        ? source.color(opacity: isDark ? 0.55 : 0.45)
                        : nil
                    return Resolved(
                        dotColor: source.color,
                        background: source.color(opacity: tintAlpha),
                        foreground: source.color,
                        border: borderColor,
                        contrastRatio: rawRatio,
                        usedNeutralFallback: false
                    )
                }

                // 2. Try luminance-adjusted tinted foreground (darken in light mode, lighten in dark mode)
                let shiftTarget: RGB = isDark ? .pureWhite : .pureBlack
                for step in stride(from: 0.25, through: 0.70, by: 0.15) {
                    let adjusted = source.mixed(with: shiftTarget, amount: step)
                    let ratio = contrastRatio(between: adjusted, and: effectiveBg)
                    if ratio >= targetRatio {
                        let borderColor: Color? = increaseContrast
                            ? adjusted.color(opacity: 0.45)
                            : nil
                        return Resolved(
                            dotColor: source.color,
                            background: source.color(opacity: tintAlpha),
                            foreground: adjusted.color,
                            border: borderColor,
                            contrastRatio: ratio,
                            usedNeutralFallback: false
                        )
                    }
                }

                // 3. Try system primary ink on tinted background
                let primaryInk: RGB = isDark ? RGB(r: 0.94, g: 0.94, b: 0.96) : RGB(r: 0.10, g: 0.10, b: 0.12)
                let inkRatio = contrastRatio(between: primaryInk, and: effectiveBg)
                if inkRatio >= targetRatio {
                    let borderColor: Color? = (increaseContrast || contrastRatio(between: effectiveBg, and: rowBackdrop) < 1.15)
                        ? (isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.16))
                        : nil
                    return Resolved(
                        dotColor: source.color,
                        background: source.color(opacity: tintAlpha),
                        foreground: primaryInk.color,
                        border: borderColor,
                        contrastRatio: inkRatio,
                        usedNeutralFallback: false
                    )
                }

                // 4. Final fallback: opaque neutral chip + guaranteed B/W foreground
                let neutralBg = isDark ? RGB.darkNeutralChip : RGB.lightNeutralChip
                let neutralFg = isDark ? RGB.pureWhite : RGB.pureBlack
                let ratio = contrastRatio(between: neutralFg, and: neutralBg)
                return Resolved(
                    dotColor: source.color,
                    background: neutralBg.color,
                    foreground: neutralFg.color,
                    border: isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.18),
                    contrastRatio: ratio,
                    usedNeutralFallback: true
                )
            }
        }
    }
}
