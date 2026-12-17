import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    func indexModeList(page: PageSnapshot) -> some View {
        let displayMap = ProofreadTableBuilder.displayNumberMap(for: page)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: DS.Spacing.xxs) {
                    ForEach(Array(page.labels.enumerated()), id: \.element.runtimeId) { idx, label in
                        let isSelected = viewModel.selectedLabelIndex == idx
                        let isHovered = hoveredLabelIndex == idx
                        let isSearchMatch = !label.isDeleted && searchState.containsMatch(runtimeId: label.runtimeId)
                        let isActiveSearchMatch = !label.isDeleted && searchState.isCurrentMatch(runtimeId: label.runtimeId)
                        let displayNum = displayMap[idx]

                        labelRow(index: idx, displayNumber: displayNum, label: label, isSelected: isSelected)
                            .padding(.vertical, ds.rowVerticalInset)
                            .padding(.horizontal, DS.Spacing.sm)
                            .frame(minHeight: ds.rowMinHeight)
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
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, DS.Spacing.xs + 2)
            }
            .background(ds.panelBackground)
            .onChange(of: viewModel.selectedLabelIndex) { newIdx in
                if let newIdx, page.labels.indices.contains(newIdx) {
                    withAnimation(ds.fastAnimation) {
                        proxy.scrollTo(page.labels[newIdx].runtimeId, anchor: .center)
                    }
                }
            }
        }
    }

    func groupModeTree(page: PageSnapshot) -> some View {
        let displayMap = ProofreadTableBuilder.displayNumberMap(for: page)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: DS.Spacing.sm) {
                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                    let matching = Array(page.labels.enumerated()).filter { $0.element.categoryIndex == cat.index }
                    let isExpanded = expandedGroups.contains(cat.index)
                    let catColor = Color(hex: cat.colorHex)

                    VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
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
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                    .fill(ds.subHeaderFill)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            if matching.isEmpty {
                                Text("（无标号）")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Colors.textTertiary)
                                    .padding(.leading, DS.Spacing.xxl)
                                    .padding(.vertical, DS.Spacing.xs)
                            } else {
                                ForEach(matching, id: \.element.runtimeId) { idx, label in
                                    let isSelected = viewModel.selectedLabelIndex == idx
                                    let isHovered = hoveredLabelIndex == idx
                                    let isSearchMatch = !label.isDeleted && searchState.containsMatch(runtimeId: label.runtimeId)
                                    let isActiveSearchMatch = !label.isDeleted && searchState.isCurrentMatch(runtimeId: label.runtimeId)
                                    let displayNum = displayMap[idx]
                                    labelRow(index: idx, displayNumber: displayNum, label: label, isSelected: isSelected)
                                        .padding(.vertical, ds.rowVerticalInset)
                                        .padding(.horizontal, DS.Spacing.sm)
                                        .padding(.leading, DS.Spacing.sm)
                                        .frame(minHeight: ds.rowMinHeight)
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
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs + 2)
        }
        .background(ds.panelBackground)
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
            if let origin = label.originIndex { return "原\(Int(origin) + 1)" }
            return "—"
        }()

        return HStack(spacing: DS.Spacing.sm) {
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
                    .help("已标记标号")
            }

            Text(label.effectiveText.isEmpty ? "（空文本）" : Self.singleLinePreview(label.effectiveText))
                .strikethrough(label.isDeleted)
                .font(label.effectiveText.isEmpty ? ds.rowItalicFont : ds.rowFont)
                .lineLimit(1)
                .foregroundStyle(
                    label.isDeleted
                        ? DS.Colors.textSecondary
                        : (label.effectiveText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                )

            Spacer(minLength: DS.Spacing.xs)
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
