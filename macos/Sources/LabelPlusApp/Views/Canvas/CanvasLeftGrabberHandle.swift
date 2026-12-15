import SwiftUI

/// Subtle Apple-style frosted-glass vertical grabber placed at the far-left edge of the canvas
/// when the page thumbnail sidebar is collapsed. Signals that thumbnails can be pulled out by
/// dragging rightward or clicking, while staying unobtrusive over manga artwork.
struct CanvasLeftGrabberHandle: View {
    let helpText: String
    let onExpand: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: DS.Spacing.xs) {
                // Frosted glass vertical capsule line
                Capsule()
                    .fill(capsuleFill)
                    .frame(
                        width: isHovered ? DS.Metrics.grabberHoverWidth : DS.Metrics.grabberWidth,
                        height: isHovered ? DS.Metrics.grabberHeight + 10 : DS.Metrics.grabberHeight
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                ds.isDarkCanvasStage
                                    ? Color.white.opacity(isHovered ? 0.42 : 0.22)
                                    : Color.black.opacity(isHovered ? 0.24 : 0.14),
                                lineWidth: 0.75
                            )
                    )
                    .shadow(color: ds.floatingHUDShadow.opacity(isHovered ? 0.85 : 0.45), radius: 6, x: 1, y: 0)

                if isHovered {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ds.isDarkCanvasStage ? Color.white.opacity(0.85) : DS.Colors.textPrimary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 6)
                        .background {
                            if ds.reduceTransparency {
                                Capsule().fill(ds.elevatedBackground)
                            } else {
                                Capsule().fill(.regularMaterial)
                            }
                        }
                        .overlay(
                            Capsule()
                                .strokeBorder(ds.floatingHUDBorder, lineWidth: 0.75)
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.leading, DS.Spacing.xs + 2)
            .offset(x: min(max(dragOffset * 0.35, 0), 12))
        }
        .frame(width: isHovered ? 42 : DS.Metrics.grabberHitWidth, height: DS.Metrics.grabberHeight + 36, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            onExpand()
        }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    dragOffset = value.translation.width
                }
                .onEnded { value in
                    dragOffset = 0
                    if value.translation.width >= 20 {
                        onExpand()
                    }
                }
        )
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(helpText))
        .help(helpText)
    }

    private var capsuleFill: AnyShapeStyle {
        if ds.reduceTransparency {
            return AnyShapeStyle(
                ds.isDarkCanvasStage
                    ? Color.white.opacity(isHovered ? 0.55 : 0.30)
                    : Color.black.opacity(isHovered ? 0.38 : 0.22)
            )
        }
        return AnyShapeStyle(.regularMaterial)
    }
}

/// Symmetric hover-revealed collapse handle placed at the exact same vertical-center position on
/// the inner right edge of the expanded thumbnail sidebar. Stays invisible at rest and strictly
/// inside the sidebar bounds so it never occludes the manga canvas; hovering reveals the
/// left-pointing arrow to click or drag left to collapse.
struct SidebarRightEdgeCollapseHandle: View {
    let helpText: String
    let onCollapse: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .trailing) {
            if isHovered {
                HStack(spacing: DS.Spacing.xs) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 6)
                        .background {
                            if ds.reduceTransparency {
                                Capsule().fill(ds.elevatedBackground)
                            } else {
                                Capsule().fill(.regularMaterial)
                            }
                        }
                        .overlay(
                            Capsule()
                                .strokeBorder(ds.floatingHUDBorder, lineWidth: 0.75)
                        )
                        .shadow(color: ds.floatingHUDShadow.opacity(0.75), radius: 6, x: -1, y: 0)

                    Capsule()
                        .fill(ds.reduceTransparency ? AnyShapeStyle(DS.Colors.textSecondary.opacity(0.45)) : AnyShapeStyle(.regularMaterial))
                        .frame(width: DS.Metrics.grabberHoverWidth, height: DS.Metrics.grabberHeight + 10)
                        .overlay(
                            Capsule()
                                .strokeBorder(ds.floatingHUDBorder, lineWidth: 0.75)
                        )
                }
                .padding(.trailing, DS.Spacing.xs)
                .offset(x: max(min(dragOffset * 0.35, 0), -12))
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: isHovered ? 44 : 20, height: DS.Metrics.grabberHeight + 48, alignment: .trailing)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            onCollapse()
        }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    dragOffset = value.translation.width
                }
                .onEnded { value in
                    dragOffset = 0
                    if value.translation.width <= -20 {
                        onCollapse()
                    }
                }
        )
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(helpText))
        .help(helpText)
    }
}
