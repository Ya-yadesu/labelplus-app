import AppKit
import SwiftUI

/// Selectable visual themes for LabelPlus macOS. All themes keep identical control positions
/// and shortcuts while transforming surfaces, elevation, contrast, and typography rhythm.
enum AppUITheme: String, Codable, CaseIterable, Identifiable {
    case nativeStudio = "native_studio"
    case darkroomFocus = "darkroom_focus"
    case warmPaper = "warm_paper"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .nativeStudio: return L10n.t("theme.native_studio.name", language: language)
        case .darkroomFocus: return L10n.t("theme.darkroom_focus.name", language: language)
        case .warmPaper: return L10n.t("theme.warm_paper.name", language: language)
        }
    }

    func localizedSubtitle(for language: AppLanguage) -> String {
        switch self {
        case .nativeStudio: return L10n.t("theme.native_studio.desc", language: language)
        case .darkroomFocus: return L10n.t("theme.darkroom_focus.desc", language: language)
        case .warmPaper: return L10n.t("theme.warm_paper.desc", language: language)
        }
    }

    func palette(for colorScheme: ColorScheme) -> ThemePalette {
        let isDark = (colorScheme == .dark)
        switch self {
        case .nativeStudio:
            return ThemePalette(
                theme: self,
                isDark: isDark,
                usesTranslucentBars: true,
                toolbarFill: isDark ? Color(white: 0.145) : Color(white: 0.965),
                subHeaderFill: isDark ? Color.white.opacity(0.035) : Color.black.opacity(0.025),
                panelBackground: isDark ? Color(red: 0.115, green: 0.12, blue: 0.13) : Color(red: 0.975, green: 0.978, blue: 0.985),
                cardBackground: isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.88),
                cardHoverBackground: isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.045),
                controlTrayFill: isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045),
                controlTrayStroke: isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                hairline: isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08),
                rowHoverFill: isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.04),
                rowSelectedFill: Color.accentColor.opacity(isDark ? 0.24 : 0.13),
                rowSelectedStroke: Color.accentColor.opacity(isDark ? 0.45 : 0.30),
                pageBorderColor: isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.12),
                pageShadowOpacity: isDark ? 0.42 : 0.16,
                canvasStageNSColor: isDark
                    ? NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.135, alpha: 1)
                    : NSColor(calibratedRed: 0.905, green: 0.918, blue: 0.935, alpha: 1),
                editorBackgroundNSColor: isDark
                    ? NSColor(calibratedRed: 0.12, green: 0.125, blue: 0.135, alpha: 1)
                    : NSColor.white,
                editorTextNSColor: NSColor.labelColor,
                chipCornerRadius: 999,
                rowCornerRadius: 7,
                cardCornerRadius: 10,
                controlTrayCornerRadius: 8,
                rowVerticalPadding: 5,
                editorInset: NSSize(width: 10, height: 10),
                editorLineSpacing: 3.0
            )

        case .darkroomFocus:
            return ThemePalette(
                theme: self,
                isDark: isDark,
                usesTranslucentBars: false,
                toolbarFill: isDark ? Color(red: 0.105, green: 0.11, blue: 0.12) : Color(red: 0.935, green: 0.94, blue: 0.95),
                subHeaderFill: isDark ? Color(red: 0.13, green: 0.135, blue: 0.15) : Color(red: 0.905, green: 0.912, blue: 0.925),
                panelBackground: isDark ? Color(red: 0.09, green: 0.095, blue: 0.105) : Color(red: 0.955, green: 0.958, blue: 0.965),
                cardBackground: isDark ? Color(red: 0.14, green: 0.145, blue: 0.16) : Color.white,
                cardHoverBackground: isDark ? Color(red: 0.18, green: 0.19, blue: 0.21) : Color(red: 0.92, green: 0.93, blue: 0.95),
                controlTrayFill: isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.05),
                controlTrayStroke: isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.11),
                hairline: isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.11),
                rowHoverFill: isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045),
                rowSelectedFill: Color.accentColor.opacity(isDark ? 0.26 : 0.14),
                rowSelectedStroke: Color.accentColor.opacity(isDark ? 0.55 : 0.40),
                pageBorderColor: Color.white.opacity(isDark ? 0.12 : 0.22),
                pageShadowOpacity: isDark ? 0.55 : 0.36,
                // Signature darkroom canvas stage: calm charcoal even in Light Mode so manga pages pop like a light table.
                canvasStageNSColor: isDark
                    ? NSColor(calibratedRed: 0.075, green: 0.08, blue: 0.09, alpha: 1)
                    : NSColor(calibratedRed: 0.20, green: 0.215, blue: 0.24, alpha: 1),
                editorBackgroundNSColor: isDark
                    ? NSColor(calibratedRed: 0.105, green: 0.11, blue: 0.12, alpha: 1)
                    : NSColor(calibratedRed: 0.985, green: 0.987, blue: 0.992, alpha: 1),
                editorTextNSColor: NSColor.labelColor,
                chipCornerRadius: 6,
                rowCornerRadius: 5,
                cardCornerRadius: 7,
                controlTrayCornerRadius: 6,
                rowVerticalPadding: 4,
                editorInset: NSSize(width: 9, height: 9),
                editorLineSpacing: 2.5
            )

        case .warmPaper:
            return ThemePalette(
                theme: self,
                isDark: isDark,
                usesTranslucentBars: false,
                toolbarFill: isDark ? Color(red: 0.15, green: 0.142, blue: 0.132) : Color(red: 0.953, green: 0.937, blue: 0.908),
                subHeaderFill: isDark ? Color(red: 0.175, green: 0.165, blue: 0.153) : Color(red: 0.935, green: 0.916, blue: 0.882),
                panelBackground: isDark ? Color(red: 0.132, green: 0.126, blue: 0.118) : Color(red: 0.976, green: 0.965, blue: 0.944),
                cardBackground: isDark ? Color(red: 0.18, green: 0.17, blue: 0.158) : Color(red: 0.995, green: 0.990, blue: 0.978),
                cardHoverBackground: isDark ? Color(red: 0.22, green: 0.208, blue: 0.192) : Color(red: 0.945, green: 0.928, blue: 0.896),
                controlTrayFill: isDark ? Color(red: 0.21, green: 0.198, blue: 0.184) : Color(red: 0.915, green: 0.895, blue: 0.860),
                controlTrayStroke: isDark ? Color.white.opacity(0.09) : Color(red: 0.45, green: 0.38, blue: 0.30).opacity(0.16),
                hairline: isDark ? Color(red: 0.85, green: 0.78, blue: 0.68).opacity(0.12) : Color(red: 0.45, green: 0.38, blue: 0.30).opacity(0.13),
                rowHoverFill: isDark ? Color(red: 0.95, green: 0.88, blue: 0.78).opacity(0.07) : Color(red: 0.50, green: 0.40, blue: 0.28).opacity(0.06),
                rowSelectedFill: isDark
                    ? Color(red: 0.85, green: 0.62, blue: 0.36).opacity(0.22)
                    : Color(red: 0.76, green: 0.50, blue: 0.24).opacity(0.14),
                rowSelectedStroke: isDark
                    ? Color(red: 0.88, green: 0.66, blue: 0.40).opacity(0.42)
                    : Color(red: 0.76, green: 0.50, blue: 0.24).opacity(0.32),
                pageBorderColor: isDark ? Color(red: 0.9, green: 0.84, blue: 0.75).opacity(0.14) : Color(red: 0.45, green: 0.38, blue: 0.30).opacity(0.18),
                pageShadowOpacity: isDark ? 0.44 : 0.15,
                canvasStageNSColor: isDark
                    ? NSColor(calibratedRed: 0.115, green: 0.110, blue: 0.102, alpha: 1)
                    : NSColor(calibratedRed: 0.915, green: 0.896, blue: 0.862, alpha: 1),
                editorBackgroundNSColor: isDark
                    ? NSColor(calibratedRed: 0.142, green: 0.135, blue: 0.126, alpha: 1)
                    : NSColor(calibratedRed: 0.992, green: 0.986, blue: 0.972, alpha: 1),
                editorTextNSColor: isDark
                    ? NSColor(calibratedRed: 0.93, green: 0.91, blue: 0.87, alpha: 1)
                    : NSColor(calibratedRed: 0.18, green: 0.16, blue: 0.14, alpha: 1),
                chipCornerRadius: 10,
                rowCornerRadius: 9,
                cardCornerRadius: 12,
                controlTrayCornerRadius: 10,
                rowVerticalPadding: 6,
                editorInset: NSSize(width: 12, height: 12),
                editorLineSpacing: 4.0
            )
        }
    }
}

struct ThemePalette {
    let theme: AppUITheme
    let isDark: Bool
    let usesTranslucentBars: Bool

    let toolbarFill: Color
    let subHeaderFill: Color
    let panelBackground: Color
    let cardBackground: Color
    let cardHoverBackground: Color
    let controlTrayFill: Color
    let controlTrayStroke: Color
    let hairline: Color
    let rowHoverFill: Color
    let rowSelectedFill: Color
    let rowSelectedStroke: Color
    let pageBorderColor: Color
    let pageShadowOpacity: Double

    let canvasStageNSColor: NSColor
    let editorBackgroundNSColor: NSColor
    let editorTextNSColor: NSColor

    let chipCornerRadius: CGFloat
    let rowCornerRadius: CGFloat
    let cardCornerRadius: CGFloat
    let controlTrayCornerRadius: CGFloat
    let rowVerticalPadding: CGFloat
    let editorInset: NSSize
    let editorLineSpacing: CGFloat

    /// Subtle horizontal hairline divider replacing heavy system `Divider()` seams.
    @ViewBuilder
    var horizontalHairline: some View {
        Rectangle()
            .fill(hairline)
            .frame(height: 1)
    }

    /// Toolbar surface supporting frosted material on Native Studio and crisp tinted fills on Darkroom / Warm Paper.
    @ViewBuilder
    var toolbarSurface: some View {
        if usesTranslucentBars {
            Rectangle().fill(.bar)
        } else {
            toolbarFill
        }
    }
}

/// Reusable subtle pill/tray container to visually group adjacent controls without changing their layout order.
struct ThemeControlTray<Content: View>: View {
    let palette: ThemePalette
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 4) {
            content()
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: palette.controlTrayCornerRadius, style: .continuous)
                .fill(palette.controlTrayFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.controlTrayCornerRadius, style: .continuous)
                .strokeBorder(palette.controlTrayStroke, lineWidth: 0.75)
        )
    }
}

/// Consistent modern sheet header with tinted rounded icon badge + title + subtitle.
struct ThemeSheetHeader: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(0.14))
                    .frame(width: 38, height: 38)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(tint.opacity(0.26), lineWidth: 0.8)
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 8 {
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
        } else {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b)
        }
    }

    func toHexString() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.red
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "%02X%02X%02X", r, g, b)
    }
}
