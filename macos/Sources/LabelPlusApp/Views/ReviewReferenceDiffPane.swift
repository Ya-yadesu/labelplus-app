import AppKit
import LabelPlusEngine
import SwiftUI

/// Compact read-only reference pane showing the frozen original translation text with inline
/// character-level red/green diff highlights during Dual-File Proofread Mode.
struct ReviewReferenceDiffPane: View {
    let entry: LabelDiffEntry?
    var palette: ThemePalette? = nil
    let onRevertToReference: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "lock.doc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("原翻译稿（只读）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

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
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        case .unchanged:
                            Text(entry.referenceText.isEmpty ? "（空文本）" : entry.referenceText)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        case .modified, .deleted:
                            if entry.textChanged && !entry.textDiff.isEmpty {
                                Text(Self.attributedDiff(from: entry.textDiff))
                                    .font(.system(size: 13))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Text(entry.referenceText.isEmpty ? "（空文本）" : entry.referenceText)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    } else {
                        Text("（未匹配到原翻译稿条目）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(minHeight: 36, maxHeight: 84)
            .background(
                RoundedRectangle(cornerRadius: palette?.rowCornerRadius ?? 6, style: .continuous)
                    .fill(palette?.cardBackground ?? Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: palette?.rowCornerRadius ?? 6, style: .continuous)
                    .strokeBorder(palette?.hairline ?? Color.secondary.opacity(0.18), lineWidth: 0.75)
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette?.subHeaderFill ?? Color(nsColor: .controlBackgroundColor).opacity(0.85))
    }

    @ViewBuilder
    private func diffBadges(for entry: LabelDiffEntry) -> some View {
        if entry.status == .added {
            pill("新增", color: .teal)
        } else if entry.status == .deleted {
            pill("已删除", color: .red)
        } else if entry.status == .modified {
            if entry.textChanged {
                pill("文本修改", color: .orange)
            }
            if entry.positionChanged {
                pill("位置移动", color: .purple)
            }
            if entry.categoryChanged {
                pill("分组变更", color: .blue)
            }
        } else {
            pill("无改动", color: .secondary)
        }
    }

    private func pill(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                Capsule()
                    .fill(color.opacity(0.14))
            )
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
