import AppKit
import LabelPlusEngine
import SwiftUI

/// Native macOS Unified Toolbar hosting all workspace-level mode, proofread, view, search,
/// and panel visibility controls—eliminating the legacy per-column JavaFX control bars.
struct WorkspaceToolbarContent: ToolbarContent {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @Binding var isShowingProofreadTargetsPopover: Bool

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some ToolbarContent {
        // Global work mode switch: Label vs Input (native macOS Segmented Control)
        ToolbarItem(placement: .principal) {
            Picker(
                "",
                selection: Binding(
                    get: { viewModel.workMode },
                    set: { newMode in
                        if viewModel.workMode != newMode {
                            viewModel.toggleWorkMode()
                        }
                    }
                )
            ) {
                Label(
                    WorkMode.label.localizedName(for: settingsStore.appLanguage),
                    systemImage: "mappin.circle"
                )
                .tag(WorkMode.label)

                Label(
                    WorkMode.input.localizedName(for: settingsStore.appLanguage),
                    systemImage: "keyboard"
                )
                .tag(WorkMode.input)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(
                settingsStore.f(
                    "panel.toggle_work_mode_help",
                    settingsStore.binding(for: .modeToggle).displayString
                )
            )
        }

        // Trailing workspace controls: Proofread, Filter, ViewMode, Search, Right Panel toggle
        ToolbarItemGroup(placement: .primaryAction) {
            proofreadToolbarControls

            if viewModel.reviewMode == .proofreadDual {
                proofreadFilterMenu
            }

            // Index / Group view mode segmented toggle
            Picker(
                "",
                selection: Binding(
                    get: { viewModel.viewMode },
                    set: { newMode in
                        if viewModel.viewMode != newMode {
                            viewModel.toggleViewMode()
                        }
                    }
                )
            ) {
                Image(systemName: "list.number")
                    .help(ViewMode.index.localizedName(for: settingsStore.appLanguage))
                    .tag(ViewMode.index)

                Image(systemName: "folder")
                    .help(ViewMode.group.localizedName(for: settingsStore.appLanguage))
                    .tag(ViewMode.group)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 64)
            .help(settingsStore.t("panel.toggle_view_mode_help"))

            Button {
                if viewModel.searchState.isShowing {
                    viewModel.closeSearchReplaceBar()
                } else {
                    viewModel.openSearchReplaceBar()
                }
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .help(settingsStore.t("toolbar.search_help"))

            Button {
                withAnimation(.easeInOut(duration: DS.Motion.standardDuration)) {
                    layoutState.toggleRightPanel()
                }
            } label: {
                Image(systemName: "sidebar.right")
            }
            .help(settingsStore.t("toolbar.inspector_help"))
        }
    }

    @ViewBuilder
    private var proofreadToolbarControls: some View {
        switch viewModel.reviewMode {
        case .translation:
            Button {
                viewModel.handlePrimaryReviewModeButtonTap()
            } label: {
                Label(settingsStore.t("panel.review.btn_enter"), systemImage: "doc.on.doc")
            }
            .help(settingsStore.t("panel.review.btn_enter_help"))

        case .proofreadDual, .proofreadSingleHidden:
            let isDual = viewModel.reviewMode == .proofreadDual

            // Inspectable dual output targets popover (§2.4)
            if viewModel.isProofreadSession {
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
                    Button(settingsStore.t("toolbar.targets.retarget_companion")) {
                        viewModel.presentRetargetProofreadCompanionLPPanel()
                    }
                }

                if viewModel.capabilities.canExitProofreadMode {
                    Divider()
                    Button(settingsStore.t("menu.review.upgrade_v2")) {
                        viewModel.presentUpgradeLegacyDualFileToV2Panel()
                    }
                    Button(settingsStore.t("menu.review.exit"), role: .destructive) {
                        viewModel.exitProofreadMode()
                    }
                }
            } label: {
                Label(
                    isDual
                        ? settingsStore.t("panel.review.btn_dual")
                        : settingsStore.t("panel.review.btn_single"),
                    systemImage: isDual ? "checkmark.shield.fill" : "eye.slash.fill"
                )
                .foregroundStyle(isDual ? DS.Colors.proofread : DS.Colors.warning)
            } primaryAction: {
                viewModel.handlePrimaryReviewModeButtonTap()
            }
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
            Label(
                viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage),
                systemImage: isFiltered
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
            .foregroundStyle(isFiltered ? DS.Colors.diffModified : DS.Colors.textPrimary)
        }
        .help("筛选校对列表（全部 / 仅看差异 / 未完成 / 已完成）")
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
