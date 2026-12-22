import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    // MARK: - Unified Two-Column Proofread Table ("原译文 · 只读 | 校对稿", §6.3)

    private var activeProofreadSplitRatio: Double {
        liveProofreadSplitRatio ?? proofreadSplitRatio
    }

    private func computeProofreadColumnWidths(totalWidth: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let dividerWidth: CGFloat = 1
        let usable = max(totalWidth - dividerWidth, 140)
        let minCol = min(84, usable * 0.30)
        let clampedRatio = CGFloat(min(max(activeProofreadSplitRatio, 0.22), 0.78))
        let left = min(max(usable * clampedRatio, minCol), usable - minCol)
        let right = max(usable - left, minCol)
        return (left, right)
    }

    @ViewBuilder
    func proofreadDualTable(page: PageSnapshot) -> some View {
        let rows = viewModel.proofreadTableRows(for: page)
        if settingsStore.labelListStyle == .stacked {
            proofreadStackedList(page: page, rows: rows)
        } else {
            proofreadSideBySideTable(page: page, rows: rows)
        }
    }

    private func proofreadSideBySideTable(page: PageSnapshot, rows: [ProofreadTableRow]) -> some View {
        GeometryReader { geo in
            let totalWidth = max(geo.size.width, 180)
            let cols = computeProofreadColumnWidths(totalWidth: totalWidth)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    // Sticky 26pt column headers: [原译文 · 只读] | [校对稿]
                    HStack(spacing: 0) {
                        HStack(spacing: DS.Spacing.xs) {
                            Text(settingsStore.t("panel.review.col_translation_readonly"))
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, DS.Spacing.sm)
                        .frame(width: cols.left, height: DS.Metrics.tableHeaderHeight, alignment: .leading)
                        .background(ds.referenceColumnTint)

                        staticProofreadColumnHairline()

                        HStack(spacing: DS.Spacing.xs) {
                            Text(settingsStore.t("panel.review.col_proofread_editable"))
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, DS.Spacing.sm)
                        .frame(width: cols.right, height: DS.Metrics.tableHeaderHeight, alignment: .leading)
                    }
                    .frame(height: DS.Metrics.tableHeaderHeight)
                    .background(ds.subHeaderFill)

                    DSSeparator(.horizontal, weight: .subtle)

                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                if rows.isEmpty {
                                    Text(settingsStore.t("proofread.table.empty_filtered"))
                                        .font(DS.Typography.caption)
                                        .foregroundStyle(DS.Colors.textSecondary)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, DS.Spacing.xxl)
                                } else if viewModel.viewMode == .index {
                                    ForEach(rows) { row in
                                        proofreadTableRowView(
                                            row: row,
                                            leftWidth: cols.left,
                                            rightWidth: cols.right
                                        )
                                    }
                                } else {
                                    proofreadGroupTableContent(
                                        rows: rows,
                                        leftWidth: cols.left,
                                        rightWidth: cols.right
                                    )
                                }
                            }
                        }
                        .background(ds.panelBackground)
                        .onChange(of: labelScrollSelectionKey) { key in
                            guard let newIdx = key.labelIndex,
                                  let currentPage = viewModel.currentPage else { return }
                            let currentRows = viewModel.proofreadTableRows(for: currentPage)
                            let targetRow = currentRows.first { row in
                                if row.proofreadRawIndex == newIdx { return true }
                                if case .v2SoftDeleted(let rawIdx) = row.restoreAction, rawIdx == newIdx {
                                    return true
                                }
                                return false
                            }
                            if let targetID = targetRow?.id {
                                withAnimation(ds.fastAnimation) {
                                    proxy.scrollTo(targetID, anchor: .center)
                                }
                            }
                        }
                    }
                }

                // Single full-height column resize handle spanning header + rows
                proofreadTableDividerHandle(totalWidth: totalWidth, leftWidth: cols.left, height: geo.size.height)
            }
            .coordinateSpace(name: Self.proofreadTableCoordinateSpace)
        }
        .background(ds.panelBackground)
    }

    // MARK: - Stacked Vertical Proofread List (Group Dot + Original Line 1 + Proofread Line 2)

    private func proofreadStackedList(page: PageSnapshot, rows: [ProofreadTableRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if viewModel.viewMode == .index {
                        stackedPageHeader(
                            page: page,
                            count: rows.filter { !$0.isDeleted }.count
                        )
                        DSSeparator(.horizontal, weight: .subtle)

                        if isStackedPageExpanded(for: page) {
                            if rows.isEmpty {
                                Text(settingsStore.t("proofread.table.empty_filtered"))
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, DS.Spacing.xxl)
                            } else {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                                    proofreadStackedRowView(row: row, rowIndex: idx)
                                        .id(row.id)
                                }
                            }
                        }
                    } else {
                        proofreadStackedGroupContent(rows: rows)
                    }
                }
            }
            .background(ds.panelBackground)
            .onChange(of: labelScrollSelectionKey) { key in
                guard let newIdx = key.labelIndex,
                      let currentPage = viewModel.currentPage else { return }
                let currentRows = viewModel.proofreadTableRows(for: currentPage)
                let targetRow = currentRows.first { row in
                    if row.proofreadRawIndex == newIdx { return true }
                    if case .v2SoftDeleted(let rawIdx) = row.restoreAction, rawIdx == newIdx {
                        return true
                    }
                    return false
                }
                if let targetID = targetRow?.id {
                    withAnimation(ds.fastAnimation) {
                        proxy.scrollTo(targetID, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func proofreadStackedGroupContent(rows: [ProofreadTableRow]) -> some View {
        let rowsByCategory = Dictionary(grouping: rows, by: \.groupCategoryIndex)
        ForEach(viewModel.snapshot.categories, id: \.index) { cat in
            let matching = rowsByCategory[cat.index] ?? []
            let activeCount = matching.filter { !$0.isDeleted }.count
            let deletedCount = matching.count - activeCount
            let isExpanded = expandedGroups.contains(cat.index)
            let catColor = Color(hex: cat.colorHex)

            VStack(spacing: 0) {
                Button {
                    withAnimation(ds.standardAnimation) {
                        if isExpanded {
                            expandedGroups.remove(cat.index)
                        } else {
                            expandedGroups.insert(cat.index)
                        }
                    }
                } label: {
                    HStack(spacing: DS.Spacing.xs + 2) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(width: 12)
                        Circle()
                            .fill(catColor)
                            .frame(width: 8, height: 8)
                        Text(cat.name)
                            .font(DS.Typography.sectionTitle)
                            .foregroundStyle(DS.Colors.textPrimary)
                        Spacer()
                        if deletedCount > 0 {
                            Text(settingsStore.f("proofread.table.group_count_deleted", activeCount, deletedCount))
                                .font(DS.Typography.microDigits)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                .background(Capsule().fill(ds.controlSubtleFill))
                        } else {
                            Text("\(activeCount)")
                                .font(DS.Typography.microDigits)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                .background(Capsule().fill(ds.controlSubtleFill))
                        }
                    }
                    .padding(.horizontal, DS.Spacing.sm)
                    .padding(.vertical, DS.Spacing.xs + 1)
                    .background(ds.subHeaderFill)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                DSSeparator(.horizontal, weight: .subtle)

                if isExpanded {
                    if matching.isEmpty {
                        Text(settingsStore.t("proofread.table.group_empty"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, DS.Spacing.xxl)
                            .padding(.vertical, DS.Spacing.xs + 2)
                        DSSeparator(.horizontal, weight: .subtle)
                    } else {
                        ForEach(Array(matching.enumerated()), id: \.element.id) { idx, row in
                            proofreadStackedRowView(row: row, rowIndex: idx)
                                .id(row.id)
                        }
                    }
                }
            }
        }
    }

    private func proofreadStackedRowView(row: ProofreadTableRow, rowIndex: Int) -> some View {
        let isSelected = viewModel.isProofreadRowSelected(row)
        let isSearchMatch: Bool = {
            guard !row.isDeleted, let rid = row.proofreadRuntimeId else { return false }
            return searchState.containsMatch(runtimeId: rid)
        }()
        let isActiveSearchMatch: Bool = {
            guard !row.isDeleted, let rid = row.proofreadRuntimeId else { return false }
            return searchState.isCurrentMatch(runtimeId: rid)
        }()

        let categoryHex = categoryHexString(forIndex: row.proofreadCategoryIndex ?? row.groupCategoryIndex)
        let isTextModified: Bool = {
            if case .modified(let textChanged, _, _) = row.kind { return textChanged }
            return false
        }()

        return HoverableRowContainer { isHovered in
            let rowBackground: Color = {
                if isSelected {
                    if row.isDeleted {
                        return DS.Colors.destructive.opacity(ds.isDark ? 0.22 : 0.14)
                    }
                    return isSearchMatch ? ds.searchActiveMatchRowOverlay : ds.selectionFill
                }
                if isSearchMatch {
                    return isActiveSearchMatch ? ds.searchActiveMatchRowOverlay : ds.searchMatchRowOverlay
                }
                if isHovered {
                    return row.isDeleted ? DS.Colors.destructive.opacity(0.08) : ds.hoverFill
                }
                if row.isDeleted {
                    return DS.Colors.destructive.opacity(0.03)
                }
                return rowIndex % 2 == 1 ? ds.subHeaderFill : Color.clear
            }()

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    // Line 1: Group color dot + `01:` + original translation (or added text / deleted original) + trailing actions
                    HStack(alignment: .top, spacing: DS.Spacing.xs + 2) {
                        Circle()
                            .fill(row.isDeleted ? DS.Colors.destructive.opacity(0.45) : Color(hex: categoryHex))
                            .frame(width: 11, height: 11)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        ds.isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.14),
                                        lineWidth: 0.5
                                    )
                            )
                            .padding(.top, 3)

                        let prefixText: String = {
                            if let displayNum = row.proofreadDisplayNumber {
                                return Self.stackedNumberPrefix(displayNum)
                            }
                            if let transNum = row.translationNumber {
                                return settingsStore.f("proofread.origin_stacked_fmt", Self.stackedNumberPrefix(transNum))
                            }
                            return "--:"
                        }()

                        Text(prefixText)
                            .font(ds.rowFont.monospacedDigit())
                            .strikethrough(row.isDeleted, color: DS.Colors.destructive.opacity(0.85))
                            .foregroundStyle(row.isDeleted ? DS.Colors.destructive : DS.Colors.textSecondary)
                            .frame(minWidth: 26, alignment: .leading)
                            .fixedSize()

                        let line1Text: String = {
                            if row.isAdded {
                                return row.proofreadText ?? ""
                            }
                            return row.translationText ?? ""
                        }()

                        Text(line1Text.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(line1Text))
                            .font(line1Text.isEmpty ? ds.rowItalicFont : ds.rowFont)
                            .strikethrough(row.isDeleted, color: DS.Colors.destructive.opacity(0.85))
                            .foregroundStyle(
                                row.isDeleted
                                    ? DS.Colors.textSecondary
                                    : (line1Text.isEmpty
                                        ? DS.Colors.textTertiary
                                        : (row.isAdded ? DS.Colors.textPrimary : DS.Colors.textPrimary.opacity(0.76)))
                            )
                            .lineLimit(nil)
                            .lineSpacing(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if row.isDeleted {
                            if isHovered || isSelected {
                                Button(settingsStore.t("proofread.table.restore_short")) {
                                    viewModel.restoreProofreadRow(row)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        } else if let runtimeId = row.proofreadRuntimeId {
                            HStack(spacing: DS.Spacing.xs) {
                                if row.isMarked {
                                    Image(systemName: "bookmark.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(DS.Colors.bookmark)
                                        .help(settingsStore.t("proofread.table.marked_help"))
                                }

                                proofreadRowMiniBadge(for: row)
                                    .fixedSize()

                                Button {
                                    viewModel.toggleReviewCompleted(runtimeID: runtimeId)
                                } label: {
                                    Image(systemName: row.isConfirmed ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(row.isConfirmed ? DS.Colors.confirmed : DS.Colors.textTertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(row.isConfirmed ? settingsStore.t("proofread.menu.untoggle_done") : settingsStore.t("proofread.menu.toggle_done")))
                                .help(row.isConfirmed ? settingsStore.t("proofread.menu.untoggle_done") : settingsStore.t("proofread.menu.toggle_done"))
                            }
                            .padding(.top, 1)
                        }
                    }

                    // Line 2: Proofread text stacked directly under Line 1's text (for derived active labels)
                    if !row.isDeleted && !row.isAdded {
                        let proofText = row.proofreadText ?? ""
                        HStack(alignment: .top, spacing: DS.Spacing.xs + 2) {
                            Color.clear
                                .frame(width: 11, height: 1)

                            Image(systemName: isTextModified ? "pencil.circle.fill" : "arrow.turn.down.right")
                                .font(.system(size: isTextModified ? 11.5 : 10, weight: .semibold))
                                .foregroundStyle(isTextModified ? DS.Colors.diffModified : DS.Colors.textTertiary)
                                .frame(width: 26, alignment: .trailing)
                                .padding(.top, isTextModified ? 2 : 3)

                            Text(proofText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(proofText))
                                .font(
                                    proofText.isEmpty
                                        ? ds.rowItalicFont
                                        : (isTextModified ? ds.rowFont.weight(.medium) : ds.rowFont)
                                )
                                .foregroundStyle(proofText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                                .lineLimit(nil)
                                .lineSpacing(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.leading, DS.Spacing.lg)
                .padding(.trailing, DS.Spacing.sm + 2)
                .padding(.vertical, ds.rowVerticalInset)
                .frame(maxWidth: .infinity, minHeight: ds.rowMinHeight, alignment: .leading)
                .background {
                    ZStack {
                        if isHovered && isSearchMatch && !isSelected {
                            ds.hoverFill
                        }
                        rowBackground
                    }
                }
                .overlay {
                    if isSearchMatch && (isActiveSearchMatch || isSelected) {
                        Rectangle().strokeBorder(ds.searchMatchRowBorder, lineWidth: 1)
                    } else if isSelected, let border = ds.selectionBorder {
                        Rectangle().strokeBorder(border, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.selectProofreadRow(row, focusEditor: shouldFocusEditorOnRowTap)
                }
                .contextMenu {
                    proofreadRowContextMenu(for: row)
                }

                DSSeparator(.horizontal, weight: .subtle)
            }
        }
    }

    @ViewBuilder
    private func proofreadGroupTableContent(
        rows: [ProofreadTableRow],
        leftWidth: CGFloat,
        rightWidth: CGFloat
    ) -> some View {
        let rowsByCategory = Dictionary(grouping: rows, by: \.groupCategoryIndex)
        ForEach(viewModel.snapshot.categories, id: \.index) { cat in
            let matching = rowsByCategory[cat.index] ?? []
            let activeCount = matching.filter { !$0.isDeleted }.count
            let deletedCount = matching.count - activeCount
            let isExpanded = expandedGroups.contains(cat.index)
            let catColor = Color(hex: cat.colorHex)

            VStack(spacing: 0) {
                Button {
                    withAnimation(ds.standardAnimation) {
                        if isExpanded {
                            expandedGroups.remove(cat.index)
                        } else {
                            expandedGroups.insert(cat.index)
                        }
                    }
                } label: {
                    HStack(spacing: DS.Spacing.xs + 2) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(width: 12)
                        Circle()
                            .fill(catColor)
                            .frame(width: 8, height: 8)
                        Text(cat.name)
                            .font(DS.Typography.sectionTitle)
                            .foregroundStyle(DS.Colors.textPrimary)
                        Spacer()
                        if deletedCount > 0 {
                            Text(settingsStore.f("proofread.table.group_count_deleted", activeCount, deletedCount))
                                .font(DS.Typography.microDigits)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                .background(Capsule().fill(ds.controlSubtleFill))
                        } else {
                            Text("\(activeCount)")
                                .font(DS.Typography.microDigits)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                .background(Capsule().fill(ds.controlSubtleFill))
                        }
                    }
                    .padding(.horizontal, DS.Spacing.sm)
                    .padding(.vertical, DS.Spacing.xs + 1)
                    .background(ds.subHeaderFill)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                DSSeparator(.horizontal, weight: .subtle)

                if isExpanded {
                    if matching.isEmpty {
                        Text(settingsStore.t("proofread.table.group_empty"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, DS.Spacing.xxl)
                            .padding(.vertical, DS.Spacing.xs + 2)
                        DSSeparator(.horizontal, weight: .subtle)
                    } else {
                        ForEach(matching) { row in
                            proofreadTableRowView(
                                row: row,
                                leftWidth: leftWidth,
                                rightWidth: rightWidth
                            )
                        }
                    }
                }
            }
        }
    }

    private func staticProofreadColumnHairline() -> some View {
        let isActive = isHoveringSplitDivider || isDraggingSplitDivider
        return Rectangle()
            .fill(isActive ? DS.Colors.accent.opacity(0.75) : ds.subtleSeparator)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
    }

    private func proofreadTableDividerHandle(
        totalWidth: CGFloat,
        leftWidth: CGFloat,
        height: CGFloat
    ) -> some View {
        let handleWidth: CGFloat = 10
        let isActive = isHoveringSplitDivider || isDraggingSplitDivider
        return ZStack {
            if isActive {
                Rectangle()
                    .fill(DS.Colors.accent.opacity(0.75))
                    .frame(width: 1.5)
            }
            ColumnResizeCursorView()
        }
        .frame(width: handleWidth, height: max(height, 1))
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringSplitDivider = hovering
        }
        .onTapGesture(count: 2) {
            withAnimation(ds.fastAnimation) {
                liveProofreadSplitRatio = nil
                proofreadSplitRatio = 0.45
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.proofreadTableCoordinateSpace))
                .onChanged { value in
                    if dragStartSplitRatio == nil {
                        dragStartSplitRatio = activeProofreadSplitRatio
                        isDraggingSplitDivider = true
                    }
                    let base = dragStartSplitRatio ?? 0.45
                    let usable = max(totalWidth - 1, 140)
                    let deltaRatio = Double(value.translation.width / usable)
                    liveProofreadSplitRatio = min(max(base + deltaRatio, 0.22), 0.78)
                }
                .onEnded { _ in
                    if let committed = liveProofreadSplitRatio {
                        proofreadSplitRatio = committed
                    }
                    liveProofreadSplitRatio = nil
                    isDraggingSplitDivider = false
                    dragStartSplitRatio = nil
                }
        )
        .help(settingsStore.t("panel.review.col_divider_help"))
        .offset(x: leftWidth + 0.5 - handleWidth * 0.5, y: 0)
        .zIndex(5)
    }

    private func proofreadTableRowView(
        row: ProofreadTableRow,
        leftWidth: CGFloat,
        rightWidth: CGFloat
    ) -> some View {
        let isSelected = viewModel.isProofreadRowSelected(row)
        let isSearchMatch: Bool = {
            guard !row.isDeleted, let rid = row.proofreadRuntimeId else { return false }
            return searchState.containsMatch(runtimeId: rid)
        }()
        let isActiveSearchMatch: Bool = {
            guard !row.isDeleted, let rid = row.proofreadRuntimeId else { return false }
            return searchState.isCurrentMatch(runtimeId: rid)
        }()

        return HoverableRowContainer { isHovered in
            // State priority (§6.6): selected > search match overlay > hover > soft-deleted subtle tint
            let rowBackground: Color = {
                if isSelected {
                    if row.isDeleted {
                        return DS.Colors.destructive.opacity(ds.isDark ? 0.22 : 0.14)
                    }
                    return isSearchMatch ? ds.searchActiveMatchRowOverlay : ds.selectionFill
                }
                if isSearchMatch {
                    return isActiveSearchMatch ? ds.searchActiveMatchRowOverlay : ds.searchMatchRowOverlay
                }
                if isHovered {
                    return row.isDeleted ? DS.Colors.destructive.opacity(0.08) : ds.hoverFill
                }
                if row.isDeleted {
                    return DS.Colors.destructive.opacity(0.03)
                }
                return Color.clear
            }()

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    // Left cell: Original read-only translation baseline
                    proofreadTranslationCell(row: row)
                        .frame(width: leftWidth, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                        .background((isSelected || isSearchMatch) ? Color.clear : ds.referenceColumnTint)

                    staticProofreadColumnHairline()

                    // Right cell: Editable proofread layer
                    proofreadCandidateCell(row: row, isSelected: isSelected, isHovered: isHovered)
                        .frame(width: rightWidth, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(minHeight: ds.rowMinHeight)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    ZStack {
                        if isHovered && isSearchMatch && !isSelected {
                            ds.hoverFill
                        }
                        rowBackground
                    }
                }
                .overlay {
                    if isSearchMatch && (isActiveSearchMatch || isSelected) {
                        Rectangle().strokeBorder(ds.searchMatchRowBorder, lineWidth: 1)
                    } else if isSelected, let border = ds.selectionBorder {
                        Rectangle().strokeBorder(border, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.selectProofreadRow(row, focusEditor: shouldFocusEditorOnRowTap)
                }
                .contextMenu {
                    proofreadRowContextMenu(for: row)
                }

                DSSeparator(.horizontal, weight: .subtle)
            }
        }
    }

    @ViewBuilder
    private func proofreadTranslationCell(row: ProofreadTableRow) -> some View {
        if let transNum = row.translationNumber {
            let previewText = row.translationText ?? ""
            HStack(alignment: .top, spacing: DS.Spacing.xs + 2) {
                Text("\(transNum)")
                    .font(DS.Typography.microDigits)
                    .strikethrough(row.isDeleted, color: DS.Colors.destructive.opacity(0.85))
                    .foregroundStyle(row.isDeleted ? DS.Colors.destructive : DS.Colors.textSecondary)
                    .frame(minWidth: DS.Metrics.badgeMinWidth - 2, minHeight: DS.Metrics.badgeMinHeight - 1)
                    .padding(.horizontal, DS.Spacing.xs)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                            .fill(row.isDeleted ? DS.Colors.destructive.opacity(0.12) : ds.controlSubtleFill)
                    )

                Text(previewText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(previewText))
                    .font(previewText.isEmpty ? ds.rowItalicFont : ds.rowFont)
                    .strikethrough(row.isDeleted, color: DS.Colors.destructive.opacity(0.85))
                    .foregroundStyle(
                        row.isDeleted
                            ? DS.Colors.textSecondary
                            : (previewText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary.opacity(0.88))
                    )
                    .lineLimit(nil)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, ds.rowVerticalInset)
        } else {
            Color.clear
                .frame(height: 1)
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, ds.rowVerticalInset)
        }
    }

    @ViewBuilder
    private func proofreadCandidateCell(
        row: ProofreadTableRow,
        isSelected: Bool,
        isHovered: Bool
    ) -> some View {
        if row.isDeleted {
            HStack(spacing: DS.Spacing.xs) {
                Spacer(minLength: 0)
                if isHovered || isSelected {
                    Button(settingsStore.t("proofread.table.restore_short")) {
                        viewModel.restoreProofreadRow(row)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, ds.rowVerticalInset)
        } else if let displayNum = row.proofreadDisplayNumber,
                  let runtimeId = row.proofreadRuntimeId,
                  let catIdx = row.proofreadCategoryIndex {
            let categoryHex = categoryHexString(forIndex: catIdx)
            let previewText = row.proofreadText ?? ""
            HStack(alignment: .top, spacing: DS.Spacing.xs + 2) {
                Button {
                    viewModel.toggleReviewCompleted(runtimeID: runtimeId)
                } label: {
                    Image(systemName: row.isConfirmed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(row.isConfirmed ? DS.Colors.confirmed : DS.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityLabel(Text(row.isConfirmed ? settingsStore.t("proofread.menu.untoggle_done") : settingsStore.t("proofread.menu.toggle_done")))
                .help(row.isConfirmed ? settingsStore.t("proofread.menu.untoggle_done") : settingsStore.t("proofread.menu.toggle_done"))

                DSNumberBadge(
                    text: "\(displayNum)",
                    categoryHex: categoryHex,
                    isSelected: isSelected
                )

                if row.isMarked {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(DS.Colors.bookmark)
                        .padding(.top, 3)
                        .help(settingsStore.t("proofread.table.marked_help"))
                }

                Text(previewText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(previewText))
                    .font(previewText.isEmpty ? ds.rowItalicFont : ds.rowFont)
                    .foregroundStyle(previewText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                    .lineLimit(nil)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                proofreadRowMiniBadge(for: row)
                    .fixedSize()
                    .padding(.top, 1)
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, ds.rowVerticalInset)
        } else {
            Color.clear
                .frame(height: 1)
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, ds.rowVerticalInset)
        }
    }

    @ViewBuilder
    private func proofreadRowMiniBadge(for row: ProofreadTableRow) -> some View {
        switch row.kind {
        case .unchanged, .deleted:
            EmptyView()
        case .added:
            DSStatusIndicator(
                title: settingsStore.t("proofread.table.badge_added"),
                systemImage: "plus",
                tint: DS.Colors.diffAdded
            )
        case .modified(let textChanged, let positionChanged, _):
            let label = textChanged
                ? settingsStore.t("proofread.table.badge_modified")
                : (positionChanged ? settingsStore.t("proofread.table.badge_moved") : settingsStore.t("proofread.table.badge_category"))
            let icon = textChanged
                ? "pencil"
                : (positionChanged ? "arrow.up.and.down.and.arrow.left.and.right" : "folder")
            let tint: Color = textChanged ? DS.Colors.diffModified : DS.Colors.diffMeta
            DSStatusIndicator(title: label, systemImage: icon, tint: tint)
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
                Button(settingsStore.t("proofread.menu.copy_original")) {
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

            Button(row.isConfirmed ? settingsStore.t("proofread.menu.untoggle_done") : settingsStore.t("proofread.menu.toggle_done")) {
                viewModel.toggleReviewCompleted(runtimeID: runtimeId)
            }
            Button(row.isMarked ? settingsStore.t("proofread.menu.unmark") : settingsStore.t("proofread.menu.mark")) {
                viewModel.toggleMark(label: label, displayNumber: displayNum)
            }

            Divider()

            Menu(settingsStore.t("proofread.menu.move_group")) {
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
                Button(settingsStore.f("proofread.menu.move_up", displayNum, displayNum - 1)) {
                    viewModel.moveLabelByActiveStep(from: rawIdx, delta: -1)
                }
            }
            if viewModel.adjacentActiveLabelIndex(from: rawIdx, delta: 1) != nil {
                Button(settingsStore.f("proofread.menu.move_down", displayNum, displayNum + 1)) {
                    viewModel.moveLabelByActiveStep(from: rawIdx, delta: 1)
                }
            }

            if row.translationNumber != nil,
               case .modified(let textChanged, _, _) = row.kind,
               textChanged {
                Divider()
                Button(settingsStore.t("proofread.menu.revert_original")) {
                    viewModel.revertLabelToReference(at: rawIdx)
                }
            }

            Divider()

            Button(settingsStore.t("proofread.menu.copy_proofread")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(label.effectiveText, forType: .string)
            }
            if let origText = row.translationText {
                Button(settingsStore.t("proofread.menu.copy_original")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(origText, forType: .string)
                }
            }

            Divider()

            Button(settingsStore.t("proofread.menu.delete"), role: .destructive) {
                viewModel.removeLabel(at: rawIdx)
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
