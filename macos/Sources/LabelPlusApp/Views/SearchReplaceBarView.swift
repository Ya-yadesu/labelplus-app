import SwiftUI

/// Smoothly slides the inline Search & Replace bar down from the top of the editor pane,
/// pushing the editor text area downward frame-by-frame instead of snapping layout height.
struct AnimatedInlineSearchDrawer<Content: View>: View {
    let isShowing: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.dsAppearance) private var ds
    @State private var measuredHeight: CGFloat = 96

    private var drawerAnimation: Animation? {
        ds.reduceMotion ? nil : .easeInOut(duration: 0.20)
    }

    var body: some View {
        Color.clear
            .modifier(
                InlineSearchDrawerAnimatableModifier(
                    revealProgress: isShowing ? 1 : 0,
                    targetHeight: measuredHeight,
                    onMeasureHeight: { newHeight in
                        guard newHeight > 1, abs(newHeight - measuredHeight) > 0.5 else { return }
                        if isShowing {
                            withAnimation(drawerAnimation) {
                                measuredHeight = newHeight
                            }
                        } else {
                            measuredHeight = newHeight
                        }
                    },
                    content: content
                )
            )
            .animation(drawerAnimation, value: isShowing)
    }
}

private struct InlineSearchDrawerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct InlineSearchDrawerAnimatableModifier<DrawerContent: View>: AnimatableModifier {
    var revealProgress: CGFloat
    let targetHeight: CGFloat
    let onMeasureHeight: (CGFloat) -> Void
    @ViewBuilder let content: () -> DrawerContent

    var animatableData: CGFloat {
        get { revealProgress }
        set { revealProgress = newValue }
    }

    func body(content base: Content) -> some View {
        let clampedProgress = min(max(revealProgress, 0), 1)
        let visibleHeight = max(targetHeight * clampedProgress, 0)

        ZStack(alignment: .bottom) {
            if clampedProgress > 0.005 {
                self.content()
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: InlineSearchDrawerHeightKey.self,
                                value: geo.size.height
                            )
                        }
                    )
                    .onPreferenceChange(InlineSearchDrawerHeightKey.self) { height in
                        onMeasureHeight(height)
                    }
                    .opacity(min(Double(clampedProgress) * 1.35, 1.0))
                    .allowsHitTesting(clampedProgress > 0.6)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: visibleHeight, alignment: .bottom)
        .clipped()
    }
}

/// Compact inline Search & Replace bar docked at the top of the right-side editor area (`⌘F`).
/// Designed for right-panel widths (280pt+) with icon-pill options and collapsible match list.
struct SearchReplaceBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var searchState: SearchReplaceState
    var showsInlineMatchListToggle: Bool = true
    @Environment(\.dsAppearance) private var ds
    private enum SearchInputField: Hashable {
        case find
        case replace
    }

    @State private var showMatchList: Bool = false
    @FocusState private var focusedField: SearchInputField?

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    private var counterText: String {
        if searchState.regexError != nil {
            return settingsStore.t("snr.regex_err.badge")
        }
        if searchState.searchQuery.isEmpty {
            return ""
        }
        let total = searchState.matches.count
        if total == 0 {
            return settingsStore.t("snr.no_match")
        }
        if let current = searchState.currentMatchIndex, current < total {
            return "\(current + 1)/\(total)"
        }
        return "\(total)"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: DS.Spacing.xs + 2) {
                // Row 1: Find field + compact counter + Prev/Next + Close
                HStack(spacing: DS.Spacing.xs + 2) {
                    TextField(settingsStore.t("snr.find_placeholder"), text: $searchState.searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(minWidth: 96, maxWidth: .infinity)
                        .focused($focusedField, equals: .find)
                        .onExitCommand {
                            viewModel.closeSearchReplaceBar()
                        }
                        .onSubmit {
                            viewModel.findNextSearchMatch()
                        }

                    if !counterText.isEmpty {
                        Text(counterText)
                            .font(DS.Typography.microDigits)
                            .foregroundStyle(
                                searchState.regexError != nil
                                    ? DS.Colors.destructive
                                    : (searchState.matches.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                            )
                            .padding(.horizontal, DS.Metrics.badgeHorizontalInset + 1)
                            .padding(.vertical, DS.Metrics.badgeVerticalInset)
                            .background(
                                Capsule()
                                    .fill(
                                        searchState.regexError != nil
                                            ? DS.Colors.destructive.opacity(0.12)
                                            : (!searchState.matches.isEmpty
                                                ? ds.searchMatchRowOverlay
                                                : ds.controlSubtleFill)
                                    )
                            )
                            .lineLimit(1)
                            .fixedSize()
                    }

                    HStack(spacing: 2) {
                        DSIconButton(
                            systemImage: "chevron.up",
                            accessibilityLabel: settingsStore.t("snr.find_prev"),
                            helpText: "\(settingsStore.t("snr.find_prev")) (⇧⌘G)",
                            size: 22,
                            iconSize: 10.5,
                            isDisabled: searchState.matches.isEmpty
                        ) {
                            viewModel.findPreviousSearchMatch()
                        }

                        DSIconButton(
                            systemImage: "chevron.down",
                            accessibilityLabel: settingsStore.t("snr.find_next"),
                            helpText: "\(settingsStore.t("snr.find_next")) (⌘G)",
                            size: 22,
                            iconSize: 10.5,
                            isDisabled: searchState.matches.isEmpty
                        ) {
                            viewModel.findNextSearchMatch()
                        }
                    }

                    DSIconButton(
                        systemImage: "xmark",
                        accessibilityLabel: settingsStore.t("snr.close"),
                        helpText: settingsStore.t("snr.close_help"),
                        size: 22,
                        iconSize: 10
                    ) {
                        viewModel.closeSearchReplaceBar()
                    }
                }

                // Row 2: Replace field + Replace / Replace All
                HStack(spacing: DS.Spacing.xs + 2) {
                    TextField(settingsStore.t("snr.replace_placeholder"), text: $searchState.replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(minWidth: 96, maxWidth: .infinity)
                        .focused($focusedField, equals: .replace)
                        .onExitCommand {
                            viewModel.closeSearchReplaceBar()
                        }
                        .onSubmit {
                            viewModel.replaceCurrentSearchMatch()
                        }

                    Button(settingsStore.t("snr.replace")) {
                        viewModel.replaceCurrentSearchMatch()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(searchState.matches.isEmpty)
                    .fixedSize()

                    Button(settingsStore.t("snr.replace_all")) {
                        viewModel.replaceAllSearchMatches()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!viewModel.capabilities.canRunBatchReplaceAll || searchState.matches.isEmpty)
                    .fixedSize()
                }

                // Row 3: Compact option pills (Case Sensitive / Regex / Wrap) + Match List drawer toggle
                HStack(spacing: DS.Spacing.xs) {
                    SearchOptionPillButton(
                        title: "Aa",
                        isActive: !searchState.ignoreCase,
                        accessibilityLabel: settingsStore.t("snr.ignore_case"),
                        helpText: searchState.ignoreCase
                            ? settingsStore.t("snr.case_ignore_help")
                            : settingsStore.t("snr.case_sensitive_help")
                    ) {
                        searchState.ignoreCase.toggle()
                    }

                    SearchOptionPillButton(
                        title: ".*",
                        isActive: searchState.useRegex,
                        accessibilityLabel: settingsStore.t("snr.use_regex"),
                        helpText: settingsStore.t("snr.use_regex")
                    ) {
                        searchState.useRegex.toggle()
                    }

                    SearchOptionIconPillButton(
                        systemImage: "repeat",
                        isActive: searchState.wrapAround,
                        accessibilityLabel: settingsStore.t("snr.wrap_find"),
                        helpText: settingsStore.t("snr.wrap_find")
                    ) {
                        searchState.wrapAround.toggle()
                    }

                    Spacer(minLength: DS.Spacing.xs)

                    if let err = searchState.regexError {
                        Text(err)
                            .font(DS.Typography.micro)
                            .foregroundStyle(DS.Colors.destructive)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(err)
                    } else if showsInlineMatchListToggle && !searchState.matches.isEmpty {
                        Button {
                            withAnimation(ds.standardAnimation) {
                                showMatchList.toggle()
                            }
                        } label: {
                            HStack(spacing: DS.Spacing.xs) {
                                Image(systemName: showMatchList ? "list.bullet.indent" : "list.bullet")
                                    .font(.system(size: 10, weight: .medium))
                                Text(showMatchList ? settingsStore.t("snr.collapse_results") : settingsStore.t("snr.show_results"))
                                    .font(DS.Typography.micro)
                            }
                            .foregroundStyle(showMatchList ? DS.Colors.accent : DS.Colors.textSecondary)
                            .padding(.horizontal, DS.Spacing.xs + 2)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                    .fill(showMatchList ? DS.Colors.accent.opacity(ds.isDark ? 0.22 : 0.12) : ds.controlSubtleFill)
                            )
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                }
            }
            .padding(.horizontal, DS.Spacing.sm + 2)
            .padding(.vertical, DS.Spacing.sm)
            .background(ds.subHeaderFill)

            if showsInlineMatchListToggle && showMatchList && !searchState.matches.isEmpty {
                DSSeparator(.horizontal, weight: .subtle)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        ForEach(Array(searchState.matches.enumerated()), id: \.element.id) { idx, match in
                            let isCurrent = searchState.currentMatchIndex == idx
                            HoverableRowContainer { isHovered in
                                HStack(spacing: DS.Spacing.xs + 2) {
                                    Text("\(match.pageName) · #\(match.labelIndex + 1)")
                                        .font(DS.Typography.microDigits)
                                        .foregroundStyle(isCurrent ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                                        .frame(maxWidth: 112, alignment: .leading)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(match.previewSnippet)
                                        .font(DS.Typography.caption)
                                        .foregroundStyle(DS.Colors.textPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, DS.Spacing.sm)
                                .padding(.vertical, DS.Spacing.xs)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                        .fill(
                                            isCurrent
                                                ? ds.searchActiveMatchRowOverlay
                                                : (isHovered ? ds.hoverFill : Color.clear)
                                        )
                                )
                                .overlay {
                                    if isCurrent {
                                        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                            .strokeBorder(ds.searchMatchRowBorder, lineWidth: 0.75)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    viewModel.jumpToSearchMatch(at: idx)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DS.Spacing.xs + 2)
                    .padding(.vertical, DS.Spacing.xs)
                }
                .frame(maxHeight: 124)
                .background(ds.panelBackground)
            }
        }
        .onExitCommand {
            viewModel.closeSearchReplaceBar()
        }
        .onAppear {
            if searchState.isShowing {
                DispatchQueue.main.async {
                    focusedField = .find
                }
            }
        }
        .onChange(of: focusedField) { field in
            searchState.isInputFocused = (field != nil)
        }
        .onDisappear {
            searchState.isInputFocused = false
        }
        .onChange(of: searchState.focusTrigger) { _ in
            if searchState.isShowing {
                DispatchQueue.main.async {
                    focusedField = .find
                }
            }
        }
        .onChange(of: searchState.isShowing) { isShowing in
            if isShowing {
                DispatchQueue.main.async {
                    focusedField = .find
                }
            } else {
                focusedField = nil
                searchState.isInputFocused = false
            }
        }
        .onChange(of: searchState.searchQuery) { _ in
            viewModel.refreshSearchMatches(autoJumpToFirst: false)
        }
        .onChange(of: searchState.ignoreCase) { _ in
            viewModel.refreshSearchMatches(autoJumpToFirst: false)
        }
        .onChange(of: searchState.useRegex) { _ in
            viewModel.refreshSearchMatches(autoJumpToFirst: false)
        }
    }
}

private struct SearchOptionPillButton: View {
    let title: String
    let isActive: Bool
    let accessibilityLabel: String
    let helpText: String
    let action: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(isActive ? DS.Colors.accent : DS.Colors.textSecondary)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .fill(
                            isActive
                                ? DS.Colors.accent.opacity(ds.isDark ? 0.24 : 0.14)
                                : (isHovered ? ds.hoverFill : ds.controlSubtleFill)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .strokeBorder(
                            isActive ? DS.Colors.accent.opacity(0.45) : Color.clear,
                            lineWidth: 0.75
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityLabel))
        .help(helpText)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
    }
}

private struct SearchOptionIconPillButton: View {
    let systemImage: String
    let isActive: Bool
    let accessibilityLabel: String
    let helpText: String
    let action: () -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isActive ? DS.Colors.accent : DS.Colors.textSecondary)
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .fill(
                            isActive
                                ? DS.Colors.accent.opacity(ds.isDark ? 0.24 : 0.14)
                                : (isHovered ? ds.hoverFill : ds.controlSubtleFill)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .strokeBorder(
                            isActive ? DS.Colors.accent.opacity(0.45) : Color.clear,
                            lineWidth: 0.75
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityLabel))
        .help(helpText)
        .onHover { hovering in
            withAnimation(ds.fastAnimation) {
                isHovered = hovering
            }
        }
    }
}
