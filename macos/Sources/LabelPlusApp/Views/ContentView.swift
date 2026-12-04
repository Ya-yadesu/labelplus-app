import LabelPlusEngine
import SwiftUI

/// Classic LabelPlusFX 2-column HSplitView layout:
/// - Left: GroupBar + LabelPane Canvas + Scale/Page bar
/// - Right: VSplitView (Label TreeView + Collapsible Translation Editor)
/// - Bottom: Optional StatsBar
struct ContentView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Binding var isEditingComment: Bool

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                CanvasWorkspaceView(viewModel: viewModel)
                    .frame(minWidth: 480, idealWidth: 740, maxWidth: .infinity, maxHeight: .infinity)

                LabelTreePanelView(viewModel: viewModel)
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 540, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.showStatsBar {
                Divider()
                StatsBarView(viewModel: viewModel)
            }
        }
        .navigationTitle(viewModel.windowTitle)
        .alert("操作失败", isPresented: Binding(
            get: { viewModel.lastErrorMessage != nil },
            set: { if !$0 { viewModel.lastErrorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(viewModel.lastErrorMessage ?? "")
        }
        .sheet(isPresented: $isEditingComment) {
            CommentEditorSheet(initialComment: viewModel.snapshot.comment) { updated in
                viewModel.updateComment(updated)
            }
        }
    }
}

private struct CommentEditorSheet: View {
    @State var comment: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(initialComment: String, onSave: @escaping (String) -> Void) {
        self._comment = State(initialValue: initialComment)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑项目注释")
                .font(.headline)

            MacTextEditor(text: $comment)
                .frame(width: 400, height: 140)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 1)
                )

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                Button("保存") {
                    onSave(comment)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}
