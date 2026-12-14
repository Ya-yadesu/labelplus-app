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
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedIDs: Set<UInt32> = []

    private var palette: ThemePalette {
        viewModel.settingsStore.uiTheme.palette(for: colorScheme)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if report.status == .structuralConflict {
                structuralConflictBody
            } else {
                manualReviewBody
            }
        }
        .padding(20)
        .frame(width: 680, height: report.status == .structuralConflict ? 380 : 540)
        .background(palette.panelBackground)
        .onAppear {
            // Default to selecting clear non-ambiguous changes while leaving ambiguous ones unchecked for explicit review.
            selectedIDs = Set(report.changes.filter { !$0.ambiguous }.map(\.id))
        }
    }

    // MARK: - Structural Conflict Body

    private var structuralConflictBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            ThemeSheetHeader(
                icon: "exclamationmark.triangle.fill",
                tint: .orange,
                title: "检测到外部 LP 结构性变更，无法自动回流",
                subtitle: "配套校对稿「\(externalFileName)」发生了页面骨架或分组集合变化。为避免破坏已冻结的原翻译基准，已拒绝自动回流。"
            )

            palette.horizontalHairline

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(report.structuralReasons.enumerated()), id: \.offset) { _, reason in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(.caption)
                                .foregroundStyle(Color.orange)
                                .padding(.top, 2)
                            Text(reason)
                                .font(.callout)
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                                .fill(palette.cardBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.3), lineWidth: 0.8)
                        )
                    }
                }
            }

            Text("请选择处理方式：保留校对工程（忽略外部改动，下次保存将重导配套 LP），或改以普通纯文本方式打开外部 LP。")
                .font(.caption)
                .foregroundStyle(Color.secondary)

            palette.horizontalHairline

            HStack {
                Button("按纯文本打开外部 LP") {
                    viewModel.openExternalLPAsPlainText(from: report)
                    dismiss()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("以校对工程为准（忽略外部改动）") {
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
        VStack(alignment: .leading, spacing: 12) {
            ThemeSheetHeader(
                icon: "arrow.triangle.2.circlepath.doc.on.clipboard",
                tint: .accentColor,
                title: "同步外部改动（\(report.changes.count) 处）",
                subtitle: "配套文件「\(externalFileName)」在外部被修改。勾选要回流到校对工程的改动；应用后合并为单步 ⌘Z 可撤销命令，且不自动写盘。"
            )

            palette.horizontalHairline

            // Summary & quick selection bar
            HStack(spacing: 10) {
                Text("已勾选 \(selectedIDs.count) / \(report.changes.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)

                if ambiguousCount > 0 {
                    Label("含 \(ambiguousCount) 处模糊匹配（默认未勾选）", systemImage: "questionmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }

                Spacer()

                Button("全选") {
                    selectedIDs = Set(report.changes.map(\.id))
                }
                .controlSize(.small)

                if ambiguousCount > 0 {
                    Button("仅选明确改动") {
                        selectedIDs = Set(report.changes.filter { !$0.ambiguous }.map(\.id))
                    }
                    .controlSize(.small)
                }

                Button("全不选") {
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

            palette.horizontalHairline

            HStack {
                Button("全部忽略（以工程为准）") {
                    viewModel.keepProofreadProjectIgnoringExternalLP()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("应用已勾选的 \(selectedIDs.count) 处改动") {
                    let accepted = report.changes.filter { selectedIDs.contains($0.id) }
                    _ = viewModel.applyAcceptedReconcileChanges(accepted)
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
                        Text("工程 #\(num)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                    if let extNum = item.externalDisplayNumber {
                        Text("外部 #\(extNum)")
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
                        Text(String(format: "匹配代价 %.2f", cost))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.orange)
                    }
                    Spacer()
                }

                // Detail diff preview
                if item.kind == .deleted {
                    Text("将软删/移除：\(previewText(item.existingText))")
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .lineLimit(2)
                } else if item.kind == .added {
                    Text("将新增标号：\(previewText(item.externalText))")
                        .font(.caption)
                        .foregroundStyle(Color.green)
                        .lineLimit(2)
                } else {
                    if item.existingText != item.externalText {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("原工程：\(previewText(item.existingText))")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(2)
                            Text("外部稿：\(previewText(item.externalText))")
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .lineLimit(2)
                        }
                    }
                    if let ox = item.existingX, let oy = item.existingY,
                       let nx = item.externalX, let ny = item.externalY,
                       (Int(round(ox * 10_000)) != Int(round(nx * 10_000))
                        || Int(round(oy * 10_000)) != Int(round(ny * 10_000))) {
                        Text(String(format: "坐标：(%.4f, %.4f) → (%.4f, %.4f)", ox, oy, nx, ny))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.purple)
                    }
                    if let oc = item.existingCategoryName, let nc = item.externalCategoryName, oc != nc {
                        Text("分组：\(oc) → \(nc)")
                            .font(.caption2)
                            .foregroundStyle(Color.blue)
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                .fill(isSelected ? palette.rowSelectedFill.opacity(0.6) : palette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius, style: .continuous)
                .strokeBorder(
                    item.ambiguous ? Color.orange.opacity(0.45) : (isSelected ? palette.rowSelectedStroke : palette.hairline),
                    lineWidth: 0.8
                )
        )
    }

    private func previewText(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "（空白）" : s.replacingOccurrences(of: "\n", with: " ↵ ")
    }

    private func badgeInfo(for item: ReconcileChangeItem) -> (label: String, color: Color) {
        switch item.kind {
        case .textModified: return ("文本变更", .blue)
        case .moved: return ("坐标移动", .purple)
        case .categoryChanged: return ("分组变更", .teal)
        case .textAndMoved: return ("复合变更", .indigo)
        case .deleted: return ("删除标号", .red)
        case .added: return ("新增标号", .green)
        case .ambiguous: return ("模糊匹配", .orange)
        }
    }
}
