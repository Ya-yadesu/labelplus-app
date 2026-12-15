import Foundation

struct LigatureRuleItem: Identifiable, Codable, Equatable {
    var id: UUID
    var trigger: String
    var replacement: String

    init(id: UUID = UUID(), trigger: String, replacement: String) {
        self.id = id
        self.trigger = trigger
        self.replacement = replacement
    }

    static let defaultItems: [LigatureRuleItem] = [
        LigatureRuleItem(trigger: "(", replacement: "「"),
        LigatureRuleItem(trigger: ")", replacement: "」"),
        LigatureRuleItem(trigger: "（", replacement: "『"),
        LigatureRuleItem(trigger: "）", replacement: "』"),
        LigatureRuleItem(trigger: "star", replacement: "⭐"),
        LigatureRuleItem(trigger: "square", replacement: "♢"),
        LigatureRuleItem(trigger: "heart", replacement: "♡"),
        LigatureRuleItem(trigger: "music", replacement: "♪"),
        LigatureRuleItem(trigger: "cc", replacement: "◎"),
        LigatureRuleItem(trigger: "*", replacement: "※"),
    ]
}

struct QuickInputItem: Identifiable, Codable, Equatable {
    var id: UUID
    var text: String

    init(id: UUID = UUID(), text: String) {
        self.id = id
        self.text = text
    }

    static let defaultItems: [QuickInputItem] = [
        "「", "」", "『", "』", "⭐", "♢", "♡", "♪", "◎", "※", "♥",
    ].map { QuickInputItem(text: $0) }
}

struct LigatureShadowWarning: Equatable {
    let shadowedTrigger: String
    let shadowingTrigger: String
}

// MARK: - Ligature & Export Template Engines

enum LigatureEngine {
    static let markCharacter: String = "\\"
    static let maxTriggerUTF16Length: Int = 16

    /// Matches a `\<trigger>` sequence immediately preceding `caretLocation` in `nsString`.
    /// Returns the `NSRange` covering `\<trigger>` and its target replacement string.
    static func matchReplacement(
        in nsString: NSString,
        caretLocation: Int,
        rules: [LigatureRuleItem]
    ) -> (replaceRange: NSRange, replacement: String)? {
        guard caretLocation >= 2, caretLocation <= nsString.length else { return nil }

        // Deduplicate triggers keeping the last configured rule (matching legacy DialogSettings behavior),
        // then check longest triggers first.
        var deduped: [String: String] = [:]
        for rule in rules {
            let from = rule.trigger
            guard !from.isEmpty, (from as NSString).length <= maxTriggerUTF16Length else { continue }
            deduped[from] = rule.replacement
        }
        guard !deduped.isEmpty else { return nil }

        let windowStart = max(0, caretLocation - maxTriggerUTF16Length - 1)
        let prefixRange = NSRange(location: windowStart, length: caretLocation - windowStart)
        let windowText = nsString.substring(with: prefixRange) as NSString

        let sortedRules = deduped.sorted { ($0.key as NSString).length > ($1.key as NSString).length }
        for (trigger, replacement) in sortedRules {
            let pattern = "\(markCharacter)\(trigger)"
            let patternLen = (pattern as NSString).length
            guard windowText.length >= patternLen else { continue }
            let tail = windowText.substring(from: windowText.length - patternLen)
            if tail == pattern {
                let replaceRange = NSRange(location: caretLocation - patternLen, length: patternLen)
                return (replaceRange, replacement)
            }
        }
        return nil
    }

    /// Detects rules whose trigger cannot be typed sequentially because a shorter active
    /// trigger is a strict prefix of it (e.g. `\c` fires immediately and shadows `\cc`).
    static func detectPrefixShadowing(in rules: [LigatureRuleItem]) -> [LigatureShadowWarning] {
        var activeTriggers: [String] = []
        var seen = Set<String>()
        for rule in rules {
            let trigger = rule.trigger
            guard !trigger.isEmpty,
                  (trigger as NSString).length <= maxTriggerUTF16Length,
                  seen.insert(trigger).inserted else {
                continue
            }
            activeTriggers.append(trigger)
        }

        var warnings: [LigatureShadowWarning] = []
        for longer in activeTriggers {
            let prefixes = activeTriggers
                .filter { $0.count < longer.count && longer.hasPrefix($0) }
                .sorted { $0.count < $1.count }
            if let shorter = prefixes.first {
                warnings.append(
                    LigatureShadowWarning(shadowedTrigger: longer, shadowingTrigger: shorter)
                )
            }
        }
        return warnings
    }

    /// Detects triggers that appear more than once across active rules (earlier entries are
    /// silently overridden by the last entry during matching).
    static func detectDuplicateTriggers(in rules: [LigatureRuleItem]) -> Set<String> {
        var counts: [String: Int] = [:]
        for rule in rules {
            let trigger = rule.trigger
            guard !trigger.isEmpty, (trigger as NSString).length <= maxTriggerUTF16Length else {
                continue
            }
            counts[trigger, default: 0] += 1
        }
        return Set(counts.compactMap { $0.value > 1 ? $0.key : nil })
    }
}

enum ExportTemplateFormatter {
    static let defaultTemplate = "%FILE% 翻译：XXX"
    private static let illegalFilenameCharset = CharacterSet(charactersIn: ":*?<>|/\"\\")

    static func sanitizeTemplate(_ raw: String) -> String {
        raw.unicodeScalars
            .filter { !illegalFilenameCharset.contains($0) && $0 != "\n" && $0 != "\r" }
            .map(String.init)
            .joined()
    }

    static func resolveBaseName(
        useTemplate: Bool,
        template: String,
        currentFileURL: URL?,
        imagesDirectoryURL: URL?
    ) -> String {
        let fileBase: String
        if let url = currentFileURL {
            let name = url.lastPathComponent
            if name.lowercased().hasSuffix(".proofread.json"), name.count > ".proofread.json".count {
                fileBase = String(name.dropLast(".proofread.json".count))
            } else {
                fileBase = url.deletingPathExtension().lastPathComponent
            }
        } else {
            fileBase = "translation"
        }
        let dirName = currentFileURL?.deletingLastPathComponent().lastPathComponent
            ?? imagesDirectoryURL?.lastPathComponent
            ?? "Project"
        let projectName = imagesDirectoryURL?.lastPathComponent
            ?? currentFileURL?.deletingLastPathComponent().lastPathComponent
            ?? "Project"

        guard useTemplate else {
            return fileBase
        }
        let cleaned = sanitizeTemplate(template).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return fileBase
        }
        let expanded = cleaned
            .replacingOccurrences(of: "%FILE%", with: fileBase)
            .replacingOccurrences(of: "%DIR%", with: dirName)
            .replacingOccurrences(of: "%PROJECT%", with: projectName)
        let finalSanitized = sanitizeTemplate(expanded).trimmingCharacters(in: .whitespacesAndNewlines)
        return finalSanitized.isEmpty ? fileBase : finalSanitized
    }
}

