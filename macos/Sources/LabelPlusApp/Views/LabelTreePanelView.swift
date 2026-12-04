import AppKit
import LabelPlusEngine
import SwiftUI

/// Right vertical split column matching legacy LabelPlusFX:
/// - Top: WorkMode button + Category dropdown + ViewMode button + TreeView (Index/Group mode)
/// - Bottom: Collapsible TitledPane header + AppKit NSTextView translation editor
struct LabelTreePanelView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @State private var draftTranslation: String = ""
    @State private var expandedGroups: Set<UInt32> = [0, 1, 2, 3, 4, 5, 6, 7, 8]

    var body: some View {
        VSplitView {
            treeSection
                .frame(minHeight: 180)

            editorSection
                .frame(
                    minHeight: viewModel.isEditorExpanded ? 140 : 32,
                    maxHeight: viewModel.isEditorExpanded ? .infinity : 32
                )
        }
        .onChange(of: viewModel.selectedPageIndex) { _ in syncDraftTranslation() }
        .onChange(of: viewModel.selectedLabelIndex) { _ in syncDraftTranslation() }
        .onChange(of: viewModel.snapshot.revision) { _ in syncDraftTranslation() }
        .onAppear { syncDraftTranslation() }
    }

    // MARK: - Upper Tree Section

    private var treeSection: some View {
        VStack(spacing: 0) {
            // Top bar: [WorkMode] [Category Picker]  Spacer  [ViewMode]
            HStack(spacing: 6) {
                Button {
                    viewModel.toggleWorkMode()
                } label: {
                    Text(viewModel.workMode.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .frame(minWidth: 64)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(viewModel.workMode == .label ? .accentColor : .orange)
                .help("切换工作模式（快捷键 Tab）")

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
                .frame(minWidth: 96, maxWidth: 150)
                .controlSize(.small)
                .help("修改当前选中标号的分组")

                Spacer(minLength: 4)

                Button {
                    viewModel.toggleViewMode()
                } label: {
                    Text(viewModel.viewMode.rawValue)
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("在顺序浏览与分组浏览之间切换")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor))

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
                    Text("\(page.labels.count) 条标号")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

                Divider()

                if viewModel.viewMode == .index {
                    indexModeList(page: page)
                } else {
                    groupModeTree(page: page)
                }
            } else {
                Spacer()
                Text("暂无页面")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func indexModeList(page: PageSnapshot) -> some View {
        List(selection: $viewModel.selectedLabelIndex) {
            ForEach(Array(page.labels.enumerated()), id: \.offset) { idx, label in
                labelRow(index: idx, label: label, totalCount: page.labels.count)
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
                            labelRow(index: idx, label: label, totalCount: page.labels.count)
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

    private func labelRow(index: Int, label: LabelSnapshot, totalCount: Int) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(viewModel.color(forCategoryIndex: label.categoryIndex))
                .frame(width: 9, height: 9)
            Text("\(index + 1)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(minWidth: 22, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(label.effectiveText.isEmpty ? "（空文本）" : label.effectiveText.replacingOccurrences(of: "\n", with: " ↵ "))
                .font(.system(size: 13))
                .lineLimit(1)
                .foregroundStyle(label.effectiveText.isEmpty ? .tertiary : .primary)
            Spacer()
        }
        .contextMenu {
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
                        Text("标号 \(idx + 1)")
                            .font(.system(size: 12, weight: .semibold))
                        Text("· \(viewModel.categoryName(forIndex: label.categoryIndex))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.3f, %.3f", label.x, label.y))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("翻译编辑区（未选中标号）")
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
                if viewModel.currentLabel != nil {
                    MacTextEditor(
                        text: $draftTranslation,
                        isEditable: true,
                        focusTrigger: viewModel.focusEditorTrigger
                    ) { updated in
                        viewModel.updateSelectedTranslation(updated)
                    }
                } else {
                    VStack {
                        Spacer()
                        Text("请在左侧画布打点或在上方选择一个标号")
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

    private func syncDraftTranslation() {
        let current = viewModel.currentLabel?.translation ?? ""
        if draftTranslation != current {
            draftTranslation = current
        }
    }
}
