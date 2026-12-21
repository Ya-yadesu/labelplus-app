import AppKit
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
        .frame(width: isHovered ? 42 : max(DS.Metrics.grabberHitWidth, 24), height: DS.Metrics.grabberHeight + 48, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering != isHovered {
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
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

/// Hover-revealed collapse handle placed along the far-left edge of the canvas when the
/// thumbnail sidebar is expanded. Invisible at rest so it never occludes manga art, and placed
/// inside the canvas edge so it never conflicts with the thumbnail sidebar's scrollbar.
struct CanvasLeftCollapseHandle: View {
    let helpText: String
    let onCollapse: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .leading) {
            if isHovered {
                HStack(spacing: DS.Spacing.xs) {
                    Capsule()
                        .fill(ds.reduceTransparency ? AnyShapeStyle(DS.Colors.textSecondary.opacity(0.45)) : AnyShapeStyle(.regularMaterial))
                        .frame(width: DS.Metrics.grabberHoverWidth, height: DS.Metrics.grabberHeight + 10)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    ds.isDarkCanvasStage ? Color.white.opacity(0.42) : Color.black.opacity(0.24),
                                    lineWidth: 0.75
                                )
                        )
                        .shadow(color: ds.floatingHUDShadow.opacity(0.85), radius: 6, x: 1, y: 0)

                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ds.isDarkCanvasStage ? Color.white.opacity(0.88) : DS.Colors.textPrimary)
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
                        .shadow(color: ds.floatingHUDShadow.opacity(0.75), radius: 6, x: 1, y: 0)
                }
                .padding(.leading, DS.Spacing.xs + 2)
                .offset(x: max(min(dragOffset * 0.35, 0), -12))
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: isHovered ? 44 : 20, height: DS.Metrics.grabberHeight + 48, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering != isHovered {
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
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

/// Symmetric Apple-style frosted-glass vertical grabber placed at the far-right edge of the canvas
/// in Focus Proofreading Mode when the right overlay drawer is collapsed.
struct CanvasRightGrabberHandle: View {
    let helpText: String
    let onExpand: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: DS.Spacing.xs) {
                if isHovered {
                    Image(systemName: "chevron.left")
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
                    .shadow(color: ds.floatingHUDShadow.opacity(isHovered ? 0.85 : 0.45), radius: 6, x: -1, y: 0)
            }
            .padding(.trailing, DS.Spacing.xs + 2)
            .offset(x: max(min(dragOffset * 0.35, 0), -12))
        }
        .frame(width: isHovered ? 42 : max(DS.Metrics.grabberHitWidth, 24), height: DS.Metrics.grabberHeight + 48, alignment: .trailing)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering != isHovered {
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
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
                    if value.translation.width <= -20 {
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

/// Hover-revealed collapse handle placed along the outer-left seam of the open right overlay drawer
/// in Focus Proofreading Mode. Exact mirror of `CanvasLeftCollapseHandle`: invisible at rest so it
/// never occludes manga art or overlaps drawer scrollbars; hover reveals a frosted pill + chevron.right.
struct CanvasRightCollapseHandle: View {
    let helpText: String
    let onCollapse: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered: Bool = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .trailing) {
            if isHovered {
                HStack(spacing: DS.Spacing.xs) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ds.isDarkCanvasStage ? Color.white.opacity(0.88) : DS.Colors.textPrimary)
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
                                .strokeBorder(
                                    ds.isDarkCanvasStage ? Color.white.opacity(0.42) : Color.black.opacity(0.24),
                                    lineWidth: 0.75
                                )
                        )
                        .shadow(color: ds.floatingHUDShadow.opacity(0.85), radius: 6, x: -1, y: 0)
                }
                .padding(.trailing, DS.Spacing.xs + 2)
                .offset(x: min(max(dragOffset * 0.35, 0), 12))
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: isHovered ? 46 : 24, height: DS.Metrics.grabberHeight + 48, alignment: .trailing)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering != isHovered {
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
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
                    if value.translation.width >= 20 {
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
