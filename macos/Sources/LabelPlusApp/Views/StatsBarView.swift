import SwiftUI

/// Bottom status bar matching legacy LabelPlusFX statsBar.
struct StatsBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel

    var body: some View {
        HStack(spacing: 0) {
            Text(viewModel.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)

            Spacer()

            Divider().frame(height: 14)

            // Coordinates (cursor or selected label)
            Text(coordinateText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 112)
                .padding(.horizontal, 6)

            Divider().frame(height: 14)

            // Save state
            Text(viewModel.snapshot.isDirty ? "未保存改动" : "已保存")
                .font(.caption)
                .foregroundStyle(viewModel.snapshot.isDirty ? .orange : .secondary)
                .frame(width: 84)
                .padding(.horizontal, 6)

            Divider().frame(height: 14)

            // Accumulated editing time
            Text("累计编辑时间：\(viewModel.formattedElapsedTime)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 162)
                .padding(.horizontal, 6)

            Divider().frame(height: 14)

            // File character count
            Text("当前翻译字数：\(viewModel.totalCharCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 136, alignment: .leading)
                .padding(.horizontal, 8)
        }
        .frame(height: 24)
        .background(.bar)
    }

    private var coordinateText: String {
        if let coords = viewModel.cursorCoords {
            return String(format: "%.3f : %.3f", coords.x, coords.y)
        }
        if let label = viewModel.currentLabel {
            return String(format: "%.3f : %.3f", label.x, label.y)
        }
        return "-- : --"
    }
}
