import AppKit
import SwiftUI

/// Snapshot of active system & user visual preferences injected via SwiftUI `@Environment(\.dsAppearance)`.
/// Eliminates prop-drilling of `ThemePalette` while reacting immediately to macOS system appearance,
/// accessibility settings (Reduce Motion, Reduce Transparency, Increase Contrast), and window key state.
struct DSAppearance: Equatable {
    var colorScheme: ColorScheme = .light
    var stageStyle: DSCanvasStageStyle = .default
    var warmPaperEditorEnabled: Bool = false
    var listDensity: DSListDensity = .standard
    var reduceMotion: Bool = false
    var reduceTransparency: Bool = false
    var increaseContrast: Bool = false
    var isWindowKey: Bool = true

    var isDark: Bool {
        colorScheme == .dark
    }

    var isDarkCanvasStage: Bool {
        DS.Surface.isDarkCanvasStage(style: stageStyle, colorScheme: colorScheme)
    }

    // MARK: - Surfaces (§2.1)

    var panelBackground: Color {
        DS.Colors.panelBackground
    }

    var elevatedBackground: Color {
        DS.Colors.controlBackground
    }

    var textBackground: Color {
        DS.Colors.textBackground
    }

    var referenceColumnTint: Color {
        isDark ? Color.white.opacity(0.025) : Color.black.opacity(0.022)
    }

    var subHeaderFill: Color {
        isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.022)
    }

    var canvasStageNSColor: NSColor {
        DS.Surface.canvasStageNSColor(style: stageStyle, colorScheme: colorScheme)
    }

    var canvasStageColor: Color {
        Color(nsColor: canvasStageNSColor)
    }

    var editorBackgroundNSColor: NSColor {
        DS.Surface.editorBackgroundNSColor(
            stageStyle: stageStyle,
            warmPaperEditorEnabled: warmPaperEditorEnabled,
            colorScheme: colorScheme
        )
    }

    var editorTextNSColor: NSColor {
        DS.Surface.editorTextNSColor(
            stageStyle: stageStyle,
            warmPaperEditorEnabled: warmPaperEditorEnabled,
            colorScheme: colorScheme
        )
    }

    var pageBorderColor: Color {
        DS.Surface.pageBorderColor(stageStyle: stageStyle, colorScheme: colorScheme)
    }

    var pageShadowOpacity: Double {
        DS.Surface.pageShadowOpacity(stageStyle: stageStyle, colorScheme: colorScheme)
    }

    // MARK: - Interactive Fills (§2.3)

    var hoverFill: Color {
        isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045)
    }

    var pressedFill: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    var selectionFill: Color {
        if !isWindowKey {
            return Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        }
        return Color.accentColor.opacity(isDark ? 0.24 : 0.14)
    }

    var selectionBorder: Color? {
        guard increaseContrast else { return nil }
        return isWindowKey
            ? Color.accentColor.opacity(isDark ? 0.72 : 0.60)
            : Color(nsColor: .separatorColor)
    }

    var controlSubtleFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    // MARK: - Separators & Floating HUD (§2.2, §5)

    var panelSeparator: Color {
        increaseContrast
            ? (isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.24))
            : DS.Colors.panelSeparator
    }

    var subtleSeparator: Color {
        increaseContrast
            ? (isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.16))
            : DS.Colors.subtleSeparator
    }

    var floatingHUDBorder: Color {
        if increaseContrast {
            return isDark ? Color.white.opacity(0.32) : Color.black.opacity(0.24)
        }
        return isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }

    var floatingHUDShadow: Color {
        Color.black.opacity(isDark ? 0.34 : 0.18)
    }

    // MARK: - Density Shortcuts (D2, §4.3)

    var rowMinHeight: CGFloat {
        listDensity.rowMinHeight
    }

    var rowVerticalInset: CGFloat {
        listDensity.rowVerticalInset
    }

    var rowFont: Font {
        listDensity.rowFont
    }

    var rowItalicFont: Font {
        listDensity.rowItalicFont
    }

    // MARK: - Motion (§7.1)

    var fastAnimation: Animation? {
        DS.Motion.fast(reduceMotion: reduceMotion)
    }

    var standardAnimation: Animation? {
        DS.Motion.standard(reduceMotion: reduceMotion)
    }

    // MARK: - Category Style Helper (§6.2)

    func categoryStyle(hex: String, isSelected: Bool) -> DS.CategoryStyle.Resolved {
        DS.CategoryStyle.resolve(
            hex: hex,
            colorScheme: colorScheme,
            isSelected: isSelected,
            increaseContrast: increaseContrast
        )
    }
}

private struct DSAppearanceKey: EnvironmentKey {
    static let defaultValue = DSAppearance()
}

extension EnvironmentValues {
    var dsAppearance: DSAppearance {
        get { self[DSAppearanceKey.self] }
        set { self[DSAppearanceKey.self] = newValue }
    }
}

/// Bridges SwiftUI system environment values + user stage/density preferences into `\.dsAppearance`.
struct DSAppearanceProviderModifier: ViewModifier {
    let appearancePreference: DSAppAppearancePreference
    let stageStyle: DSCanvasStageStyle
    let warmPaperEditorEnabled: Bool
    let listDensity: DSListDensity

    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.controlActiveState) private var controlActiveState

    private var effectiveColorScheme: ColorScheme {
        appearancePreference.preferredColorScheme ?? systemColorScheme
    }

    private var resolvedAppearance: DSAppearance {
        DSAppearance(
            colorScheme: effectiveColorScheme,
            stageStyle: stageStyle,
            warmPaperEditorEnabled: warmPaperEditorEnabled,
            listDensity: listDensity,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            increaseContrast: colorSchemeContrast == .increased,
            isWindowKey: controlActiveState != .inactive
        )
    }

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearancePreference.preferredColorScheme)
            .environment(\.dsAppearance, resolvedAppearance)
    }
}

extension View {
    func dsAppearanceProvider(
        appearancePreference: DSAppAppearancePreference,
        stageStyle: DSCanvasStageStyle,
        warmPaperEditorEnabled: Bool,
        listDensity: DSListDensity
    ) -> some View {
        modifier(
            DSAppearanceProviderModifier(
                appearancePreference: appearancePreference,
                stageStyle: stageStyle,
                warmPaperEditorEnabled: warmPaperEditorEnabled,
                listDensity: listDensity
            )
        )
    }
}
