import LabelPlusEngine
import SwiftUI

struct FormatCheckerSheet: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var sheetRouter: WorkspaceSheetRouter
    @State private var selectedIssueID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    private var selectedIssue: FormatIssue? {
        if let id = selectedIssueID {
            return sheetRouter.formatCheckerIssues.first(where: { $0.id == id })
        }
        return sheetRouter.formatCheckerIssues.first
    }

    var body: some View {
        let store = viewModel.settingsStore
        let issues = sheetRouter.formatCheckerIssues

        DSSheetLayout(
            title: store.t("format.title"),
            subtitle: issues.isEmpty
                ? store.t("format.subtitle_clean")
                : store.f("format.subtitle_count", issues.count),
            widthTier: .medium
        ) {
            if issues.isEmpty {
                VStack(spacing: DS.Spacing.sm) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(DS.Colors.confirmed)
                    Text(store.t("format.empty"))
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                List(issues, selection: $selectedIssueID) { issue in
                    HStack(spacing: DS.Spacing.sm + 2) {
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            HStack(spacing: DS.Spacing.xs + 2) {
                                let pageIdx = Int(issue.pageIndex)
                                let labelIdx = Int(issue.labelIndex)
                                let issuePage = pageIdx < viewModel.snapshot.pages.count
                                    ? viewModel.snapshot.pages[pageIdx]
                                    : nil
                                let displayNum = viewModel.displayNumber(
                                    forRawLabelIndex: labelIdx,
                                    in: issuePage
                                ) ?? (labelIdx + 1)
                                Text("\(issue.pageName) · #\(displayNum)")
                                    .font(DS.Typography.calloutDigits)
                                DSStatusIndicator(
                                    title: issue.kind.localizedName(for: store.appLanguage),
                                    systemImage: "exclamationmark.triangle.fill",
                                    tint: DS.Colors.warning
                                )
                            }
                            Text(issue.previewSnippet)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(store.t("format.fix_one")) {
                            viewModel.fixFormatIssue(issue)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, DS.Spacing.xxs)
                    .tag(issue.id)
                }
                .listStyle(.inset)
                .frame(minHeight: 220, maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                )
                .onChange(of: selectedIssueID) { newID in
                    if let newID,
                       let issue = sheetRouter.formatCheckerIssues.first(where: { $0.id == newID }) {
                        viewModel.jumpToFormatIssue(issue)
                    }
                }
            }
        } footer: {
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
                .keyboardShortcut(.cancelAction)
                Button(viewModel.formatCheckerIssues.isEmpty ? store.t("common.save") : store.t("format.ignore_and_save")) {
                    viewModel.continuePendingSaveAfterFormatCheck()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button(store.t("format.rescan")) {
                    viewModel.refreshFormatCheckerIssues()
                }
                Button(store.t("common.done")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            if let first = viewModel.formatCheckerIssues.first {
                selectedIssueID = first.id
            }
        }
    }
}
