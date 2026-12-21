import Foundation
import LabelPlusEngine

extension SearchMatch: @retroactive Identifiable {}

extension SearchMatch {
    var utf16Range: NSRange {
        NSRange(location: Int(utf16Location), length: Int(utf16Length))
    }
}

/// Thin macOS facade delegating full-project literal & regex Search & Replace to `LabelPlusEngine`.
enum SearchReplaceService {
    static func findAllMatches(
        in session: DocumentSession,
        query: String,
        ignoreCase: Bool = true,
        useRegex: Bool = false
    ) -> (matches: [SearchMatch], regexError: String?) {
        let result = session.findAllSearchMatches(
            query: query,
            ignoreCase: ignoreCase,
            useRegex: useRegex
        )
        return (result.matches, result.regexError)
    }

    static func findAllMatches(
        in snapshot: ProjectSnapshot,
        query: String,
        ignoreCase: Bool = true,
        useRegex: Bool = false
    ) -> (matches: [SearchMatch], regexError: String?) {
        let result = LabelPlusEngine.findAllSearchMatches(
            snapshot: snapshot,
            query: query,
            ignoreCase: ignoreCase,
            useRegex: useRegex
        )
        return (result.matches, result.regexError)
    }

    static func nextMatchIndex(
        in matches: [SearchMatch],
        currentIndex: Int?,
        anchorPageIndex: Int?,
        anchorLabelIndex: Int?,
        wrapAround: Bool
    ) -> Int? {
        guard !matches.isEmpty else { return nil }
        if let currentIndex, currentIndex >= 0, currentIndex < matches.count {
            if currentIndex + 1 < matches.count {
                return currentIndex + 1
            }
            return wrapAround ? 0 : nil
        }

        if let p = anchorPageIndex, p >= 0 {
            let page = UInt32(p)
            let label = UInt32(max(0, anchorLabelIndex ?? 0))
            if let firstAfter = matches.firstIndex(where: {
                $0.pageIndex > page || ($0.pageIndex == page && $0.labelIndex >= label)
            }) {
                return firstAfter
            }
            return wrapAround ? 0 : nil
        }
        return 0
    }

    static func previousMatchIndex(
        in matches: [SearchMatch],
        currentIndex: Int?,
        anchorPageIndex: Int?,
        anchorLabelIndex: Int?,
        wrapAround: Bool
    ) -> Int? {
        guard !matches.isEmpty else { return nil }
        if let currentIndex, currentIndex >= 0, currentIndex < matches.count {
            if currentIndex > 0 {
                return currentIndex - 1
            }
            return wrapAround ? (matches.count - 1) : nil
        }

        if let p = anchorPageIndex, p >= 0 {
            let page = UInt32(p)
            let label = anchorLabelIndex.flatMap { $0 >= 0 ? UInt32($0) : nil } ?? UInt32.max
            if let lastBefore = matches.lastIndex(where: {
                $0.pageIndex < page || ($0.pageIndex == page && $0.labelIndex <= label)
            }) {
                return lastBefore
            }
            return wrapAround ? (matches.count - 1) : nil
        }
        return matches.count - 1
    }

    static func localizedRegexError(_ rawError: String?, language: AppLanguage) -> String? {
        guard let rawError, !rawError.isEmpty else { return nil }
        let lower = rawError.lowercased()
        if lower.contains("look-around") || lower.contains("look-ahead") || lower.contains("look-behind") {
            return L10n.t("snr.regex_err.lookaround", language: language)
        }
        if lower.contains("backreference") {
            return L10n.t("snr.regex_err.backreference", language: language)
        }
        return rawError
    }

    static func replaceSingleMatch(
        in text: String,
        utf16Range: NSRange,
        replacement: String,
        query: String,
        ignoreCase: Bool,
        useRegex: Bool
    ) -> String? {
        guard utf16Range.location >= 0, utf16Range.length >= 0 else { return nil }
        return LabelPlusEngine.replaceSingleSearchMatch(
            text: text,
            utf16Location: UInt32(utf16Range.location),
            utf16Length: UInt32(utf16Range.length),
            replacement: replacement,
            query: query,
            ignoreCase: ignoreCase,
            useRegex: useRegex
        )
    }

    static func buildReplaceAllUpdates(
        in session: DocumentSession,
        query: String,
        replacement: String,
        ignoreCase: Bool = true,
        useRegex: Bool = false
    ) -> (updates: [TranslationUpdate], replacementCount: Int, regexError: String?) {
        let result = session.buildReplaceAllUpdates(
            query: query,
            replacement: replacement,
            ignoreCase: ignoreCase,
            useRegex: useRegex
        )
        return (result.updates, Int(result.replacementCount), result.regexError)
    }

    static func buildReplaceAllUpdates(
        in snapshot: ProjectSnapshot,
        query: String,
        replacement: String,
        ignoreCase: Bool = true,
        useRegex: Bool = false
    ) -> (updates: [TranslationUpdate], replacementCount: Int, regexError: String?) {
        let result = LabelPlusEngine.buildReplaceAllUpdates(
            snapshot: snapshot,
            query: query,
            replacement: replacement,
            ignoreCase: ignoreCase,
            useRegex: useRegex
        )
        return (result.updates, Int(result.replacementCount), result.regexError)
    }
}
