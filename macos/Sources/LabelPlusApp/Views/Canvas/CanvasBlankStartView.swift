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

/// Interactive startup launchpad rendered over the empty canvas stage when no document pages are open.
/// Strictly aligned with LabelPlus macOS Design System tokens (`DS.Typography`, `DS.Spacing`, `DS.Radius`).
struct CanvasBlankStartView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject private var historyStore: WorkspaceHistoryStore
    @Environment(\.dsAppearance) private var ds

    @MainActor
    init(viewModel: WorkspaceViewModel, settingsStore: AppSettingsStore) {
        self._viewModel = ObservedObject(wrappedValue: viewModel)
        self._settingsStore = ObservedObject(wrappedValue: settingsStore)
        self._historyStore = ObservedObject(wrappedValue: settingsStore.historyStore)
    }

    @State private var hoveredActionID: String?
    @State private var hoveredRecentPath: String?

    private var language: AppLanguage {
        settingsStore.appLanguage
    }

    private var isDarkStage: Bool {
        ds.isDarkCanvasStage
    }

    private var fgPrimary: Color {
        isDarkStage ? Color.white : DS.Colors.textPrimary
    }

    private var cardSurface: Color {
        if ds.reduceTransparency {
            return isDarkStage ? Color(white: 0.16) : DS.Colors.controlBackground
        }
        return isDarkStage ? Color.white.opacity(0.065) : Color.white.opacity(0.76)
    }

    private var cardHoverSurface: Color {
        isDarkStage ? Color.white.opacity(0.11) : Color.white.opacity(0.95)
    }

    private var cardStroke: Color {
        if ds.increaseContrast {
            return fgPrimary.opacity(isDarkStage ? 0.28 : 0.24)
        }
        return fgPrimary.opacity(isDarkStage ? 0.12 : 0.09)
    }

    private var recentEntries: [RecentFileEntry] {
        CanvasBlankStartHelper.recentEntries(from: historyStore.recentFiles)
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: DS.Spacing.xxl) {
                    // Brand header
                    VStack(spacing: DS.Spacing.sm) {
                        if let logoURL = Bundle.module.url(forResource: "AppLogo", withExtension: "png"),
                           let logoImage = NSImage(contentsOf: logoURL) {
                            Image(nsImage: logoImage)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                                .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.44 : 0.34))
                        } else {
                            Image(systemName: "text.bubble.fill")
                                .font(.system(size: 38, weight: .light))
                                .foregroundStyle(fgPrimary.opacity(0.36))
                        }

                        Text("LabelPlus")
                            .font(DS.Typography.display)
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.90 : 0.82))

                        Text(L10n.t("canvas.blank.subtitle", language: language))
                            .font(DS.Typography.callout)
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.58 : 0.62))
                            .multilineTextAlignment(.center)
                    }

                    // Primary quick-start actions
                    HStack(spacing: DS.Spacing.md) {
                        quickActionCard(
                            id: "new",
                            icon: "folder.badge.plus",
                            tint: DS.Colors.accent,
                            title: L10n.t("menu.new", language: language),
                            subtitle: L10n.t("canvas.blank.action.new_desc", language: language),
                            shortcut: "⌘N"
                        ) {
                            viewModel.presentNewTranslationPanel()
                        }

                        quickActionCard(
                            id: "open",
                            icon: "doc.text.fill",
                            tint: DS.Colors.accent,
                            title: L10n.t("menu.open", language: language),
                            subtitle: L10n.t("canvas.blank.action.open_desc", language: language),
                            shortcut: "⌘O"
                        ) {
                            viewModel.openDocumentPanel()
                        }

                        quickActionCard(
                            id: "proofread",
                            icon: "doc.on.doc.fill",
                            tint: DS.Colors.proofread,
                            title: L10n.t("canvas.blank.action.proofread", language: language),
                            subtitle: L10n.t("canvas.blank.action.proofread_desc", language: language),
                            shortcut: nil
                        ) {
                            viewModel.isShowingEnterProofreadSheet = true
                        }
                    }
                    .frame(maxWidth: 560)

                    // Recent files box (up to 10 entries)
                    recentFilesCard
                        .frame(maxWidth: 560)

                    // Subtle workflow tips
                    VStack(spacing: DS.Spacing.xs) {
                        Text(L10n.t("canvas.blank.tip1", language: language))
                        Text(L10n.t("canvas.blank.tip2", language: language))
                    }
                    .font(DS.Typography.caption)
                    .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.44 : 0.52))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
                }
                .padding(.horizontal, DS.Spacing.xxl)
                .padding(.vertical, DS.Spacing.xxl)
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
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                HStack(alignment: .center) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(tint.opacity(isDarkStage ? 0.20 : 0.12))
                        )

                    Spacer(minLength: DS.Spacing.xs)

                    if let shortcut {
                        Text(shortcut)
                            .font(DS.Typography.keycap)
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.65 : 0.58))
                            .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                            .padding(.vertical, DS.Metrics.badgeVerticalInset)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                    .fill(fgPrimary.opacity(isDarkStage ? 0.10 : 0.06))
                            )
                    }
                }

                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(title)
                        .font(DS.Typography.sectionTitle)
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.94 : 0.90))
                        .lineLimit(1)

                    Text(subtitle)
                        .font(DS.Typography.caption)
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.58 : 0.60))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(DS.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .fill(isHovered ? cardHoverSurface : cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.45) : cardStroke, lineWidth: isHovered ? 1 : 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                hoveredActionID = hovering ? id : (hoveredActionID == id ? nil : hoveredActionID)
            }
        }
    }

    private var recentFilesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(fgPrimary.opacity(0.58))
                Text(L10n.t("canvas.blank.recent.title", language: language))
                    .font(DS.Typography.calloutMedium)
                    .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.84 : 0.80))

                if !recentEntries.isEmpty {
                    Text("\(recentEntries.count)")
                        .font(DS.Typography.microDigits)
                        .foregroundStyle(fgPrimary.opacity(0.58))
                        .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                        .padding(.vertical, DS.Metrics.badgeVerticalInset)
                        .background(Capsule().fill(fgPrimary.opacity(isDarkStage ? 0.10 : 0.07)))
                }

                Spacer()

                if !recentEntries.isEmpty {
                    Button(L10n.t("canvas.blank.recent.clear", language: language)) {
                        historyStore.clearRecentFiles()
                    }
                    .buttonStyle(.plain)
                    .font(DS.Typography.caption)
                    .foregroundStyle(fgPrimary.opacity(0.54))
                }
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.vertical, DS.Spacing.sm + 2)

            Rectangle()
                .fill(cardStroke)
                .frame(height: 0.75)

            if recentEntries.isEmpty {
                HStack {
                    Spacer()
                    Text(L10n.t("canvas.blank.recent.empty", language: language))
                        .font(DS.Typography.callout)
                        .foregroundStyle(fgPrimary.opacity(0.46))
                    Spacer()
                }
                .padding(.vertical, DS.Spacing.xl)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: DS.Spacing.xxs) {
                        ForEach(recentEntries) { entry in
                            recentFileRow(entry)
                        }
                    }
                    .padding(DS.Spacing.xs)
                }
                .frame(maxHeight: 248)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.75)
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
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: isProofread ? "doc.on.doc.fill" : "doc.text")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isProofread ? DS.Colors.proofread : DS.Colors.accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    HStack(spacing: DS.Spacing.xs) {
                        Text(entry.displayName)
                            .font(DS.Typography.bodyMedium)
                            .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.94 : 0.90))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if isProofread {
                            DSStatusIndicator(
                                title: L10n.t("canvas.blank.recent.proofread_badge", language: language),
                                tint: DS.Colors.proofread
                            )
                        }
                    }

                    Text(parentDir)
                        .font(DS.Typography.caption)
                        .foregroundStyle(fgPrimary.opacity(isDarkStage ? 0.50 : 0.54))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: DS.Spacing.sm)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fgPrimary.opacity(isHovered ? 0.65 : 0.24))
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(isHovered ? cardHoverSurface : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                hoveredRecentPath = hovering ? entry.path : (hoveredRecentPath == entry.path ? nil : hoveredRecentPath)
            }
        }
        .help(entry.path)
    }
}
