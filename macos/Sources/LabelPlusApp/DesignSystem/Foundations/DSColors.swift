import AppKit
import SwiftUI

/// User-selectable application appearance override (D1, §2.5).
enum DSAppAppearancePreference: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .system: return L10n.t("ds.appearance.system", language: language)
        case .light: return L10n.t("ds.appearance.light", language: language)
        case .dark: return L10n.t("ds.appearance.dark", language: language)
        }
    }
}

/// Independent canvas backdrop stage style replacing legacy global themes (D1, §2.5).
enum DSCanvasStageStyle: String, Codable, CaseIterable, Identifiable {
    case `default` = "default"
    case darkroom = "darkroom"
    case warmPaper = "warm_paper"

    var id: String { rawValue }

    init(migratingLegacyTheme theme: AppUITheme) {
        switch theme {
        case .nativeStudio: self = .default
        case .darkroomFocus: self = .darkroom
        case .warmPaper: self = .warmPaper
        }
    }

    var legacyEquivalentTheme: AppUITheme {
        switch self {
        case .default: return .nativeStudio
        case .darkroom: return .darkroomFocus
        case .warmPaper: return .warmPaper
        }
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .default: return L10n.t("ds.stage.default.name", language: language)
        case .darkroom: return L10n.t("ds.stage.darkroom.name", language: language)
        case .warmPaper: return L10n.t("ds.stage.warm_paper.name", language: language)
        }
    }

    func localizedSubtitle(for language: AppLanguage) -> String {
        switch self {
        case .default: return L10n.t("ds.stage.default.desc", language: language)
        case .darkroom: return L10n.t("ds.stage.darkroom.desc", language: language)
        case .warmPaper: return L10n.t("ds.stage.warm_paper.desc", language: language)
        }
    }
}

/// Unified density preference for label list and proofread table rows (D2, §4.3).
/// Does not affect translation editor font size, reference reading font, or canvas pins.
enum DSListDensity: String, Codable, CaseIterable, Identifiable {
    case standard
    case compact

    var id: String { rawValue }

    var rowMinHeight: CGFloat {
        switch self {
        case .standard: return 30
        case .compact: return 26
        }
    }

    var rowVerticalInset: CGFloat {
        switch self {
        case .standard: return 6
        case .compact: return 4
        }
    }

    var rowFontSize: CGFloat {
        switch self {
        case .standard: return 13
        case .compact: return 12
        }
    }

    var rowFont: Font {
        switch self {
        case .standard: return DS.Typography.body
        case .compact: return DS.Typography.callout
        }
    }

    var rowItalicFont: Font {
        rowFont.italic()
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .standard: return L10n.t("ds.density.standard", language: language)
        case .compact: return L10n.t("ds.density.compact", language: language)
        }
    }
}

/// Visual layout style for the label list & proofread table across Translation, Classic Proofread,
/// and Focus Proofread modes.
enum DSLabelListStyle: String, Codable, CaseIterable, Identifiable {
    /// Modern badge layout with side-by-side two-column proofread comparison.
    case sideBySide = "side_by_side"
    /// Classic vertical stacked layout: group color dot + `01:` prefix, with proofread text directly underneath.
    case stacked = "stacked"

    var id: String { rawValue }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .sideBySide: return L10n.t("ds.label_list_style.side_by_side", language: language)
        case .stacked: return L10n.t("ds.label_list_style.stacked", language: language)
        }
    }
}

extension DS {
    /// Semantic dynamic colors aligned with Apple macOS HIG (§2.2, §2.4).
    enum Colors {
        // Text hierarchy (§2.2)
        static let textPrimary = Color.primary
        static let textSecondary = Color.secondary
        static let textTertiary = Color(nsColor: .tertiaryLabelColor)
        static let textQuaternary = Color(nsColor: .quaternaryLabelColor)

        // Separators (§2.2)
        static let panelSeparator = Color(nsColor: .separatorColor)
        static let subtleSeparator = Color(nsColor: .separatorColor).opacity(0.55)

        // Surfaces (native system colors, §2.1)
        static let panelBackground = Color(nsColor: .windowBackgroundColor)
        static let controlBackground = Color(nsColor: .controlBackgroundColor)
        static let textBackground = Color(nsColor: .textBackgroundColor)

        // Business semantic colors (§2.4)
        static let accent = Color.accentColor
        static let proofread = Color(nsColor: .systemPurple)
        static let diffAdded = Color(nsColor: .systemTeal)
        static let diffModified = Color(nsColor: .systemOrange)
        static let diffMeta = Color(nsColor: .systemIndigo)
        static let destructive = Color(nsColor: .systemRed)
        static let confirmed = Color(nsColor: .systemGreen)
        static let warning = Color(nsColor: .systemOrange)
        static let bookmark = Color(nsColor: .systemOrange)
    }

    /// Surface & backdrop resolvers honoring system color scheme, stage style, and accessibility.
    enum Surface {
        static func canvasStageNSColor(
            style: DSCanvasStageStyle,
            colorScheme: ColorScheme
        ) -> NSColor {
            let isDark = (colorScheme == .dark)
            switch style {
            case .default:
                return isDark
                    ? NSColor(srgbRed: 0.110, green: 0.118, blue: 0.133, alpha: 1.0) // #1C1E22
                    : NSColor(srgbRed: 0.902, green: 0.910, blue: 0.925, alpha: 1.0) // #E6E8EC
            case .darkroom:
                return isDark
                    ? NSColor(srgbRed: 0.075, green: 0.080, blue: 0.090, alpha: 1.0)
                    : NSColor(srgbRed: 0.196, green: 0.212, blue: 0.235, alpha: 1.0)
            case .warmPaper:
                return isDark
                    ? NSColor(srgbRed: 0.125, green: 0.120, blue: 0.112, alpha: 1.0)
                    : NSColor(srgbRed: 0.918, green: 0.900, blue: 0.868, alpha: 1.0)
            }
        }

        /// Editor background: warm tint ONLY when Warm Paper stage AND warmPaperEditorEnabled are active (§2.5).
        static func editorBackgroundNSColor(
            stageStyle: DSCanvasStageStyle,
            warmPaperEditorEnabled: Bool,
            colorScheme: ColorScheme
        ) -> NSColor {
            guard stageStyle == .warmPaper, warmPaperEditorEnabled else {
                return NSColor.textBackgroundColor
            }
            return colorScheme == .dark
                ? NSColor(srgbRed: 0.145, green: 0.138, blue: 0.128, alpha: 1.0)
                : NSColor(srgbRed: 0.988, green: 0.980, blue: 0.962, alpha: 1.0)
        }

        static func editorTextNSColor(
            stageStyle: DSCanvasStageStyle,
            warmPaperEditorEnabled: Bool,
            colorScheme: ColorScheme
        ) -> NSColor {
            guard stageStyle == .warmPaper, warmPaperEditorEnabled else {
                return NSColor.labelColor
            }
            return colorScheme == .dark
                ? NSColor(srgbRed: 0.935, green: 0.915, blue: 0.878, alpha: 1.0)
                : NSColor(srgbRed: 0.175, green: 0.155, blue: 0.135, alpha: 1.0)
        }

        static func isDarkCanvasStage(
            style: DSCanvasStageStyle,
            colorScheme: ColorScheme
        ) -> Bool {
            colorScheme == .dark || style == .darkroom
        }

        static func pageBorderColor(
            stageStyle: DSCanvasStageStyle,
            colorScheme: ColorScheme
        ) -> Color {
            if isDarkCanvasStage(style: stageStyle, colorScheme: colorScheme) {
                return Color.white.opacity(0.14)
            }
            return Color.black.opacity(0.12)
        }

        static func pageShadowOpacity(
            stageStyle: DSCanvasStageStyle,
            colorScheme: ColorScheme
        ) -> Double {
            isDarkCanvasStage(style: stageStyle, colorScheme: colorScheme) ? 0.45 : 0.14
        }
    }
}
