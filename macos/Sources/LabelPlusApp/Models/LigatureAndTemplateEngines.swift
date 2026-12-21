import Foundation
import LabelPlusEngine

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

// MARK: - Ligature & Export Template Engines (Engine-Backed Facades)

enum LigatureEngine {
    static let markCharacter: String = "\\"
    static let maxTriggerUTF16Length: Int = 16

    private static func toEngineRules(_ rules: [LigatureRuleItem]) -> [LigatureRule] {
        rules.map { LigatureRule(trigger: $0.trigger, replacement: $0.replacement) }
    }

    /// Matches a `\<trigger>` sequence immediately preceding `caretLocation` in `nsString`.
    /// Returns the `NSRange` covering `\<trigger>` and its target replacement string.
    static func matchReplacement(
        in nsString: NSString,
        caretLocation: Int,
        rules: [LigatureRuleItem]
    ) -> (replaceRange: NSRange, replacement: String)? {
        guard caretLocation >= 2, caretLocation <= nsString.length, !rules.isEmpty else { return nil }

        // Fast-path: slice at most `maxTriggerUTF16Length + 1` UTF-16 code units before the caret
        // and skip FFI altogether when no trigger mark (`\`) is present in that window.
        var windowStart = max(0, caretLocation - maxTriggerUTF16Length - 1)
        if windowStart > 0 {
            let leadingUnit = nsString.character(at: windowStart)
            if leadingUnit >= 0xDC00 && leadingUnit <= 0xDFFF {
                windowStart -= 1
            }
        }
        let windowRange = NSRange(location: windowStart, length: caretLocation - windowStart)
        guard nsString.range(of: markCharacter, options: .backwards, range: windowRange).location != NSNotFound else {
            return nil
        }

        let windowText = nsString.substring(with: windowRange)
        guard let matched = LabelPlusEngine.matchLigatureReplacement(
            text: windowText,
            caretUtf16Location: UInt32(windowRange.length),
            rules: toEngineRules(rules)
        ) else {
            return nil
        }
        return (
            NSRange(
                location: windowStart + Int(matched.utf16Location),
                length: Int(matched.utf16Length)
            ),
            matched.replacement
        )
    }

    /// Detects rules whose trigger cannot be typed sequentially because a shorter active
    /// trigger is a strict prefix of it (e.g. `\c` fires immediately and shadows `\cc`).
    static func detectPrefixShadowing(in rules: [LigatureRuleItem]) -> [LigatureShadowWarning] {
        LabelPlusEngine.detectLigaturePrefixShadowing(rules: toEngineRules(rules))
    }

    /// Detects triggers that appear more than once across active rules (earlier entries are
    /// silently overridden by the last entry during matching).
    static func detectDuplicateTriggers(in rules: [LigatureRuleItem]) -> Set<String> {
        Set(LabelPlusEngine.detectLigatureDuplicateTriggers(rules: toEngineRules(rules)))
    }
}

enum ExportTemplateFormatter {
    static let defaultTemplate = "%FILE% 翻译：XXX"

    static func sanitizeTemplate(_ raw: String) -> String {
        LabelPlusEngine.sanitizeExportTemplate(raw: raw)
    }

    static func resolveBaseName(
        useTemplate: Bool,
        template: String,
        currentFileURL: URL?,
        imagesDirectoryURL: URL?
    ) -> String {
        LabelPlusEngine.resolveExportBaseName(
            useTemplate: useTemplate,
            template: template,
            currentFileName: currentFileURL?.lastPathComponent,
            currentDirName: currentFileURL?.deletingLastPathComponent().lastPathComponent,
            imagesDirName: imagesDirectoryURL?.lastPathComponent
        )
    }
}
