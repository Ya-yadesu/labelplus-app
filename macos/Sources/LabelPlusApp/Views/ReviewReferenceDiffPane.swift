import AppKit
import LabelPlusEngine
import SwiftUI

/// Compact read-only reference pane showing the frozen original translation text with inline
/// character-level red/green diff highlights during Dual-File Proofread Mode (§3.3, §6.3).
struct ReviewReferenceDiffPane: View {
    let entry: LabelDiffEntry?
    var editorFontSize: Double = DS.ContentTypography.defaultEditorFontSize
    let onRevertToReference: () -> Void

    @Environment(\.dsAppearance) private var ds

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs + 2) {
            HStack(spacing: DS.Spacing.xs + 2) {
                Image(systemName: "lock.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Text("原翻译稿（只读）")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Colors.textSecondary)

                if let entry {
                    diffBadges(for: entry)
                }

                Spacer()

                if let entry, entry.referenceIndex != nil, entry.textChanged {
                    Button("还原原文") {
                        onRevertToReference()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("将当前校对译文还原为只读原翻译稿文本 (⌃⌥R)")
                }
            }

            ScrollView {
                Group {
                    if let entry {
                        switch entry.status {
                        case .added:
                            Text("（校对稿新增标号，原翻译稿中无对应项）")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        case .unchanged:
                            Text(entry.referenceText.isEmpty ? "（空文本）" : entry.referenceText)
                                .font(DS.ContentTypography.referenceFont(editorFontSize: editorFontSize))
                                .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                                .foregroundStyle(DS.Colors.textPrimary.opacity(0.88))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        case .modified, .deleted:
                            if entry.textChanged && !entry.textDiff.isEmpty {
                                Text(Self.attributedDiff(from: entry.textDiff))
                                    .font(DS.ContentTypography.referenceFont(editorFontSize: editorFontSize))
                                    .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Text(entry.referenceText.isEmpty ? "（空文本）" : entry.referenceText)
                                    .font(DS.ContentTypography.referenceFont(editorFontSize: editorFontSize))
                                    .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                                    .foregroundStyle(DS.Colors.textPrimary.opacity(0.88))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    } else {
                        Text("（未匹配到原翻译稿条目）")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, DS.Spacing.xs + 2)
            }
            .frame(minHeight: 38, maxHeight: 88)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(ds.textBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.sm)
        .background(ds.referenceColumnTint)
    }

    @ViewBuilder
    private func diffBadges(for entry: LabelDiffEntry) -> some View {
        if entry.status == .added {
            DSStatusIndicator(title: "新增", systemImage: "plus", tint: DS.Colors.diffAdded)
        } else if entry.status == .deleted {
            DSStatusIndicator(title: "已删除", systemImage: "trash", tint: DS.Colors.destructive)
        } else if entry.status == .modified {
            if entry.textChanged {
                DSStatusIndicator(title: "文本修改", systemImage: "pencil", tint: DS.Colors.diffModified)
            }
            if entry.positionChanged {
                DSStatusIndicator(title: "位置移动", systemImage: "arrow.up.and.down.and.arrow.left.and.right", tint: DS.Colors.diffMeta)
            }
            if entry.categoryChanged {
                DSStatusIndicator(title: "分组变更", systemImage: "folder", tint: DS.Colors.diffMeta)
            }
        } else {
            DSStatusIndicator(title: "无改动", tint: DS.Colors.textSecondary)
        }
    }

    static func attributedDiff(from segments: [DiffSegment]) -> AttributedString {
        var result = AttributedString()
        for seg in segments {
            var chunk = AttributedString(seg.text)
            switch seg.kind {
            case .equal:
                chunk.foregroundColor = .primary
            case .delete:
                chunk.foregroundColor = .red
                chunk.strikethroughStyle = .single
                chunk.backgroundColor = Color.red.opacity(0.14)
            case .insert:
                chunk.foregroundColor = Color(nsColor: .systemGreen)
                chunk.underlineStyle = .single
                chunk.backgroundColor = Color.green.opacity(0.16)
            }
            result.append(chunk)
        }
        return result
    }
}
