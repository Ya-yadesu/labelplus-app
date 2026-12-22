import AppKit
import SwiftUI

struct HelpGuideWindowView: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var auxWindowState: AuxiliaryWindowState
    var onWindowAttached: (@MainActor (NSWindow) -> Void)? = nil

    @Environment(\.dsAppearance) private var ds
    @Environment(\.openWindow) private var openWindow
    @State private var hoveredChapterID: HelpChapterID?

    private var filteredChapters: [HelpChapter] {
        HelpGuideCatalog.filteredChapters(
            query: auxWindowState.helpSearchQuery,
            language: settingsStore.appLanguage,
            bindings: settingsStore.shortcuts
        )
    }

    private var activeChapter: HelpChapter? {
        if let exact = filteredChapters.first(where: { $0.id == auxWindowState.selectedHelpChapterID }) {
            return exact
        }
        return filteredChapters.first
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left sidebar: search + chapters + external links
            VStack(spacing: 0) {
                searchField
                    .padding(.horizontal, DS.Spacing.sm + 2)
                    .padding(.top, DS.Spacing.md)
                    .padding(.bottom, DS.Spacing.sm)

                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        ForEach(filteredChapters) { chapter in
                            sidebarRow(for: chapter)
                        }
                    }
                    .padding(.horizontal, DS.Spacing.sm)
                    .padding(.vertical, DS.Spacing.xs)
                }

                DSSeparator(.horizontal, weight: .subtle)

                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    sidebarFooterLink(
                        title: settingsStore.t("help.footer.online_guide"),
                        systemImage: "safari"
                    ) {
                        NSWorkspace.shared.open(AppLegalCatalog.userGuideURL)
                    }
                    sidebarFooterLink(
                        title: settingsStore.t("help.footer.report_issue"),
                        systemImage: "exclamationmark.bubble"
                    ) {
                        NSWorkspace.shared.open(AppLegalCatalog.issuesURL)
                    }
                    sidebarFooterLink(
                        title: settingsStore.t("help.footer.open_credits"),
                        systemImage: "doc.plaintext"
                    ) {
                        auxWindowState.selectedAboutTab = .credits
                        openWindow(id: "about-labelplus")
                    }
                }
                .padding(.horizontal, DS.Spacing.sm + 2)
                .padding(.vertical, DS.Spacing.sm + 2)
            }
            .frame(width: 224)
            .background {
                if ds.reduceTransparency {
                    ds.panelBackground
                } else {
                    SidebarMaterialBackground(reduceTransparency: ds.reduceTransparency)
                }
            }

            DSSeparator(.vertical, weight: .panel)

            // Right reading pane
            Group {
                if let chapter = activeChapter {
                    chapterDetailView(chapter)
                } else {
                    emptySearchView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ds.panelBackground)
        }
        .frame(minWidth: 680, idealWidth: 840, minHeight: 480, idealHeight: 620)
        .background(
            AuxiliaryWindowAttachmentAnchor { window in
                onWindowAttached?(window)
            }
        )
        .onChange(of: filteredChapters.map(\.id)) { ids in
            if let first = ids.first, !ids.contains(auxWindowState.selectedHelpChapterID) {
                auxWindowState.selectedHelpChapterID = first
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: DS.Spacing.xs + 2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(DS.Colors.textSecondary)

            TextField(settingsStore.t("help.search_placeholder"), text: $auxWindowState.helpSearchQuery)
                .textFieldStyle(.plain)
                .font(DS.Typography.callout)

            if !auxWindowState.helpSearchQuery.isEmpty {
                Button {
                    auxWindowState.helpSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs + 2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
        )
    }

    private func sidebarRow(for chapter: HelpChapter) -> some View {
        let isSelected = activeChapter?.id == chapter.id
        let isHovered = hoveredChapterID == chapter.id
        let isSearching = !auxWindowState.helpSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return Button {
            auxWindowState.selectedHelpChapterID = chapter.id
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: chapter.id.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textSecondary)
                    .frame(width: 18, alignment: .center)

                Text(chapter.title)
                    .font(isSelected ? DS.Typography.bodyMedium : DS.Typography.body)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isSearching {
                    Text("\(chapter.sections.count)")
                        .font(DS.Typography.microDigits)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(ds.subtleSeparator.opacity(0.6))
                        )
                }
            }
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.xs + 2)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(isSelected ? ds.selectionFill : (isHovered ? ds.hoverFill : Color.clear))
            )
            .overlay {
                if isSelected, let border = ds.selectionBorder {
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredChapterID = hovering ? chapter.id : (hoveredChapterID == chapter.id ? nil : hoveredChapterID)
        }
    }

    private func sidebarFooterLink(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DS.Spacing.xs + 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(width: 14, alignment: .center)
                Text(title)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chapterDetailView(_ chapter: HelpChapter) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                // Hero header
                HStack(alignment: .top, spacing: DS.Spacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(DS.Colors.accent.opacity(0.14))
                            .frame(width: 40, height: 40)
                        Image(systemName: chapter.id.systemImage)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(DS.Colors.accent)
                    }

                    VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                        Text(chapter.title)
                            .font(DS.Typography.display)
                            .foregroundStyle(DS.Colors.textPrimary)
                        Text(chapter.summary)
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                ForEach(chapter.sections) { section in
                    sectionCard(section)
                }
            }
            .padding(DS.Spacing.xl)
        }
    }

    private func sectionCard(_ section: HelpSection) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm + 2) {
            Text(section.heading)
                .font(DS.Typography.sheetTitle)
                .foregroundStyle(DS.Colors.textPrimary)

            ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !section.bullets.isEmpty {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    ForEach(Array(section.bullets.enumerated()), id: \.offset) { _, bullet in
                        HStack(alignment: .top, spacing: DS.Spacing.sm) {
                            Circle()
                                .fill(DS.Colors.accent.opacity(0.75))
                                .frame(width: 5, height: 5)
                                .padding(.top, 6)
                            Text(bullet)
                                .font(DS.Typography.body)
                                .foregroundStyle(DS.Colors.textPrimary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !section.shortcutRows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(section.shortcutRows.enumerated()), id: \.element.id) { idx, row in
                        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.md) {
                            Text(row.keys)
                                .font(DS.Typography.codeCaption)
                                .foregroundStyle(DS.Colors.textPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                        .fill(ds.panelBackground)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                                )
                                .frame(minWidth: 148, alignment: .leading)

                            Text(row.description)
                                .font(DS.Typography.callout)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, DS.Spacing.xs + 3)

                        if idx < section.shortcutRows.count - 1 {
                            DSSeparator(.horizontal, weight: .subtle)
                        }
                    }
                }
            }

            if let tip = section.tip {
                HStack(alignment: .top, spacing: DS.Spacing.sm) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(DS.Colors.accent)
                        .padding(.top, 2)
                    Text(tip)
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(DS.Spacing.sm + 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(DS.Colors.accent.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(DS.Colors.accent.opacity(0.22), lineWidth: 0.75)
                )
            }
        }
        .padding(DS.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
        )
    }

    private var emptySearchView: some View {
        VStack(spacing: DS.Spacing.md) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 32))
                .foregroundStyle(DS.Colors.textTertiary)
            Text(settingsStore.t("help.empty_search_title"))
                .font(DS.Typography.sheetTitle)
                .foregroundStyle(DS.Colors.textPrimary)
            Text(settingsStore.t("help.empty_search_desc"))
                .font(DS.Typography.callout)
                .foregroundStyle(DS.Colors.textSecondary)
            Button(settingsStore.t("help.clear_search")) {
                auxWindowState.helpSearchQuery = ""
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
