import AppKit
import SwiftUI

// MARK: - DSSeparator (§2.2, §5)

struct DSSeparator: View {
    enum Axis {
        case horizontal
        case vertical
    }

    enum Weight {
        case panel
        case subtle
    }

    let axis: Axis
    let weight: Weight
    @Environment(\.dsAppearance) private var ds

    init(_ axis: Axis = .horizontal, weight: Weight = .panel) {
        self.axis = axis
        self.weight = weight
    }

    private var strokeColor: Color {
        switch weight {
        case .panel: return ds.panelSeparator
        case .subtle: return ds.subtleSeparator
        }
    }

    var body: some View {
        switch axis {
        case .horizontal:
            Rectangle()
                .fill(strokeColor)
                .frame(height: weight == .panel ? 1 : 0.75)
        case .vertical:
            Rectangle()
                .fill(strokeColor)
                .frame(width: weight == .panel ? 1 : 0.75)
        }
    }
}

// MARK: - DSIconButton (§6.1, §6.6, §7.3)

/// Frameless native-feel icon button for custom bars & floating controls.
/// Transparent at rest, soft hover fill on pointer over, crisp active tint when toggled on.
struct DSIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var helpText: String? = nil
    var isActive: Bool = false
    var activeTint: Color = DS.Colors.accent
    var size: CGFloat = 24
    var iconSize: CGFloat = 12
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false

    private var backgroundFill: Color {
        if isDisabled { return .clear }
        if isActive {
            return activeTint.opacity(ds.isDark ? 0.22 : 0.14)
        }
        if isHovered {
            return ds.hoverFill
        }
        return .clear
    }

    private var foregroundStyleColor: Color {
        if isDisabled { return DS.Colors.textQuaternary }
        if isActive { return activeTint }
        return isHovered ? DS.Colors.textPrimary : DS.Colors.textSecondary
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(foregroundStyleColor)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(backgroundFill)
                )
                .overlay {
                    if ds.increaseContrast && (isHovered || isActive) && !isDisabled {
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(isActive ? activeTint.opacity(0.6) : ds.panelSeparator, lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(isActive ? Text("1") : Text(""))
        .help(helpText ?? accessibilityLabel)
    }
}

// MARK: - DSBadge (§6.2)

/// Contrast-guaranteed number badge for label list / proofread rows.
struct DSNumberBadge: View {
    let text: String
    let categoryHex: String
    var isSelected: Bool = false
    var isDeleted: Bool = false

    @Environment(\.dsAppearance) private var ds

    var body: some View {
        if isDeleted {
            Text(text)
                .font(DS.Typography.microDigits)
                .strikethrough(true, color: DS.Colors.destructive.opacity(0.85))
                .foregroundStyle(DS.Colors.destructive)
                .frame(minWidth: DS.Metrics.badgeMinWidth, minHeight: DS.Metrics.badgeMinHeight)
                .padding(.horizontal, DS.Spacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .fill(DS.Colors.destructive.opacity(ds.isDark ? 0.22 : 0.12))
                )
        } else {
            let resolved = ds.categoryStyle(hex: categoryHex, isSelected: isSelected)
            HStack(spacing: DS.Spacing.xxs) {
                if resolved.usedNeutralFallback {
                    Circle()
                        .fill(resolved.dotColor)
                        .frame(width: 6, height: 6)
                }
                Text(text)
                    .font(DS.Typography.microDigits)
                    .foregroundStyle(resolved.foreground)
            }
            .frame(minWidth: DS.Metrics.badgeMinWidth, minHeight: DS.Metrics.badgeMinHeight)
            .padding(.horizontal, DS.Spacing.xs)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                    .fill(resolved.background)
            )
            .overlay {
                if let border = resolved.border {
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .strokeBorder(border, lineWidth: 0.75)
                }
            }
        }
    }
}

// MARK: - DSStatusIndicator (§2.4, §6.2, §7.3)

/// Non-color-only compact status pill pairing SF Symbol icon + concise label.
struct DSStatusIndicator: View {
    let title: String
    var systemImage: String? = nil
    let tint: Color

    @Environment(\.dsAppearance) private var ds

    var body: some View {
        HStack(spacing: DS.Spacing.xxs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9, weight: .semibold))
            }
            Text(title)
                .font(DS.Typography.micro)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
        .padding(.vertical, DS.Metrics.badgeVerticalInset)
        .background(
            Capsule()
                .fill(tint.opacity(ds.isDark ? 0.22 : 0.13))
        )
        .overlay {
            if ds.increaseContrast {
                Capsule()
                    .strokeBorder(tint.opacity(0.55), lineWidth: 0.75)
            }
        }
    }
}

// MARK: - DSFloatingSurface (L4 Floating HUD, §2.1, §5, §7.3)

/// L4 floating HUD material container for corner canvas capsules, hover previews, and drop overlays.
/// Automatically degrades to an opaque semantic surface when Reduce Transparency is enabled.
struct DSFloatingSurface<Content: View>: View {
    var cornerRadius: CGFloat = DS.Radius.lg
    var isCapsule: Bool = false
    @ViewBuilder let content: () -> Content

    @Environment(\.dsAppearance) private var ds

    var body: some View {
        content()
            .background {
                if isCapsule {
                    if ds.reduceTransparency {
                        Capsule().fill(ds.elevatedBackground)
                    } else {
                        Capsule().fill(.regularMaterial)
                    }
                } else {
                    if ds.reduceTransparency {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(ds.elevatedBackground)
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(.regularMaterial)
                    }
                }
            }
            .overlay {
                if isCapsule {
                    Capsule()
                        .strokeBorder(ds.floatingHUDBorder, lineWidth: 0.75)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(ds.floatingHUDBorder, lineWidth: 0.75)
                }
            }
            .shadow(color: ds.floatingHUDShadow, radius: 12, x: 0, y: 4)
    }
}

// MARK: - DSSectionHeader (§6.4)

struct DSSectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                Text(title)
                    .font(DS.Typography.sectionTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: DS.Spacing.xs)
            trailing()
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(minHeight: DS.Metrics.subBarHeight)
    }
}

// MARK: - DSSheetLayout (§4.3, §6.4)

enum DSSheetWidthTier {
    case compact
    case medium
    case wide
    case custom(CGFloat)

    var width: CGFloat {
        switch self {
        case .compact: return DS.Metrics.SheetWidth.compact
        case .medium: return DS.Metrics.SheetWidth.medium
        case .wide: return DS.Metrics.SheetWidth.wide
        case .custom(let value): return value
        }
    }
}

/// Unified macOS Sheet chrome: clean left-aligned title + subtitle, structured content area,
/// and right-aligned footer action bar.
struct DSSheetLayout<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String? = nil
    var widthTier: DSSheetWidthTier = .medium
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    @Environment(\.dsAppearance) private var ds

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(title)
                    .font(DS.Typography.sheetTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            content()

            DSSeparator(.horizontal, weight: .subtle)

            HStack(spacing: DS.Spacing.sm) {
                footer()
            }
        }
        .padding(DS.Spacing.xl)
        .frame(width: widthTier.width)
        .background(ds.panelBackground)
    }
}

// MARK: - DSCollapsibleContainer (Smooth Frame-by-Frame Sheet/Section Height Animation)

private struct DSMeasuredHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

/// Smoothly expands and collapses dynamic form sections by animating their measured natural height
/// frame-by-frame (`AnimatableModifier`), allowing macOS `.sheet` windows to resize smoothly in sync
/// without snapping or squishing child text. Honors Reduce Motion automatically.
struct DSCollapsibleContainer<Content: View>: View {
    let isExpanded: Bool
    var topSpacing: CGFloat = 0
    @ViewBuilder let content: () -> Content

    @Environment(\.dsAppearance) private var ds
    @State private var measuredHeight: CGFloat = 0

    private var animation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.22)
    }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .modifier(
                DSCollapsibleHeightModifier(
                    progress: isExpanded ? 1 : 0,
                    measuredHeight: measuredHeight,
                    topSpacing: topSpacing
                ) {
                    VStack(spacing: 0) {
                        if topSpacing > 0 {
                            Color.clear.frame(height: topSpacing)
                        }
                        content()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: DSMeasuredHeightKey.self, value: geo.size.height)
                        }
                    )
                }
            )
            .onPreferenceChange(DSMeasuredHeightKey.self) { newHeight in
                if abs(newHeight - measuredHeight) > 0.5 {
                    measuredHeight = newHeight
                }
            }
            .animation(animation, value: isExpanded)
    }
}

private struct DSCollapsibleHeightModifier<Inner: View>: AnimatableModifier {
    var progress: CGFloat
    let measuredHeight: CGFloat
    let topSpacing: CGFloat
    @ViewBuilder let inner: () -> Inner

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let clamped = min(max(progress, 0), 1)
        let effectiveHeight: CGFloat? = measuredHeight > 0
            ? measuredHeight * clamped
            : (clamped > 0 ? nil : 0)

        return ZStack(alignment: .topLeading) {
            if clamped > 0.001 || measuredHeight == 0 {
                inner()
                    .opacity(Double(clamped))
                    .allowsHitTesting(clamped > 0.5)
                    .accessibilityHidden(clamped <= 0.5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: effectiveHeight, alignment: .top)
        .clipped()
    }
}
