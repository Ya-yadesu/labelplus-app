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

    func proofreadDualTable(page: PageSnapshot) -> some View {
        let rows = viewModel.proofreadTableRows(for: page)
        return GeometryReader { geo in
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
                                withAnimation(ds.fastAnimation) {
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

    @ViewBuilder
    private func proofreadGroupTableContent(
        rows: [ProofreadTableRow],
        leftWidth: CGFloat,
        rightWidth: CGFloat
    ) -> some View {
        ForEach(viewModel.snapshot.categories, id: \.index) { cat in
            let matching = rows.filter { $0.groupCategoryIndex == cat.index }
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
        let isHovered = hoveredProofreadRowID == row.id
        let isSearchMatch: Bool = {
            guard !row.isDeleted, let rid = row.proofreadRuntimeId else { return false }
            return searchState.containsMatch(runtimeId: rid)
        }()
        let isActiveSearchMatch: Bool = {
            guard !row.isDeleted, let rid = row.proofreadRuntimeId else { return false }
            return searchState.isCurrentMatch(runtimeId: rid)
        }()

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

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left cell: Original read-only translation baseline
                proofreadTranslationCell(row: row)
                    .frame(width: leftWidth, alignment: .leading)
                    .background((isSelected || isSearchMatch) ? Color.clear : ds.referenceColumnTint)

                staticProofreadColumnHairline()

                // Right cell: Editable proofread layer
                proofreadCandidateCell(row: row, isSelected: isSelected, isHovered: isHovered)
                    .frame(width: rightWidth, alignment: .leading)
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
            .onHover { hovering in
                hoveredProofreadRowID = hovering ? row.id : (hoveredProofreadRowID == row.id ? nil : hoveredProofreadRowID)
            }
            .onTapGesture {
                viewModel.selectProofreadRow(row, focusEditor: viewModel.workMode == .input)
            }
            .contextMenu {
                proofreadRowContextMenu(for: row)
            }

            DSSeparator(.horizontal, weight: .subtle)
        }
    }

    @ViewBuilder
    private func proofreadTranslationCell(row: ProofreadTableRow) -> some View {
        if let transNum = row.translationNumber {
            let previewText = row.translationText ?? ""
            HStack(spacing: DS.Spacing.xs + 2) {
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
                    .lineLimit(1)

                Spacer(minLength: DS.Spacing.xxs)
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
            HStack(spacing: DS.Spacing.xs + 2) {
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

                DSNumberBadge(
                    text: "\(displayNum)",
                    categoryHex: categoryHex,
                    isSelected: isSelected
                )

                if row.isMarked {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(DS.Colors.bookmark)
                        .help(settingsStore.t("proofread.table.marked_help"))
                }

                Text(previewText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(previewText))
                    .font(previewText.isEmpty ? ds.rowItalicFont : ds.rowFont)
                    .foregroundStyle(previewText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: DS.Spacing.xxs)

                proofreadRowMiniBadge(for: row)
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
