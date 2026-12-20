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
        LabelPlusEngine.nextSearchMatchIndex(
            matches: matches,
            currentIndex: currentIndex.flatMap { $0 >= 0 ? UInt32($0) : nil },
            anchorPageIndex: anchorPageIndex.flatMap { $0 >= 0 ? UInt32($0) : nil },
            anchorLabelIndex: anchorLabelIndex.flatMap { $0 >= 0 ? UInt32($0) : nil },
            wrapAround: wrapAround
        ).map(Int.init)
    }

    static func previousMatchIndex(
        in matches: [SearchMatch],
        currentIndex: Int?,
        anchorPageIndex: Int?,
        anchorLabelIndex: Int?,
        wrapAround: Bool
    ) -> Int? {
        LabelPlusEngine.previousSearchMatchIndex(
            matches: matches,
            currentIndex: currentIndex.flatMap { $0 >= 0 ? UInt32($0) : nil },
            anchorPageIndex: anchorPageIndex.flatMap { $0 >= 0 ? UInt32($0) : nil },
            anchorLabelIndex: anchorLabelIndex.flatMap { $0 >= 0 ? UInt32($0) : nil },
            wrapAround: wrapAround
        ).map(Int.init)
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
