import AppKit
import LabelPlusEngine
import SwiftUI

/// Native macOS Unified Toolbar with strict right-to-left positional stability:
/// From right to left:
///   1 (rightmost): Right workspace panel toggle (`sidebar.right`) — never shifts
///   2: Proofread mode entry / session menu — never shifts
///   3 (proofread dual only): Filter menu (`全部 / 仅看差异 / 未完成 / 已完成`)
///   4 (v2 proofread project only): Output targets popover (`doc.badge.gearshape`)
/// Adding/removing proofread-only controls to the LEFT guarantees existing right-anchored
/// controls never shift position or trigger unnecessary layout jumps when toggling modes.
struct WorkspaceToolbarContent: ToolbarContent {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Binding var isShowingProofreadTargetsPopover: Bool

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some ToolbarContent {
        // Flexible spacer anchors every toolbar control flush to the right edge.
        ToolbarItem(placement: .automatic) {
            Spacer()
        }

        // Right-to-left #5 (only for v2 proofread projects): Inspectable JSON + companion .txt targets
        ToolbarItem(placement: .primaryAction) {
            if viewModel.reviewMode.isInProofreadSession && viewModel.isProofreadSession {
                Button {
                    isShowingProofreadTargetsPopover.toggle()
                } label: {
                    Image(systemName: "doc.badge.gearshape")
                        .foregroundStyle(DS.Colors.proofread)
                }
                .help(settingsStore.t("toolbar.targets.help"))
                .popover(isPresented: $isShowingProofreadTargetsPopover, arrowEdge: .bottom) {
                    ProofreadTargetsPopoverView(viewModel: viewModel)
                }
            }
        }

        // Right-to-left #4 (only in proofread session): Classic <-> Focus Proofreading presentation toggle
        ToolbarItem(placement: .primaryAction) {
            if viewModel.reviewMode.isInProofreadSession {
                let isFocus = viewModel.isFocusProofreadActive
                Button {
                    viewModel.toggleProofreadPresentation()
                } label: {
                    Image(systemName: isFocus ? "viewfinder.circle.fill" : "viewfinder")
                        .foregroundStyle(isFocus ? DS.Colors.proofread : DS.Colors.textPrimary)
                }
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

        // Right-to-left #3 (only in dual proofread mode): Filter (All / Changed / Unreviewed / Completed)
        ToolbarItem(placement: .primaryAction) {
            if viewModel.reviewMode == .proofreadDual {
                proofreadFilterMenu
            }
        }

        // Right-to-left #2: Proofread entry / session toggle & menu (stable position)
        ToolbarItem(placement: .primaryAction) {
            proofreadToolbarControl
        }

        // Right-to-left #1 (rightmost): Toggle right workspace panel / Focus right drawer (stable position)
        ToolbarItem(placement: .primaryAction) {
            Button {
                layoutState.toggleRightPanel(isFocusMode: viewModel.isFocusProofreadActive)
            } label: {
                Image(systemName: "sidebar.right")
            }
            .help(
                settingsStore.f(
                    "toolbar.inspector_help_fmt",
                    settingsStore.binding(for: .toggleRightPanel).displayString
                )
            )
        }
    }

    @ViewBuilder
    private var proofreadToolbarControl: some View {
        switch viewModel.reviewMode {
        case .translation:
            Button {
                viewModel.handlePrimaryReviewModeButtonTap()
            } label: {
                Image(systemName: "doc.on.doc")
            }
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

                Button(
                    viewModel.isFocusProofreadActive
                        ? settingsStore.t("focus.toolbar.switch_classic")
                        : settingsStore.t("focus.toolbar.switch_focus")
                ) {
                    viewModel.toggleProofreadPresentation()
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
                    Button(settingsStore.t("toolbar.targets.retarget_companion")) {
                        viewModel.presentRetargetProofreadCompanionLPPanel()
                    }
                }
            } label: {
                Image(systemName: isDual ? "checkmark.shield.fill" : "eye.slash.fill")
                    .foregroundStyle(isDual ? DS.Colors.proofread : DS.Colors.warning)
            } primaryAction: {
                viewModel.handlePrimaryReviewModeButtonTap()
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

    private var proofreadFilterMenu: some View {
        let isFiltered = viewModel.reviewFilter != .all
        return Menu {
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
            .foregroundStyle(isFiltered ? DS.Colors.diffModified : DS.Colors.textPrimary)
        }
        .accessibilityLabel(Text(viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage)))
        .help("\(viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage)) — 筛选校对列表（全部 / 仅看差异 / 未完成 / 已完成）")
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
