import AppKit
import LabelPlusEngine
import SwiftUI

enum CanvasBlankStartHelper {
    static let maxRecentDisplayCount = 10

    static func recentEntries(from entries: [RecentFileEntry], limit: Int = maxRecentDisplayCount) -> [RecentFileEntry] {
        Array(entries.prefix(max(0, limit)))
    }

    static func abbreviatedParentDirectory(for url: URL) -> String {
        let dirPath = url.deletingLastPathComponent().path
        return (dirPath as NSString).abbreviatingWithTildeInPath
    }
}

/// Interactive startup launchpad rendered over the empty canvas when no document pages are open.
/// Provides one-click access to New Translation, Open File, Start Proofreading, and Recent Files
/// while keeping full-window drag-and-drop active.
struct CanvasBlankStartView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    let palette: ThemePalette

    @State private var hoveredActionID: String?
    @State private var hoveredRecentPath: String?

    private var language: AppLanguage {
        settingsStore.appLanguage
    }

    private var isDarkStage: Bool {
        palette.isDark || palette.theme == .darkroomFocus
    }

    private var fgPrimary: Color {
        isDarkStage ? Color.white : Color.primary
    }

    private var cardSurface: Color {
        isDarkStage ? Color.white.opacity(0.065) : palette.cardBackground.opacity(0.88)
    }

    private var cardHoverSurface: Color {
        isDarkStage ? Color.white.opacity(0.115) : palette.rowHoverFill
    }

    private var cardStroke: Color {
        fgPrimary.opacity(isDarkStage ? 0.14 : 0.11)
    }

    private var recentEntries: [RecentFileEntry] {
        CanvasBlankStartHelper.recentEntries(from: settingsStore.recentFiles)
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 20) {
                    // Brand header
                    VStack(spacing: 6) {
                        if let logoURL = Bundle.module.url(forResource: "AppLogo", withExtension: "png"),
                           let logoImage = NSImage(contentsOf: logoURL) {
                            Image(nsImage: logoImage)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                                .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.42 : 0.30))
                        } else {
                            Image(systemName: "text.bubble.fill")
                                .font(.system(size: 38, weight: .light))
                                .foregroundStyle(fgPrimary.opacity(0.32))
                        }

                        Text("LabelPlus")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.78 : 0.65))

                        Text(L10n.t("canvas.blank.subtitle", language: language))
                            .font(.system(size: 12.5))
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.56 : 0.60))
                            .multilineTextAlignment(.center)
                    }

                    // Primary quick-start actions
                    HStack(spacing: 10) {
                        quickActionCard(
                            id: "new",
                            icon: "folder.badge.plus",
                            tint: Color.accentColor,
                            title: L10n.t("menu.new", language: language),
                            subtitle: L10n.t("canvas.blank.action.new_desc", language: language),
                            shortcut: "⌘N"
                        ) {
                            viewModel.presentNewTranslationPanel()
                        }

                        quickActionCard(
                            id: "open",
                            icon: "doc.text.fill",
                            tint: Color.blue,
                            title: L10n.t("menu.open", language: language),
                            subtitle: L10n.t("canvas.blank.action.open_desc", language: language),
                            shortcut: "⌘O"
                        ) {
                            viewModel.openDocumentPanel()
                        }

                        quickActionCard(
                            id: "proofread",
                            icon: "doc.on.doc.fill",
                            tint: Color.purple,
                            title: L10n.t("canvas.blank.action.proofread", language: language),
                            subtitle: L10n.t("canvas.blank.action.proofread_desc", language: language),
                            shortcut: nil
                        ) {
                            viewModel.isShowingEnterProofreadSheet = true
                        }
                    }
                    .frame(maxWidth: 540)

                    // Recent files box (up to 10 entries)
                    recentFilesCard
                        .frame(maxWidth: 540)

                    // Subtle workflow tips
                    VStack(spacing: 4) {
                        Text(L10n.t("canvas.blank.tip1", language: language))
                        Text(L10n.t("canvas.blank.tip2", language: language))
                    }
                    .font(.caption)
                    .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.44 : 0.50))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 500)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
    }

    private func quickActionCard(
        id: String,
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        shortcut: String?,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredActionID == id
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(tint.opacity(isDarkStage ? 0.22 : 0.13))
                        )

                    Spacer(minLength: 4)

                    if let shortcut {
                        Text(shortcut)
                            .font(.system(size: 10.5, weight: .medium).monospaced())
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.62 : 0.55))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(fgPrimary.opacity(isDarkStage ? 0.10 : 0.06))
                            )
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.94 : 0.90))
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.56 : 0.58))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous)
                    .fill(isHovered ? cardHoverSurface : cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.55) : cardStroke, lineWidth: isHovered ? 1.1 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredActionID = hovering ? id : (hoveredActionID == id ? nil : hoveredActionID)
        }
    }

    private var recentFilesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(fgPrimary.opacity(0.58))
                Text(L10n.t("canvas.blank.recent.title", language: language))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.80 : 0.76))

                if !recentEntries.isEmpty {
                    Text("\(recentEntries.count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(fgPrimary.opacity(0.55))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(fgPrimary.opacity(isDarkStage ? 0.10 : 0.07)))
                }

                Spacer()

                if !recentEntries.isEmpty {
                    Button(L10n.t("canvas.blank.recent.clear", language: language)) {
                        settingsStore.clearRecentFiles()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(fgPrimary.opacity(0.52))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle()
                .fill(cardStroke)
                .frame(height: 0.8)

            if recentEntries.isEmpty {
                HStack {
                    Spacer()
                    Text(L10n.t("canvas.blank.recent.empty", language: language))
                        .font(.system(size: 12))
                        .foregroundStyle(fgPrimary.opacity(0.45))
                    Spacer()
                }
                .padding(.vertical, 20)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 2) {
                        ForEach(recentEntries) { entry in
                            recentFileRow(entry)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 248)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous)
                .fill(cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius + 2, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func recentFileRow(_ entry: RecentFileEntry) -> some View {
        let isHovered = hoveredRecentPath == entry.path
        let isProofread = isProofreadProjectFile(path: entry.path)
        let parentDir = CanvasBlankStartHelper.abbreviatedParentDirectory(for: entry.url)

        return Button {
            viewModel.openRecentFile(entry)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isProofread ? "doc.on.doc.fill" : "doc.text")
                    .font(.system(size: 12.5))
                    .foregroundStyle(isProofread ? Color.purple : Color.accentColor)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.92 : 0.88))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if isProofread {
                            Text(L10n.t("canvas.blank.recent.proofread_badge", language: language))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.purple)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(Color.purple.opacity(isDarkStage ? 0.24 : 0.14))
                                )
                        }
                    }

                    Text(parentDir)
                        .font(.system(size: 10.5))
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.48 : 0.50))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fgPrimary.opacity(isHovered ? 0.65 : 0.22))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                    .fill(isHovered ? cardHoverSurface : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredRecentPath = hovering ? entry.path : (hoveredRecentPath == entry.path ? nil : hoveredRecentPath)
        }
        .help(entry.path)
    }
}
