import SwiftUI

/// Compact 24pt frameless status bar positioned beneath the right translation editor (D4, §2.4, §4.3).
/// Adapts gracefully to narrow right panels (260–480pt) without intruding under the edge-to-edge canvas.
/// Removes the permanent green "Saved" pill per §2.4; document dirty state uses native window chrome
/// and subtle low-glare text readouts.
struct StatsBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var hudState: WorkspaceHUDState
    @Environment(\.dsAppearance) private var ds

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            HStack(spacing: DS.Spacing.sm) {
                // Left: subtle status / unsaved indicator
                if viewModel.snapshot.isDirty {
                    Text(settingsStore.t("stats.dirty"))
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                } else {
                    Text(viewModel.statusMessage)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: DS.Spacing.xs)

                // Right: compact tabular readouts prioritized by available width
                if width >= 430 {
                    metricItem(
                        icon: "scope",
                        text: coordinateText,
                        help: coordinateText
                    )
                }

                if width >= 330 {
                    metricItem(
                        icon: "clock.arrow.circlepath",
                        text: compactBackupText,
                        help: fullBackupText
                    )
                }

                metricItem(
                    icon: "timer",
                    text: hudState.formattedElapsedTime,
                    help: "\(settingsStore.t("stats.elapsed"))\(hudState.formattedElapsedTime)"
                )

                metricItem(
                    icon: "character.cursor.ibeam",
                    text: settingsStore.f("stats.chars_short", viewModel.totalCharCount),
                    help: "\(settingsStore.t("stats.char_count"))\(viewModel.totalCharCount)"
                )
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(width: geo.size.width, height: DS.Metrics.statusBarHeight)
        }
        .frame(height: DS.Metrics.statusBarHeight)
        .background(ds.panelBackground)
    }

    private func metricItem(icon: String, text: String, help: String) -> some View {
        HStack(spacing: DS.Spacing.xxs + 1) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(DS.Colors.textTertiary)
            Text(text)
                .font(DS.Typography.captionDigits)
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .help(help)
    }

    private var compactBackupText: String {
        if !viewModel.capabilities.canAutoBackup {
            return "—"
        }
        if let timeStr = hudState.formattedLastBackupTime {
            return settingsStore.f("stats.backup_short", timeStr)
        }
        return settingsStore.t("stats.not_backed")
    }

    private var fullBackupText: String {
        if !viewModel.capabilities.canAutoBackup {
            return settingsStore.t("stats.proofread_no_backup")
        }
        if let timeStr = hudState.formattedLastBackupTime {
            return "\(settingsStore.t("stats.last_backup"))\(timeStr)"
        }
        return settingsStore.t("stats.not_backed")
    }

    private var coordinateText: String {
        if let coords = hudState.cursorCoords {
            return String(format: "%.3f, %.3f", coords.x, coords.y)
        }
        if let label = viewModel.currentLabel {
            return String(format: "%.3f, %.3f", label.x, label.y)
        }
        return "--, --"
    }
}
