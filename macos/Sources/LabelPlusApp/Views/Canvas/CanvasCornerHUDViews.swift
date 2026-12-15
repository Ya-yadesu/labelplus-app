import LabelPlusEngine
import SwiftUI

/// Corner frosted-glass floating HUD capsules overlaid on the edge-to-edge canvas:
/// - Top-Right: WorkMode switcher (`标号 | 输入`, icon + short label)
/// - Bottom-Left: Zoom controls (`−`, optional slider, `+`, clickable `%`, `适窗`)
/// - Bottom-Right: Page switcher (`‹`, borderless page menu `001.jpg (6) ⌄`, `›`, `+`)
/// Hidden automatically on the blank startup view; only capsule bounds intercept clicks.
struct CanvasCornerHUDLayer: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    let viewportWidth: CGFloat

    @Environment(\.dsAppearance) private var ds

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    /// Show zoom slider only when canvas is wide enough so bottom corner capsules never crowd.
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

    // MARK: - Top-Right WorkMode Capsule (Icon + Short Label)

    private var workModeCornerCapsule: some View {
        DSFloatingSurface(isCapsule: true) {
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
        }
        .fixedSize()
        .help(
            settingsStore.f(
                "panel.toggle_work_mode_help",
                settingsStore.binding(for: .modeToggle).displayString
            )
        )
    }

    private func workModeSegment(mode: WorkMode, icon: String, title: String) -> some View {
        let isSelected = viewModel.workMode == mode
        return Button {
            if viewModel.workMode != mode {
                withAnimation(ds.fastAnimation) {
                    viewModel.toggleWorkMode()
                }
            }
        } label: {
            HStack(spacing: DS.Spacing.xs) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(DS.Typography.captionMedium)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.xs)
            .background(
                Capsule()
                    .fill(isSelected ? DS.Colors.accent.opacity(ds.isDark ? 0.24 : 0.14) : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom-Left Zoom Capsule

    private var zoomCornerCapsule: some View {
        let isAt100 = abs(viewModel.canvasScale - 1.0) < 0.01
        return DSFloatingSurface(isCapsule: true) {
            HStack(spacing: DS.Spacing.xs) {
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

                Button {
                    viewModel.canvasScale = 1.0
                } label: {
                    Text("\(Int(round(viewModel.canvasScale * 100)))%")
                        .font(DS.Typography.captionMediumDigits)
                        .foregroundStyle(isAt100 ? DS.Colors.accent : DS.Colors.textPrimary)
                        .frame(minWidth: 36)
                        .padding(.horizontal, DS.Spacing.xs)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(isAt100 ? DS.Colors.accent.opacity(ds.isDark ? 0.20 : 0.12) : Color.clear)
                        )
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
                .help(settingsStore.t("canvas.fit_help"))
            }
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.xs)
        }
        .fixedSize()
    }

    // MARK: - Bottom-Right Page Switcher Capsule (Borderless Native Menu, zero nested bezel)

    private var pageSwitcherCornerCapsule: some View {
        let missingCount = viewModel.missingPageCountOnDisk
        let caps = viewModel.capabilities
        let hasMultiplePages = viewModel.snapshot.pages.count > 1
        let currentTitle: String = {
            if let page = viewModel.currentPage {
                let count = page.labels.filter { !$0.isDeleted }.count
                return "\(page.name) (\(count))"
            }
            return settingsStore.t("canvas.no_images")
        }()

        return DSFloatingSurface(isCapsule: true) {
            HStack(spacing: DS.Spacing.xs) {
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
                    }
                    .frame(maxWidth: viewportWidth >= 560 ? 156 : 116)
                    .padding(.horizontal, DS.Spacing.xs + 2)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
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

                DSSeparator(.vertical, weight: .subtle)
                    .frame(height: 14)

                Menu {
                    Button {
                        viewModel.presentEditProjectPicturesPanel()
                    } label: {
                        Label(settingsStore.t("canvas.menu.manage_pics"), systemImage: "photo.stack")
                    }
                    .disabled(!caps.canEditProjectPictures)

                    Button {
                        viewModel.addExternalPicturesPanel()
                    } label: {
                        Label(settingsStore.t("canvas.menu.add_external"), systemImage: "photo.badge.plus")
                    }
                    .disabled(!caps.canAddExternalPictures)

                    Divider()

                    Button {
                        viewModel.presentPictureRemapSheet()
                    } label: {
                        Label(
                            missingCount > 0
                                ? settingsStore.f("canvas.menu.remap_missing", missingCount)
                                : settingsStore.t("canvas.menu.remap_all"),
                            systemImage: "wand.and.stars"
                        )
                    }
                    .disabled(!caps.canRemapPictures)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!caps.canEditProjectPictures && !caps.canAddExternalPictures && !caps.canRemapPictures)
                .help(settingsStore.t("canvas.menu.plus_help"))
            }
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.xs)
        }
        .fixedSize()
    }
}
