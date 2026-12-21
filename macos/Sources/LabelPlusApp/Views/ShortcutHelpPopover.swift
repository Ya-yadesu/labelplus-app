import SwiftUI

struct ShortcutHelpItem: Identifiable, Equatable {
    let id: String
    let keys: String
    let description: String
}

struct ShortcutHelpSection: Identifiable, Equatable {
    let id: String
    let title: String
    let isHighlighted: Bool
    let items: [ShortcutHelpItem]
}

/// Builds the dynamic shortcut quick-reference catalog from `AppSettingsStore` so custom key
/// bindings are always reflected accurately in the UI.
enum ShortcutHelpCatalog {
    @MainActor
    static func sections(
        settingsStore: AppSettingsStore,
        isProofreadMode: Bool
    ) -> [ShortcutHelpSection] {
        let lang = settingsStore.appLanguage

        let modeKey = settingsStore.binding(for: .modeToggle).displayString
        let prevCanvas = settingsStore.binding(for: .picPrevCanvas).displayString
        let nextCanvas = settingsStore.binding(for: .picNextCanvas).displayString
        let prevArrow = settingsStore.binding(for: .picPrevArrow).displayString
        let nextArrow = settingsStore.binding(for: .picNextArrow).displayString
        let labelPrev = settingsStore.binding(for: .labelPrev).displayString
        let labelNext = settingsStore.binding(for: .labelNext).displayString
        let labelNextCross = settingsStore.binding(for: .labelNextCross).displayString
        let labelIdxPrev = settingsStore.binding(for: .labelIndexPrev).displayString
        let labelIdxNext = settingsStore.binding(for: .labelIndexNext).displayString
        let labelGroupPrev = settingsStore.binding(for: .labelGroupPrev).displayString
        let labelGroupNext = settingsStore.binding(for: .labelGroupNext).displayString
        let markToggle = settingsStore.binding(for: .labelMarkToggle).displayString
        let leftSidebarKey = settingsStore.binding(for: .toggleLeftSidebar).displayString
        let rightPanelKey = settingsStore.binding(for: .toggleRightPanel).displayString
        let zoom100Key = settingsStore.binding(for: .canvasZoom100).displayString
        let zoomFitKey = settingsStore.binding(for: .canvasZoomFit).displayString
        let proofreadTogglePresentationKey = settingsStore.binding(for: .proofreadTogglePresentation).displayString
        let proofreadToggleDoneKey = settingsStore.binding(for: .proofreadToggleDone).displayString
        let proofreadPrevDiffKey = settingsStore.binding(for: .proofreadPrevDiff).displayString
        let proofreadNextDiffKey = settingsStore.binding(for: .proofreadNextDiff).displayString
        let proofreadRevertKey = settingsStore.binding(for: .proofreadRevertRef).displayString
        let focusMirrorKey = settingsStore.binding(for: .focusMirrorCard).displayString

        let navigationSection = ShortcutHelpSection(
            id: "navigation",
            title: L10n.t("shortcut.help.section.navigation", language: lang),
            isHighlighted: false,
            items: [
                ShortcutHelpItem(
                    id: "mode_toggle",
                    keys: modeKey,
                    description: L10n.t("menu.tools.toggle_work_mode", language: lang)
                ),
                ShortcutHelpItem(
                    id: "switch_page",
                    keys: "\(prevCanvas) / \(nextCanvas) · \(prevArrow) / \(nextArrow)",
                    description: L10n.t("shortcut.help.nav.switch_page", language: lang)
                ),
                ShortcutHelpItem(
                    id: "switch_label",
                    keys: "\(labelPrev) / \(labelNext)",
                    description: L10n.t("shortcut.help.nav.switch_label", language: lang)
                ),
                ShortcutHelpItem(
                    id: "next_label_cross",
                    keys: labelNextCross,
                    description: L10n.t("menu.tools.next_label_cross", language: lang)
                ),
                ShortcutHelpItem(
                    id: "cmd_digit_group",
                    keys: L10n.t("shortcut.help.nav.cmd_digit_group_key", language: lang),
                    description: L10n.t("shortcut.help.nav.cmd_digit_group", language: lang)
                ),
                ShortcutHelpItem(
                    id: "digit_group",
                    keys: "1–9 / 0xx",
                    description: L10n.t("settings.shortcut.digit_switch", language: lang)
                ),
                ShortcutHelpItem(
                    id: "reorder_label",
                    keys: "\(labelIdxPrev) / \(labelIdxNext)",
                    description: L10n.t("shortcut.help.nav.reorder_label", language: lang)
                ),
                ShortcutHelpItem(
                    id: "cycle_group",
                    keys: "\(labelGroupPrev) / \(labelGroupNext)",
                    description: L10n.t("shortcut.help.nav.switch_group", language: lang)
                ),
                ShortcutHelpItem(
                    id: "mark_toggle",
                    keys: markToggle,
                    description: L10n.t("shortcut.action.label_mark_toggle", language: lang)
                ),
                ShortcutHelpItem(
                    id: "find_replace",
                    keys: "⌘F",
                    description: L10n.t("menu.edit.find_replace", language: lang)
                ),
            ]
        )

        let canvasSection = ShortcutHelpSection(
            id: "canvas",
            title: L10n.t("shortcut.help.section.canvas", language: lang),
            isHighlighted: false,
            items: [
                ShortcutHelpItem(
                    id: "canvas_add",
                    keys: L10n.t("shortcut.help.canvas.add_label_key", language: lang),
                    description: L10n.t("shortcut.help.canvas.add_label", language: lang)
                ),
                ShortcutHelpItem(
                    id: "canvas_secondary",
                    keys: L10n.t("shortcut.help.canvas.secondary_key", language: lang),
                    description: L10n.t("shortcut.help.canvas.secondary", language: lang)
                ),
                ShortcutHelpItem(
                    id: "canvas_pan",
                    keys: L10n.t("shortcut.help.canvas.pan_key", language: lang),
                    description: L10n.t("shortcut.help.canvas.pan", language: lang)
                ),
                ShortcutHelpItem(
                    id: "canvas_zoom",
                    keys: L10n.t("shortcut.help.canvas.zoom_key", language: lang),
                    description: L10n.t("shortcut.help.canvas.zoom", language: lang)
                ),
                ShortcutHelpItem(
                    id: "canvas_zoom_presets",
                    keys: "\(zoom100Key) / \(zoomFitKey)",
                    description: L10n.t("shortcut.help.canvas.zoom_presets", language: lang)
                ),
                ShortcutHelpItem(
                    id: "canvas_panels",
                    keys: "\(leftSidebarKey) / \(rightPanelKey)",
                    description: L10n.t("shortcut.help.canvas.panels", language: lang)
                ),
            ]
        )

        let proofreadSection = ShortcutHelpSection(
            id: "proofread",
            title: L10n.t("shortcut.help.section.proofread", language: lang),
            isHighlighted: isProofreadMode,
            items: [
                ShortcutHelpItem(
                    id: "proofread_toggle_presentation",
                    keys: proofreadTogglePresentationKey,
                    description: L10n.t("shortcut.help.proofread.toggle_presentation", language: lang)
                ),
                ShortcutHelpItem(
                    id: "proofread_confirm",
                    keys: proofreadToggleDoneKey,
                    description: L10n.t("shortcut.help.proofread.confirm", language: lang)
                ),
                ShortcutHelpItem(
                    id: "proofread_diff_nav",
                    keys: "\(proofreadPrevDiffKey) / \(proofreadNextDiffKey)",
                    description: L10n.t("shortcut.help.proofread.diff_nav", language: lang)
                ),
                ShortcutHelpItem(
                    id: "proofread_revert",
                    keys: proofreadRevertKey,
                    description: L10n.t("shortcut.help.proofread.revert", language: lang)
                ),
                ShortcutHelpItem(
                    id: "proofread_mirror_card",
                    keys: focusMirrorKey,
                    description: L10n.t("shortcut.help.proofread.mirror_card", language: lang)
                ),
                ShortcutHelpItem(
                    id: "proofread_raw_preview",
                    keys: L10n.t("shortcut.help.proofread.raw_preview_key", language: lang),
                    description: L10n.t("shortcut.help.proofread.raw_preview", language: lang)
                ),
            ]
        )

        if isProofreadMode {
            return [proofreadSection, navigationSection, canvasSection]
        }
        return [navigationSection, canvasSection, proofreadSection]
    }
}

/// Compact `ⓘ` icon button placed in the translation editor header bar.
/// Hovering over `ⓘ` opens a quick-reference popover with frequent shortcuts; clicking pins it open.
struct ShortcutHelpInfoButton: View {
    @ObservedObject var settingsStore: AppSettingsStore
    let isProofreadMode: Bool

    @Environment(\.dsAppearance) private var ds
    @State private var isPopoverPresented = false
    @State private var isPinned = false
    @State private var isHoveringTrigger = false
    @State private var isHoveringPopover = false
    @State private var openTask: Task<Void, Never>?
    @State private var closeTask: Task<Void, Never>?

    var body: some View {
        Button {
            cancelTimers()
            if isPopoverPresented && isPinned {
                isPinned = false
                isPopoverPresented = false
            } else {
                isPinned = true
                isPopoverPresented = true
            }
        } label: {
            Image(systemName: (isPopoverPresented || isHoveringTrigger) ? "info.circle.fill" : "info.circle")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(
                    isPopoverPresented
                        ? DS.Colors.accent
                        : (isHoveringTrigger ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                )
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill((isHoveringTrigger || isPopoverPresented) ? ds.hoverFill : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(settingsStore.t("shortcut.help.button_help"))
        .onHover { hovering in
            isHoveringTrigger = hovering
            if hovering {
                closeTask?.cancel()
                closeTask = nil
                if !isPopoverPresented {
                    scheduleHoverOpen()
                }
            } else {
                openTask?.cancel()
                openTask = nil
                if !isPinned {
                    scheduleHoverClose()
                }
            }
        }
        .popover(isPresented: $isPopoverPresented, arrowEdge: .leading) {
            ShortcutHelpPopoverContent(
                settingsStore: settingsStore,
                isProofreadMode: isProofreadMode
            )
            .onHover { hovering in
                isHoveringPopover = hovering
                if hovering {
                    closeTask?.cancel()
                    closeTask = nil
                } else if !isPinned && !isHoveringTrigger {
                    scheduleHoverClose()
                }
            }
        }
        .onChange(of: isPopoverPresented) { presented in
            if !presented {
                isPinned = false
                isHoveringPopover = false
                cancelTimers()
            }
        }
        .onDisappear {
            cancelTimers()
        }
    }

    private func scheduleHoverOpen() {
        openTask?.cancel()
        openTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled, isHoveringTrigger else { return }
            isPopoverPresented = true
        }
    }

    private func scheduleHoverClose() {
        closeTask?.cancel()
        closeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, !isPinned, !isHoveringTrigger, !isHoveringPopover else { return }
            isPopoverPresented = false
        }
    }

    private func cancelTimers() {
        openTask?.cancel()
        openTask = nil
        closeTask?.cancel()
        closeTask = nil
    }
}

private struct ShortcutHelpPopoverContent: View {
    @ObservedObject var settingsStore: AppSettingsStore
    let isProofreadMode: Bool
    @Environment(\.dsAppearance) private var ds

    var body: some View {
        let sections = ShortcutHelpCatalog.sections(
            settingsStore: settingsStore,
            isProofreadMode: isProofreadMode
        )

        VStack(alignment: .leading, spacing: DS.Spacing.sm + 2) {
            HStack(spacing: DS.Spacing.xs + 2) {
                Image(systemName: "keyboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colors.accent)
                Text(settingsStore.t("shortcut.help.title"))
                    .font(DS.Typography.sectionTitle)
                Spacer()
            }

            DSSeparator(.horizontal, weight: .subtle)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: DS.Spacing.xs + 2) {
                            HStack(spacing: DS.Spacing.xs) {
                                if section.isHighlighted {
                                    Circle()
                                        .fill(DS.Colors.proofread)
                                        .frame(width: 6, height: 6)
                                }
                                Text(section.title)
                                    .font(DS.Typography.captionMedium)
                                    .foregroundStyle(section.isHighlighted ? DS.Colors.proofread : DS.Colors.textSecondary)
                            }

                            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                                ForEach(section.items) { item in
                                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
                                        Text(item.keys)
                                            .font(DS.Typography.keycap)
                                            .foregroundStyle(DS.Colors.textPrimary)
                                            .padding(.horizontal, DS.Metrics.badgeHorizontalInset)
                                            .padding(.vertical, DS.Metrics.badgeVerticalInset)
                                            .background(
                                                RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                                    .fill(ds.controlSubtleFill)
                                            )
                                            .fixedSize(horizontal: true, vertical: false)

                                        Text(item.description)
                                            .font(DS.Typography.callout)
                                            .foregroundStyle(DS.Colors.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)

                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.trailing, DS.Spacing.xs)
            }
            .frame(maxHeight: 360)

            DSSeparator(.horizontal, weight: .subtle)

            HStack(spacing: DS.Spacing.xs) {
                Image(systemName: "gearshape")
                    .font(.system(size: 10))
                    .foregroundStyle(DS.Colors.textTertiary)
                Text(settingsStore.t("shortcut.help.customize_hint"))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .padding(DS.Spacing.md + 2)
        .frame(width: 348)
    }
}
