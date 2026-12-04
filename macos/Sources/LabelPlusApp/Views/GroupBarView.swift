import LabelPlusEngine
import SwiftUI

private struct EditableCategory: Identifiable {
    let category: CategorySnapshot
    var id: UInt32 { category.index }
}

/// Horizontal group bar placed directly above the label canvas (matching legacy CGroupBar).
struct GroupBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @State private var isCreatingGroup = false
    @State private var editingCategory: EditableCategory?

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                        let isSelected = viewModel.activeCategoryIndex == cat.index
                        Button {
                            viewModel.activeCategoryIndex = cat.index
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: cat.colorHex))
                                    .frame(width: 10, height: 10)
                                Text(cat.name)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(
                                        isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                                        lineWidth: isSelected ? 1.5 : 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("重命名 / 修改颜色…") {
                                editingCategory = EditableCategory(category: cat)
                            }
                            Divider()
                            Button("删除分组", role: .destructive) {
                                viewModel.removeCategory(index: cat.index)
                            }
                            .disabled(viewModel.snapshot.categories.count <= 1)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Spacer(minLength: 4)

            Button {
                isCreatingGroup = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help("新增分组")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $isCreatingGroup) {
            CategoryEditorSheet(
                title: "新增分组",
                initialName: "新分组\(viewModel.snapshot.categories.count + 1)",
                initialColor: Color(hex: "66CCFF")
            ) { name, colorHex in
                viewModel.addCategory(name: name, colorHex: colorHex)
            }
        }
        .sheet(item: $editingCategory) { item in
            CategoryEditorSheet(
                title: "编辑分组",
                initialName: item.category.name,
                initialColor: Color(hex: item.category.colorHex)
            ) { name, colorHex in
                viewModel.updateCategory(index: item.category.index, name: name, colorHex: colorHex)
            }
        }
    }
}

struct CategoryEditorSheet: View {
    let title: String
    @State var name: String
    @State var color: Color
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(title: String, initialName: String, initialColor: Color, onSave: @escaping (String, String) -> Void) {
        self.title = title
        self._name = State(initialValue: initialName)
        self._color = State(initialValue: initialColor)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)

            HStack {
                Text("分组名称")
                    .frame(width: 68, alignment: .trailing)
                TextField("请输入分组名称", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Text("分组颜色")
                    .frame(width: 68, alignment: .trailing)
                ColorPicker("", selection: $color, supportsOpacity: false)
                    .labelsHidden()
                Text("#\(color.toHexString())")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                Button("确定") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        onSave(trimmed, color.toHexString())
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 300)
    }
}
