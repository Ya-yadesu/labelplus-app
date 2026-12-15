import AppKit
import SwiftUI

/// Central namespace for LabelPlus macOS Design System tokens.
/// Pure presentation definitions with zero dependency on ViewModels, Services, or Rust Engine.
enum DS {
    // MARK: - Spacing (4pt base grid, §4.1)

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    // MARK: - Corner Radii (Continuous superellipse, §4.2)

    enum Radius {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 12
        static let pill: CGFloat = 999
    }

    // MARK: - UI Typography Scale (7 semantic roles, §3.2)

    enum Typography {
        static let display = Font.system(size: 22, weight: .semibold)
        static let sheetTitle = Font.system(size: 15, weight: .semibold)
        static let sectionTitle = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 13, weight: .regular)
        static let bodyMedium = Font.system(size: 13, weight: .medium)
        static let callout = Font.system(size: 12, weight: .regular)
        static let calloutMedium = Font.system(size: 12, weight: .medium)
        static let caption = Font.system(size: 11, weight: .regular)
        static let captionMedium = Font.system(size: 11, weight: .medium)
        static let micro = Font.system(size: 10, weight: .semibold)

        /// Tabular-digit variants for dynamic counters, indices, percentages, and timers.
        static let bodyDigits = Font.system(size: 13, weight: .regular).monospacedDigit()
        static let calloutDigits = Font.system(size: 12, weight: .medium).monospacedDigit()
        static let captionDigits = Font.system(size: 11, weight: .regular).monospacedDigit()
        static let captionMediumDigits = Font.system(size: 11, weight: .medium).monospacedDigit()
        static let microDigits = Font.system(size: 10, weight: .semibold).monospacedDigit()

        /// Monospaced variants strictly for shortcuts, file extensions, paths, and Hex codes.
        static let codeCaption = Font.system(size: 11, weight: .regular, design: .monospaced)
        static let keycap = Font.system(size: 10, weight: .medium, design: .monospaced)
    }

    // MARK: - Translation Content Typography (Independent of UI density, §3.3)

    enum ContentTypography {
        static let defaultEditorFontSize: Double = 16.0
        static let editorFontSizeRange: ClosedRange<Double> = 12.0...48.0

        static func editorLineSpacing(for fontSize: Double) -> CGFloat {
            CGFloat(round(max(12.0, fontSize) * 0.25))
        }

        static func referenceFont(editorFontSize: Double) -> Font {
            let clamped = min(max(editorFontSize, 13.0), 15.0)
            return .system(size: CGFloat(clamped), weight: .regular)
        }

        static let referenceLineSpacing: CGFloat = 3.0
        static let hoverPreviewTitle = Font.system(size: 11, weight: .semibold)
        static let hoverPreviewBody = Font.system(size: 13, weight: .regular)
        static let hoverPreviewLineSpacing: CGFloat = 3.0
    }

    // MARK: - Layout & Component Optical Metrics (§4.1, §4.3, §4.4)

    enum Metrics {
        // Main window
        static let windowDefaultWidth: CGFloat = 1240
        static let windowDefaultHeight: CGFloat = 800
        static let windowMinWidth: CGFloat = 900
        static let windowMinHeight: CGFloat = 600

        // Adaptive workspace width breakpoints (§4.4)
        static let wideWorkspaceBreakpoint: CGFloat = 1500
        static let mediumWorkspaceBreakpoint: CGFloat = 1200
        static let narrowWorkspaceBreakpoint: CGFloat = 1000

        // Columns
        static let sidebarMinWidth: CGFloat = 160
        static let sidebarIdealWidth: CGFloat = 190
        static let sidebarMaxWidth: CGFloat = 260

        static let rightPanelMinWidth: CGFloat = 260
        static let rightPanelIdealTranslationWidth: CGFloat = 360
        static let rightPanelIdealProofreadWidth: CGFloat = 480

        // Bars & headers
        static let subBarHeight: CGFloat = 32
        static let tableHeaderHeight: CGFloat = 26
        static let statusBarHeight: CGFloat = 24

        // Optical component insets (§4.1)
        static let badgeHorizontalInset: CGFloat = 6
        static let badgeVerticalInset: CGFloat = 2
        static let badgeMinWidth: CGFloat = 22
        static let badgeMinHeight: CGFloat = 18

        static let editorHorizontalInset: CGFloat = 12
        static let editorVerticalInset: CGFloat = 10
        static let editorInset = NSSize(width: 12, height: 10)

        // Sheet width tiers (§4.3)
        enum SheetWidth {
            static let compact: CGFloat = 380
            static let medium: CGFloat = 540
            static let wide: CGFloat = 720
        }

        // Left thumbnail grabber handle
        static let grabberWidth: CGFloat = 4
        static let grabberHoverWidth: CGFloat = 6
        static let grabberHeight: CGFloat = 44
        static let grabberHitWidth: CGFloat = 18
    }

    // MARK: - Motion (§7.1)

    enum Motion {
        static let fastDuration: Double = 0.12
        static let standardDuration: Double = 0.18

        static func fast(reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .easeOut(duration: fastDuration)
        }

        static func standard(reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .easeInOut(duration: standardDuration)
        }
    }
}
