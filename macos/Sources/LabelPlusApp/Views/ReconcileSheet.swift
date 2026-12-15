import AppKit
import LabelPlusEngine
import SwiftUI

/// Interactive review & conflict resolution sheet presented when an externally edited
/// companion LP `.txt` file drifts from a v2 `.proofread.json` project beyond the
/// small auto-reconcile threshold or introduces structural changes.
struct ReconcileSheet: View {
    let report: ReconcileReport
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    @State private var selectedIDs: Set<UInt32> = []

    private func t(_ key: String) -> String {
        viewModel.settingsStore.t(key)
    }

    private func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: viewModel.settingsStore.t(key), arguments: args)
    }

    private var externalFileName: String {
        if let raw = report.externalLpPath, !raw.isEmpty {
            return URL(fileURLWithPath: raw).lastPathComponent
        }
        return viewModel.currentProofreadCompanionLPURL?.lastPathComponent ?? "配套校对稿.txt"
    }

    private var ambiguousCount: Int {
        report.changes.filter(\.ambiguous).count
    }

    private var structuralAddDeleteCount: Int {
        report.changes.filter { $0.kind == .added || $0.kind == .deleted }.count
    }

    private var sheetHeight: CGFloat {
        switch report.status {
        case .structuralConflict: return 380
        case .staleCompanionLp: return 340
        case .noDrift, .autoApplicable, .needsReview: return 540
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if report.status == .staleCompanionLp {
                staleCompanionLPBody
            } else if report.status == .structuralConflict {
                structuralConflictBody
            } else {
                manualReviewBody
            }
        }
        .padding(DS.Spacing.xl)
        .frame(width: DS.Metrics.SheetWidth.wide, height: sheetHeight)
        .background(ds.panelBackground)
        .onAppear {
            // Default to selecting clear non-ambiguous in-place edits; leave ambiguous & add/delete unchecked for explicit confirmation.
            selectedIDs = Set(
                report.changes
                    .filter { !$0.ambiguous && $0.kind != .added && $0.kind != .deleted }
                    .map(\.id)
            )
        }
    }

    // MARK: - Stale Companion LP Body (R2)

    private var staleCompanionLPBody: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(t("reconcile.stale.title"))
                    .font(DS.Typography.sheetTitle)
                Text(f("reconcile.stale.subtitle", externalFileName))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DSSeparator(.horizontal, weight: .subtle)

            HStack(alignment: .top, spacing: DS.Spacing.sm + 2) {
                Image(systemName: "info.circle.fill")
                    .font(DS.Typography.callout)
                    .foregroundStyle(DS.Colors.warning)
                    .padding(.top, 1)
                Text(report.staleReason ?? t("reconcile.stale.default_reason"))
                    .font(DS.Typography.callout)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DS.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Colors.warning.opacity(0.35), lineWidth: 0.75)
            )

            Text(t("reconcile.stale.hint"))
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Colors.textSecondary)

            Spacer(minLength: 0)

            DSSeparator(.horizontal, weight: .subtle)

            HStack(spacing: 10) {
                Button(t("reconcile.stale.inspect")) {
                    viewModel.inspectStaleCompanionLPManually(from: report)
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(t("reconcile.stale.later")) {
                    viewModel.keepProofreadProjectIgnoringExternalLP()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(t("reconcile.stale.rebuild")) {
                    _ = viewModel.rebuildCompanionLPFromProject()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Structural Conflict Body

    private var structuralConflictBody: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(t("reconcile.struct.title"))
                    .font(DS.Typography.sheetTitle)
                Text(f("reconcile.struct.subtitle", externalFileName))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DSSeparator(.horizontal, weight: .subtle)

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    ForEach(Array(report.structuralReasons.enumerated()), id: \.offset) { _, reason in
                        HStack(alignment: .top, spacing: DS.Spacing.sm) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.warning)
                                .padding(.top, 2)
                            Text(reason)
                                .font(DS.Typography.callout)
                                .foregroundStyle(DS.Colors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(DS.Spacing.sm + 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(ds.elevatedBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .strokeBorder(DS.Colors.warning.opacity(0.30), lineWidth: 0.75)
                        )
                    }
                }
            }

            Text(t("reconcile.struct.hint"))
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Colors.textSecondary)

            DSSeparator(.horizontal, weight: .subtle)

            HStack {
                Button(t("reconcile.struct.open_plain")) {
                    viewModel.openExternalLPAsPlainText(from: report)
                    dismiss()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(t("reconcile.struct.keep_project")) {
                    viewModel.keepProofreadProjectIgnoringExternalLP()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Manual Tag-Level Review Body

    private var manualReviewBody: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(f("reconcile.review.title", report.changes.count))
                    .font(DS.Typography.sheetTitle)
                Text(f("reconcile.review.subtitle", externalFileName))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DSSeparator(.horizontal, weight: .subtle)

            // Summary & quick selection bar
            HStack(spacing: 10) {
                Text(f("reconcile.review.selected_count", selectedIDs.count, report.changes.count))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)

                if ambiguousCount > 0 || structuralAddDeleteCount > 0 {
                    let parts = [
                        ambiguousCount > 0 ? f("reconcile.review.ambiguous_count", ambiguousCount) : nil,
                        structuralAddDeleteCount > 0 ? f("reconcile.review.add_del_count", structuralAddDeleteCount) : nil
                    ].compactMap { $0 }.joined(separator: " · ")
                    Label(f("reconcile.review.unchecked_hint", parts), systemImage: "questionmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }

                Spacer()

                Button(t("reconcile.review.select_all")) {
                    selectedIDs = Set(report.changes.map(\.id))
                }
                .controlSize(.small)

                if ambiguousCount > 0 || structuralAddDeleteCount > 0 {
                    Button(t("reconcile.review.select_clear_only")) {
                        selectedIDs = Set(
                            report.changes
                                .filter { !$0.ambiguous && $0.kind != .added && $0.kind != .deleted }
                                .map(\.id)
                        )
                    }
                    .controlSize(.small)
                }

                Button(t("reconcile.review.select_none")) {
                    selectedIDs.removeAll()
                }
                .controlSize(.small)
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(report.changes, id: \.id) { item in
                        reconcileChangeRow(item)
                    }
                }
                .padding(.vertical, 2)
            }

            DSSeparator(.horizontal, weight: .subtle)

            HStack {
                Button(t("reconcile.review.ignore_all")) {
                    viewModel.keepProofreadProjectIgnoringExternalLP()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(f("reconcile.review.apply_count", selectedIDs.count)) {
                    let accepted = report.changes.filter { selectedIDs.contains($0.id) }
                    _ = viewModel.applyAcceptedReconcileChanges(
                        accepted,
                        expectedRevision: report.baseRevision
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedIDs.isEmpty)
            }
        }
    }

    private func reconcileChangeRow(_ item: ReconcileChangeItem) -> some View {
        let isSelected = selectedIDs.contains(item.id)
        let badge = badgeInfo(for: item)

        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(
                get: { isSelected },
                set: { checked in
                    if checked {
                        selectedIDs.insert(item.id)
                    } else {
                        selectedIDs.remove(item.id)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.pageName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary)

                    if let num = item.existingDisplayNumber {
                        Text(f("reconcile.row.project_num", Int(num)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                    if let extNum = item.externalDisplayNumber {
                        Text(f("reconcile.row.external_num", Int(extNum)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }

                    Text(badge.label)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(badge.color.opacity(0.16)))
                        .foregroundStyle(badge.color)

                    if let cost = item.matchCost, item.ambiguous {
                        Text(f("reconcile.row.match_cost", cost))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.orange)
                    }
                    Spacer()
                }

                // Detail diff preview
                if item.kind == .deleted {
                    Text(f("reconcile.row.will_delete", previewText(item.existingText)))
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .lineLimit(2)
                } else if item.kind == .added {
                    Text(f("reconcile.row.will_add", previewText(item.externalText)))
                        .font(.caption)
                        .foregroundStyle(Color.green)
                        .lineLimit(2)
                } else {
                    if item.existingText != item.externalText {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f("reconcile.row.origin_text", previewText(item.existingText)))
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(2)
                            Text(f("reconcile.row.external_text", previewText(item.externalText)))
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .lineLimit(2)
                        }
                    }
                    if let ox = item.existingX, let oy = item.existingY,
                       let nx = item.externalX, let ny = item.externalY,
                       (Int(round(ox * 10_000)) != Int(round(nx * 10_000))
                        || Int(round(oy * 10_000)) != Int(round(ny * 10_000))) {
                        Text(f("reconcile.row.coords", ox, oy, nx, ny))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.purple)
                    }
                    if let oc = item.existingCategoryName, let nc = item.externalCategoryName, oc != nc {
                        Text(f("reconcile.row.category", oc, nc))
                            .font(.caption2)
                            .foregroundStyle(Color.blue)
                    }
                }
            }
        }
        .padding(DS.Spacing.sm + 2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(isSelected ? ds.selectionFill : ds.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(
                    item.ambiguous ? DS.Colors.warning.opacity(0.45) : ds.subtleSeparator,
                    lineWidth: 0.75
                )
        )
    }

    private func previewText(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? t("reconcile.row.blank") : s.replacingOccurrences(of: "\n", with: " ↵ ")
    }

    private func badgeInfo(for item: ReconcileChangeItem) -> (label: String, color: Color) {
        switch item.kind {
        case .textModified: return (t("reconcile.badge.text"), .blue)
        case .moved: return (t("reconcile.badge.moved"), .purple)
        case .categoryChanged: return (t("reconcile.badge.category"), .teal)
        case .textAndMoved: return (t("reconcile.badge.composite"), .indigo)
        case .deleted: return (t("reconcile.badge.deleted"), .red)
        case .added: return (t("reconcile.badge.added"), .green)
        case .ambiguous: return (t("reconcile.badge.ambiguous"), .orange)
        }
    }
}
