import AppKit
import LabelPlusEngine
import SwiftUI

/// Right workspace column redesigned for macOS native HIG (D2, D3, D4):
/// - Top: Category brush bar (`GroupBarView`, moved from canvas top) + conditional proofread progress strip
/// - Upper split: Label list (Index / Group mode) or Proofread Dual Table (`原译文 · 只读 | 校对稿`)
/// - Lower split: Collapsible Inspector Translation Editor (with inline clickable category selector)
/// - Bottom: Compact 24pt `StatsBarView` scoped strictly under the right column so the canvas stays edge-to-edge
struct LabelTreePanelView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var layoutState: WorkspaceLayoutState
    @ObservedObject var searchState: SearchReplaceState
    @Environment(\.dsAppearance) var ds
    @State var expandedGroups: Set<UInt32> = Set(0..<32)
    @State var hoveredLabelIndex: Int?
    @State var hoveredProofreadRowID: String?
    @AppStorage("LabelPlus.proofreadTableSplitRatio") var proofreadSplitRatio: Double = 0.45
    @State var liveProofreadSplitRatio: Double?
    @State var isHoveringSplitDivider = false
    @State var isDraggingSplitDivider = false
    @State var dragStartSplitRatio: Double?

    static let proofreadTableCoordinateSpace = "LabelPlusProofreadTableSpace"

    init(viewModel: WorkspaceViewModel, layoutState: WorkspaceLayoutState) {
        self.viewModel = viewModel
        self.settingsStore = viewModel.settingsStore
        self.layoutState = layoutState
        self.searchState = viewModel.searchState
    }

    var body: some View {
        VStack(spacing: 0) {
            AnimatedVerticalSplitView(
                isEditorExpanded: viewModel.isEditorExpanded,
                editorHeightRatio: layoutState.editorHeightRatio,
                defaultEditorHeightRatio: WorkspaceLayoutState.defaultEditorHeightRatio,
                onCommitEditorHeightRatio: { newRatio in
                    layoutState.editorHeightRatio = newRatio
                },
                topContent: {
                    treeSection
                },
                editorHeader: {
                    editorHeaderBar
                },
                editorBody: {
                    editorBodyContent
                }
            )

            if settingsStore.showStatsBar {
                DSSeparator(.horizontal, weight: .subtle)
                StatsBarView(viewModel: viewModel, hudState: viewModel.hudState)
            }
        }
        .background(ds.panelBackground)
    }

    // MARK: - Upper List / Proofread Table Section

    private var treeSection: some View {
        VStack(spacing: 0) {
            // Category brush bar (moved from canvas top to right panel top)
            GroupBarView(viewModel: viewModel)
            DSSeparator(.horizontal, weight: .subtle)

            // Single-hidden proofread reminder banner (only when user temporarily hid reference column)
            if viewModel.reviewMode == .proofreadSingleHidden {
                HStack(spacing: DS.Spacing.sm) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.Colors.warning)
                    Text(settingsStore.t("panel.single_hidden_banner"))
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: DS.Spacing.xs)
                    Button(settingsStore.t("panel.resume_dual_short")) {
                        viewModel.resumeDualProofreadMode()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.xs + 2)
                .background(DS.Colors.warning.opacity(ds.isDark ? 0.16 : 0.10))

                DSSeparator(.horizontal, weight: .subtle)
            }

            if let page = viewModel.currentPage {
                if viewModel.reviewMode == .proofreadDual {
                    proofreadDualTable(page: page)
                } else if viewModel.viewMode == .index {
                    indexModeList(page: page)
                } else {
                    groupModeTree(page: page)
                }
            } else {
                VStack(spacing: DS.Spacing.xs) {
                    Spacer()
                    Text(settingsStore.t("panel.no_pages"))
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textTertiary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ds.panelBackground)
            }

            // Proofread progress footer placed at the bottom of the list (just above the editor divider)
            // to keep the top of the panel clean and strictly two-tiered.
            if viewModel.reviewMode == .proofreadDual {
                DSSeparator(.horizontal, weight: .subtle)
                reviewStatsStrip
            }
        }
        .background(ds.panelBackground)
    }

    private var reviewStatsStrip: some View {
        let pageStats = viewModel.currentPageReviewStats
        let projectStats = viewModel.reviewCompletionStats
        let pageDiff = viewModel.currentPageDiff
        let pageChanges = Int((pageDiff?.modifiedCount ?? 0) + (pageDiff?.addedCount ?? 0) + (pageDiff?.deletedCount ?? 0))

        return VStack(spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.sm) {
                Text(settingsStore.f("panel.review.page_done_stats", pageStats.completed, pageStats.total))
                    .font(DS.Typography.captionMediumDigits)
                    .foregroundStyle(
                        pageStats.total > 0 && pageStats.completed == pageStats.total
                            ? DS.Colors.confirmed
                            : DS.Colors.textSecondary
                    )
                Text("·")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textTertiary)
                Text("差异 \(pageChanges)")
                    .font(DS.Typography.captionMediumDigits)
                    .foregroundStyle(pageChanges > 0 ? DS.Colors.diffModified : DS.Colors.textSecondary)
                Spacer(minLength: DS.Spacing.xs)
                Text("总计 \(projectStats.completed)/\(projectStats.total)")
                    .font(DS.Typography.captionDigits)
                    .foregroundStyle(DS.Colors.textSecondary)
            }

            if !viewModel.missingReferencePages.isEmpty {
                let firstMissing = viewModel.missingReferencePages[0]
                HStack(spacing: DS.Spacing.xs + 2) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.Colors.warning)
                    Text("校对稿缺失原稿 \(viewModel.missingReferencePages.count) 页（\(firstMissing.pageName)\(viewModel.missingReferencePages.count > 1 ? " 等" : "")）")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.warning)
                        .lineLimit(1)
                    Spacer(minLength: DS.Spacing.xs)
                    Button("恢复此页") {
                        viewModel.restoreMissingReferencePage(named: firstMissing.pageName)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.xs + 2)
        .background(DS.Colors.proofread.opacity(ds.isDark ? 0.10 : 0.055))
    }

    static func singleLinePreview(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
