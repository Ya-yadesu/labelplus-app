import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    func indexModeList(page: PageSnapshot) -> some View {
        let displayMap = ProofreadTableBuilder.displayNumberMap(for: page)
        let isStacked = settingsStore.labelListStyle == .stacked
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: isStacked ? 0 : DS.Spacing.xxs) {
                    if isStacked {
                        stackedPageHeader(
                            page: page,
                            count: page.labels.filter { !$0.isDeleted }.count
                        )
                        DSSeparator(.horizontal, weight: .subtle)
                    }

                    if !isStacked || isStackedPageExpanded(for: page) {
                        ForEach(Array(page.labels.enumerated()), id: \.element.runtimeId) { idx, label in
                            let isSelected = viewModel.selectedLabelIndex == idx
                            let isSearchMatch = !label.isDeleted && searchState.containsMatch(runtimeId: label.runtimeId)
                            let isActiveSearchMatch = !label.isDeleted && searchState.isCurrentMatch(runtimeId: label.runtimeId)
                            let displayNum = displayMap[idx]

                            HoverableRowContainer { isHovered in
                                if isStacked {
                                    VStack(spacing: 0) {
                                        stackedLabelRow(
                                            index: idx,
                                            displayNumber: displayNum,
                                            label: label,
                                            isSelected: isSelected
                                        )
                                        .padding(.vertical, ds.rowVerticalInset)
                                        .padding(.leading, DS.Spacing.lg)
                                        .padding(.trailing, DS.Spacing.sm + 2)
                                        .frame(maxWidth: .infinity, minHeight: ds.rowMinHeight, alignment: .leading)
                                        .background(
                                            stackedRowBackground(
                                                rowIndex: idx,
                                                isSelected: isSelected,
                                                isHovered: isHovered,
                                                isSearchMatch: isSearchMatch,
                                                isActiveSearchMatch: isActiveSearchMatch
                                            )
                                        )
                                        .overlay {
                                            stackedRowBorder(
                                                isSelected: isSelected,
                                                isSearchMatch: isSearchMatch,
                                                isActiveSearchMatch: isActiveSearchMatch
                                            )
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            viewModel.selectLabel(idx, focusEditor: shouldFocusEditorOnRowTap)
                                        }
                                        .contextMenu {
                                            standardLabelContextMenu(index: idx, displayNumber: displayNum, label: label)
                                        }

                                        DSSeparator(.horizontal, weight: .subtle)
                                    }
                                } else {
                                    labelRow(index: idx, displayNumber: displayNum, label: label, isSelected: isSelected)
                                        .padding(.vertical, ds.rowVerticalInset)
                                        .padding(.horizontal, DS.Spacing.sm)
                                        .frame(maxWidth: .infinity, minHeight: ds.rowMinHeight, alignment: .leading)
                                        .background(
                                            standardRowBackground(
                                                isSelected: isSelected,
                                                isHovered: isHovered,
                                                isSearchMatch: isSearchMatch,
                                                isActiveSearchMatch: isActiveSearchMatch
                                            )
                                        )
                                        .overlay {
                                            standardRowBorder(
                                                isSelected: isSelected,
                                                isSearchMatch: isSearchMatch,
                                                isActiveSearchMatch: isActiveSearchMatch
                                            )
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            viewModel.selectLabel(idx, focusEditor: shouldFocusEditorOnRowTap)
                                        }
                                        .contextMenu {
                                            standardLabelContextMenu(index: idx, displayNumber: displayNum, label: label)
                                        }
                                }
                            }
                            .id(label.runtimeId)
                        }
                    }
                }
                .padding(.horizontal, isStacked ? 0 : DS.Spacing.sm)
                .padding(.vertical, isStacked ? 0 : DS.Spacing.xs + 2)
            }
            .background(ds.panelBackground)
            .onChange(of: labelScrollSelectionKey) { key in
                if let newIdx = key.labelIndex,
                   let current = viewModel.currentPage,
                   current.labels.indices.contains(newIdx) {
                    withAnimation(ds.fastAnimation) {
                        proxy.scrollTo(current.labels[newIdx].runtimeId, anchor: .center)
                    }
                }
            }
        }
    }

    func groupModeTree(page: PageSnapshot) -> some View {
        let displayMap = ProofreadTableBuilder.displayNumberMap(for: page)
        let isStacked = settingsStore.labelListStyle == .stacked
        let groupedByCategory = Dictionary(
            grouping: Array(page.labels.enumerated()),
            by: { $0.element.categoryIndex }
        )
        return ScrollViewReader { proxy in
            ScrollView {
            LazyVStack(alignment: .leading, spacing: isStacked ? 0 : DS.Spacing.sm) {
                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                    let matching = groupedByCategory[cat.index] ?? []
                    let isExpanded = expandedGroups.contains(cat.index)
                    let catColor = Color(hex: cat.colorHex)

                    VStack(alignment: .leading, spacing: isStacked ? 0 : DS.Spacing.xxs) {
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
                                Text("\(matching.filter { !$0.element.isDeleted }.count)")
                                    .font(DS.Typography.microDigits)
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                    .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                    .background(Capsule().fill(ds.controlSubtleFill))
                            }
                            .padding(.horizontal, DS.Spacing.sm)
                            .padding(.vertical, DS.Spacing.xs + 1)
                            .background {
                                if isStacked {
                                    ds.subHeaderFill
                                } else {
                                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                        .fill(ds.subHeaderFill)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isStacked {
                            DSSeparator(.horizontal, weight: .subtle)
                        }

                        if isExpanded {
                            if matching.isEmpty {
                                Text(settingsStore.t("proofread.table.group_empty"))
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Colors.textTertiary)
                                    .padding(.leading, DS.Spacing.xxl)
                                    .padding(.vertical, DS.Spacing.xs)
                                if isStacked {
                                    DSSeparator(.horizontal, weight: .subtle)
                                }
                            } else {
                                ForEach(Array(matching.enumerated()), id: \.element.element.runtimeId) { pos, pair in
                                    let idx = pair.offset
                                    let label = pair.element
                                    let isSelected = viewModel.selectedLabelIndex == idx
                                    let isSearchMatch = !label.isDeleted && searchState.containsMatch(runtimeId: label.runtimeId)
                                    let isActiveSearchMatch = !label.isDeleted && searchState.isCurrentMatch(runtimeId: label.runtimeId)
                                    let displayNum = displayMap[idx]

                                    HoverableRowContainer { isHovered in
                                        if isStacked {
                                            VStack(spacing: 0) {
                                                stackedLabelRow(
                                                    index: idx,
                                                    displayNumber: displayNum,
                                                    label: label,
                                                    isSelected: isSelected
                                                )
                                                .padding(.vertical, ds.rowVerticalInset)
                                                .padding(.leading, DS.Spacing.lg)
                                                .padding(.trailing, DS.Spacing.sm + 2)
                                                .frame(maxWidth: .infinity, minHeight: ds.rowMinHeight, alignment: .leading)
                                                .background(
                                                    stackedRowBackground(
                                                        rowIndex: pos,
                                                        isSelected: isSelected,
                                                        isHovered: isHovered,
                                                        isSearchMatch: isSearchMatch,
                                                        isActiveSearchMatch: isActiveSearchMatch
                                                    )
                                                )
                                                .overlay {
                                                    stackedRowBorder(
                                                        isSelected: isSelected,
                                                        isSearchMatch: isSearchMatch,
                                                        isActiveSearchMatch: isActiveSearchMatch
                                                    )
                                                }
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    viewModel.selectLabel(idx, focusEditor: shouldFocusEditorOnRowTap)
                                                }
                                                .contextMenu {
                                                    standardLabelContextMenu(index: idx, displayNumber: displayNum, label: label)
                                                }

                                                DSSeparator(.horizontal, weight: .subtle)
                                            }
                                        } else {
                                            labelRow(index: idx, displayNumber: displayNum, label: label, isSelected: isSelected)
                                                .padding(.vertical, ds.rowVerticalInset)
                                                .padding(.horizontal, DS.Spacing.sm)
                                                .padding(.leading, DS.Spacing.sm)
                                                .frame(maxWidth: .infinity, minHeight: ds.rowMinHeight, alignment: .leading)
                                                .background(
                                                    standardRowBackground(
                                                        isSelected: isSelected,
                                                        isHovered: isHovered,
                                                        isSearchMatch: isSearchMatch,
                                                        isActiveSearchMatch: isActiveSearchMatch
                                                    )
                                                )
                                                .overlay {
                                                    standardRowBorder(
                                                        isSelected: isSelected,
                                                        isSearchMatch: isSearchMatch,
                                                        isActiveSearchMatch: isActiveSearchMatch
                                                    )
                                                }
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    viewModel.selectLabel(idx, focusEditor: shouldFocusEditorOnRowTap)
                                                }
                                                .contextMenu {
                                                    standardLabelContextMenu(index: idx, displayNumber: displayNum, label: label)
                                                }
                                        }
                                    }
                                    .id(label.runtimeId)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, isStacked ? 0 : DS.Spacing.sm)
            .padding(.vertical, isStacked ? 0 : DS.Spacing.xs + 2)
            }
            .background(ds.panelBackground)
            .onChange(of: labelScrollSelectionKey) { key in
                if let newIdx = key.labelIndex,
                   let current = viewModel.currentPage,
                   current.labels.indices.contains(newIdx) {
                    withAnimation(ds.fastAnimation) {
                        proxy.scrollTo(current.labels[newIdx].runtimeId, anchor: .center)
                    }
                }
            }
        }
    }

    private func labelRow(
        index: Int,
        displayNumber: Int?,
        label: LabelSnapshot,
        isSelected: Bool
    ) -> some View {
        let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
        let categoryHex = categoryHexString(forIndex: label.categoryIndex)
        let badgeText: String = {
            if let displayNumber { return "\(displayNumber)" }
            if let origin = label.originIndex { return settingsStore.f("proofread.origin_short_fmt", Int(origin) + 1) }
            return "—"
        }()

        return HStack(alignment: .top, spacing: DS.Spacing.sm) {
            DSNumberBadge(
                text: badgeText,
                categoryHex: categoryHex,
                isSelected: isSelected,
                isDeleted: label.isDeleted
            )

            if isMarked && !label.isDeleted {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(DS.Colors.bookmark)
                    .padding(.top, 3)
                    .help(settingsStore.t("proofread.table.marked_help"))
            }

            Text(label.effectiveText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(label.effectiveText))
                .strikethrough(label.isDeleted)
                .font(label.effectiveText.isEmpty ? ds.rowItalicFont : ds.rowFont)
                .lineLimit(nil)
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(
                    label.isDeleted
                        ? DS.Colors.textSecondary
                        : (label.effectiveText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                )
        }
    }

    /// Classic stacked style row for Translation / Single-Hidden mode:
    /// `[●] 01: <wrapped translation text>`
    private func stackedLabelRow(
        index: Int,
        displayNumber: Int?,
        label: LabelSnapshot,
        isSelected: Bool
    ) -> some View {
        let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
        let categoryHex = categoryHexString(forIndex: label.categoryIndex)
        let numberPrefix: String = {
            if let displayNumber { return Self.stackedNumberPrefix(displayNumber) }
            if let origin = label.originIndex { return settingsStore.f("proofread.origin_stacked_fmt", Self.stackedNumberPrefix(Int(origin) + 1)) }
            return "--:"
        }()

        return HStack(alignment: .top, spacing: DS.Spacing.xs + 2) {
            Circle()
                .fill(label.isDeleted ? DS.Colors.destructive.opacity(0.45) : Color(hex: categoryHex))
                .frame(width: 11, height: 11)
                .overlay(
                    Circle()
                        .strokeBorder(
                            ds.isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.14),
                            lineWidth: 0.5
                        )
                )
                .padding(.top, 3)

            Text(numberPrefix)
                .font(ds.rowFont.monospacedDigit())
                .strikethrough(label.isDeleted, color: DS.Colors.destructive.opacity(0.85))
                .foregroundStyle(label.isDeleted ? DS.Colors.destructive : DS.Colors.textSecondary)
                .fixedSize()

            Text(label.effectiveText.isEmpty ? settingsStore.t("proofread.table.empty_text") : Self.singleLinePreview(label.effectiveText))
                .strikethrough(label.isDeleted)
                .font(label.effectiveText.isEmpty ? ds.rowItalicFont : ds.rowFont)
                .lineLimit(nil)
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(
                    label.isDeleted
                        ? DS.Colors.textSecondary
                        : (label.effectiveText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                )

            if isMarked && !label.isDeleted {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(DS.Colors.bookmark)
                    .padding(.top, 3)
                    .help(settingsStore.t("proofread.table.marked_help"))
            }
        }
    }

    @ViewBuilder
    private func stackedRowBackground(
        rowIndex: Int,
        isSelected: Bool,
        isHovered: Bool,
        isSearchMatch: Bool,
        isActiveSearchMatch: Bool
    ) -> some View {
        ZStack {
            if isSelected {
                Rectangle().fill(isSearchMatch ? ds.searchActiveMatchRowOverlay : ds.selectionFill)
            } else {
                if rowIndex % 2 == 1 {
                    Rectangle().fill(ds.subHeaderFill)
                }
                if isHovered {
                    Rectangle().fill(ds.hoverFill)
                }
                if isSearchMatch {
                    Rectangle().fill(isActiveSearchMatch ? ds.searchActiveMatchRowOverlay : ds.searchMatchRowOverlay)
                }
            }
        }
    }

    @ViewBuilder
    private func stackedRowBorder(
        isSelected: Bool,
        isSearchMatch: Bool,
        isActiveSearchMatch: Bool
    ) -> some View {
        if isSearchMatch && (isActiveSearchMatch || isSelected) {
            Rectangle().strokeBorder(ds.searchMatchRowBorder, lineWidth: 1)
        } else if isSelected, let border = ds.selectionBorder {
            Rectangle().strokeBorder(border, lineWidth: 1)
        }
    }

    func categoryHexString(forIndex categoryIndex: UInt32) -> String {
        viewModel.snapshot.categories.first(where: { $0.index == categoryIndex })?.colorHex ?? "007AFF"
    }

    /// Unified row fill layering selection, hover, and the persistent search-match overlay.
    @ViewBuilder
    private func standardRowBackground(
        isSelected: Bool,
        isHovered: Bool,
        isSearchMatch: Bool,
        isActiveSearchMatch: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
        ZStack {
            if isSelected {
                shape.fill(isSearchMatch ? ds.searchActiveMatchRowOverlay : ds.selectionFill)
            } else {
                if isHovered {
                    shape.fill(ds.hoverFill)
                }
                if isSearchMatch {
                    shape.fill(isActiveSearchMatch ? ds.searchActiveMatchRowOverlay : ds.searchMatchRowOverlay)
                }
            }
        }
    }

    @ViewBuilder
    private func standardRowBorder(
        isSelected: Bool,
        isSearchMatch: Bool,
        isActiveSearchMatch: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
        if isSearchMatch && (isActiveSearchMatch || isSelected) {
            shape.strokeBorder(ds.searchMatchRowBorder, lineWidth: 1)
        } else if isSelected, let border = ds.selectionBorder {
            shape.strokeBorder(border, lineWidth: 1)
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
}
