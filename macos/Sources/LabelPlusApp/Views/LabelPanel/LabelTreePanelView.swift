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
    let showsEditorSection: Bool
    @Environment(\.dsAppearance) var ds
    enum FocusRightPanelTab: Hashable {
        case labels
        case searchMatches
    }

    struct LabelScrollSelectionKey: Equatable {
        let pageIndex: Int?
        let labelIndex: Int?
    }

    var labelScrollSelectionKey: LabelScrollSelectionKey {
        LabelScrollSelectionKey(
            pageIndex: viewModel.selectedPageIndex,
            labelIndex: viewModel.selectedLabelIndex
        )
    }

    var shouldFocusEditorOnRowTap: Bool {
        viewModel.isFocusProofreadActive || viewModel.workMode == .input
    }

    @State var expandedGroups: Set<UInt32> = Set(0..<32)
    @State var collapsedStackedPages: Set<String> = []
    @State var focusRightPanelTab: FocusRightPanelTab = .labels
    @AppStorage("LabelPlus.proofreadTableSplitRatio") var proofreadSplitRatio: Double = 0.45
    @State var liveProofreadSplitRatio: Double?
    @State var isHoveringSplitDivider = false
    @State var isDraggingSplitDivider = false
    @State var dragStartSplitRatio: Double?

    static let proofreadTableCoordinateSpace = "LabelPlusProofreadTableSpace"

    init(
        viewModel: WorkspaceViewModel,
        layoutState: WorkspaceLayoutState,
        showsEditorSection: Bool = true
    ) {
        self.viewModel = viewModel
        self.settingsStore = viewModel.settingsStore
        self.layoutState = layoutState
        self.searchState = viewModel.searchState
        self.showsEditorSection = showsEditorSection
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsEditorSection {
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
            } else {
                // Focus Mode right panel: strictly unmounts the bottom MacTextEditor
                // to uphold the single-editor invariant while hosting inline search + full-height cross-page results tab.
                VStack(spacing: 0) {
                    AnimatedInlineSearchDrawer(isShowing: searchState.isShowing) {
                        VStack(spacing: 0) {
                            SearchReplaceBarView(
                                viewModel: viewModel,
                                searchState: searchState,
                                showsInlineMatchListToggle: false
                            )
                            DSSeparator(.horizontal, weight: .subtle)
                        }
                    }

                    if searchState.isShowing && !searchState.searchQuery.isEmpty {
                        focusSearchTabBar
                        DSSeparator(.horizontal, weight: .subtle)
                    }

                    if searchState.isShowing
                        && !searchState.searchQuery.isEmpty
                        && focusRightPanelTab == .searchMatches {
                        focusCrossPageMatchesList
                    } else {
                        treeSection
                    }
                }
                .onChange(of: searchState.isShowing) { isShowing in
                    if isShowing {
                        focusRightPanelTab = searchState.searchQuery.isEmpty ? .labels : .searchMatches
                    } else {
                        focusRightPanelTab = .labels
                    }
                }
                .onChange(of: searchState.searchQuery) { query in
                    if query.isEmpty {
                        focusRightPanelTab = .labels
                    } else if searchState.isShowing {
                        focusRightPanelTab = .searchMatches
                    }
                }
            }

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
        let isPageComplete = pageStats.total > 0 && pageStats.completed == pageStats.total
        let pageProgress: CGFloat = pageStats.total > 0
            ? min(max(CGFloat(pageStats.completed) / CGFloat(pageStats.total), 0), 1)
            : 0
        let progressTint = isPageComplete ? DS.Colors.confirmed : DS.Colors.proofread

        return VStack(spacing: 0) {
            // 2pt integrated progress hairline replacing the previous full-strip purple wash (B2)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(ds.subtleSeparator)
                    if pageProgress > 0 {
                        Rectangle()
                            .fill(progressTint)
                            .frame(width: max(geo.size.width * pageProgress, 2))
                            .animation(ds.fastAnimation, value: pageProgress)
                    }
                }
            }
            .frame(height: 2)

            VStack(spacing: DS.Spacing.xs) {
                HStack(spacing: DS.Spacing.sm) {
                    Image(systemName: isPageComplete ? "checkmark.circle.fill" : "checkmark.shield")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(progressTint)
                    Text(settingsStore.f("panel.review.page_done_stats", pageStats.completed, pageStats.total))
                        .font(DS.Typography.captionMediumDigits)
                        .foregroundStyle(isPageComplete ? DS.Colors.confirmed : DS.Colors.textSecondary)
                    Text("·")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textTertiary)
                    Text(settingsStore.f("panel.review.diff_count", pageChanges))
                        .font(DS.Typography.captionMediumDigits)
                        .foregroundStyle(pageChanges > 0 ? DS.Colors.diffModified : DS.Colors.textSecondary)
                    Spacer(minLength: DS.Spacing.xs)
                    Text(settingsStore.f("panel.review.total_done_stats", projectStats.completed, projectStats.total))
                        .font(DS.Typography.captionDigits)
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.vertical, DS.Spacing.xs + 2)
        }
        .background(ds.panelBackground)
    }

    static func singleLinePreview(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    static func stackedNumberPrefix(_ number: Int) -> String {
        String(format: "%02d:", number)
    }

    private var focusSearchTabBar: some View {
        HStack(spacing: DS.Spacing.xs) {
            focusSearchTabPill(
                title: settingsStore.t("focus.search.tab_labels"),
                isSelected: focusRightPanelTab == .labels
            ) {
                focusRightPanelTab = .labels
            }

            focusSearchTabPill(
                title: settingsStore.f("focus.search.tab_matches_fmt", searchState.matches.count),
                isSelected: focusRightPanelTab == .searchMatches
            ) {
                focusRightPanelTab = .searchMatches
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs + 1)
        .background(ds.subHeaderFill)
    }

    private func focusSearchTabPill(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typography.captionMediumDigits)
                .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(isSelected ? DS.Colors.accent.opacity(ds.isDark ? 0.22 : 0.14) : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var focusCrossPageMatchesList: some View {
        Group {
            if searchState.matches.isEmpty {
                VStack(spacing: DS.Spacing.xs) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(DS.Colors.textTertiary)
                    Text(settingsStore.t("snr.no_match"))
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(searchState.matches.enumerated()), id: \.element.id) { idx, match in
                                let isCurrent = searchState.currentMatchIndex == idx
                                let displayNum: Int = {
                                    let pIdx = Int(match.pageIndex)
                                    let lIdx = Int(match.labelIndex)
                                    if viewModel.snapshot.pages.indices.contains(pIdx) {
                                        return viewModel.displayNumber(
                                            forRawLabelIndex: lIdx,
                                            in: viewModel.snapshot.pages[pIdx]
                                        ) ?? (lIdx + 1)
                                    }
                                    return lIdx + 1
                                }()

                                HoverableRowContainer { isHovered in
                                    VStack(spacing: 0) {
                                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                                            HStack(spacing: DS.Spacing.xs) {
                                                Text(match.pageName)
                                                    .font(DS.Typography.microDigits)
                                                    .foregroundStyle(isCurrent ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Text("· #\(displayNum)")
                                                    .font(DS.Typography.microDigits)
                                                    .foregroundStyle(isCurrent ? DS.Colors.accent : DS.Colors.textSecondary)
                                                    .fixedSize()
                                                Spacer(minLength: 0)
                                            }

                                            Text(highlightedMatchSnippet(for: match))
                                                .font(ds.rowFont)
                                                .lineLimit(nil)
                                                .lineSpacing(2)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .padding(.horizontal, DS.Spacing.md)
                                        .padding(.vertical, ds.rowVerticalInset + 1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            isCurrent
                                                ? ds.searchActiveMatchRowOverlay
                                                : (isHovered ? ds.hoverFill : (idx % 2 == 1 ? ds.subHeaderFill : Color.clear))
                                        )
                                        .overlay {
                                            if isCurrent {
                                                Rectangle().strokeBorder(ds.searchMatchRowBorder, lineWidth: 1)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            viewModel.jumpToSearchMatch(at: idx)
                                        }

                                        DSSeparator(.horizontal, weight: .subtle)
                                    }
                                }
                                .id(match.id)
                            }
                        }
                    }
                    .onChange(of: searchState.currentMatchIndex) { newIdx in
                        if let newIdx, searchState.matches.indices.contains(newIdx) {
                            let targetID = searchState.matches[newIdx].id
                            withAnimation(ds.fastAnimation) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .background(ds.panelBackground)
    }

    private func highlightedMatchSnippet(for match: SearchMatch) -> AttributedString {
        let pIdx = Int(match.pageIndex)
        let lIdx = Int(match.labelIndex)
        guard viewModel.snapshot.pages.indices.contains(pIdx),
              viewModel.snapshot.pages[pIdx].labels.indices.contains(lIdx) else {
            return AttributedString(match.previewSnippet)
        }
        let rawText = viewModel.snapshot.pages[pIdx].labels[lIdx].effectiveText
        let nsText = rawText as NSString
        let range = match.utf16Range
        guard range.location >= 0,
              range.length > 0,
              range.location + range.length <= nsText.length else {
            return AttributedString(Self.singleLinePreview(rawText))
        }
        let prefix = Self.singleLinePreview(nsText.substring(to: range.location))
        let hit = Self.singleLinePreview(nsText.substring(with: range))
        let suffix = Self.singleLinePreview(nsText.substring(from: range.location + range.length))

        var result = AttributedString(prefix)
        result.foregroundColor = DS.Colors.textPrimary
        var hitPart = AttributedString(hit)
        hitPart.foregroundColor = DS.Colors.textPrimary
        hitPart.backgroundColor = Color(nsColor: ds.searchActiveHighlightFillNSColor)
        result.append(hitPart)
        var suffixPart = AttributedString(suffix)
        suffixPart.foregroundColor = DS.Colors.textPrimary
        result.append(suffixPart)
        return result
    }

    func isStackedPageExpanded(for page: PageSnapshot) -> Bool {
        !collapsedStackedPages.contains(page.name)
    }

    /// Collapsible page header row (`▾ 01.jpg`) used in `.stacked` index view mode (per-page state).
    func stackedPageHeader(page: PageSnapshot, count: Int) -> some View {
        let isExpanded = isStackedPageExpanded(for: page)
        return Button {
            withAnimation(ds.standardAnimation) {
                if collapsedStackedPages.contains(page.name) {
                    collapsedStackedPages.remove(page.name)
                } else {
                    collapsedStackedPages.insert(page.name)
                }
            }
        } label: {
            HStack(spacing: DS.Spacing.xs + 2) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(width: 12)
                Text(page.name)
                    .font(DS.Typography.sectionTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: DS.Spacing.xs)
                Text("\(count)")
                    .font(DS.Typography.microDigits)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                    .padding(.vertical, DS.Metrics.badgeVerticalInset)
                    .background(Capsule().fill(ds.controlSubtleFill))
            }
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.xs + 2)
            .background(ds.subHeaderFill)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Row-local hover wrapper keeping `@State isHovered` scoped to a single row so pointer movement
/// across large label/proofread/search lists never triggers parent-level list invalidations.
struct HoverableRowContainer<Content: View>: View {
    @State private var isHovered: Bool = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(isHovered)
            .onHover { hovering in
                if isHovered != hovering {
                    isHovered = hovering
                }
            }
    }
}
