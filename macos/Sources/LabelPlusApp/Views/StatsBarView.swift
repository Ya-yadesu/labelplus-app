import SwiftUI

/// Bottom status bar matching legacy LabelPlusFX statsBar order while replacing dated
/// vertical grid dividers with crisp status dots, subtle icons, and clean tabular readouts.
struct StatsBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var hudState: WorkspaceHUDState
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
    }

    var body: some View {
        let p = palette
        let isDirty = viewModel.snapshot.isDirty

        HStack(spacing: 10) {
            Text(viewModel.statusMessage)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            // Coordinates (cursor or selected label)
            statChip(
                icon: "scope",
                text: coordinateText,
                palette: p,
                minWidth: 96
            )

            // Save state pill with glowing dot
            HStack(spacing: 5) {
                Circle()
                    .fill(isDirty ? Color.orange : Color.green.opacity(0.85))
                    .frame(width: 6, height: 6)
                Text(isDirty ? viewModel.settingsStore.t("stats.dirty") : viewModel.settingsStore.t("stats.saved"))
                    .font(.system(size: 11, weight: isDirty ? .medium : .regular))
                    .foregroundStyle(isDirty ? Color.orange : Color.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(isDirty ? Color.orange.opacity(0.12) : p.controlTrayFill)
            )

            // Backup state
            statChip(
                icon: "clock.arrow.circlepath",
                text: backupText,
                palette: p
            )

            // Accumulated editing time
            statChip(
                icon: "timer",
                text: "\(viewModel.settingsStore.t("stats.elapsed"))\(hudState.formattedElapsedTime)",
                palette: p
            )

            // File character count
            statChip(
                icon: "character.cursor.ibeam",
                text: "\(viewModel.settingsStore.t("stats.char_count"))\(viewModel.totalCharCount)",
                palette: p
            )
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(p.toolbarSurface)
    }

    private func statChip(
        icon: String,
        text: String,
        palette: ThemePalette,
        minWidth: CGFloat? = nil
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.secondary.opacity(0.75))
            Text(text)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
        .frame(minWidth: minWidth, alignment: .leading)
    }

    private var backupText: String {
        if !viewModel.capabilities.canAutoBackup { return viewModel.settingsStore.t("stats.proofread_no_backup") }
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
