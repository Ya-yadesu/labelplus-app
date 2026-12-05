import SwiftUI

struct FormatCheckerSheet: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @State private var selectedIssueID: String?
    @Environment(\.dismiss) private var dismiss

    private var selectedIssue: FormatIssue? {
        if let id = selectedIssueID {
            return viewModel.formatCheckerIssues.first(where: { $0.id == id })
        }
        return viewModel.formatCheckerIssues.first
    }

    var body: some View {
        let store = viewModel.settingsStore
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: viewModel.formatCheckerIssues.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(viewModel.formatCheckerIssues.isEmpty ? Color.green : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.t("format.title"))
                        .font(.headline)
                    Text(
                        viewModel.formatCheckerIssues.isEmpty
                            ? store.t("format.subtitle_clean")
                            : store.f("format.subtitle_count", viewModel.formatCheckerIssues.count)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if viewModel.formatCheckerIssues.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(store.t("format.empty"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List(viewModel.formatCheckerIssues, selection: $selectedIssueID) { issue in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("\(issue.pageName) · #\(issue.labelIndex + 1)")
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
                       let issue = viewModel.formatCheckerIssues.first(where: { $0.id == newID }) {
                        viewModel.jumpToFormatIssue(issue)
                    }
                }
            }

            HStack(spacing: 10) {
                if !viewModel.formatCheckerIssues.isEmpty {
                    Button(store.t("format.fix_all")) {
                        viewModel.fixAllFormatIssues()
                    }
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
        .frame(width: 540, height: 380)
        .onAppear {
            if let first = viewModel.formatCheckerIssues.first {
                selectedIssueID = first.id
            }
        }
    }
}
