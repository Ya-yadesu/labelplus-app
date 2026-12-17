import SwiftUI

/// Compact 24pt frameless status bar positioned beneath the right translation editor (D4, §2.4, §4.3).
/// Adapts gracefully to narrow right panels (260–480pt) without intruding under the edge-to-edge canvas.
/// Removes the permanent green "Saved" pill per §2.4; document dirty state uses native window chrome
/// and subtle low-glare text readouts.
struct StatsBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var hudState: WorkspaceHUDState
    @Environment(\.dsAppearance) private var ds
    @State private var isShowingTransientStatus: Bool = true

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    /// Errors, save failures, and path/companion conflicts must never auto-dismiss (C2).
    private var isPersistentAlertMessage: Bool {
        if viewModel.pendingAmbiguousCompanion != nil {
            return true
        }
        let msg = viewModel.statusMessage
        let persistentKeywords = ["错误", "錯誤", "失败", "失敗", "Error", "Failed", "请先确认", "請先確認", "冲突", "衝突", "未保存", "按 ⌘S"]
        return persistentKeywords.contains { msg.localizedCaseInsensitiveContains($0) }
    }

    private var isErrorStatusMessage: Bool {
        let msg = viewModel.statusMessage
        let errorKeywords = ["错误", "錯誤", "失败", "失敗", "Error", "Failed"]
        return errorKeywords.contains { msg.localizedCaseInsensitiveContains($0) }
    }

    private var restingStatusLabel: String {
        if viewModel.snapshot.isDirty {
            return settingsStore.t("stats.dirty")
        }
        if let fileURL = viewModel.currentFileURL {
            return fileURL.lastPathComponent
        }
        return settingsStore.t("stats.ready")
    }

    private var displayedStatusText: String {
        if isPersistentAlertMessage || isShowingTransientStatus {
            return viewModel.statusMessage
        }
        return restingStatusLabel
    }

    private var statusForegroundColor: Color {
        if isErrorStatusMessage {
            return DS.Colors.destructive
        }
        if isPersistentAlertMessage {
            return DS.Colors.warning
        }
        return DS.Colors.textSecondary
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            HStack(spacing: DS.Spacing.sm) {
                // Left: transient success message / persistent alert / resting file status (C2)
                Text(displayedStatusText)
                    .font(isPersistentAlertMessage || viewModel.snapshot.isDirty ? DS.Typography.captionMedium : DS.Typography.caption)
                    .foregroundStyle(statusForegroundColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(viewModel.statusMessage)

                Spacer(minLength: DS.Spacing.xs)

                // Right: single authoritative coordinate readout + backup, timer, char count (C2)
                if width >= 390 {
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
        .task(id: viewModel.statusMessage) {
            isShowingTransientStatus = true
            guard !isPersistentAlertMessage else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(ds.fastAnimation) {
                isShowingTransientStatus = false
            }
        }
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
