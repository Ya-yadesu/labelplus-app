import LabelPlusEngine
import SwiftUI

/// Corner frosted-glass floating HUD capsules overlaid on the edge-to-edge canvas (B4):
/// - Top-Right: Single-click sliding WorkMode switcher (`标号 | 输入`)
/// - Bottom-Left: Zoom controls (`−`, optional slider, `+`, clickable `%`, `适窗`)
/// - Bottom-Right: Page switcher (`‹`, borderless page menu `001.jpg (6) ⌄`, `›`)
/// Decouples material backdrop, primary readouts, secondary interactive controls, and disabled
/// states so idle HUDs stay legible (especially in Dark Mode) without obscuring the manga canvas.
struct CanvasCornerHUDLayer: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var viewportState: CanvasViewportState
    let viewportWidth: CGFloat
    var showsWorkModeCapsule: Bool = true

    @Environment(\.dsAppearance) private var ds
    @Namespace private var workModeNamespace
    @State private var isHoveringModeHUD = false
    @State private var isHoveringToolbarHUD = false
    @State private var isHoveringZoomHUD = false
    @State private var isHoveringPageHUD = false
    @State private var isShowingFullscreenTargetsPopover = false

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    private var showsZoomSlider: Bool {
        viewportWidth >= 560
    }

    // MARK: - 4-Tier Decoupled Opacity Model (B4)

    private func materialOpacity(isHovered: Bool) -> Double {
        if isHovered { return 1.0 }
        return ds.isDark ? 0.64 : 0.52
    }

    private func primaryReadoutOpacity(isHovered: Bool) -> Double {
        isHovered ? 1.0 : 0.90
    }

    private func secondaryControlOpacity(isHovered: Bool, isDisabled: Bool = false) -> Double {
        // Disabled DSIconButtons already render with `textQuaternary` (~25-28%); avoid double-dimming.
        if isDisabled { return 1.0 }
        if isHovered { return 1.0 }
        return ds.isDark ? 0.72 : 0.62
    }

    private var showsFullscreenToolbarCapsule: Bool {
        viewportState.isWindowFullScreen
    }

    private var showsClassicWorkModeCapsule: Bool {
        showsWorkModeCapsule && viewModel.currentPage != nil
    }

    private var stacksTopRightCapsulesVertically: Bool {
        showsFullscreenToolbarCapsule && showsClassicWorkModeCapsule && viewportWidth < 460
    }

    var body: some View {
        let isRawPreview = viewportState.isRawImagePreviewActive
        VStack(spacing: 0) {
            // Top-Right floating capsules: Full-Screen Toolbar Capsule + Classic WorkMode switcher
            if showsFullscreenToolbarCapsule || showsClassicWorkModeCapsule {
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 0)
                    if stacksTopRightCapsulesVertically {
                        VStack(alignment: .trailing, spacing: DS.Spacing.xs) {
                            workModeCornerCapsule
                            fullscreenToolbarCapsule
                        }
                    } else {
                        HStack(spacing: DS.Spacing.sm) {
                            if showsFullscreenToolbarCapsule {
                                fullscreenToolbarCapsule
                            }
                            if showsClassicWorkModeCapsule {
                                workModeCornerCapsule
                            }
                        }
                    }
                }
                .padding(.top, DS.Spacing.md)
                .padding(.horizontal, DS.Spacing.md)
            }

            Spacer(minLength: 0)

            // Bottom-Left Zoom + Bottom-Right Page Switcher capsules (hidden on blank startup)
            if viewModel.currentPage != nil {
                HStack(alignment: .bottom, spacing: DS.Spacing.md) {
                    zoomCornerCapsule
                    Spacer(minLength: DS.Spacing.sm)
                    pageSwitcherCornerCapsule
                }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.bottom, DS.Spacing.md)
            }
        }
        .opacity(isRawPreview ? 0.0 : 1.0)
        .allowsHitTesting(!isRawPreview)
        .animation(ds.reduceMotion ? nil : .easeOut(duration: 0.12), value: isRawPreview)
    }

    // MARK: - Top-Right Full-Screen Floating Toolbar Capsule (B4 4-Tier Idle Fade)

    private var fullscreenToolbarCapsule: some View {
        let controlOpacity = secondaryControlOpacity(isHovered: isHoveringToolbarHUD)
        let isCompact = viewportWidth < 460

        return HStack(spacing: isCompact ? DS.Spacing.xxs : DS.Spacing.xs) {
            if viewModel.snapshot.isDirty {
                Circle()
                    .fill(DS.Colors.warning)
                    .frame(width: 6, height: 6)
                    .padding(.leading, 2)
                    .opacity(primaryReadoutOpacity(isHovered: isHoveringToolbarHUD))
                    .help(settingsStore.t("toolbar.fullscreen.unsaved_help"))
                    .accessibilityLabel(Text(settingsStore.t("toolbar.fullscreen.unsaved_help")))
            }

            if WorkspaceToolbarVisibility.showsFilterMenu(for: viewModel) {
                ProofreadFilterMenuControl(
                    viewModel: viewModel,
                    isCompactCapsuleStyle: true
                )
                .opacity(viewModel.reviewFilter != .all ? primaryReadoutOpacity(isHovered: isHoveringToolbarHUD) : controlOpacity)
            }

            if viewModel.reviewMode.isInProofreadSession {
                ProofreadPresentationToggleButton(
                    viewModel: viewModel,
                    isCompactCapsuleStyle: true
                )
                .opacity(viewModel.isFocusProofreadActive ? primaryReadoutOpacity(isHovered: isHoveringToolbarHUD) : controlOpacity)
            }

            ProofreadModeMenuControl(
                viewModel: viewModel,
                isShowingTargetsPopover: $isShowingFullscreenTargetsPopover,
                isCompactCapsuleStyle: true
            )
            .opacity(viewModel.reviewMode.isInProofreadSession ? primaryReadoutOpacity(isHovered: isHoveringToolbarHUD) : controlOpacity)
        }
        .padding(.horizontal, isCompact ? DS.Spacing.xs + 2 : DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs)
        .background {
            idleAwareCapsuleBackground(isHovered: isHoveringToolbarHUD)
        }
        .fixedSize()
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHoveringToolbarHUD = hovering
            }
        }
    }

    // MARK: - Top-Right WorkMode Capsule (Single-Click Anywhere + Sliding Pill)

    private var workModeCornerCapsule: some View {
        Button {
            withAnimation(ds.reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                viewModel.toggleWorkMode()
            }
        } label: {
            HStack(spacing: DS.Spacing.xxs) {
                workModeSegment(
                    mode: .label,
                    icon: "mappin.circle.fill",
                    title: WorkMode.label.localizedName(for: settingsStore.appLanguage)
                )
                workModeSegment(
                    mode: .input,
                    icon: "keyboard",
                    title: WorkMode.input.localizedName(for: settingsStore.appLanguage)
                )
            }
            .padding(3)
            .background {
                idleAwareCapsuleBackground(isHovered: isHoveringModeHUD)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHoveringModeHUD = hovering
            }
        }
        .help(
            settingsStore.f(
                "panel.toggle_work_mode_help",
                settingsStore.binding(for: .modeToggle).displayString
            )
        )
    }

    private func workModeSegment(mode: WorkMode, icon: String, title: String) -> some View {
        let isSelected = viewModel.workMode == mode
        let contentOpacity = isSelected
            ? primaryReadoutOpacity(isHovered: isHoveringModeHUD)
            : secondaryControlOpacity(isHovered: isHoveringModeHUD)
        let activePillOpacity: Double = isHoveringModeHUD
            ? (ds.isDark ? 0.26 : 0.16)
            : (ds.isDark ? 0.20 : 0.12)

        return HStack(spacing: DS.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
            Text(title)
                .font(DS.Typography.captionMedium)
                .lineLimit(1)
        }
        .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
        .opacity(contentOpacity)
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs)
        .background {
            if isSelected {
                Capsule()
                    .fill(DS.Colors.accent.opacity(activePillOpacity))
                    .matchedGeometryEffect(id: "canvasWorkModeActivePill", in: workModeNamespace)
            }
        }
    }

    // MARK: - Bottom-Left Zoom Capsule (Decoupled Readout & Controls)

    private var zoomCornerCapsule: some View {
        let isAt100 = abs(viewportState.scale - 1.0) < 0.01
        let isAtMinScale = viewportState.scale <= CanvasViewportMath.minScale + 0.001
        let isAtMaxScale = viewportState.scale >= CanvasViewportMath.maxScale - 0.001
        let controlOpacity = secondaryControlOpacity(isHovered: isHoveringZoomHUD)

        return HStack(spacing: DS.Spacing.xs) {
            DSIconButton(
                systemImage: "minus",
                accessibilityLabel: "Zoom Out",
                size: 22,
                iconSize: 10.5,
                isDisabled: isAtMinScale
            ) {
                viewportState.scale = max(CanvasViewportMath.minScale, viewportState.scale - 0.1)
            }
            .opacity(secondaryControlOpacity(isHovered: isHoveringZoomHUD, isDisabled: isAtMinScale))

            if showsZoomSlider {
                Slider(
                    value: $viewportState.scale,
                    in: CanvasViewportMath.minScale...CanvasViewportMath.maxScale
                )
                .controlSize(.small)
                .frame(width: 76)
                .opacity(controlOpacity)
            }

            DSIconButton(
                systemImage: "plus",
                accessibilityLabel: "Zoom In",
                size: 22,
                iconSize: 10.5,
                isDisabled: isAtMaxScale
            ) {
                viewportState.scale = min(CanvasViewportMath.maxScale, viewportState.scale + 0.1)
            }
            .opacity(secondaryControlOpacity(isHovered: isHoveringZoomHUD, isDisabled: isAtMaxScale))

            DSSeparator(.vertical, weight: .subtle)
                .frame(height: 14)
                .opacity(controlOpacity)

            // Primary zoom percentage readout
            Button {
                viewportState.scale = 1.0
            } label: {
                Text("\(Int(round(viewportState.scale * 100)))%")
                    .font(DS.Typography.captionMediumDigits)
                    .foregroundStyle(isAt100 && isHoveringZoomHUD ? DS.Colors.accent : DS.Colors.textPrimary)
                    .opacity(primaryReadoutOpacity(isHovered: isHoveringZoomHUD))
                    .frame(minWidth: 38)
                    .padding(.horizontal, DS.Spacing.xs + 2)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(
                                isAt100 && isHoveringZoomHUD
                                    ? DS.Colors.accent.opacity(ds.isDark ? 0.22 : 0.14)
                                    : Color.clear
                            )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(
                settingsStore.f(
                    "canvas.reset_100_help_fmt",
                    settingsStore.binding(for: .canvasZoom100).displayString
                )
            )

            Button {
                viewModel.fitCurrentPageToWindow()
            } label: {
                Text(settingsStore.t("canvas.fit"))
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.horizontal, DS.Spacing.xs + 2)
                    .padding(.vertical, 3)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(controlOpacity)
            .help(
                settingsStore.f(
                    "canvas.fit_help_fmt",
                    settingsStore.binding(for: .canvasZoomFit).displayString
                )
            )
        }
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs)
        .background {
            idleAwareCapsuleBackground(isHovered: isHoveringZoomHUD)
        }
        .fixedSize()
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHoveringZoomHUD = hovering
            }
        }
    }

    // MARK: - Bottom-Right Page Switcher Capsule (Decoupled Readout & Controls)

    private var pageSwitcherCornerCapsule: some View {
        let hasMultiplePages = viewModel.snapshot.pages.count > 1
        let controlOpacity = secondaryControlOpacity(isHovered: isHoveringPageHUD)
        let arrowOpacity = secondaryControlOpacity(isHovered: isHoveringPageHUD, isDisabled: !hasMultiplePages)
        let currentTitle: String = {
            if let page = viewModel.currentPage {
                let count = page.labels.filter { !$0.isDeleted }.count
                return "\(page.name) (\(count))"
            }
            return settingsStore.t("canvas.no_images")
        }()

        return HStack(spacing: DS.Spacing.xs) {
            DSIconButton(
                systemImage: "chevron.left",
                accessibilityLabel: settingsStore.t("menu.tools.prev_pic"),
                helpText: settingsStore.f(
                    "canvas.prev_pic_help",
                    settingsStore.binding(for: .picPrevArrow).displayString
                ),
                size: 22,
                iconSize: 10.5,
                isDisabled: !hasMultiplePages
            ) {
                viewModel.selectPreviousPage()
            }
            .opacity(arrowOpacity)

            Menu {
                if viewModel.snapshot.pages.isEmpty {
                    Button(settingsStore.t("canvas.no_images")) {}
                        .disabled(true)
                } else {
                    ForEach(Array(viewModel.snapshot.pages.enumerated()), id: \.offset) { idx, page in
                        let count = page.labels.filter { !$0.isDeleted }.count
                        Button {
                            viewModel.selectPage(idx)
                        } label: {
                            if viewModel.selectedPageIndex == idx {
                                Label("\(page.name) (\(count))", systemImage: "checkmark")
                            } else {
                                Text("\(page.name) (\(count))")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: DS.Spacing.xs) {
                    Text(currentTitle)
                        .font(DS.Typography.captionMediumDigits)
                        .foregroundStyle(DS.Colors.textPrimary)
                        .opacity(primaryReadoutOpacity(isHovered: isHoveringPageHUD))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .opacity(controlOpacity)
                }
                .frame(maxWidth: viewportWidth >= 560 ? 168 : 124)
                .padding(.horizontal, DS.Spacing.xs + 2)
                .padding(.vertical, 3)
                .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            DSIconButton(
                systemImage: "chevron.right",
                accessibilityLabel: settingsStore.t("menu.tools.next_pic"),
                helpText: settingsStore.f(
                    "canvas.next_pic_help",
                    settingsStore.binding(for: .picNextArrow).displayString
                ),
                size: 22,
                iconSize: 10.5,
                isDisabled: !hasMultiplePages
            ) {
                viewModel.selectNextPage()
            }
            .opacity(arrowOpacity)
        }
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs)
        .background {
            idleAwareCapsuleBackground(isHovered: isHoveringPageHUD)
        }
        .fixedSize()
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHoveringPageHUD = hovering
            }
        }
    }

    // MARK: - Idle-Aware Capsule Surface

    private func idleAwareCapsuleBackground(isHovered: Bool) -> some View {
        let surfaceOpacity = materialOpacity(isHovered: isHovered)
        return Group {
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
        .shadow(
            color: ds.floatingHUDShadow.opacity(isHovered ? 1.0 : 0.45),
            radius: isHovered ? 12 : 6,
            x: 0,
            y: isHovered ? 4 : 2
        )
        .opacity(surfaceOpacity)
    }
}
