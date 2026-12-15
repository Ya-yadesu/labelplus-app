import LabelPlusEngine
import SwiftUI

/// Bottom-left and bottom-right floating frosted-glass corner capsules overlaid on the edge-to-edge canvas.
/// Automatically hidden on the blank startup view; only the two capsule regions accept pointer hits.
struct CanvasCornerHUDLayer: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    let viewportWidth: CGFloat

    @Environment(\.dsAppearance) private var ds

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    /// Hide slider in very narrow canvases so the two corner pills never collide.
    private var showsZoomSlider: Bool {
        viewportWidth >= 500
    }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: DS.Spacing.sm) {
                zoomCornerCapsule
                Spacer(minLength: DS.Spacing.sm)
                pageSwitcherCornerCapsule
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.bottom, DS.Spacing.md)
        }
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
                    .frame(width: 92)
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

                // Merged percentage readout + click-to-reset 100% button
                Button {
                    viewModel.canvasScale = 1.0
                } label: {
                    Text("\(Int(round(viewModel.canvasScale * 100)))%")
                        .font(DS.Typography.captionMediumDigits)
                        .foregroundStyle(isAt100 ? DS.Colors.accent : DS.Colors.textPrimary)
                        .frame(minWidth: 38)
                        .padding(.horizontal, DS.Spacing.xs)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(isAt100 ? DS.Colors.accent.opacity(ds.isDark ? 0.20 : 0.12) : Color.clear)
                        )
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
                }
                .buttonStyle(.plain)
                .help(settingsStore.t("canvas.fit_help"))
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs)
        }
    }

    // MARK: - Bottom-Right Page Switcher Capsule

    private var pageSwitcherCornerCapsule: some View {
        let missingCount = viewModel.missingPageCountOnDisk
        let caps = viewModel.capabilities
        let hasMultiplePages = viewModel.snapshot.pages.count > 1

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

                Picker(
                    "",
                    selection: Binding(
                        get: { viewModel.selectedPageIndex ?? -1 },
                        set: { idx in
                            if idx >= 0 && idx < viewModel.snapshot.pages.count {
                                viewModel.selectPage(idx)
                            }
                        }
                    )
                ) {
                    if viewModel.snapshot.pages.isEmpty {
                        Text(settingsStore.t("canvas.no_images")).tag(-1)
                    } else {
                        ForEach(Array(viewModel.snapshot.pages.enumerated()), id: \.offset) { idx, page in
                            Text("\(page.name) (\(page.labels.filter { !$0.isDeleted }.count))").tag(idx)
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(minWidth: 110, maxWidth: viewportWidth >= 560 ? 170 : 130)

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
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!caps.canEditProjectPictures && !caps.canAddExternalPictures && !caps.canRemapPictures)
                .help(settingsStore.t("canvas.menu.plus_help"))
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs)
        }
    }
}
