import SwiftUI

/// Bottom status bar matching legacy LabelPlusFX statsBar.
struct StatsBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var hudState: WorkspaceHUDState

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
            Text(viewModel.snapshot.isDirty ? viewModel.settingsStore.t("stats.dirty") : viewModel.settingsStore.t("stats.saved"))
                .font(.caption)
                .foregroundStyle(viewModel.snapshot.isDirty ? .orange : .secondary)
                .frame(width: 74)
                .padding(.horizontal, 6)

            Divider().frame(height: 14)

            // Backup state
            Text(backupText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 132)
                .padding(.horizontal, 6)

            Divider().frame(height: 14)

            // Accumulated editing time
            Text("\(viewModel.settingsStore.t("stats.elapsed"))\(hudState.formattedElapsedTime)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 158)
                .padding(.horizontal, 6)

            Divider().frame(height: 14)

            // File character count
            Text("\(viewModel.settingsStore.t("stats.char_count"))\(viewModel.totalCharCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 126, alignment: .leading)
                .padding(.horizontal, 8)
        }
        .frame(height: 24)
        .background(.bar)
    }

    private var backupText: String {
        if let timeStr = hudState.formattedLastBackupTime {
            return "\(viewModel.settingsStore.t("stats.last_backup"))\(timeStr)"
        }
        return viewModel.settingsStore.t("stats.not_backed")
    }

    private var coordinateText: String {
        if let coords = hudState.cursorCoords {
            return String(format: "%.3f : %.3f", coords.x, coords.y)
        }
        if let label = viewModel.currentLabel {
            return String(format: "%.3f : %.3f", label.x, label.y)
        }
        return "-- : --"
    }
}
