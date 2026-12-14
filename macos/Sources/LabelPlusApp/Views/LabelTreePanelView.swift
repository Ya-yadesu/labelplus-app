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
    @State private var expandedGroups: Set<UInt32> = Set(0..<32)
    @State private var hoveredLabelIndex: Int?
    @State private var hoveredProofreadRowID: String?
    @AppStorage("LabelPlus.proofreadTableSplitRatio") private var proofreadSplitRatio: Double = 0.45
    @State private var isHoveringSplitDivider = false
    @State private var isDraggingSplitDivider = false
    @State private var dragStartSplitRatio: Double?

    private static let proofreadTableCoordinateSpace = "LabelPlusProofreadTableSpace"

    private var palette: ThemePalette {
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
                        .disabled(viewModel.currentLabel?.isDeleted == true)
                        .help(settingsStore.t("panel.change_group_help"))

                        reviewModeControls

                        Spacer(minLength: 4)

                        if viewModel.reviewMode == .proofreadDual {
                            let isChangedOnly = viewModel.reviewFilter == .changedOnly
                            Button {
                                viewModel.reviewFilter = isChangedOnly ? .all : .changedOnly
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isChangedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                        .font(.system(size: 10.5))
                                    Text(
                                        (isChangedOnly ? ReviewFilterMode.changedOnly : ReviewFilterMode.all)
                                            .localizedName(for: settingsStore.appLanguage)
                                    )
                                    .font(.system(size: 11.5, weight: isChangedOnly ? .semibold : .medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                        .fill(
                                            isChangedOnly
                                                ? Color.orange.opacity(p.isDark ? 0.24 : 0.14)
                                                : p.controlTrayFill
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: p.chipCornerRadius, style: .continuous)
                                        .strokeBorder(
                                            isChangedOnly ? Color.orange.opacity(0.45) : p.controlTrayStroke,
                                            lineWidth: 0.75
                                        )
                                )
                                .foregroundStyle(isChangedOnly ? Color.orange : Color.primary.opacity(0.88))
                            }
                            .buttonStyle(.plain)
                            .help(isChangedOnly ? "当前仅显示有差异标号，点击切换为显示全部" : "当前显示全部标号，点击切换为仅看差异")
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

    // MARK: - Unified Two-Column Proofread Table ("翻译 | 校对")

    private func computeProofreadColumnWidths(totalWidth: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let dividerWidth: CGFloat = 1
        let usable = max(totalWidth - dividerWidth, 140)
        let minCol = min(84, usable * 0.30)
        let clampedRatio = CGFloat(min(max(proofreadSplitRatio, 0.22), 0.78))
        let left = min(max(usable * clampedRatio, minCol), usable - minCol)
        let right = max(usable - left, minCol)
        return (left, right)
    }

    private func proofreadDualTable(page: PageSnapshot, palette p: ThemePalette) -> some View {
        let rows = viewModel.proofreadTableRows(for: page)
        return GeometryReader { geo in
            let totalWidth = max(geo.size.width, 180)
            let cols = computeProofreadColumnWidths(totalWidth: totalWidth)

            VStack(spacing: 0) {
                // Sticky column headers: [翻译] | [校对]
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Text(settingsStore.t("panel.review.col_translation"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: cols.left, height: 24, alignment: .leading)

                    proofreadColumnDivider(totalWidth: totalWidth, palette: p, isHeader: true)

                    HStack(spacing: 4) {
                        Text(settingsStore.t("panel.review.col_proofread"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: cols.right, height: 24, alignment: .leading)
                }
                .frame(height: 24)
                .background(p.subHeaderFill)

                p.horizontalHairline

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if rows.isEmpty {
                                Text("当前筛选条件下无标号")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 24)
                            } else if viewModel.viewMode == .index {
                                ForEach(rows) { row in
                                    proofreadTableRowView(
                                        row: row,
                                        totalWidth: totalWidth,
                                        leftWidth: cols.left,
                                        rightWidth: cols.right,
                                        palette: p
                                    )
                                }
                            } else {
                                proofreadGroupTableContent(
                                    rows: rows,
                                    totalWidth: totalWidth,
                                    leftWidth: cols.left,
                                    rightWidth: cols.right,
                                    palette: p
                                )
                            }
                        }
                    }
                    .background(p.panelBackground)
                    .onChange(of: viewModel.selectedLabelIndex) { newIdx in
                        guard let newIdx else { return }
                        let targetRow = rows.first { row in
                            if row.proofreadRawIndex == newIdx { return true }
                            if case .v2SoftDeleted(let rawIdx) = row.restoreAction, rawIdx == newIdx {
                                return true
                            }
                            return false
                        }
                        if let targetID = targetRow?.id {
                            withAnimation(.easeOut(duration: 0.16)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: viewModel.selectedDeletedReferenceEntry) { deletedEntry in
                        guard let deletedEntry else { return }
                        let targetRow = rows.first { row in
                            if case .legacyDeletedReference(let entry) = row.restoreAction {
                                return entry.referenceIndex == deletedEntry.referenceIndex
                            }
                            return row.isDeleted && row.diffEntry?.referenceIndex == deletedEntry.referenceIndex
                        }
                        if let targetID = targetRow?.id {
                            withAnimation(.easeOut(duration: 0.16)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                }
            }
            .coordinateSpace(name: Self.proofreadTableCoordinateSpace)
        }
        .background(p.panelBackground)
    }

    @ViewBuilder
    private func proofreadGroupTableContent(
        rows: [ProofreadTableRow],
        totalWidth: CGFloat,
        leftWidth: CGFloat,
        rightWidth: CGFloat,
        palette p: ThemePalette
    ) -> some View {
        ForEach(viewModel.snapshot.categories, id: \.index) { cat in
            let matching = rows.filter { $0.groupCategoryIndex == cat.index }
            let activeCount = matching.filter { !$0.isDeleted }.count
            let deletedCount = matching.count - activeCount
            let isExpanded = expandedGroups.contains(cat.index)
            let catColor = Color(hex: cat.colorHex)

            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if isExpanded {
                            expandedGroups.remove(cat.index)
                        } else {
                            expandedGroups.insert(cat.index)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 12)
                        Circle()
                            .fill(catColor)
                            .frame(width: 8.5, height: 8.5)
                        Text(cat.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.primary)
                        Spacer()
                        if deletedCount > 0 {
                            Text("\(activeCount) · \(deletedCount)删")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(p.controlTrayFill))
                        } else {
                            Text("\(activeCount)")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(p.controlTrayFill))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(p.subHeaderFill)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                p.horizontalHairline

                if isExpanded {
                    if matching.isEmpty {
                        Text("（无标号）")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 24)
                            .padding(.vertical, 6)
                        p.horizontalHairline
                    } else {
                        ForEach(matching) { row in
                            proofreadTableRowView(
                                row: row,
                                totalWidth: totalWidth,
                                leftWidth: leftWidth,
                                rightWidth: rightWidth,
                                palette: p
                            )
                        }
                    }
                }
            }
        }
    }

    private func proofreadColumnDivider(
        totalWidth: CGFloat,
        palette p: ThemePalette,
        isHeader: Bool = false
    ) -> some View {
        let isActive = isHoveringSplitDivider || isDraggingSplitDivider
        return ZStack {
            Rectangle()
                .fill(isActive ? Color.accentColor.opacity(0.75) : p.hairline)
                .frame(width: isActive ? 1.5 : 1)
        }
        .frame(width: 1)
        .frame(maxHeight: .infinity)
        .overlay(
            ZStack {
                Color.clear
                ColumnResizeCursorView()
            }
            .frame(width: isHeader ? 12 : 9)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHoveringSplitDivider = hovering
            }
            .onTapGesture(count: 2) {
                withAnimation(.easeOut(duration: 0.14)) {
                    proofreadSplitRatio = 0.45
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.proofreadTableCoordinateSpace))
                    .onChanged { value in
                        if dragStartSplitRatio == nil {
                            dragStartSplitRatio = proofreadSplitRatio
                            isDraggingSplitDivider = true
                        }
                        let base = dragStartSplitRatio ?? 0.45
                        let usable = max(totalWidth - 1, 140)
                        let deltaRatio = Double(value.translation.width / usable)
                        proofreadSplitRatio = min(max(base + deltaRatio, 0.22), 0.78)
                    }
                    .onEnded { _ in
                        isDraggingSplitDivider = false
                        dragStartSplitRatio = nil
                    }
            )
            .help(settingsStore.t("panel.review.col_divider_help"))
        )
        .zIndex(2)
    }

    private func proofreadTableRowView(
        row: ProofreadTableRow,
        totalWidth: CGFloat,
        leftWidth: CGFloat,
        rightWidth: CGFloat,
        palette p: ThemePalette
    ) -> some View {
        let isSelected = viewModel.isProofreadRowSelected(row)
        let isHovered = hoveredProofreadRowID == row.id

        let rowBackground: Color = {
            if row.isDeleted {
                if isSelected { return Color.red.opacity(0.16) }
                if isHovered { return Color.red.opacity(0.08) }
                return Color.red.opacity(0.03)
            }
            if isSelected { return p.rowSelectedFill }
            if isHovered { return p.rowHoverFill }
            return Color.clear
        }()

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left cell: Translation baseline
                proofreadTranslationCell(row: row, palette: p)
                    .frame(width: leftWidth, alignment: .leading)

                proofreadColumnDivider(totalWidth: totalWidth, palette: p)

                // Right cell: Proofread editable layer (empty when deleted)
                proofreadCandidateCell(row: row, isSelected: isSelected, isHovered: isHovered, palette: p)
                    .frame(width: rightWidth, alignment: .leading)
            }
            .frame(minHeight: 28)
            .fixedSize(horizontal: false, vertical: true)
            .background(rowBackground)
            .overlay(
                Rectangle()
                    .strokeBorder(
                        isSelected
                            ? (row.isDeleted ? Color.red.opacity(0.45) : p.rowSelectedStroke)
                            : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
            .onHover { hovering in
                hoveredProofreadRowID = hovering ? row.id : (hoveredProofreadRowID == row.id ? nil : hoveredProofreadRowID)
            }
            .onTapGesture {
                viewModel.selectProofreadRow(row, focusEditor: viewModel.workMode == .input)
            }
            .contextMenu {
                proofreadRowContextMenu(for: row)
            }

            Rectangle()
                .fill(p.hairline.opacity(0.65))
                .frame(height: 0.75)
        }
    }

    @ViewBuilder
    private func proofreadTranslationCell(row: ProofreadTableRow, palette p: ThemePalette) -> some View {
        if let transNum = row.translationNumber {
            let previewText = row.translationText ?? ""
            HStack(spacing: 6) {
                Text("\(transNum)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .strikethrough(row.isDeleted, color: Color.red.opacity(0.85))
                    .foregroundStyle(row.isDeleted ? Color.red.opacity(0.85) : Color.secondary)
                    .frame(minWidth: 20, minHeight: 17)
                    .padding(.horizontal, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(row.isDeleted ? Color.red.opacity(0.12) : p.controlTrayFill)
                    )

                Text(previewText.isEmpty ? "（空文本）" : Self.singleLinePreview(previewText))
                    .font(previewText.isEmpty ? .system(size: 12).italic() : .system(size: 12.5))
                    .strikethrough(row.isDeleted, color: Color.red.opacity(0.85))
                    .foregroundStyle(
                        row.isDeleted
                            ? Color.secondary.opacity(0.75)
                            : (previewText.isEmpty ? Color.secondary.opacity(0.55) : Color.primary.opacity(0.82))
                    )
                    .lineLimit(1)

                Spacer(minLength: 2)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, max(p.rowVerticalPadding, 4))
        } else {
            // Proofread-added label: translation column stays blank
            Color.clear
                .frame(height: 1)
                .padding(.horizontal, 7)
                .padding(.vertical, max(p.rowVerticalPadding, 4))
        }
    }

    @ViewBuilder
    private func proofreadCandidateCell(
        row: ProofreadTableRow,
        isSelected: Bool,
        isHovered: Bool,
        palette p: ThemePalette
    ) -> some View {
        if row.isDeleted {
            // Deleted translation entry: proofread cell stays blank (subtle restore action on hover/select)
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                if isHovered || isSelected {
                    Button("恢复") {
                        viewModel.restoreProofreadRow(row)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, max(p.rowVerticalPadding, 4))
        } else if let displayNum = row.proofreadDisplayNumber,
                  let runtimeId = row.proofreadRuntimeId,
                  let catIdx = row.proofreadCategoryIndex {
            let catColor = viewModel.color(forCategoryIndex: catIdx)
            let previewText = row.proofreadText ?? ""
            HStack(spacing: 6) {
                Button {
                    viewModel.toggleReviewCompleted(runtimeID: runtimeId)
                } label: {
                    Image(systemName: row.isConfirmed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(row.isConfirmed ? Color.green : Color.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help(row.isConfirmed ? "取消校对完成" : "标记为校对完成 ✓")

                Text("\(displayNum)")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.white : catColor)
                    .frame(minWidth: 20, minHeight: 17)
                    .padding(.horizontal, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? catColor : catColor.opacity(p.isDark ? 0.22 : 0.13))
                    )

                if row.isMarked {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.orange)
                        .help("已标记标号")
                }

                Text(previewText.isEmpty ? "（空文本）" : Self.singleLinePreview(previewText))
                    .font(previewText.isEmpty ? .system(size: 12).italic() : .system(size: 12.5))
                    .foregroundStyle(previewText.isEmpty ? Color.secondary.opacity(0.55) : Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                proofreadRowMiniBadge(for: row)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, max(p.rowVerticalPadding, 4))
        } else {
            Color.clear
                .frame(height: 1)
                .padding(.horizontal, 7)
                .padding(.vertical, max(p.rowVerticalPadding, 4))
        }
    }

    @ViewBuilder
    private func proofreadRowMiniBadge(for row: ProofreadTableRow) -> some View {
        switch row.kind {
        case .unchanged, .deleted:
            EmptyView()
        case .added:
            Text("新增")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.teal)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.teal.opacity(0.14)))
        case .modified(let textChanged, let positionChanged, _):
            let label = textChanged ? "修改" : (positionChanged ? "移动" : "分组")
            let tint: Color = textChanged ? .orange : (positionChanged ? .purple : .blue)
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(tint.opacity(0.14)))
        }
    }

    @ViewBuilder
    private func proofreadRowContextMenu(for row: ProofreadTableRow) -> some View {
        if row.isDeleted {
            Button(settingsStore.t("proofread.restore_label")) {
                viewModel.restoreProofreadRow(row)
            }
            if let origText = row.translationText {
                Divider()
                Button("复制原翻译文本") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(origText, forType: .string)
                }
            }
        } else if let rawIdx = row.proofreadRawIndex,
                  let displayNum = row.proofreadDisplayNumber,
                  let runtimeId = row.proofreadRuntimeId,
                  let page = viewModel.currentPage,
                  page.labels.indices.contains(rawIdx) {
            let label = page.labels[rawIdx]

            Button(row.isConfirmed ? "取消校对完成" : "标记为校对完成 ✓") {
                viewModel.toggleReviewCompleted(runtimeID: runtimeId)
            }
            Button(row.isMarked ? "取消标记" : "标记标号") {
                viewModel.toggleMark(label: label, displayNumber: displayNum)
            }

            Divider()

            Menu("移动分组") {
                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                    Button {
                        viewModel.updateLabelCategory(labelIndex: rawIdx, categoryIndex: cat.index)
                    } label: {
                        if cat.index == label.categoryIndex {
                            Label(cat.name, systemImage: "checkmark")
                        } else {
                            Text(cat.name)
                        }
                    }
                }
            }

            if viewModel.adjacentActiveLabelIndex(from: rawIdx, delta: -1) != nil {
                Button("上移序号 (#\(displayNum) → #\(displayNum - 1))") {
                    viewModel.moveLabelByActiveStep(from: rawIdx, delta: -1)
                }
            }
            if viewModel.adjacentActiveLabelIndex(from: rawIdx, delta: 1) != nil {
                Button("下移序号 (#\(displayNum) → #\(displayNum + 1))") {
                    viewModel.moveLabelByActiveStep(from: rawIdx, delta: 1)
                }
            }

            if row.translationNumber != nil,
               case .modified(let textChanged, _, _) = row.kind,
               textChanged {
                Divider()
                Button("还原为原翻译稿文本") {
                    viewModel.revertLabelToReference(at: rawIdx)
                }
            }

            Divider()

            Button("复制校对文本") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(label.effectiveText, forType: .string)
            }
            if let origText = row.translationText {
                Button("复制原翻译文本") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(origText, forType: .string)
                }
            }

            Divider()

            Button("删除标号", role: .destructive) {
                viewModel.removeLabel(at: rawIdx)
            }
        }
    }

    private func indexModeList(page: PageSnapshot, palette p: ThemePalette) -> some View {
        let displayMap = ProofreadTableBuilder.displayNumberMap(for: page)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(page.labels.enumerated()), id: \.element.runtimeId) { idx, label in
                        let isSelected = viewModel.selectedLabelIndex == idx
                        let isHovered = hoveredLabelIndex == idx
                        let displayNum = displayMap[idx]

                        labelRow(index: idx, displayNumber: displayNum, label: label, palette: p, isSelected: isSelected)
                            .padding(.vertical, p.rowVerticalPadding)
                            .padding(.horizontal, 8)
                            .background(
                                RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                    .fill(isSelected ? p.rowSelectedFill : (isHovered ? p.rowHoverFill : Color.clear))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                    .strokeBorder(isSelected ? p.rowSelectedStroke : Color.clear, lineWidth: 0.9)
                            )
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                hoveredLabelIndex = hovering ? idx : (hoveredLabelIndex == idx ? nil : hoveredLabelIndex)
                            }
                            .onTapGesture {
                                viewModel.selectLabel(idx, focusEditor: viewModel.workMode == .input)
                            }
                            .contextMenu {
                                standardLabelContextMenu(index: idx, displayNumber: displayNum, label: label)
                            }
                            .id(label.runtimeId)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
            }
            .background(p.panelBackground)
            .onChange(of: viewModel.selectedLabelIndex) { newIdx in
                if let newIdx, page.labels.indices.contains(newIdx) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(page.labels[newIdx].runtimeId, anchor: .center)
                    }
                }
            }
        }
    }

    private func groupModeTree(page: PageSnapshot, palette p: ThemePalette) -> some View {
        let displayMap = ProofreadTableBuilder.displayNumberMap(for: page)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                    let matching = Array(page.labels.enumerated()).filter { $0.element.categoryIndex == cat.index }
                    let isExpanded = expandedGroups.contains(cat.index)
                    let catColor = Color(hex: cat.colorHex)

                    VStack(alignment: .leading, spacing: 3) {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                if isExpanded {
                                    expandedGroups.remove(cat.index)
                                } else {
                                    expandedGroups.insert(cat.index)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color.secondary)
                                    .frame(width: 12)
                                Circle()
                                    .fill(catColor)
                                    .frame(width: 8.5, height: 8.5)
                                Text(cat.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                                Spacer()
                                Text("\(matching.filter { !$0.element.isDeleted }.count)")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Color.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(p.controlTrayFill))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                    .fill(p.subHeaderFill)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            if matching.isEmpty {
                                Text("（无标号）")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .padding(.leading, 24)
                                    .padding(.vertical, 4)
                            } else {
                                ForEach(matching, id: \.element.runtimeId) { idx, label in
                                    let isSelected = viewModel.selectedLabelIndex == idx
                                    let isHovered = hoveredLabelIndex == idx
                                    let displayNum = displayMap[idx]
                                    labelRow(index: idx, displayNumber: displayNum, label: label, palette: p, isSelected: isSelected)
                                        .padding(.vertical, p.rowVerticalPadding)
                                        .padding(.horizontal, 8)
                                        .padding(.leading, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                                .fill(isSelected ? p.rowSelectedFill : (isHovered ? p.rowHoverFill : Color.clear))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                                .strokeBorder(isSelected ? p.rowSelectedStroke : Color.clear, lineWidth: 0.9)
                                        )
                                        .contentShape(Rectangle())
                                        .onHover { hovering in
                                            hoveredLabelIndex = hovering ? idx : (hoveredLabelIndex == idx ? nil : hoveredLabelIndex)
                                        }
                                        .onTapGesture {
                                            viewModel.selectLabel(idx, focusEditor: viewModel.workMode == .input)
                                        }
                                        .contextMenu {
                                            standardLabelContextMenu(index: idx, displayNumber: displayNum, label: label)
                                        }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
        }
        .background(p.panelBackground)
    }

    private func labelRow(
        index: Int,
        displayNumber: Int?,
        label: LabelSnapshot,
        palette p: ThemePalette,
        isSelected: Bool
    ) -> some View {
        let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
        let catColor = viewModel.color(forCategoryIndex: label.categoryIndex)
        let badgeText: String = {
            if let displayNumber { return "\(displayNumber)" }
            if let origin = label.originIndex { return "原\(Int(origin) + 1)" }
            return "—"
        }()
        return HStack(spacing: 8) {
            Text(badgeText)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .strikethrough(label.isDeleted)
                .foregroundStyle(label.isDeleted ? Color.red.opacity(0.8) : (isSelected ? Color.white : catColor))
                .frame(minWidth: 22, minHeight: 19)
                .padding(.horizontal, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            label.isDeleted
                                ? Color.red.opacity(0.12)
                                : (isSelected ? catColor : catColor.opacity(p.isDark ? 0.20 : 0.12))
                        )
                )
            if isMarked && !label.isDeleted {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.orange)
                    .help("已标记标号")
            }
            Text(label.effectiveText.isEmpty ? "（空文本）" : Self.singleLinePreview(label.effectiveText))
                .strikethrough(label.isDeleted)
                .font(label.effectiveText.isEmpty ? .system(size: 12.5).italic() : .system(size: 13))
                .lineLimit(1)
                .foregroundStyle(
                    label.isDeleted
                        ? Color.secondary.opacity(0.75)
                        : (label.effectiveText.isEmpty ? Color.secondary.opacity(0.6) : Color.primary)
                )
            Spacer(minLength: 4)
        }
    }

    @ViewBuilder
    private func standardLabelContextMenu(index: Int, displayNumber: Int?, label: LabelSnapshot) -> some View {
        if label.isDeleted {
            Button(settingsStore.t("proofread.restore_label")) {
                viewModel.restoreLabel(at: index)
            }
            Button("复制文本") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(label.originText ?? label.effectiveText, forType: .string)
            }
        } else {
            let num = displayNumber ?? (index + 1)
            let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
            Button(isMarked ? "取消标记" : "标记标号") {
                viewModel.toggleMark(label: label, displayNumber: num)
            }
            Divider()
            Menu("移动分组") {
                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                    Button {
                        viewModel.updateLabelCategory(labelIndex: index, categoryIndex: cat.index)
                    } label: {
                        if cat.index == label.categoryIndex {
                            Label(cat.name, systemImage: "checkmark")
                        } else {
                            Text(cat.name)
                        }
                    }
                }
            }
            if viewModel.adjacentActiveLabelIndex(from: index, delta: -1) != nil {
                Button("上移序号 (#\(num) → #\(num - 1))") {
                    viewModel.moveLabelByActiveStep(from: index, delta: -1)
                }
            }
            if viewModel.adjacentActiveLabelIndex(from: index, delta: 1) != nil {
                Button("下移序号 (#\(num) → #\(num + 1))") {
                    viewModel.moveLabelByActiveStep(from: index, delta: 1)
                }
            }
            Divider()
            Button("复制文本") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(label.effectiveText, forType: .string)
            }
            Divider()
            Button("删除标号", role: .destructive) {
                viewModel.removeLabel(at: index)
            }
        }
    }

    private static func singleLinePreview(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    // MARK: - Lower Collapsible Editor Section (TitledPane + CLigatureArea)

    private var editorSection: some View {
        let p = palette
        return VStack(spacing: 0) {
            p.horizontalHairline

            // TitledPane-style header showing selected label index & collapse toggle
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    viewModel.isEditorExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.isEditorExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.secondary)

                    if let label = viewModel.currentLabel, let idx = viewModel.selectedLabelIndex {
                        let catColor = viewModel.color(forCategoryIndex: label.categoryIndex)
                        if label.isDeleted {
                            Image(systemName: "trash.slash")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.red)
                            Text("原 #\(Int(label.originIndex ?? UInt32(idx)) + 1)（已删除）")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.red)
                            Spacer()
                        } else {
                            let displayNum = viewModel.displayNumber(forRawLabelIndex: idx) ?? (idx + 1)
                            Circle()
                                .fill(catColor)
                                .frame(width: 8.5, height: 8.5)
                            Text(settingsStore.f("panel.editor.label_title", displayNum))
                                .font(.system(size: 12, weight: .semibold))
                            if viewModel.reviewMode == .proofreadDual,
                               let origIdx = label.originIndex,
                               Int(origIdx) + 1 != displayNum {
                                Text("原 #\(Int(origIdx) + 1)")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(p.controlTrayFill))
                            }
                            Text(viewModel.categoryName(forIndex: label.categoryIndex))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(catColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(catColor.opacity(p.isDark ? 0.20 : 0.12)))
                            Spacer()
                            Text(String(format: "%.3f, %.3f", label.x, label.y))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(Color.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(p.controlTrayFill))
                        }
                    } else if let deleted = viewModel.selectedDeletedReferenceEntry {
                        Image(systemName: "trash.slash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                        Text("原 #\(Int(deleted.referenceIndex ?? 0) + 1)（已删除）")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.red)
                        Spacer()
                    } else {
                        Text(settingsStore.t("panel.editor.empty_header"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                        Spacer()
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .contentShape(Rectangle())
                .background(p.toolbarSurface)
            }
            .buttonStyle(.plain)

            if viewModel.isEditorExpanded {
                p.horizontalHairline
                if viewModel.reviewMode == .proofreadDual,
                   let deletedEntry = viewModel.selectedDeletedReferenceEntry {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "trash.slash")
                                .foregroundStyle(.red)
                            Text("原翻译稿中被删除的标号（原 #\(Int(deletedEntry.referenceIndex ?? 0) + 1)）")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("从原翻译稿恢复此标号") {
                                viewModel.restoreDeletedReferenceLabel(deletedEntry)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        if let cat = deletedEntry.referenceCategoryName,
                           let rx = deletedEntry.referenceX,
                           let ry = deletedEntry.referenceY {
                            Text("原分组：\(cat)  ·  原坐标：\(String(format: "%.3f, %.3f", rx, ry))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ScrollView {
                            Text(deletedEntry.referenceText.isEmpty ? "（空文本）" : deletedEntry.referenceText)
                                .font(.system(size: CGFloat(settingsStore.editorFontSize)))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(p.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                .strokeBorder(p.hairline, lineWidth: 0.75)
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(p.panelBackground)
                } else if let label = viewModel.currentLabel, label.isDeleted, let idx = viewModel.selectedLabelIndex {
                    let origNum = Int(label.originIndex ?? UInt32(idx)) + 1
                    let origText = label.originText ?? label.effectiveText
                    let origCat = viewModel.categoryName(forIndex: label.originCategoryIndex ?? label.categoryIndex)
                    let origX = label.originX ?? label.x
                    let origY = label.originY ?? label.y
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "trash.slash")
                                .foregroundStyle(.red)
                            Text("原翻译稿中被删除的标号（原 #\(origNum)）")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button(settingsStore.t("proofread.restore_label")) {
                                viewModel.restoreLabel(at: idx)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        Text("原分组：\(origCat)  ·  原坐标：\(String(format: "%.3f, %.3f", origX, origY))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView {
                            Text(origText.isEmpty ? "（空文本）" : origText)
                                .font(.system(size: CGFloat(settingsStore.editorFontSize)))
                                .strikethrough()
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(p.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                .strokeBorder(p.hairline, lineWidth: 0.75)
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(p.panelBackground)
                } else if let currentLabel = viewModel.currentLabel {
                    VStack(spacing: 0) {
                        if viewModel.reviewMode == .proofreadDual {
                            ReviewReferenceDiffPane(
                                entry: viewModel.currentSelectedDiffEntry,
                                palette: p,
                                onRevertToReference: {
                                    viewModel.revertSelectedLabelToReference()
                                }
                            )
                            p.horizontalHairline
                        }

                        let editorTargetID = "\(viewModel.sessionGeneration)-\(currentLabel.runtimeId)"
                        MacTextEditor(
                            text: Binding(
                                get: { viewModel.currentLabel?.effectiveText ?? "" },
                                set: { viewModel.updateSelectedTranslation($0) }
                            ),
                            targetID: editorTargetID,
                            isEditable: true,
                            focusTrigger: viewModel.focusEditorTrigger,
                            selectionRequest: viewModel.editorSelectionRequest,
                            fontSize: settingsStore.editorFontSize,
                            backgroundColor: p.editorBackgroundNSColor,
                            textColor: p.editorTextNSColor,
                            textInset: p.editorInset,
                            lineSpacing: p.editorLineSpacing,
                            ligatureRules: settingsStore.ligatureRules,
                            quickInputItems: settingsStore.quickInputItems,
                            onAdjustFontSize: { delta in
                                settingsStore.adjustEditorFontSize(delta: delta)
                            }
                        )

                        if viewModel.reviewMode == .proofreadDual {
                            p.horizontalHairline
                            let isDone = viewModel.isLabelReviewCompleted(runtimeID: currentLabel.runtimeId)
                            HStack(spacing: 6) {
                                Button {
                                    viewModel.confirmAndJumpToNextUnreviewed()
                                } label: {
                                    Label(settingsStore.t("panel.editor.confirm_next"), systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.confirm_next_help"))

                                Button(isDone ? settingsStore.t("panel.editor.unmark_done") : settingsStore.t("panel.editor.mark_done")) {
                                    viewModel.toggleReviewCompletedOnSelectedLabel()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.toggle_done_help"))

                                Spacer()

                                Button {
                                    viewModel.jumpToPreviousDiffEntry()
                                } label: {
                                    Image(systemName: "chevron.up")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.prev_diff_help"))

                                Button {
                                    viewModel.jumpToNextDiffEntry()
                                } label: {
                                    Image(systemName: "chevron.down")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.next_diff_help"))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(p.toolbarSurface)
                        }
                    }
                } else {
                    VStack {
                        Spacer()
                        Text(settingsStore.t("panel.editor.empty_body"))
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: p.editorBackgroundNSColor))
                }
            }
        }
    }
}

/// Native AppKit cursor-rect helper for the draggable column divider in the proofread table.
private struct ColumnResizeCursorView: NSViewRepresentable {
    func makeNSView(context: Context) -> ResizeCursorNSView {
        ResizeCursorNSView()
    }

    func updateNSView(_ nsView: ResizeCursorNSView, context: Context) {}

    final class ResizeCursorNSView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
