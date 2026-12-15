import LabelPlusEngine
import SwiftUI

/// Corner frosted-glass floating HUD capsules overlaid on the edge-to-edge canvas:
/// - Top-Right: Single-click sliding WorkMode switcher (`标号 | 输入`)
/// - Bottom-Left: Zoom controls (`−`, optional slider, `+`, clickable `%`, `适窗`)
/// - Bottom-Right: Page switcher (`‹`, borderless page menu `001.jpg (6) ⌄`, `›`)
/// When idle, outer chrome and secondary buttons fade gently while both the zoom percentage
/// and current filename share the exact same crisp native frosted legibility styling.
struct CanvasCornerHUDLayer: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    let viewportWidth: CGFloat

    @Environment(\.dsAppearance) private var ds
    @Namespace private var workModeNamespace
    @State private var isHoveringModeHUD = false
    @State private var isHoveringZoomHUD = false
    @State private var isHoveringPageHUD = false

    private static let idleChromeOpacity: Double = 0.42

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    private var showsZoomSlider: Bool {
        viewportWidth >= 560
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top-Right WorkMode floating capsule
            HStack {
                Spacer(minLength: 0)
                workModeCornerCapsule
            }
            .padding(.top, DS.Spacing.md)
            .padding(.horizontal, DS.Spacing.md)

            Spacer(minLength: 0)

            // Bottom-Left Zoom + Bottom-Right Page Switcher capsules
            HStack(alignment: .bottom, spacing: DS.Spacing.md) {
                zoomCornerCapsule
                Spacer(minLength: DS.Spacing.sm)
                pageSwitcherCornerCapsule
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.bottom, DS.Spacing.md)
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
        .opacity(isHoveringModeHUD ? 1.0 : 0.50)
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
        return HStack(spacing: DS.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
            Text(title)
                .font(DS.Typography.captionMedium)
                .lineLimit(1)
        }
        .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs)
        .background {
            if isSelected {
                Capsule()
                    .fill(DS.Colors.accent.opacity(ds.isDark ? 0.24 : 0.14))
                    .matchedGeometryEffect(id: "canvasWorkModeActivePill", in: workModeNamespace)
            }
        }
    }

    // MARK: - Bottom-Left Zoom Capsule (Unified Crisp Readout Matching Filename)

    private var zoomCornerCapsule: some View {
        let isAt100 = abs(viewModel.canvasScale - 1.0) < 0.01
        let chromeOpacity = isHoveringZoomHUD ? 1.0 : Self.idleChromeOpacity

        return HStack(spacing: DS.Spacing.xs) {
            Group {
                DSIconButton(
                    systemImage: "minus",
                    accessibilityLabel: "Zoom Out",
                    size: 22,
                    iconSize: 10.5
                ) {
                    viewModel.canvasScale = max(CanvasViewportMath.minScale, viewModel.canvasScale - 0.1)
                }

                if showsZoomSlider {
                    Slider(
                        value: $viewModel.canvasScale,
                        in: CanvasViewportMath.minScale...CanvasViewportMath.maxScale
                    )
                    .controlSize(.small)
                    .frame(width: 76)
                }

                DSIconButton(
                    systemImage: "plus",
                    accessibilityLabel: "Zoom In",
                    size: 22,
                    iconSize: 10.5
                ) {
                    viewModel.canvasScale = min(CanvasViewportMath.maxScale, viewModel.canvasScale + 0.1)
                }

                DSSeparator(.vertical, weight: .subtle)
                    .frame(height: 14)
            }
            .opacity(chromeOpacity)

            // Crisp readout unified with the bottom-right filename pill (zero blurry shadow halo)
            Button {
                viewModel.canvasScale = 1.0
            } label: {
                Text("\(Int(round(viewModel.canvasScale * 100)))%")
                    .font(DS.Typography.captionMediumDigits)
                    .foregroundStyle(isAt100 && isHoveringZoomHUD ? DS.Colors.accent : DS.Colors.textPrimary)
                    .frame(minWidth: 38)
                    .padding(.horizontal, DS.Spacing.xs + 2)
                    .padding(.vertical, 3)
                    .background {
                        unifiedReadoutBacking(
                            isHovered: isHoveringZoomHUD,
                            isAccentHighlighted: isAt100 && isHoveringZoomHUD
                        )
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(settingsStore.t("canvas.reset_100_help"))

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
            .opacity(chromeOpacity)
            .help(settingsStore.t("canvas.fit_help"))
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

    // MARK: - Bottom-Right Page Switcher Capsule (Unified Crisp Readout)

    private var pageSwitcherCornerCapsule: some View {
        let hasMultiplePages = viewModel.snapshot.pages.count > 1
        let chromeOpacity = isHoveringPageHUD ? 1.0 : Self.idleChromeOpacity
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
            .opacity(chromeOpacity)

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
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .opacity(chromeOpacity)
                }
                .frame(maxWidth: viewportWidth >= 560 ? 168 : 124)
                .padding(.horizontal, DS.Spacing.xs + 2)
                .padding(.vertical, 3)
                .background {
                    unifiedReadoutBacking(isHovered: isHoveringPageHUD, isAccentHighlighted: false)
                }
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
            .opacity(chromeOpacity)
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

    // MARK: - Unified Surfaces

    /// Shared crisp frosted backing applied identically to the zoom percentage and filename
    /// readouts when idle so both stay sharply legible over pure white and pure black manga art.
    @ViewBuilder
    private func unifiedReadoutBacking(isHovered: Bool, isAccentHighlighted: Bool) -> some View {
        if isAccentHighlighted {
            Capsule()
                .fill(DS.Colors.accent.opacity(ds.isDark ? 0.22 : 0.14))
        } else if !isHovered {
            Group {
                if ds.reduceTransparency {
                    Capsule().fill(ds.elevatedBackground.opacity(0.92))
                } else {
                    Capsule().fill(.regularMaterial)
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(ds.floatingHUDBorder.opacity(0.7), lineWidth: 0.5)
            )
        } else {
            Color.clear
        }
    }

    private func idleAwareCapsuleBackground(isHovered: Bool) -> some View {
        let surfaceOpacity = isHovered ? 1.0 : Self.idleChromeOpacity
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
            color: ds.floatingHUDShadow.opacity(isHovered ? 1.0 : 0.40),
            radius: isHovered ? 12 : 6,
            x: 0,
            y: isHovered ? 4 : 2
        )
        .opacity(surfaceOpacity)
    }
}
