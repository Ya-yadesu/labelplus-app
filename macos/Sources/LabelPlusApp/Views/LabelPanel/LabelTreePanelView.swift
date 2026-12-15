import AppKit
import LabelPlusEngine
import SwiftUI

/// Right vertical split column matching legacy LabelPlusFX:
/// - Top: WorkMode button + Category dropdown + ViewMode button + TreeView (Index/Group mode)
/// - Bottom: Collapsible TitledPane header + AppKit NSTextView translation editor
struct LabelTreePanelView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @State var expandedGroups: Set<UInt32> = Set(0..<32)
    @State var hoveredLabelIndex: Int?
    @State var hoveredProofreadRowID: String?
    @AppStorage("LabelPlus.proofreadTableSplitRatio") var proofreadSplitRatio: Double = 0.45
    @State var liveProofreadSplitRatio: Double?
    @State var isHoveringSplitDivider = false
    @State var isDraggingSplitDivider = false
    @State var dragStartSplitRatio: Double?

    static let proofreadTableCoordinateSpace = "LabelPlusProofreadTableSpace"

    var palette: ThemePalette {
        settingsStore.uiTheme.palette(for: colorScheme)
    }

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        self.settingsStore = viewModel.settingsStore
    }

    var body: some View {
        VSplitView {
            treeSection
                .frame(minHeight: 80)
                .background(SplitViewAutosaveAnchor(autosaveName: "LabelPlusRightVSplit"))

            editorSection
                .frame(
                    minHeight: viewModel.isEditorExpanded ? 80 : 32,
                    maxHeight: viewModel.isEditorExpanded ? .infinity : 32
                )
        }
    }

    // MARK: - Upper Tree Section

    private var treeSection: some View {
        let p = palette
        return VStack(spacing: 0) {
            // Top bar: [WorkMode] [Category Picker] [Review 3-state button] Spacer [ViewMode]
            GeometryReader { barGeo in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            viewModel.toggleWorkMode()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: viewModel.workMode == .label ? "mappin.circle.fill" : "keyboard")
                                    .font(.system(size: 10.5))
                                Text(viewModel.workMode.localizedName(for: settingsStore.appLanguage))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                    .fill((viewModel.workMode == .label ? Color.accentColor : Color.orange).opacity(p.isDark ? 0.24 : 0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                    .strokeBorder((viewModel.workMode == .label ? Color.accentColor : Color.orange).opacity(0.45), lineWidth: 0.85)
                            )
                            .foregroundStyle(viewModel.workMode == .label ? Color.accentColor : Color.orange)
                        }
                        .buttonStyle(.plain)
                        .help(
                            settingsStore.f(
                                "panel.toggle_work_mode_help",
                                settingsStore.binding(for: .modeToggle).displayString
                            )
                        )

                        Picker(
                            "",
                            selection: Binding(
                                get: { viewModel.currentLabel?.categoryIndex ?? viewModel.activeCategoryIndex },
                                set: { viewModel.updateSelectedCategory($0) }
                            )
                        ) {
                            ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                                Text(cat.name).tag(cat.index)
                            }
                        }
                        .labelsHidden()
                        .frame(minWidth: 68, maxWidth: 140)
                        .controlSize(.small)
                        .disabled(!viewModel.capabilities.canCycleSelectedLabelCategory)
                        .help(settingsStore.t("panel.change_group_help"))

                        reviewModeControls

                        Spacer(minLength: 4)

                        if viewModel.reviewMode == .proofreadDual {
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
                                HStack(spacing: 4) {
                                    Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                        .font(.system(size: 10.5))
                                    Text(viewModel.reviewFilter.localizedName(for: settingsStore.appLanguage))
                                        .font(.system(size: 11.5, weight: isFiltered ? .semibold : .medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                        .fill(
                                            isFiltered
                                                ? Color.orange.opacity(p.isDark ? 0.24 : 0.14)
                                                : p.controlTrayFill
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                        .strokeBorder(
                                            isFiltered ? Color.orange.opacity(0.45) : p.controlTrayStroke,
                                            lineWidth: 0.75
                                        )
                                )
                                .foregroundStyle(isFiltered ? Color.orange : Color.primary.opacity(0.88))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("筛选校对列表（全部 / 仅看差异 / 未校对 / 已完成）")
                        }

                        Button {
                            viewModel.toggleViewMode()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: viewModel.viewMode == .index ? "list.number" : "folder")
                                    .font(.system(size: 10.5))
                                Text(viewModel.viewMode.localizedName(for: settingsStore.appLanguage))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                    .fill(p.controlTrayFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                    .strokeBorder(p.controlTrayStroke, lineWidth: 0.75)
                            )
                            .foregroundStyle(Color.primary.opacity(0.88))
                        }
                        .buttonStyle(.plain)
                        .help(settingsStore.t("panel.toggle_view_mode_help"))
                    }
                    .padding(.horizontal, 9)
                    .frame(minWidth: barGeo.size.width, minHeight: 36)
                }
            }
            .frame(height: 36)
            .background(p.toolbarSurface)

            if viewModel.reviewMode == .proofreadSingleHidden {
                p.horizontalHairline
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(settingsStore.t("panel.single_hidden_banner"))
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Button(settingsStore.t("panel.resume_dual_short")) {
                        viewModel.resumeDualProofreadMode()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.11))
            }

            if viewModel.reviewMode == .proofreadDual {
                p.horizontalHairline
                reviewFilterAndStatsBar
            }

            p.horizontalHairline

            // Page root header
            if let page = viewModel.currentPage {
                HStack(spacing: 6) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                    Text(page.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(settingsStore.f("panel.label_count", page.labels.filter { !$0.isDeleted }.count))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(p.controlTrayFill)
                        )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(p.subHeaderFill)

                p.horizontalHairline

                if viewModel.reviewMode == .proofreadDual {
                    proofreadDualTable(page: page, palette: p)
                } else if viewModel.viewMode == .index {
                    indexModeList(page: page, palette: p)
                } else {
                    groupModeTree(page: page, palette: p)
                }
            } else {
                Spacer()
                Text(settingsStore.t("panel.no_pages"))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Spacer()
            }
        }
        .background(p.panelBackground)
    }

    @ViewBuilder
    private var reviewModeControls: some View {
        HStack(spacing: 3) {
            switch viewModel.reviewMode {
            case .translation:
                Button {
                    viewModel.handlePrimaryReviewModeButtonTap()
                } label: {
                    Label(settingsStore.t("panel.review.btn_enter"), systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(settingsStore.t("panel.review.btn_enter_help"))

            case .proofreadDual:
                Button {
                    viewModel.handlePrimaryReviewModeButtonTap()
                } label: {
                    Label(settingsStore.t("panel.review.btn_dual"), systemImage: "checkmark.shield.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .controlSize(.small)
                .help(settingsStore.t("panel.review.btn_dual_help"))

            case .proofreadSingleHidden:
                Button {
                    viewModel.handlePrimaryReviewModeButtonTap()
                } label: {
                    Label(settingsStore.t("panel.review.btn_single"), systemImage: "eye.slash.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
                .help(settingsStore.t("panel.review.btn_single_help"))
            }

            if viewModel.reviewMode.isInProofreadSession {
                Menu {
                    if viewModel.reviewMode == .proofreadDual {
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
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.primary.opacity(0.82))
                        .frame(width: 24, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: palette.chipCornerRadius, style: .continuous)
                                .fill(palette.controlTrayFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: palette.chipCornerRadius, style: .continuous)
                                .strokeBorder(palette.controlTrayStroke, lineWidth: 0.75)
                        )
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(settingsStore.t("panel.review.menu_help"))
            }
        }
    }

    private var reviewFilterAndStatsBar: some View {
        let pageStats = viewModel.currentPageReviewStats
        let projectStats = viewModel.reviewCompletionStats
        let pageDiff = viewModel.currentPageDiff
        let pageChanges = Int((pageDiff?.modifiedCount ?? 0) + (pageDiff?.addedCount ?? 0) + (pageDiff?.deletedCount ?? 0))

        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(settingsStore.f("panel.review.page_done_stats", pageStats.completed, pageStats.total))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(pageStats.total > 0 && pageStats.completed == pageStats.total ? Color.green : Color.secondary)
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text("差异 \(pageChanges)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(pageChanges > 0 ? Color.orange : Color.secondary)
                Spacer()
                Text("总计 \(projectStats.completed)/\(projectStats.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if !viewModel.missingReferencePages.isEmpty {
                let firstMissing = viewModel.missingReferencePages[0]
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("校对稿缺失原稿 \(viewModel.missingReferencePages.count) 页（\(firstMissing.pageName)\(viewModel.missingReferencePages.count > 1 ? " 等" : "")）")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                    Spacer()
                    Button("恢复此页") {
                        viewModel.restoreMissingReferencePage(named: firstMissing.pageName)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.purple.opacity(0.06))
    }

    static func singleLinePreview(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
