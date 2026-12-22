import AppKit
import LabelPlusEngine
import SwiftUI

/// Native macOS Unified Toolbar (slimmed to 1 button in translation mode, 3 in proofread mode):
/// - Translation mode: `[Enter Proofread]`
/// - Proofread mode (left to right): `[Filter]` `[Classic/Focus Presentation]` `[Proofread Menu]`
/// Right-panel toggling is unified onto the symmetric canvas right-edge grabber + shortcut (`⌥⌘S`),
/// and write-target inspection/retargeting is consolidated inside the Proofread `Menu`.
struct WorkspaceToolbarContent: ToolbarContent {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Binding var isShowingProofreadTargetsPopover: Bool

    var body: some ToolbarContent {
        // Flexible spacer anchors every toolbar control flush to the right edge.
        ToolbarItem(placement: .automatic) {
            Spacer()
        }

        // Leftmost in proofread mode: Filter (kept visible in Focus + Single-Column mode too!)
        ToolbarItem(placement: .primaryAction) {
            if WorkspaceToolbarVisibility.showsFilterMenu(for: viewModel) {
                ProofreadFilterMenuControl(viewModel: viewModel)
            }
        }

        // Middle in proofread mode: Classic <-> Focus Proofreading presentation toggle
        ToolbarItem(placement: .primaryAction) {
            if viewModel.reviewMode.isInProofreadSession {
                ProofreadPresentationToggleButton(viewModel: viewModel)
            }
        }

        // Rightmost (stable anchor): Proofread entry button (translation) or pure single Menu (proofread)
        ToolbarItem(placement: .primaryAction) {
            ProofreadModeMenuControl(
                viewModel: viewModel,
                isShowingTargetsPopover: $isShowingProofreadTargetsPopover
            )
        }
    }
}

/// Shared visibility & layout helpers for both the native Unified Toolbar and the
/// Full-Screen Floating Toolbar Capsule.
enum WorkspaceToolbarVisibility {
    @MainActor
    static func showsFilterMenu(for viewModel: WorkspaceViewModel) -> Bool {
        viewModel.reviewMode == .proofreadDual || viewModel.isFocusProofreadActive
    }
}

// MARK: - Shared Toolbar Controls (Reused by Unified Toolbar & Full-Screen Floating Capsule)

struct ProofreadFilterMenuControl: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    var isCompactCapsuleStyle: Bool = false

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        let isFiltered = viewModel.reviewFilter != .all
        Menu {
            ForEach(ReviewFilterMode.allCases) { mode in
                Button {
                    viewModel.reviewFilter = mode
                } label: {
                    if viewModel.reviewFilter == mode {
                        Label(
                            mode.localizedName(for: settingsStore.appLanguage),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(mode.localizedName(for: settingsStore.appLanguage))
                    }
                }
            }
        } label: {
            Image(
                systemName: isFiltered
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
            .font(isCompactCapsuleStyle ? .system(size: 12.5, weight: .medium) : .body)
            .foregroundStyle(isFiltered ? DS.Colors.diffModified : DS.Colors.textPrimary)
            .frame(width: isCompactCapsuleStyle ? 24 : nil, height: isCompactCapsuleStyle ? 22 : nil)
            .contentShape(Rectangle())
        }
        .modifier(CompactMenuModifier(enabled: isCompactCapsuleStyle))
        .accessibilityLabel(Text(viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage)))
        .help("\(viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage)) — \(settingsStore.t("panel.review.filter.help"))")
    }
}

struct ProofreadPresentationToggleButton: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    var isCompactCapsuleStyle: Bool = false

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        let isFocus = viewModel.isFocusProofreadActive
        Button {
            viewModel.toggleProofreadPresentation()
        } label: {
            Image(systemName: isFocus ? "viewfinder.circle.fill" : "viewfinder")
                .font(isCompactCapsuleStyle ? .system(size: 12.5, weight: .medium) : .body)
                .foregroundStyle(isFocus ? DS.Colors.proofread : DS.Colors.textPrimary)
                .frame(width: isCompactCapsuleStyle ? 24 : nil, height: isCompactCapsuleStyle ? 22 : nil)
                .contentShape(Rectangle())
        }
        .modifier(CompactButtonStyleModifier(enabled: isCompactCapsuleStyle))
        .accessibilityLabel(
            Text(
                isFocus
                    ? settingsStore.t("focus.toolbar.switch_classic")
                    : settingsStore.t("focus.toolbar.switch_focus")
            )
        )
        .help(
            isFocus
                ? settingsStore.f(
                    "focus.toolbar.switch_classic_help_fmt",
                    settingsStore.binding(for: .proofreadTogglePresentation).displayString
                )
                : settingsStore.f(
                    "focus.toolbar.switch_focus_help_fmt",
                    settingsStore.binding(for: .proofreadTogglePresentation).displayString
                )
        )
    }
}

/// Pure single-button `Menu` in proofread sessions (no split primaryAction divider) and single
/// entry `Button` in translation mode. Consolidates write targets into a bottom submenu.
struct ProofreadModeMenuControl: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Binding var isShowingTargetsPopover: Bool
    var isCompactCapsuleStyle: Bool = false

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        switch viewModel.reviewMode {
        case .translation:
            Button {
                viewModel.handlePrimaryReviewModeButtonTap()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(isCompactCapsuleStyle ? .system(size: 12, weight: .medium) : .body)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: isCompactCapsuleStyle ? 24 : nil, height: isCompactCapsuleStyle ? 22 : nil)
                    .contentShape(Rectangle())
            }
            .modifier(CompactButtonStyleModifier(enabled: isCompactCapsuleStyle))
            .accessibilityLabel(Text(settingsStore.t("panel.review.btn_enter")))
            .help(settingsStore.t("panel.review.btn_enter_help"))

        case .proofreadDual, .proofreadSingleHidden:
            let isDual = viewModel.reviewMode == .proofreadDual
            Menu {
                if isDual {
                    Button(settingsStore.t("menu.review.hide_ref")) {
                        viewModel.switchProofreadViewToSingleColumn()
                    }
                } else {
                    Button(settingsStore.t("menu.review.resume_dual")) {
                        viewModel.resumeDualProofreadMode()
                    }
                }

                Divider()

                Button(settingsStore.t("panel.review.mark_page_done")) {
                    viewModel.markCurrentPageReviewCompleted()
                }
                Button(settingsStore.t("panel.review.mark_project_done")) {
                    viewModel.markAllProjectReviewCompleted()
                }

                if viewModel.isProofreadSession {
                    Divider()

                    Menu(settingsStore.t("toolbar.targets.submenu")) {
                        Button(settingsStore.t("toolbar.targets.inspect_popover")) {
                            isShowingTargetsPopover = true
                        }

                        Divider()

                        if let projectURL = viewModel.currentFileURL {
                            Button("\(settingsStore.t("toolbar.targets.project_label")): \(projectURL.lastPathComponent)") {
                                NSWorkspace.shared.activateFileViewerSelecting([projectURL])
                            }
                        }

                        if let companionURL = viewModel.currentProofreadCompanionLPURL {
                            Button("\(settingsStore.t("toolbar.targets.companion_label")): \(companionURL.lastPathComponent)") {
                                NSWorkspace.shared.activateFileViewerSelecting([companionURL])
                            }
                        }

                        if let refURL = viewModel.referenceTranslationURL {
                            Button("\(settingsStore.t("toolbar.targets.reference_label")): \(refURL.lastPathComponent)") {
                                NSWorkspace.shared.activateFileViewerSelecting([refURL])
                            }
                        }

                        Divider()

                        Button(settingsStore.t("toolbar.targets.retarget_companion")) {
                            viewModel.presentRetargetProofreadCompanionLPPanel()
                        }
                    }
                }
            } label: {
                Image(systemName: isDual ? "checkmark.shield.fill" : "eye.slash.fill")
                    .font(isCompactCapsuleStyle ? .system(size: 12.5, weight: .medium) : .body)
                    .foregroundStyle(isDual ? DS.Colors.proofread : DS.Colors.warning)
                    .frame(width: isCompactCapsuleStyle ? 24 : nil, height: isCompactCapsuleStyle ? 22 : nil)
                    .contentShape(Rectangle())
            }
            .modifier(CompactMenuModifier(enabled: isCompactCapsuleStyle))
            .popover(isPresented: $isShowingTargetsPopover, arrowEdge: .bottom) {
                ProofreadTargetsPopoverView(viewModel: viewModel)
            }
            .accessibilityLabel(
                Text(
                    isDual
                        ? settingsStore.t("panel.review.btn_dual")
                        : settingsStore.t("panel.review.btn_single")
                )
            )
            .help(
                isDual
                    ? settingsStore.t("panel.review.btn_dual_help")
                    : settingsStore.t("panel.review.btn_single_help")
            )
        }
    }
}

private struct CompactMenuModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
        } else {
            content
        }
    }
}

private struct CompactButtonStyleModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.buttonStyle(.plain)
        } else {
            content
        }
    }
}

/// Popover letting proofread-project users inspect both write targets (`.proofread.json` and
/// companion `.txt`) plus the read-only reference baseline at any time (§2.4).
struct ProofreadTargetsPopoverView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dsAppearance) private var ds

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack(spacing: DS.Spacing.xs + 2) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.proofread)
                Text(settingsStore.t("toolbar.targets.title"))
                    .font(DS.Typography.sectionTitle)
                Spacer()
            }

            DSSeparator(.horizontal, weight: .subtle)

            if let projectURL = viewModel.currentFileURL {
                targetRow(
                    label: settingsStore.t("toolbar.targets.project_label"),
                    url: projectURL,
                    tint: DS.Colors.proofread
                )
            }

            if let companionURL = viewModel.currentProofreadCompanionLPURL {
                targetRow(
                    label: settingsStore.t("toolbar.targets.companion_label"),
                    url: companionURL,
                    tint: DS.Colors.accent
                )
            }

            if let refURL = viewModel.referenceTranslationURL {
                targetRow(
                    label: settingsStore.t("toolbar.targets.reference_label"),
                    url: refURL,
                    tint: DS.Colors.textSecondary
                )
            }

            DSSeparator(.horizontal, weight: .subtle)

            HStack {
                Spacer()
                Button(settingsStore.t("toolbar.targets.retarget_companion")) {
                    viewModel.presentRetargetProofreadCompanionLPPanel()
                }
                .controlSize(.small)
            }
        }
        .padding(DS.Spacing.lg)
        .frame(width: 380)
    }

    private func targetRow(label: String, url: URL, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
            HStack {
                Text(label)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(tint)
                Spacer()
                Button(settingsStore.t("toolbar.targets.reveal_finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .buttonStyle(.link)
                .font(DS.Typography.caption)
            }
            Text(url.lastPathComponent)
                .font(DS.Typography.bodyMedium)
                .lineLimit(1)
                .truncationMode(.middle)
            Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .font(DS.Typography.codeCaption)
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(DS.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(ds.controlSubtleFill)
        )
    }
}
