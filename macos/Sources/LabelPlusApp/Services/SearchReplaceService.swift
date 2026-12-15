import Foundation
import LabelPlusEngine

struct SearchMatch: Identifiable, Equatable {
    let id: String
    let pageIndex: Int
    let pageName: String
    let labelIndex: Int
    let runtimeId: UInt64
    let utf16Range: NSRange
    let matchedText: String
    let previewSnippet: String
}

/// Pure full-project Search & Replace engine supporting literal and regex matching across all pages and labels.
enum SearchReplaceService {
    static func findAllMatches(
        in snapshot: ProjectSnapshot,
        query: String,
        ignoreCase: Bool = true,
        useRegex: Bool = false
    ) -> (matches: [SearchMatch], regexError: String?) {
        guard !query.isEmpty else { return ([], nil) }

        let regex: NSRegularExpression
        do {
            let pattern = useRegex ? query : NSRegularExpression.escapedPattern(for: query)
            var options: NSRegularExpression.Options = []
            if ignoreCase {
                options.insert(.caseInsensitive)
            }
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            return ([], error.localizedDescription)
        }

        var results: [SearchMatch] = []
        for (pageIdx, page) in snapshot.pages.enumerated() {
            for (labelIdx, label) in page.labels.enumerated() where !label.isDeleted {
                let text = label.effectiveText
                guard !text.isEmpty else { continue }
                let nsText = text as NSString
                let fullRange = NSRange(location: 0, length: nsText.length)
                let matches = regex.matches(in: text, options: [], range: fullRange)
                for (mIdx, match) in matches.enumerated() {
                    guard match.range.length > 0 else { continue }
                    let matchedStr = nsText.substring(with: match.range)
                    results.append(
                        SearchMatch(
                            id: "\(pageIdx)-\(labelIdx)-\(label.runtimeId)-\(match.range.location)-\(match.range.length)-\(mIdx)",
                            pageIndex: pageIdx,
                            pageName: page.name,
                            labelIndex: labelIdx,
                            runtimeId: label.runtimeId,
                            utf16Range: match.range,
                            matchedText: matchedStr,
                            previewSnippet: makeSnippet(nsText: nsText, range: match.range)
                        )
                    )
                }
            }
        }
        return (results, nil)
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

        if let p = anchorPageIndex {
            let l = anchorLabelIndex ?? 0
            if let firstAfter = matches.firstIndex(where: {
                $0.pageIndex > p || ($0.pageIndex == p && $0.labelIndex >= l)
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

        if let p = anchorPageIndex {
            let l = anchorLabelIndex ?? Int.max
            if let lastBefore = matches.lastIndex(where: {
                $0.pageIndex < p || ($0.pageIndex == p && $0.labelIndex <= l)
            }) {
                return lastBefore
            }
            return wrapAround ? (matches.count - 1) : nil
        }
        return matches.count - 1
    }

    static func replaceSingleMatch(
        in text: String,
        utf16Range: NSRange,
        replacement: String,
        query: String,
        ignoreCase: Bool,
        useRegex: Bool
    ) -> String? {
        let nsText = text as NSString
        guard utf16Range.location >= 0,
              utf16Range.location + utf16Range.length <= nsText.length else {
            return nil
        }
        if useRegex {
            var options: NSRegularExpression.Options = []
            if ignoreCase { options.insert(.caseInsensitive) }
            guard let regex = try? NSRegularExpression(pattern: query, options: options) else {
                return nil
            }
            let fullRange = NSRange(location: 0, length: nsText.length)
            if let matched = regex.matches(in: text, options: [], range: fullRange)
                .first(where: { $0.range == utf16Range }) {
                let expanded = regex.replacementString(
                    for: matched,
                    in: text,
                    offset: 0,
                    template: replacement
                )
                return nsText.replacingCharacters(in: utf16Range, with: expanded)
            }
            return regex.stringByReplacingMatches(
                in: text,
                options: [],
                range: utf16Range,
                withTemplate: replacement
            )
        }
        return nsText.replacingCharacters(in: utf16Range, with: replacement)
    }

    static func buildReplaceAllUpdates(
        in snapshot: ProjectSnapshot,
        query: String,
        replacement: String,
        ignoreCase: Bool = true,
        useRegex: Bool = false
    ) -> (updates: [TranslationUpdate], replacementCount: Int, regexError: String?) {
        guard !query.isEmpty else { return ([], 0, nil) }

        let regex: NSRegularExpression
        do {
            let pattern = useRegex ? query : NSRegularExpression.escapedPattern(for: query)
            var options: NSRegularExpression.Options = []
            if ignoreCase {
                options.insert(.caseInsensitive)
            }
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            return ([], 0, error.localizedDescription)
        }

        let template = useRegex
            ? replacement
            : NSRegularExpression.escapedTemplate(for: replacement)

        var updates: [TranslationUpdate] = []
        var totalReplaced = 0

        for (pageIdx, page) in snapshot.pages.enumerated() {
            for (labelIdx, label) in page.labels.enumerated() where !label.isDeleted {
                let text = label.effectiveText
                guard !text.isEmpty else { continue }
                let nsText = text as NSString
                let fullRange = NSRange(location: 0, length: nsText.length)
                let matches = regex.matches(in: text, options: [], range: fullRange)
                    .filter { $0.range.length > 0 }
                guard !matches.isEmpty else { continue }

                let mutable = NSMutableString(string: text)
                for match in matches.reversed() {
                    let expanded = regex.replacementString(
                        for: match,
                        in: text,
                        offset: 0,
                        template: template
                    )
                    mutable.replaceCharacters(in: match.range, with: expanded)
                }
                let replaced = mutable as String
                totalReplaced += matches.count
                if replaced != text {
                    updates.append(
                        TranslationUpdate(
                            pageIndex: UInt32(pageIdx),
                            labelIndex: UInt32(labelIdx),
                            translation: replaced
                        )
                    )
                }
            }
        }
        return (updates, totalReplaced, nil)
    }

    private static func makeSnippet(nsText: NSString, range: NSRange) -> String {
        let contextRadius = 18
        let start = max(0, range.location - contextRadius)
        let end = min(nsText.length, range.location + range.length + contextRadius)
        var snippet = nsText.substring(with: NSRange(location: start, length: end - start))
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        if start > 0 { snippet = "…" + snippet }
        if end < nsText.length { snippet += "…" }
        return snippet
    }
}
