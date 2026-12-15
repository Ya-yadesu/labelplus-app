import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    // MARK: - Unified Two-Column Proofread Table ("翻译 | 校对")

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

    func proofreadDualTable(page: PageSnapshot, palette p: ThemePalette) -> some View {
        let rows = viewModel.proofreadTableRows(for: page)
        return GeometryReader { geo in
            let totalWidth = max(geo.size.width, 180)
            let cols = computeProofreadColumnWidths(totalWidth: totalWidth)

            ZStack(alignment: .topLeading) {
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

                        staticProofreadColumnHairline(palette: p)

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
                                    Text(settingsStore.t("proofread.table.empty_filtered"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, 24)
                                } else if viewModel.viewMode == .index {
                                    ForEach(rows) { row in
                                        proofreadTableRowView(
                                            row: row,
                                            leftWidth: cols.left,
                                            rightWidth: cols.right,
                                            palette: p
                                        )
                                    }
                                } else {
                                    proofreadGroupTableContent(
                                        rows: rows,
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

                // Single full-height column resize handle spanning header + rows (zero per-row AppKit views, zero hover flicker).
                proofreadTableDividerHandle(totalWidth: totalWidth, leftWidth: cols.left, height: geo.size.height)
            }
            .coordinateSpace(name: Self.proofreadTableCoordinateSpace)
        }
        .background(p.panelBackground)
    }

    @ViewBuilder
    private func proofreadGroupTableContent(
        rows: [ProofreadTableRow],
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
                            Text(settingsStore.f("proofread.table.group_count_deleted", activeCount, deletedCount))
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
                        Text(settingsStore.t("proofread.table.group_empty"))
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

    private func staticProofreadColumnHairline(palette p: ThemePalette) -> some View {
        let isActive = isHoveringSplitDivider || isDraggingSplitDivider
        return Rectangle()
            .fill(isActive ? Color.accentColor.opacity(0.75) : p.hairline)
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
                    .fill(Color.accentColor.opacity(0.75))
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
            withAnimation(.easeOut(duration: 0.14)) {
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
                    // Update transient @State during drag to avoid 60fps UserDefaults writes.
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

                staticProofreadColumnHairline(palette: p)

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

                Text(previewText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(previewText))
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
                    Button(settingsStore.t("proofread.table.restore_short")) {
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
                .help(row.isConfirmed ? settingsStore.t("proofread.menu.untoggle_done") : settingsStore.t("proofread.menu.toggle_done"))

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
                        .help(settingsStore.t("proofread.table.marked_help"))
                }

                Text(previewText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(previewText))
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
            Text(settingsStore.t("proofread.table.badge_added"))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.teal)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.teal.opacity(0.14)))
        case .modified(let textChanged, let positionChanged, _):
            let label = textChanged
                ? settingsStore.t("proofread.table.badge_modified")
                : (positionChanged ? settingsStore.t("proofread.table.badge_moved") : settingsStore.t("proofread.table.badge_category"))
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
