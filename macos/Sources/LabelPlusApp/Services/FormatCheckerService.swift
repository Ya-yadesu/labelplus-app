import Foundation
import LabelPlusEngine

enum FormatIssueKind: String, CaseIterable {
    case extraBlankLines
    case asciiDotsEllipsis
    case fullwidthPeriodEllipsis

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

    var pattern: String {
        switch self {
        case .extraBlankLines: return "\\n\\n+"
        case .asciiDotsEllipsis: return "\\.{2,}"
        case .fullwidthPeriodEllipsis: return "。{2,}"
        }
    }

    var replacement: String {
        switch self {
        case .extraBlankLines: return "\n"
        case .asciiDotsEllipsis: return "…"
        case .fullwidthPeriodEllipsis: return "…"
        }
    }
}

struct FormatIssue: Identifiable, Equatable {
    let id: String
    let pageIndex: Int
    let pageName: String
    let labelIndex: Int
    let runtimeId: UInt64
    let kind: FormatIssueKind
    let matchedText: String
    let fullText: String

    var previewSnippet: String {
        let singleLine = FormatCheckerService.normalizeNewlines(fullText)
            .replacingOccurrences(of: "\n", with: " ↵ ")
        if singleLine.count > 48 {
            return String(singleLine.prefix(48)) + "…"
        }
        return singleLine
    }
}

/// Scans and repairs common translation formatting issues (aligned with legacy LabelPlusFX FormatChecker).
enum FormatCheckerService {
    private static let compiledRegexes: [(FormatIssueKind, NSRegularExpression)] = FormatIssueKind.allCases.compactMap { kind in
        guard let regex = try? NSRegularExpression(pattern: kind.pattern, options: []) else {
            return nil
        }
        return (kind, regex)
    }

    static func normalizeNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func scan(snapshot: ProjectSnapshot, pageIndex targetPageIndex: Int? = nil) -> [FormatIssue] {
        var issues: [FormatIssue] = []
        for (pageIdx, page) in snapshot.pages.enumerated() {
            if let targetPageIndex, pageIdx != targetPageIndex { continue }
            for (labelIdx, label) in page.labels.enumerated() where !label.isDeleted {
                let rawText = label.effectiveText
                guard !rawText.isEmpty else { continue }
                let text = normalizeNewlines(rawText)
                let nsText = text as NSString
                let fullRange = NSRange(location: 0, length: nsText.length)

                for (kind, regex) in compiledRegexes {
                    let matches = regex.matches(in: text, options: [], range: fullRange)
                    for (matchIdx, match) in matches.enumerated() {
                        let matchedStr = nsText.substring(with: match.range)
                        issues.append(
                            FormatIssue(
                                id: "\(pageIdx)-\(labelIdx)-\(label.runtimeId)-\(kind.rawValue)-\(matchIdx)",
                                pageIndex: pageIdx,
                                pageName: page.name,
                                labelIndex: labelIdx,
                                runtimeId: label.runtimeId,
                                kind: kind,
                                matchedText: matchedStr,
                                fullText: text
                            )
                        )
                    }
                }
            }
        }
        return issues
    }

    static func autoFixText(_ text: String, onlyKind: FormatIssueKind? = nil) -> String {
        var result = normalizeNewlines(text)
        let targets: [(FormatIssueKind, NSRegularExpression)]
        if let onlyKind {
            targets = compiledRegexes.filter { $0.0 == onlyKind }
        } else {
            targets = compiledRegexes
        }
        for (kind, regex) in targets {
            let ns = result as NSString
            result = regex.stringByReplacingMatches(
                in: result,
                options: [],
                range: NSRange(location: 0, length: ns.length),
                withTemplate: kind.replacement
            )
        }
        return result
    }

    static func buildBatchFixUpdates(
        snapshot: ProjectSnapshot,
        pageIndex targetPageIndex: Int? = nil
    ) -> [TranslationUpdate] {
        var updates: [TranslationUpdate] = []
        for (pageIdx, page) in snapshot.pages.enumerated() {
            if let targetPageIndex, pageIdx != targetPageIndex { continue }
            for (labelIdx, label) in page.labels.enumerated() where !label.isDeleted {
                let normalized = normalizeNewlines(label.effectiveText)
                let fixed = autoFixText(normalized)
                if fixed != normalized {
                    updates.append(
                        TranslationUpdate(
                            pageIndex: UInt32(pageIdx),
                            labelIndex: UInt32(labelIdx),
                            translation: fixed
                        )
                    )
                }
            }
        }
        return updates
    }
}
