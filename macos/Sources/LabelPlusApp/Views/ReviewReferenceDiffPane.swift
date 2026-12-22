import AppKit
import LabelPlusEngine
import SwiftUI

/// Compact read-only reference context strip showing the frozen original translation text with inline
/// character-level red/green diff highlights during Dual-File Proofread Mode (B1, §3.3, §6.3).
/// Uses a light tinted context surface without a boxed white card so the full-width borderless
/// translation editor below remains the clear primary editing target.
struct ReviewReferenceDiffPane: View {
    let entry: LabelDiffEntry?
    var editorFontSize: Double = DS.ContentTypography.defaultEditorFontSize
    var language: AppLanguage = .system
    var revertShortcut: String = ShortcutActionID.proofreadRevertRef.defaultBinding.displayString
    let onRevertToReference: () -> Void

    @Environment(\.dsAppearance) private var ds

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.xs + 2) {
                Image(systemName: "lock.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Text(L10n.t("panel.review.col_translation_readonly", language: language))
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Colors.textSecondary)

                if let entry {
                    diffBadges(for: entry)
                }

                Spacer(minLength: DS.Spacing.xs)

                if let entry, entry.referenceIndex != nil, entry.textChanged {
                    Button(L10n.t("panel.review.ref.revert", language: language)) {
                        onRevertToReference()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(
                        String(
                            format: L10n.t("panel.review.ref.revert_help_fmt", language: language),
                            revertShortcut
                        )
                    )
                }
            }

            HStack(alignment: .top, spacing: DS.Spacing.sm) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(DS.Colors.textTertiary.opacity(ds.isDark ? 0.42 : 0.32))
                    .frame(width: 2)
                    .padding(.vertical, 2)

                ScrollView {
                    Group {
                        if let entry {
                            switch entry.status {
                            case .added:
                                Text(L10n.t("panel.review.ref.added_empty", language: language))
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            case .unchanged:
                                Text(entry.referenceText.isEmpty ? L10n.t("panel.review.ref.empty_text", language: language) : entry.referenceText)
                                    .font(DS.ContentTypography.referenceFont(editorFontSize: editorFontSize))
                                    .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                                    .foregroundStyle(DS.Colors.textPrimary.opacity(0.90))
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
                                    Text(entry.referenceText.isEmpty ? L10n.t("panel.review.ref.empty_text", language: language) : entry.referenceText)
                                        .font(DS.ContentTypography.referenceFont(editorFontSize: editorFontSize))
                                        .lineSpacing(DS.ContentTypography.referenceLineSpacing)
                                        .foregroundStyle(DS.Colors.textPrimary.opacity(0.90))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        } else {
                            Text(L10n.t("panel.review.ref.unmatched", language: language))
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Colors.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.xs + 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ds.referenceColumnTint)
    }

    @ViewBuilder
    private func diffBadges(for entry: LabelDiffEntry) -> some View {
        if entry.status == .added {
            DSStatusIndicator(
                title: L10n.t("panel.review.diff.added", language: language),
                systemImage: "plus",
                tint: DS.Colors.diffAdded
            )
        } else if entry.status == .deleted {
            DSStatusIndicator(
                title: L10n.t("panel.review.diff.deleted", language: language),
                systemImage: "trash",
                tint: DS.Colors.destructive
            )
        } else if entry.status == .modified {
            if entry.textChanged {
                DSStatusIndicator(
                    title: L10n.t("panel.review.diff.text_modified", language: language),
                    systemImage: "pencil",
                    tint: DS.Colors.diffModified
                )
            }
            if entry.positionChanged {
                DSStatusIndicator(
                    title: L10n.t("panel.review.diff.position_changed", language: language),
                    systemImage: "arrow.up.and.down.and.arrow.left.and.right",
                    tint: DS.Colors.diffMeta
                )
            }
            if entry.categoryChanged {
                DSStatusIndicator(
                    title: L10n.t("panel.review.diff.category_changed", language: language),
                    systemImage: "folder",
                    tint: DS.Colors.diffMeta
                )
            }
        } else {
            DSStatusIndicator(
                title: L10n.t("panel.review.diff.unchanged", language: language),
                tint: DS.Colors.textSecondary
            )
        }
    }

    private final class AttributedDiffCache {
        let lock = NSLock()
        var lastSegments: [DiffSegment]?
        var lastResult: AttributedString?
    }

    private static let attributedDiffCache = AttributedDiffCache()

    static func attributedDiff(from segments: [DiffSegment]) -> AttributedString {
        attributedDiffCache.lock.lock()
        if attributedDiffCache.lastSegments == segments, let cached = attributedDiffCache.lastResult {
            attributedDiffCache.lock.unlock()
            return cached
        }
        attributedDiffCache.lock.unlock()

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

        attributedDiffCache.lock.lock()
        attributedDiffCache.lastSegments = segments
        attributedDiffCache.lastResult = result
        attributedDiffCache.lock.unlock()
        return result
    }
}
