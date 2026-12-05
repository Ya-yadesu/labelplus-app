import SwiftUI

/// Non-blocking inline Search & Replace bar docked at the top of the workspace (`⌘F`).
/// Allows inspecting the comic canvas and live editor highlights without modal occlusion.
struct SearchReplaceBarView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @State private var showMatchList: Bool = false
    @FocusState private var isSearchFieldFocused: Bool

    private var counterText: String {
        if let err = viewModel.searchRegexError {
            return "正则错误：\(err)"
        }
        if viewModel.searchQuery.isEmpty {
            return ""
        }
        let total = viewModel.searchMatches.count
        if total == 0 {
            return viewModel.settingsStore.t("snr.no_match")
        }
        if let current = viewModel.currentSearchMatchIndex, current < total {
            return "\(current + 1) / \(total)"
        }
        return "共 \(total) 处"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                // Row 1: Find field + Options + Navigation + Close
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField(viewModel.settingsStore.t("snr.find_placeholder"), text: $viewModel.searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200, maxWidth: 280)
                        .focused($isSearchFieldFocused)
                        .onSubmit {
                            viewModel.findNextSearchMatch()
                        }

                    Text(counterText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(viewModel.searchRegexError != nil ? Color.red : Color.secondary)
                        .frame(minWidth: 68, alignment: .leading)
                        .lineLimit(1)

                    Button {
                        viewModel.findPreviousSearchMatch()
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.searchMatches.isEmpty)
                    .help(viewModel.settingsStore.t("snr.find_prev"))

                    Button {
                        viewModel.findNextSearchMatch()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.searchMatches.isEmpty)
                    .help(viewModel.settingsStore.t("snr.find_next"))

                    Toggle(viewModel.settingsStore.t("snr.ignore_case"), isOn: $viewModel.searchIgnoreCase)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Toggle(viewModel.settingsStore.t("snr.wrap_find"), isOn: $viewModel.searchWrapAround)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Toggle(viewModel.settingsStore.t("snr.use_regex"), isOn: $viewModel.searchUseRegex)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Spacer()

                    if !viewModel.searchMatches.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showMatchList.toggle()
                            }
                        } label: {
                            Label(
                                showMatchList ? "收起结果" : "结果列表",
                                systemImage: showMatchList ? "list.bullet.indent" : "list.bullet"
                            )
                            .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        viewModel.closeSearchReplaceBar()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help("关闭查找与替换 (Esc)")
                }

                // Row 2: Replace field + Replace / Replace All buttons
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField(viewModel.settingsStore.t("snr.replace_placeholder"), text: $viewModel.replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200, maxWidth: 280)
                        .onSubmit {
                            viewModel.replaceCurrentSearchMatch()
                        }

                    Button(viewModel.settingsStore.t("snr.replace")) {
                        viewModel.replaceCurrentSearchMatch()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.searchMatches.isEmpty)

                    Button(viewModel.settingsStore.t("snr.replace_all")) {
                        viewModel.replaceAllSearchMatches()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.searchMatches.isEmpty)

                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            if showMatchList && !viewModel.searchMatches.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(viewModel.searchMatches.enumerated()), id: \.element.id) { idx, match in
                            let isCurrent = viewModel.currentSearchMatchIndex == idx
                            HStack(spacing: 8) {
                                Text("\(match.pageName) · #\(match.labelIndex + 1)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                                    .frame(width: 140, alignment: .leading)
                                    .lineLimit(1)
                                Text(match.previewSnippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isCurrent ? Color.accentColor.opacity(0.15) : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewModel.jumpToSearchMatch(at: idx)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 140)
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: viewModel.searchFocusTrigger) { _ in
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: viewModel.searchQuery) { _ in
            viewModel.refreshSearchMatches(autoJumpToFirst: false)
        }
        .onChange(of: viewModel.searchIgnoreCase) { _ in
            viewModel.refreshSearchMatches(autoJumpToFirst: false)
        }
        .onChange(of: viewModel.searchUseRegex) { _ in
            viewModel.refreshSearchMatches(autoJumpToFirst: false)
        }
    }
}
