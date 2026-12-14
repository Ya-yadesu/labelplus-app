import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    func indexModeList(page: PageSnapshot, palette p: ThemePalette) -> some View {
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

    func groupModeTree(page: PageSnapshot, palette p: ThemePalette) -> some View {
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

}
