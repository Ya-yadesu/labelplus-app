import SwiftUI

/// Non-blocking inline Search & Replace bar docked at the top of the workspace (`⌘F`).
/// Redesigned with Design System tokens and frameless macOS controls.
struct SearchReplaceBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var searchState: SearchReplaceState
    @Environment(\.dsAppearance) private var ds
    @State private var showMatchList: Bool = false
    @State private var hoveredMatchIndex: Int?
    @FocusState private var isSearchFieldFocused: Bool

    private var settingsStore: AppSettingsStore {
        viewModel.settingsStore
    }

    private var counterText: String {
        if let err = searchState.regexError {
            return "正则错误：\(err)"
        }
        if searchState.searchQuery.isEmpty {
            return ""
        }
        let total = searchState.matches.count
        if total == 0 {
            return settingsStore.t("snr.no_match")
        }
        if let current = searchState.currentMatchIndex, current < total {
            return "\(current + 1) / \(total)"
        }
        return "共 \(total) 处"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: DS.Spacing.xs + 2) {
                // Row 1: Find field + Options + Navigation + Close
                HStack(spacing: DS.Spacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)

                    TextField(settingsStore.t("snr.find_placeholder"), text: $searchState.searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 180, maxWidth: 260)
                        .focused($isSearchFieldFocused)
                        .onSubmit {
                            viewModel.findNextSearchMatch()
                        }

                    if !counterText.isEmpty {
                        Text(counterText)
                            .font(DS.Typography.captionMediumDigits)
                            .foregroundStyle(searchState.regexError != nil ? DS.Colors.destructive : DS.Colors.textSecondary)
                            .padding(.horizontal, DS.Metrics.badgeHorizontalInset + 1)
                            .padding(.vertical, DS.Metrics.badgeVerticalInset)
                            .background(
                                Capsule()
                                    .fill(searchState.regexError != nil ? DS.Colors.destructive.opacity(0.12) : ds.controlSubtleFill)
                            )
                            .lineLimit(1)
                    }

                    HStack(spacing: DS.Spacing.xxs) {
                        DSIconButton(
                            systemImage: "chevron.up",
                            accessibilityLabel: settingsStore.t("snr.find_prev"),
                            size: 22,
                            iconSize: 10.5,
                            isDisabled: searchState.matches.isEmpty
                        ) {
                            viewModel.findPreviousSearchMatch()
                        }

                        DSIconButton(
                            systemImage: "chevron.down",
                            accessibilityLabel: settingsStore.t("snr.find_next"),
                            size: 22,
                            iconSize: 10.5,
                            isDisabled: searchState.matches.isEmpty
                        ) {
                            viewModel.findNextSearchMatch()
                        }
                    }

                    Toggle(settingsStore.t("snr.ignore_case"), isOn: $searchState.ignoreCase)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Toggle(settingsStore.t("snr.wrap_find"), isOn: $searchState.wrapAround)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Toggle(settingsStore.t("snr.use_regex"), isOn: $searchState.useRegex)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Spacer()

                    if !searchState.matches.isEmpty {
                        Button {
                            withAnimation(ds.standardAnimation) {
                                showMatchList.toggle()
                            }
                        } label: {
                            Label(
                                showMatchList ? "收起结果" : "结果列表",
                                systemImage: showMatchList ? "list.bullet.indent" : "list.bullet"
                            )
                            .font(DS.Typography.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    DSIconButton(
                        systemImage: "xmark",
                        accessibilityLabel: "关闭查找与替换",
                        helpText: "关闭查找与替换 (Esc)",
                        size: 22,
                        iconSize: 10.5
                    ) {
                        viewModel.closeSearchReplaceBar()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                // Row 2: Replace field + Replace / Replace All
                HStack(spacing: DS.Spacing.sm) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)

                    TextField(settingsStore.t("snr.replace_placeholder"), text: $searchState.replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 180, maxWidth: 260)
                        .onSubmit {
                            viewModel.replaceCurrentSearchMatch()
                        }

                    Button(settingsStore.t("snr.replace")) {
                        viewModel.replaceCurrentSearchMatch()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(searchState.matches.isEmpty)

                    Button(settingsStore.t("snr.replace_all")) {
                        viewModel.replaceAllSearchMatches()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!viewModel.capabilities.canRunBatchReplaceAll || searchState.matches.isEmpty)

                    Spacer()
                }
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.vertical, DS.Spacing.sm)
            .background(ds.subHeaderFill)

            if showMatchList && !searchState.matches.isEmpty {
                DSSeparator(.horizontal, weight: .subtle)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        ForEach(Array(searchState.matches.enumerated()), id: \.element.id) { idx, match in
                            let isCurrent = searchState.currentMatchIndex == idx
                            let isHovered = hoveredMatchIndex == idx
                            HStack(spacing: DS.Spacing.sm) {
                                Text("\(match.pageName) · #\(match.labelIndex + 1)")
                                    .font(DS.Typography.captionMediumDigits)
                                    .foregroundStyle(isCurrent ? DS.Colors.accent : DS.Colors.textPrimary)
                                    .frame(width: 140, alignment: .leading)
                                    .lineLimit(1)
                                Text(match.previewSnippet)
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, DS.Spacing.sm + 2)
                            .padding(.vertical, DS.Spacing.xs + 1)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                    .fill(isCurrent ? ds.selectionFill : (isHovered ? ds.hoverFill : Color.clear))
                            )
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                hoveredMatchIndex = hovering ? idx : (hoveredMatchIndex == idx ? nil : hoveredMatchIndex)
                            }
                            .onTapGesture {
                                viewModel.jumpToSearchMatch(at: idx)
                            }
                        }
                    }
                    .padding(.horizontal, DS.Spacing.sm)
                    .padding(.vertical, DS.Spacing.xs + 1)
                }
                .frame(maxHeight: 148)
                .background(ds.panelBackground)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: searchState.focusTrigger) { _ in
            DispatchQueue.main.async {
                isSearchFieldFocused = true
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
