import AppKit
import LabelPlusEngine
import SwiftUI

/// Right vertical split column matching legacy LabelPlusFX:
/// - Top: WorkMode button + Category dropdown + ViewMode button + TreeView (Index/Group mode)
/// - Bottom: Collapsible TitledPane header + AppKit NSTextView translation editor
struct LabelTreePanelView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @State private var expandedGroups: Set<UInt32> = Set(0..<32)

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
        VStack(spacing: 0) {
            // Top bar: [WorkMode] [Category Picker] [Review 3-state button] Spacer [ViewMode]
            GeometryReader { barGeo in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            viewModel.toggleWorkMode()
                        } label: {
                            Text(viewModel.workMode.localizedName(for: settingsStore.appLanguage))
                                .font(.system(size: 12, weight: .medium))
                                .frame(minWidth: 52)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(viewModel.workMode == .label ? .accentColor : .orange)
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
                            Text(viewModel.viewMode.localizedName(for: settingsStore.appLanguage))
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(settingsStore.t("panel.toggle_view_mode_help"))
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: barGeo.size.width, minHeight: 34)
                }
            }
            .frame(height: 34)
            .background(Color(nsColor: .windowBackgroundColor))

            if viewModel.reviewMode == .proofreadSingleHidden {
                Divider()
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
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.12))
            }

            if viewModel.reviewMode == .proofreadDual {
                Divider()
                reviewFilterAndStatsBar
            }

            Divider()

            // Page root header
            if let page = viewModel.currentPage {
                HStack(spacing: 6) {
                    Image(systemName: "doc.richtext")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(page.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(settingsStore.f("panel.label_count", page.labels.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

                Divider()

                if viewModel.reviewMode == .proofreadDual {
                    reviewDualList(page: page)
                } else if viewModel.viewMode == .index {
                    indexModeList(page: page)
                } else {
                    groupModeTree(page: page)
                }
            } else {
                Spacer()
                Text(settingsStore.t("panel.no_pages"))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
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

    private func reviewDualList(page: PageSnapshot) -> some View {
        let entries = filteredReviewEntries(for: page)
        return List {
            if entries.isEmpty {
                Text("当前筛选条件下无标号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            } else {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    if let candIdx = entry.candidateIndex.map(Int.init),
                       candIdx < page.labels.count {
                        let label = page.labels[candIdx]
                        let isSelected = viewModel.selectedLabelIndex == candIdx && viewModel.selectedDeletedReferenceEntry == nil
                        let isDone = viewModel.isLabelReviewCompleted(runtimeID: label.runtimeId)

                        HStack(spacing: 6) {
                            Button {
                                viewModel.toggleReviewCompleted(runtimeID: label.runtimeId)
                            } label: {
                                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(isDone ? Color.green : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(isDone ? "取消校对完成" : "标记为校对完成 ✓")

                            labelRow(pageName: page.name, index: candIdx, label: label, totalCount: page.labels.count)

                            reviewStatusMiniBadge(for: entry)
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
                        )
                        .contentShape(Rectangle())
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
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(isSelected ? Color.red.opacity(0.16) : Color.red.opacity(0.05))
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            viewModel.selectDeletedReferenceEntry(entry)
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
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

    private func indexModeList(page: PageSnapshot) -> some View {
        List(
            selection: Binding(
                get: { viewModel.selectedLabelIndex },
                set: { newValue in
                    if let idx = newValue {
                        viewModel.selectLabel(idx, focusEditor: viewModel.workMode == .input)
                    } else {
                        viewModel.selectedLabelIndex = nil
                    }
                }
            )
        ) {
            ForEach(Array(page.labels.enumerated()), id: \.offset) { idx, label in
                labelRow(pageName: page.name, index: idx, label: label, totalCount: page.labels.count)
                    .tag(idx)
            }
        }
        .listStyle(.inset)
    }

    private func groupModeTree(page: PageSnapshot) -> some View {
        List {
            ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                let matching = Array(page.labels.enumerated()).filter { $0.element.categoryIndex == cat.index }
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expandedGroups.contains(cat.index) },
                        set: { expanded in
                            if expanded {
                                expandedGroups.insert(cat.index)
                            } else {
                                expandedGroups.remove(cat.index)
                            }
                        }
                    )
                ) {
                    if matching.isEmpty {
                        Text("（无标号）")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(matching, id: \.offset) { idx, label in
                            labelRow(pageName: page.name, index: idx, label: label, totalCount: page.labels.count)
                                .padding(.vertical, 1)
                                .padding(.horizontal, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(
                                            viewModel.selectedLabelIndex == idx
                                                ? Color.accentColor.opacity(0.2)
                                                : Color.clear
                                        )
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    viewModel.selectLabel(idx, focusEditor: viewModel.workMode == .input)
                                }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: cat.colorHex))
                            .frame(width: 10, height: 10)
                        Text(cat.name)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("\(matching.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func labelRow(pageName: String, index: Int, label: LabelSnapshot, totalCount: Int) -> some View {
        let isMarked = viewModel.isLabelMarked(runtimeID: label.runtimeId)
        return HStack(spacing: 8) {
            Circle()
                .fill(viewModel.color(forCategoryIndex: label.categoryIndex))
                .frame(width: 9, height: 9)
            Text("\(index + 1)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(minWidth: 22, alignment: .trailing)
                .foregroundStyle(.secondary)
            if isMarked {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help("已标记标号")
            }
            Text(label.effectiveText.isEmpty ? "（空文本）" : Self.singleLinePreview(label.effectiveText))
                .font(.system(size: 13))
                .lineLimit(1)
                .foregroundStyle(label.effectiveText.isEmpty ? .tertiary : .primary)
            Spacer()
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
        VStack(spacing: 0) {
            // TitledPane-style header showing selected label index & collapse toggle
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    viewModel.isEditorExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.isEditorExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if let label = viewModel.currentLabel, let idx = viewModel.selectedLabelIndex {
                        Circle()
                            .fill(viewModel.color(forCategoryIndex: label.categoryIndex))
                            .frame(width: 9, height: 9)
                        Text(settingsStore.f("panel.editor.label_title", idx + 1))
                            .font(.system(size: 12, weight: .semibold))
                        Text("· \(viewModel.categoryName(forIndex: label.categoryIndex))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.3f, %.3f", label.x, label.y))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(settingsStore.t("panel.editor.empty_header"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .contentShape(Rectangle())
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .buttonStyle(.plain)

            if viewModel.isEditorExpanded {
                Divider()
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
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color(nsColor: .controlBackgroundColor))
                } else if let currentLabel = viewModel.currentLabel {
                    VStack(spacing: 0) {
                        if viewModel.reviewMode == .proofreadDual {
                            ReviewReferenceDiffPane(
                                entry: viewModel.currentSelectedDiffEntry,
                                onRevertToReference: {
                                    viewModel.revertSelectedLabelToReference()
                                }
                            )
                            Divider()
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
                            ligatureRules: settingsStore.ligatureRules,
                            quickInputItems: settingsStore.quickInputItems,
                            onAdjustFontSize: { delta in
                                settingsStore.adjustEditorFontSize(delta: delta)
                            }
                        )

                        if viewModel.reviewMode == .proofreadDual {
                            Divider()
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
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color(nsColor: .windowBackgroundColor))
                        }
                    }
                } else {
                    VStack {
                        Spacer()
                        Text(settingsStore.t("panel.editor.empty_body"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
    }
}
