import Foundation
import LabelPlusEngine

extension FormatIssue: @retroactive Identifiable {}

extension FormatIssueKind: @retroactive CaseIterable {
    public static var allCases: [FormatIssueKind] {
        [.extraBlankLines, .asciiDotsEllipsis, .fullwidthPeriodEllipsis]
    }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .extraBlankLines: return L10n.t("format.kind.extra_blank", language: language)
        case .asciiDotsEllipsis: return L10n.t("format.kind.ascii_dots", language: language)
        case .fullwidthPeriodEllipsis: return L10n.t("format.kind.fullwidth_dots", language: language)
        }
    }
}

/// Thin macOS facade delegating format scanning and auto-fix to `LabelPlusEngine`.
enum FormatCheckerService {
    static func normalizeNewlines(_ text: String) -> String {
        LabelPlusEngine.normalizeNewlines(text: text)
    }

    static func scan(session: DocumentSession, pageIndex targetPageIndex: Int? = nil) -> [FormatIssue] {
        session.scanFormatIssues(
            pageIndex: targetPageIndex.flatMap { $0 >= 0 ? UInt32($0) : nil }
        )
    }

    static func scan(snapshot: ProjectSnapshot, pageIndex targetPageIndex: Int? = nil) -> [FormatIssue] {
        LabelPlusEngine.scanFormatIssues(
            snapshot: snapshot,
            pageIndex: targetPageIndex.flatMap { $0 >= 0 ? UInt32($0) : nil }
        )
    }

    static func autoFixText(_ text: String, onlyKind: FormatIssueKind? = nil) -> String {
        LabelPlusEngine.autoFixFormatText(text: text, onlyKind: onlyKind)
    }

    static func buildBatchFixUpdates(
        session: DocumentSession,
        pageIndex targetPageIndex: Int? = nil
    ) -> [TranslationUpdate] {
        session.buildFormatFixUpdates(
            pageIndex: targetPageIndex.flatMap { $0 >= 0 ? UInt32($0) : nil }
        )
    }

    static func buildBatchFixUpdates(
        snapshot: ProjectSnapshot,
        pageIndex targetPageIndex: Int? = nil
    ) -> [TranslationUpdate] {
        LabelPlusEngine.buildFormatFixUpdates(
            snapshot: snapshot,
            pageIndex: targetPageIndex.flatMap { $0 >= 0 ? UInt32($0) : nil }
        )
    }
}
