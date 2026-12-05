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
                        .help(settingsStore.t("panel.change_group_help"))

                        reviewModeControls

                        Spacer(minLength: 4)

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
                    Text(settingsStore.f("panel.label_count", page.labels.count))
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
                    reviewDualList(page: page, palette: p)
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
                    Divider()
                    Button(settingsStore.t("menu.review.exit"), role: .destructive) {
                        viewModel.exitProofreadMode()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .frame(width: 20)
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
            HStack(spacing: 6) {
                Picker("", selection: $viewModel.reviewFilter) {
                    ForEach(ReviewFilterMode.allCases) { mode in
                        Text(mode.localizedName(for: settingsStore.appLanguage)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }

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

    private func reviewDualList(page: PageSnapshot, palette p: ThemePalette) -> some View {
        let entries = filteredReviewEntries(for: page)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    if entries.isEmpty {
                        Text("当前筛选条件下无标号")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                            if let candIdx = entry.candidateIndex.map(Int.init),
                               candIdx < page.labels.count {
                                let label = page.labels[candIdx]
                                let isSelected = viewModel.selectedLabelIndex == candIdx && viewModel.selectedDeletedReferenceEntry == nil
                                let isHovered = hoveredLabelIndex == candIdx
                                let isDone = viewModel.isLabelReviewCompleted(runtimeID: label.runtimeId)

                                HStack(spacing: 6) {
                                    Button {
                                        viewModel.toggleReviewCompleted(runtimeID: label.runtimeId)
                                    } label: {
                                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(isDone ? Color.green : Color.secondary.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                    .help(isDone ? "取消校对完成" : "标记为校对完成 ✓")

                                    labelRow(pageName: page.name, index: candIdx, label: label, totalCount: page.labels.count, palette: p, isSelected: isSelected)

                                    reviewStatusMiniBadge(for: entry)
                                }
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
                                .id(candIdx)
                                .onHover { hovering in
                                    hoveredLabelIndex = hovering ? candIdx : (hoveredLabelIndex == candIdx ? nil : hoveredLabelIndex)
                                }
                                .onTapGesture {
                                    viewModel.selectLabel(candIdx, focusEditor: viewModel.workMode == .input)
                                }
                            } else if entry.status == .deleted {
                                let isSelected = viewModel.selectedDeletedReferenceEntry?.referenceIndex == entry.referenceIndex
                                HStack(spacing: 6) {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.red)
                                    Text("原#\(Int(entry.referenceIndex ?? 0) + 1)")
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(.red)
                                    Text(entry.referenceText.isEmpty ? "（空文本）" : Self.singleLinePreview(entry.referenceText))
                                        .font(.system(size: 12))
                                        .strikethrough()
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button("恢复") {
                                        viewModel.restoreDeletedReferenceLabel(entry)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                .padding(.vertical, p.rowVerticalPadding)
                                .padding(.horizontal, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                        .fill(isSelected ? Color.red.opacity(0.16) : Color.red.opacity(0.06))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                        .strokeBorder(isSelected ? Color.red.opacity(0.45) : Color.red.opacity(0.16), lineWidth: 0.8)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    viewModel.selectDeletedReferenceEntry(entry)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
            }
            .background(p.panelBackground)
            .onChange(of: viewModel.selectedLabelIndex) { newIdx in
                if let newIdx {
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
        }
    }

    private func filteredReviewEntries(for page: PageSnapshot) -> [LabelDiffEntry] {
        guard let pageDiff = viewModel.currentPageDiff else {
            return []
        }
        return pageDiff.entries.filter { entry in
            switch viewModel.reviewFilter {
            case .all:
                return true
            case .changedOnly:
                return entry.status != .unchanged
            case .unreviewed:
                guard let runtimeID = entry.candidateRuntimeId else { return true }
                return !viewModel.completedReviewLabelIDs.contains(runtimeID)
            case .completed:
                guard let runtimeID = entry.candidateRuntimeId else { return false }
                return viewModel.completedReviewLabelIDs.contains(runtimeID)
            }
        }
    }

    @ViewBuilder
    private func reviewStatusMiniBadge(for entry: LabelDiffEntry) -> some View {
        switch entry.status {
        case .unchanged:
            EmptyView()
        case .added:
            Text("新增")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.teal)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.teal.opacity(0.14)))
        case .deleted:
            Text("已删")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.red.opacity(0.14)))
        case .modified:
            let label = entry.textChanged ? "修改" : (entry.positionChanged ? "移动" : "分组")
            let tint: Color = entry.textChanged ? .orange : (entry.positionChanged ? .purple : .blue)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(tint.opacity(0.14)))
        }
    }

    private func indexModeList(page: PageSnapshot, palette p: ThemePalette) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(page.labels.enumerated()), id: \.offset) { idx, label in
                        let isSelected = viewModel.selectedLabelIndex == idx
                        let isHovered = hoveredLabelIndex == idx

                        labelRow(pageName: page.name, index: idx, label: label, totalCount: page.labels.count, palette: p, isSelected: isSelected)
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
                            .id(idx)
                            .onHover { hovering in
                                hoveredLabelIndex = hovering ? idx : (hoveredLabelIndex == idx ? nil : hoveredLabelIndex)
                            }
                            .onTapGesture {
                                viewModel.selectLabel(idx, focusEditor: viewModel.workMode == .input)
                            }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
            }
            .background(p.panelBackground)
            .onChange(of: viewModel.selectedLabelIndex) { newIdx in
                if let newIdx {
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
        }
    }

    private func groupModeTree(page: PageSnapshot, palette p: ThemePalette) -> some View {
        ScrollView {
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
                                Text("\(matching.count)")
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
                                ForEach(matching, id: \.offset) { idx, label in
                                    let isSelected = viewModel.selectedLabelIndex == idx
                                    let isHovered = hoveredLabelIndex == idx
                                    labelRow(pageName: page.name, index: idx, label: label, totalCount: page.labels.count, palette: p, isSelected: isSelected)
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
        pageName: String,
        index: Int,
        label: LabelSnapshot,
        totalCount: Int,
        palette p: ThemePalette,
        isSelected: Bool
    ) -> some View {
        let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
        let catColor = viewModel.color(forCategoryIndex: label.categoryIndex)
        return HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(isSelected ? Color.white : catColor)
                .frame(minWidth: 22, minHeight: 19)
                .padding(.horizontal, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSelected ? catColor : catColor.opacity(p.isDark ? 0.20 : 0.12))
                )
            if isMarked {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.orange)
                    .help("已标记标号")
            }
            Text(label.effectiveText.isEmpty ? "（空文本）" : Self.singleLinePreview(label.effectiveText))
                .font(label.effectiveText.isEmpty ? .system(size: 12.5).italic() : .system(size: 13))
                .lineLimit(1)
                .foregroundStyle(label.effectiveText.isEmpty ? Color.secondary.opacity(0.6) : Color.primary)
            Spacer(minLength: 4)
        }
        .contextMenu {
            Button(isMarked ? "取消标记" : "标记标号") {
                viewModel.toggleMark(label: label, displayNumber: index + 1)
            }
            Divider()
            Menu("移动分组") {
                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                    Button(cat.name) {
                        viewModel.updateLabelCategory(labelIndex: index, categoryIndex: cat.index)
                    }
                }
            }
            if index > 0 {
                Button("上移序号 (#\(index + 1) → #\(index))") {
                    viewModel.reorderLabel(from: index, to: index - 1)
                }
            }
            if index + 1 < totalCount {
                Button("下移序号 (#\(index + 1) → #\(index + 2))") {
                    viewModel.reorderLabel(from: index, to: index + 1)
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
                        Circle()
                            .fill(catColor)
                            .frame(width: 8.5, height: 8.5)
                        Text(settingsStore.f("panel.editor.label_title", idx + 1))
                            .font(.system(size: 12, weight: .semibold))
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
