import SwiftUI

struct FormatCheckerSheet: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var sheetRouter: WorkspaceSheetRouter
    @State private var selectedIssueID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var selectedIssue: FormatIssue? {
        if let id = selectedIssueID {
            return sheetRouter.formatCheckerIssues.first(where: { $0.id == id })
        }
        return sheetRouter.formatCheckerIssues.first
    }

    var body: some View {
        let store = viewModel.settingsStore
        let p = store.uiTheme.palette(for: colorScheme)
        let issues = sheetRouter.formatCheckerIssues
        return VStack(alignment: .leading, spacing: 14) {
            ThemeSheetHeader(
                icon: issues.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                tint: issues.isEmpty ? .green : .orange,
                title: store.t("format.title"),
                subtitle: issues.isEmpty
                    ? store.t("format.subtitle_clean")
                    : store.f("format.subtitle_count", issues.count)
            )

            p.horizontalHairline

            if issues.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(store.t("format.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List(issues, selection: $selectedIssueID) { issue in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                let issuePage = issue.pageIndex < viewModel.snapshot.pages.count
                                    ? viewModel.snapshot.pages[issue.pageIndex]
                                    : nil
                                let displayNum = viewModel.displayNumber(
                                    forRawLabelIndex: issue.labelIndex,
                                    in: issuePage
                                ) ?? (issue.labelIndex + 1)
                                Text("\(issue.pageName) · #\(displayNum)")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(issue.kind.localizedName(for: store.appLanguage))
                                    .font(.caption)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(Color.orange.opacity(0.18))
                                    )
                            }
                            Text(issue.previewSnippet)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(store.t("format.fix_one")) {
                            viewModel.fixFormatIssue(issue)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                    .tag(issue.id)
                }
                .listStyle(.inset)
                .frame(minHeight: 220)
                .onChange(of: selectedIssueID) { newID in
                    if let newID,
                       let issue = sheetRouter.formatCheckerIssues.first(where: { $0.id == newID }) {
                        viewModel.jumpToFormatIssue(issue)
                    }
                }
            }

            HStack(spacing: 10) {
                if !sheetRouter.formatCheckerIssues.isEmpty {
                    Button(store.t("format.fix_all")) {
                        viewModel.fixAllFormatIssues()
                    }
                    .disabled(!viewModel.capabilities.canRunBatchFormatFix)
                    .help(store.t("format.fix_all_help"))
                }

                Spacer()

                if viewModel.hasPendingSaveAfterFormatCheck {
                    Button(store.t("common.cancel")) {
                        viewModel.cancelPendingFormatCheckSave()
                        dismiss()
                    }
                    Button(viewModel.formatCheckerIssues.isEmpty ? store.t("common.save") : store.t("format.ignore_and_save")) {
                        viewModel.continuePendingSaveAfterFormatCheck()
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(store.t("format.rescan")) {
                        viewModel.refreshFormatCheckerIssues()
                    }
                    Button(store.t("common.done")) {
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 550, height: 390)
        .background(p.panelBackground)
        .onAppear {
            if let first = viewModel.formatCheckerIssues.first {
                selectedIssueID = first.id
            }
        }
    }
}
