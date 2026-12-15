import AppKit
import Combine
import Foundation
import LabelPlusEngine
import SwiftUI

// MARK: - Core Setting Enums & Value Types

enum DefaultSaveFormat: String, Codable, CaseIterable, Identifiable {
    case lpText = "lpText"
    case meoJson = "meoJson"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .lpText: return L10n.t("enum.save_format.lp", language: language)
        case .meoJson: return L10n.t("enum.save_format.meo", language: language)
        }
    }

    var engineFormat: DocumentFormat {
        switch self {
        case .lpText: return .lpText
        case .meoJson: return .meoJson
        }
    }
}

enum NewPictureScaleStrategy: String, Codable, CaseIterable, Identifiable {
    case defaultScale = "default"
    case fullSize = "full"
    case fitWindow = "fit"
    case keepPrevious = "previous"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .defaultScale: return L10n.t("enum.scale.default", language: language)
        case .fullSize: return L10n.t("enum.scale.full", language: language)
        case .fitWindow: return L10n.t("enum.scale.fit", language: language)
        case .keepPrevious: return L10n.t("enum.scale.previous", language: language)
        }
    }
}

enum LabelSelectedHighlightStyle: String, Codable, CaseIterable, Identifiable {
    case ripple = "ripple"
    case stroke = "stroke"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .ripple: return L10n.t("enum.label_highlight.ripple", language: language)
        case .stroke: return L10n.t("enum.label_highlight.stroke", language: language)
        case .none: return L10n.t("enum.label_highlight.none", language: language)
        }
    }
}

struct PresetGroupItem: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var colorHex: String
    var createOnNew: Bool

    init(id: UUID = UUID(), name: String, colorHex: String, createOnNew: Bool = true) {
        self.id = id
        self.name = name
        self.colorHex = Self.normalizeHex(colorHex)
        self.createOnNew = createOnNew
    }

    static let defaultPalette: [String] = [
        "FF0000", "0000FF", "008000", "1E90FF", "FFD700", "FF00FF", "A0522D", "FF4500", "9400D3",
    ]

    static let defaultItems: [PresetGroupItem] = [
        PresetGroupItem(name: "框内", colorHex: "FF0000", createOnNew: true),
        PresetGroupItem(name: "框外", colorHex: "0000FF", createOnNew: true),
    ]

    static func normalizeHex(_ raw: String, fallbackIndex: Int = 0) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        let isValidHex = (cleaned.count == 6 || cleaned.count == 8)
            && cleaned.unicodeScalars.allSatisfy {
                ("0"..."9").contains($0) || ("A"..."F").contains($0)
            }
        if isValidHex {
            return String(cleaned.prefix(6))
        }
        return defaultPalette[abs(fallbackIndex) % defaultPalette.count]
    }

    static func isValidGroupName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !trimmed.contains(where: { $0 == "|" || $0.isWhitespace })
    }
}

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

struct RecentFileEntry: Identifiable, Codable, Equatable {
    var path: String
    var lastPageIndex: Int
    var lastLabelIndex: Int
    var lastOpenedAt: TimeInterval

    var id: String { path }

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var displayName: String {
        url.lastPathComponent
    }
}

struct RecentFileProgress: Codable, Equatable {
    var lastPageIndex: Int
    var lastLabelIndex: Int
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

// MARK: - Shortcut System

enum ShortcutScope: String, Codable, Hashable {
    case global
    case imageView

    var displayTitle: String {
        switch self {
        case .global: return "通用"
        case .imageView: return "图片查看区"
        }
    }

    func overlaps(with other: ShortcutScope) -> Bool {
        if self == .global || other == .global {
            return true
        }
        return self == other
    }
}

enum ShortcutActionID: String, Codable, CaseIterable, Identifiable {
    // Global group
    case modeToggle = "mode_toggle"
    case exportCurrentPageLP = "export_current_page_lp"
    case labelMarkToggle = "label_mark_toggle"
    case labelPrev = "label_prev"
    case labelNext = "label_next"
    case picPrevArrow = "pic_prev_arrow"
    case picNextArrow = "pic_next_arrow"
    case labelNextCross = "label_next_cross"
    case labelPrevCross = "label_prev_cross"
    case labelIndexPrev = "label_index_prev"
    case labelIndexNext = "label_index_next"
    case labelGroupPrev = "label_group_prev"
    case labelGroupNext = "label_group_next"

    // ImageView group
    case picPrevCanvas = "pic_prev_q"
    case picNextCanvas = "pic_next_w"

    var id: String { rawValue }

    var title: String {
        localizedTitle(for: .zhHans)
    }

    func localizedTitle(for language: AppLanguage) -> String {
        L10n.t("shortcut.action.\(rawValue)", language: language)
    }

    var scope: ShortcutScope {
        switch self {
        case .picPrevCanvas, .picNextCanvas:
            return .imageView
        default:
            return .global
        }
    }

    var requiresGlobalMenuModifier: Bool {
        scope == .global && self != .modeToggle
    }

    static let modeToggleFallbackBinding = KeyBinding(key: .character("m"), command: true, shift: true)

    var defaultBinding: KeyBinding {
        switch self {
        case .modeToggle:
            return KeyBinding(key: .tab)
        case .exportCurrentPageLP:
            return KeyBinding(key: .character("e"), command: true, shift: true)
        case .labelMarkToggle:
            return KeyBinding(key: .character("x"), control: true)
        case .labelPrev:
            return KeyBinding(key: .upArrow, command: true)
        case .labelNext:
            return KeyBinding(key: .downArrow, command: true)
        case .picPrevArrow:
            return KeyBinding(key: .leftArrow, command: true)
        case .picNextArrow:
            return KeyBinding(key: .rightArrow, command: true)
        case .labelNextCross:
            return KeyBinding(key: .returnKey, command: true)
        case .labelPrevCross:
            return KeyBinding(key: .returnKey, command: true, shift: true)
        case .labelIndexPrev:
            return KeyBinding(key: .upArrow, option: true)
        case .labelIndexNext:
            return KeyBinding(key: .downArrow, option: true)
        case .labelGroupPrev:
            return KeyBinding(key: .leftArrow, option: true)
        case .labelGroupNext:
            return KeyBinding(key: .rightArrow, option: true)
        case .picPrevCanvas:
            return KeyBinding(key: .character("q"))
        case .picNextCanvas:
            return KeyBinding(key: .character("w"))
        }
    }
}

enum ShortcutKey: Codable, Equatable, Hashable {
    case character(String) // single lowercase ASCII character e.g. "a"..."z", "0"..."9", "-", "="
    case tab
    case returnKey
    case space
    case upArrow
    case downArrow
    case leftArrow
    case rightArrow

    var displayLabel: String {
        switch self {
        case .character(let ch): return ch.uppercased()
        case .tab: return "⇥ Tab"
        case .returnKey: return "↩ Return"
        case .space: return "Space"
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        }
    }

    var isNonTypingNavigationKey: Bool {
        switch self {
        case .tab, .returnKey, .upArrow, .downArrow, .leftArrow, .rightArrow:
            return true
        case .character, .space:
            return false
        }
    }

    var keyEquivalent: KeyEquivalent {
        switch self {
        case .character(let ch):
            return KeyEquivalent(ch.first ?? "a")
        case .tab:
            return .tab
        case .returnKey:
            return .return
        case .space:
            return .space
        case .upArrow:
            return .upArrow
        case .downArrow:
            return .downArrow
        case .leftArrow:
            return .leftArrow
        case .rightArrow:
            return .rightArrow
        }
    }

    static func from(event: NSEvent) -> ShortcutKey? {
        switch event.keyCode {
        case 48: return .tab
        case 36, 76: return .returnKey
        case 49: return .space
        case 126: return .upArrow
        case 125: return .downArrow
        case 123: return .leftArrow
        case 124: return .rightArrow
        default:
            guard let chars = event.charactersIgnoringModifiers?.lowercased(),
                  let scalar = chars.unicodeScalars.first,
                  chars.count == 1,
                  scalar.isASCII,
                  !CharacterSet.controlCharacters.contains(scalar) else {
                return nil
            }
            return .character(String(scalar))
        }
    }
}

struct KeyBinding: Codable, Equatable, Hashable {
    var key: ShortcutKey
    var command: Bool = false
    var shift: Bool = false
    var option: Bool = false
    var control: Bool = false

    var hasAnyModifier: Bool {
        command || shift || option || control
    }

    /// Whether this binding is safe to bind directly to a global `NSMenuItem` without
    /// hijacking normal typing inside `NSTextView` or dialog text fields.
    var isSafeForGlobalMenu: Bool {
        command || control || (option && key.isNonTypingNavigationKey)
    }

    var isBareDigit: Bool {
        guard !hasAnyModifier, case .character(let ch) = key, ch.count == 1 else {
            return false
        }
        return ("0"..."9").contains(ch)
    }

    var displayString: String {
        var parts = ""
        if control { parts += "⌃" }
        if option { parts += "⌥" }
        if shift { parts += "⇧" }
        if command { parts += "⌘" }
        return parts + key.displayLabel
    }

    var swiftUIShortcut: (key: KeyEquivalent, modifiers: EventModifiers) {
        var mods: EventModifiers = []
        if command { mods.insert(.command) }
        if shift { mods.insert(.shift) }
        if option { mods.insert(.option) }
        if control { mods.insert(.control) }
        return (key.keyEquivalent, mods)
    }

    func matches(event: NSEvent) -> Bool {
        guard let eventKey = ShortcutKey.from(event: event), eventKey == key else {
            return false
        }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        return flags.contains(.command) == command
            && flags.contains(.shift) == shift
            && flags.contains(.option) == option
            && flags.contains(.control) == control
    }

    static func from(event: NSEvent) -> KeyBinding? {
        guard let key = ShortcutKey.from(event: event) else { return nil }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        return KeyBinding(
            key: key,
            command: flags.contains(.command),
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            control: flags.contains(.control)
        )
    }
}

enum ShortcutConflictDetector {
    private static let reservedSystemShortcuts: [(KeyBinding, String)] = [
        (KeyBinding(key: .character("n"), command: true), "新建翻译 (⌘N)"),
        (KeyBinding(key: .character("o"), command: true), "打开翻译 (⌘O)"),
        (KeyBinding(key: .character("s"), command: true), "保存 (⌘S)"),
        (KeyBinding(key: .character("s"), command: true, shift: true), "另存为 (⇧⌘S)"),
        (KeyBinding(key: .character("e"), command: true), "导出为 LP 文件 (⌘E)"),
        (KeyBinding(key: .character("f"), command: true), "查找与替换 (⌘F)"),
        (KeyBinding(key: .character("g"), command: true), "查找下一个 (⌘G)"),
        (KeyBinding(key: .character("g"), command: true, shift: true), "查找上一个 (⇧⌘G)"),
        (KeyBinding(key: .character("z"), command: true), "撤销 (⌘Z)"),
        (KeyBinding(key: .character("z"), command: true, shift: true), "重做 (⇧⌘Z)"),
        (KeyBinding(key: .returnKey, command: true, option: true), "切换校对完成状态 (⌥⌘↩)"),
        (KeyBinding(key: .upArrow, command: true, option: true), "上一条差异标号 (⌥⌘↑)"),
        (KeyBinding(key: .downArrow, command: true, option: true), "下一条差异标号 (⌥⌘↓)"),
        (KeyBinding(key: .character("r"), option: true, control: true), "还原为原翻译稿文本 (⌃⌥R)"),
        (KeyBinding(key: .character(","), command: true), "设置 (⌘,)"),
        (KeyBinding(key: .character("q"), command: true), "退出应用 (⌘Q)"),
        (KeyBinding(key: .character("w"), command: true), "关闭窗口 (⌘W)"),
    ]

    static func detectConflicts(in bindings: [ShortcutActionID: KeyBinding]) -> [String] {
        var conflicts: [String] = []
        let allActions = ShortcutActionID.allCases
        let modeBinding = bindings[.modeToggle] ?? ShortcutActionID.modeToggle.defaultBinding
        let usesModeFallback = !modeBinding.isSafeForGlobalMenu

        for i in allActions.indices {
            let leftAction = allActions[i]
            let leftBinding = bindings[leftAction] ?? leftAction.defaultBinding

            // Enforce safe modifiers on menu-bound global actions so text input is never hijacked
            if leftAction.requiresGlobalMenuModifier && !leftBinding.isSafeForGlobalMenu {
                conflicts.append(
                    "「\(leftAction.title)」属于全局菜单快捷键，必须包含 ⌘ 或 ⌃（或 ⌥ + 方向键/回车/Tab），避免劫持文本输入"
                )
            }

            // Check bare digit conflict with built-in digit group switcher (1-9 / 0xx)
            if leftBinding.isBareDigit {
                conflicts.append("\(leftAction.title) ↔ 数字键切换分组（1-9 / 0xx）")
            }

            // Check fallback ⇧⌘M reservation when modeToggle uses a non-menu shortcut (e.g. bare Tab)
            if usesModeFallback,
               leftAction != .modeToggle,
               leftBinding == ShortcutActionID.modeToggleFallbackBinding {
                conflicts.append("\(leftAction.title) ↔ 切换工作模式菜单备用键 (⇧⌘M)")
            }

            // Check reserved system / menu shortcuts
            for (reserved, reservedTitle) in reservedSystemShortcuts where leftBinding == reserved {
                conflicts.append("\(leftAction.title) ↔ 系统菜单「\(reservedTitle)」")
            }

            // Check pairwise action conflicts
            for j in (i + 1)..<allActions.count {
                let rightAction = allActions[j]
                guard leftAction.scope.overlaps(with: rightAction.scope) else { continue }
                let rightBinding = bindings[rightAction] ?? rightAction.defaultBinding
                if leftBinding == rightBinding {
                    conflicts.append("\(leftAction.title) ↔ \(rightAction.title)（\(leftBinding.displayString)）")
                }
            }
        }
        return conflicts
    }
}

/// Stateful sequencer for canvas `1-9` and `0xx` (10+) digit group switching with timeout and zero-flood protection.
struct CanvasDigitGroupSequencer {
    let timeout: TimeInterval
    private(set) var buffer: String = ""
    private var lastInputTime: Date?

    init(timeout: TimeInterval = 0.9) {
        self.timeout = timeout
    }

    mutating func reset() {
        buffer = ""
        lastInputTime = nil
    }

    /// Processes a bare digit `0...9` and returns a 1-based group number to select if matched.
    mutating func receiveDigit(_ digit: Int, maxGroupCount: Int, now: Date = Date()) -> Int? {
        guard (0...9).contains(digit) else {
            reset()
            return nil
        }

        if let last = lastInputTime, now.timeIntervalSince(last) > timeout {
            reset()
        }
        lastInputTime = now

        if buffer.isEmpty {
            if digit == 0 {
                buffer = "0"
                return nil
            }
            return digit <= maxGroupCount ? digit : nil
        }

        // Prevent repeated `00...` from stalling or overflowing `Int`
        if buffer == "0" && digit == 0 {
            return nil
        }

        let candidate = buffer + "\(digit)"
        guard let parsed = Int(candidate), parsed >= 1 else {
            reset()
            return nil
        }

        if parsed <= maxGroupCount {
            if candidate.count >= 3 || parsed * 10 > maxGroupCount {
                reset()
            } else {
                buffer = candidate
            }
            return parsed
        } else {
            if digit == 0 {
                buffer = "0"
                return nil
            }
            reset()
            return digit <= maxGroupCount ? digit : nil
        }
    }
}

// MARK: - Codable Payload & Store

private struct PersistedSettingsPayload: Codable {
    var appLanguage: AppLanguage
    var uiTheme: AppUITheme
    var darkModeCanvasDimEnabled: Bool
    var darkModeCanvasDimOpacity: Double
    var autoCheckUpdate: Bool
    var lastUpdateNoticeTimestamp: TimeInterval
    var autoOpenLastFile: Bool
    var autoCheckBackup: Bool
    var checkFormatWhenSave: Bool
    var recentFiles: [RecentFileEntry]
    var selectedTranslationAPI: ScriptConversionAPI
    var defaultSaveFormat: DefaultSaveFormat
    var editorFontSize: Double
    var showStatsBar: Bool
    var presetGroups: [PresetGroupItem]
    var ligatureRules: [LigatureRuleItem]
    var quickInputItems: [QuickInputItem]
    var shortcuts: [String: KeyBinding]
    var useExportNameTemplate: Bool
    var exportNameTemplate: String
    var inputModeDefaultViewMode: String
    var labelModeDefaultViewMode: String
    var newPictureScaleStrategy: NewPictureScaleStrategy
    var useWheelToScale: Bool
    var instantTranslate: Bool
    var autoCenterLabel: Bool
    var labelRadius: Double
    var labelColorOpacity: Double
    var labelTextOpaque: Bool
    var labelSelectedStroke: Bool
    var labelSelectedHighlightStyle: LabelSelectedHighlightStyle

    init(
        appLanguage: AppLanguage = .system,
        uiTheme: AppUITheme = .nativeStudio,
        darkModeCanvasDimEnabled: Bool = true,
        darkModeCanvasDimOpacity: Double = AppSettingsStore.defaultDarkModeCanvasDimOpacity,
        autoCheckUpdate: Bool = true,
        lastUpdateNoticeTimestamp: TimeInterval = 0,
        autoOpenLastFile: Bool = false,
        autoCheckBackup: Bool = true,
        checkFormatWhenSave: Bool = true,
        recentFiles: [RecentFileEntry] = [],
        selectedTranslationAPI: ScriptConversionAPI = .systemLocal,
        defaultSaveFormat: DefaultSaveFormat = .lpText,
        editorFontSize: Double = 16.0,
        showStatsBar: Bool = true,
        presetGroups: [PresetGroupItem] = PresetGroupItem.defaultItems,
        ligatureRules: [LigatureRuleItem] = LigatureRuleItem.defaultItems,
        quickInputItems: [QuickInputItem] = QuickInputItem.defaultItems,
        shortcuts: [String: KeyBinding] = Self.defaultShortcutsDict(),
        useExportNameTemplate: Bool = false,
        exportNameTemplate: String = ExportTemplateFormatter.defaultTemplate,
        inputModeDefaultViewMode: String = ViewMode.index.rawValue,
        labelModeDefaultViewMode: String = ViewMode.group.rawValue,
        newPictureScaleStrategy: NewPictureScaleStrategy = .defaultScale,
        useWheelToScale: Bool = false,
        instantTranslate: Bool = false,
        autoCenterLabel: Bool = true,
        labelRadius: Double = 24.0,
        labelColorOpacity: Double = Double(0x80) / 255.0,
        labelTextOpaque: Bool = false,
        labelSelectedStroke: Bool = true,
        labelSelectedHighlightStyle: LabelSelectedHighlightStyle = .ripple
    ) {
        self.appLanguage = appLanguage
        self.uiTheme = uiTheme
        self.darkModeCanvasDimEnabled = darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = darkModeCanvasDimOpacity.clamped(to: AppSettingsStore.darkModeCanvasDimOpacityRange)
        self.autoCheckUpdate = autoCheckUpdate
        self.lastUpdateNoticeTimestamp = lastUpdateNoticeTimestamp
        self.autoOpenLastFile = autoOpenLastFile
        self.autoCheckBackup = autoCheckBackup
        self.checkFormatWhenSave = checkFormatWhenSave
        self.recentFiles = recentFiles
        self.selectedTranslationAPI = selectedTranslationAPI
        self.defaultSaveFormat = defaultSaveFormat
        self.editorFontSize = editorFontSize
        self.showStatsBar = showStatsBar
        self.presetGroups = presetGroups
        self.ligatureRules = ligatureRules
        self.quickInputItems = quickInputItems
        self.shortcuts = shortcuts
        self.useExportNameTemplate = useExportNameTemplate
        self.exportNameTemplate = exportNameTemplate
        self.inputModeDefaultViewMode = inputModeDefaultViewMode
        self.labelModeDefaultViewMode = labelModeDefaultViewMode
        self.newPictureScaleStrategy = newPictureScaleStrategy
        self.useWheelToScale = useWheelToScale
        self.instantTranslate = instantTranslate
        self.autoCenterLabel = autoCenterLabel
        self.labelRadius = labelRadius
        self.labelColorOpacity = labelColorOpacity
        self.labelTextOpaque = labelTextOpaque
        self.labelSelectedStroke = labelSelectedStroke
        self.labelSelectedHighlightStyle = labelSelectedHighlightStyle
    }

    static func defaultShortcutsDict() -> [String: KeyBinding] {
        Dictionary(
            uniqueKeysWithValues: ShortcutActionID.allCases.map { ($0.rawValue, $0.defaultBinding) }
        )
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PersistedSettingsPayload()
        self.appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? defaults.appLanguage
        self.uiTheme = try c.decodeIfPresent(AppUITheme.self, forKey: .uiTheme) ?? defaults.uiTheme
        self.darkModeCanvasDimEnabled = try c.decodeIfPresent(Bool.self, forKey: .darkModeCanvasDimEnabled) ?? defaults.darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = (
            try c.decodeIfPresent(Double.self, forKey: .darkModeCanvasDimOpacity)
                ?? defaults.darkModeCanvasDimOpacity
        ).clamped(to: AppSettingsStore.darkModeCanvasDimOpacityRange)
        self.autoCheckUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdate) ?? defaults.autoCheckUpdate
        self.lastUpdateNoticeTimestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .lastUpdateNoticeTimestamp) ?? defaults.lastUpdateNoticeTimestamp
        self.autoOpenLastFile = try c.decodeIfPresent(Bool.self, forKey: .autoOpenLastFile) ?? defaults.autoOpenLastFile
        self.autoCheckBackup = try c.decodeIfPresent(Bool.self, forKey: .autoCheckBackup) ?? defaults.autoCheckBackup
        self.checkFormatWhenSave = try c.decodeIfPresent(Bool.self, forKey: .checkFormatWhenSave) ?? defaults.checkFormatWhenSave
        self.recentFiles = try c.decodeIfPresent([RecentFileEntry].self, forKey: .recentFiles) ?? defaults.recentFiles
        self.selectedTranslationAPI = try c.decodeIfPresent(ScriptConversionAPI.self, forKey: .selectedTranslationAPI) ?? defaults.selectedTranslationAPI
        self.defaultSaveFormat = try c.decodeIfPresent(DefaultSaveFormat.self, forKey: .defaultSaveFormat) ?? defaults.defaultSaveFormat
        self.editorFontSize = (try c.decodeIfPresent(Double.self, forKey: .editorFontSize) ?? defaults.editorFontSize).clamped(to: 12.0...48.0)
        self.showStatsBar = try c.decodeIfPresent(Bool.self, forKey: .showStatsBar) ?? defaults.showStatsBar
        self.presetGroups = try c.decodeIfPresent([PresetGroupItem].self, forKey: .presetGroups) ?? defaults.presetGroups
        self.ligatureRules = try c.decodeIfPresent([LigatureRuleItem].self, forKey: .ligatureRules) ?? defaults.ligatureRules
        self.quickInputItems = try c.decodeIfPresent([QuickInputItem].self, forKey: .quickInputItems) ?? defaults.quickInputItems
        self.shortcuts = try c.decodeIfPresent([String: KeyBinding].self, forKey: .shortcuts) ?? defaults.shortcuts
        self.useExportNameTemplate = try c.decodeIfPresent(Bool.self, forKey: .useExportNameTemplate) ?? defaults.useExportNameTemplate
        self.exportNameTemplate = ExportTemplateFormatter.sanitizeTemplate(
            try c.decodeIfPresent(String.self, forKey: .exportNameTemplate) ?? defaults.exportNameTemplate
        )
        self.inputModeDefaultViewMode = try c.decodeIfPresent(String.self, forKey: .inputModeDefaultViewMode) ?? defaults.inputModeDefaultViewMode
        self.labelModeDefaultViewMode = try c.decodeIfPresent(String.self, forKey: .labelModeDefaultViewMode) ?? defaults.labelModeDefaultViewMode
        self.newPictureScaleStrategy = try c.decodeIfPresent(NewPictureScaleStrategy.self, forKey: .newPictureScaleStrategy) ?? defaults.newPictureScaleStrategy
        self.useWheelToScale = try c.decodeIfPresent(Bool.self, forKey: .useWheelToScale) ?? defaults.useWheelToScale
        self.instantTranslate = try c.decodeIfPresent(Bool.self, forKey: .instantTranslate) ?? defaults.instantTranslate
        self.autoCenterLabel = try c.decodeIfPresent(Bool.self, forKey: .autoCenterLabel) ?? defaults.autoCenterLabel
        self.labelRadius = (try c.decodeIfPresent(Double.self, forKey: .labelRadius) ?? defaults.labelRadius).clamped(to: 8.0...48.0)
        self.labelColorOpacity = (try c.decodeIfPresent(Double.self, forKey: .labelColorOpacity) ?? defaults.labelColorOpacity).clamped(to: 0.05...1.0)
        self.labelTextOpaque = try c.decodeIfPresent(Bool.self, forKey: .labelTextOpaque) ?? defaults.labelTextOpaque
        let legacySelectedStroke = try c.decodeIfPresent(Bool.self, forKey: .labelSelectedStroke)
        if let decodedStyle = try c.decodeIfPresent(LabelSelectedHighlightStyle.self, forKey: .labelSelectedHighlightStyle) {
            self.labelSelectedHighlightStyle = decodedStyle
            self.labelSelectedStroke = legacySelectedStroke ?? (decodedStyle != .none)
        } else if let legacySelectedStroke {
            self.labelSelectedStroke = legacySelectedStroke
            self.labelSelectedHighlightStyle = legacySelectedStroke ? .ripple : .none
        } else {
            self.labelSelectedStroke = defaults.labelSelectedStroke
            self.labelSelectedHighlightStyle = defaults.labelSelectedHighlightStyle
        }
    }
}

@MainActor
final class AppSettingsStore: ObservableObject {
    nonisolated static let defaultStorageKey = "com.labelplus.app.settings.v1"
    nonisolated static let maxRecentFilesCount = 20
    nonisolated static let darkModeCanvasDimOpacityRange: ClosedRange<Double> = 0.05...0.50
    nonisolated static let defaultDarkModeCanvasDimOpacity: Double = 0.15

    nonisolated static func effectiveCanvasDimOpacity(
        isDarkMode: Bool,
        isEnabled: Bool,
        intensity: Double
    ) -> Double {
        guard isDarkMode, isEnabled else { return 0.0 }
        return intensity.clamped(to: darkModeCanvasDimOpacityRange)
    }

    // General & Runtime Preferences
    @Published var appLanguage: AppLanguage {
        didSet {
            if !isInitializing {
                appLanguage.applyToAppleLanguages(userDefaults: userDefaults)
                persistIfReady()
            }
        }
    }
    @Published var uiTheme: AppUITheme { didSet { persistIfReady() } }
    @Published var darkModeCanvasDimEnabled: Bool { didSet { persistIfReady() } }
    @Published var darkModeCanvasDimOpacity: Double {
        didSet {
            let clamped = darkModeCanvasDimOpacity.clamped(to: Self.darkModeCanvasDimOpacityRange)
            if clamped != darkModeCanvasDimOpacity {
                darkModeCanvasDimOpacity = clamped
                return
            }
            persistIfReady()
        }
    }
    @Published var autoCheckUpdate: Bool { didSet { persistIfReady() } }
    @Published var lastUpdateNoticeTimestamp: TimeInterval { didSet { persistIfReady() } }
    @Published var autoOpenLastFile: Bool { didSet { persistIfReady() } }
    @Published var autoCheckBackup: Bool { didSet { persistIfReady() } }
    @Published var checkFormatWhenSave: Bool { didSet { persistIfReady() } }
    @Published var recentFiles: [RecentFileEntry] { didSet { persistIfReady() } }
    @Published var defaultSaveFormat: DefaultSaveFormat { didSet { persistIfReady() } }
    @Published var editorFontSize: Double { didSet { persistIfReady() } }
    @Published var showStatsBar: Bool { didSet { persistIfReady() } }

    // Tab: Tool (Script Conversion)
    @Published var selectedTranslationAPI: ScriptConversionAPI { didSet { persistIfReady() } }

    // Tab: Group
    @Published var presetGroups: [PresetGroupItem] { didSet { persistIfReady() } }

    // Tab: Ligature
    @Published var ligatureRules: [LigatureRuleItem] { didSet { persistIfReady() } }

    // Tab: Quick Input
    @Published var quickInputItems: [QuickInputItem] { didSet { persistIfReady() } }

    // Tab: Shortcuts
    @Published var shortcuts: [ShortcutActionID: KeyBinding] { didSet { persistIfReady() } }

    // Tab: Export
    @Published var useExportNameTemplate: Bool { didSet { persistIfReady() } }
    @Published var exportNameTemplate: String {
        didSet {
            let cleaned = ExportTemplateFormatter.sanitizeTemplate(exportNameTemplate)
            if cleaned != exportNameTemplate {
                exportNameTemplate = cleaned
                return
            }
            persistIfReady()
        }
    }

    // Tab: Mode
    @Published var inputModeDefaultViewMode: ViewMode { didSet { persistIfReady() } }
    @Published var labelModeDefaultViewMode: ViewMode { didSet { persistIfReady() } }
    @Published var newPictureScaleStrategy: NewPictureScaleStrategy { didSet { persistIfReady() } }
    @Published var useWheelToScale: Bool { didSet { persistIfReady() } }
    @Published var instantTranslate: Bool { didSet { persistIfReady() } }
    @Published var autoCenterLabel: Bool { didSet { persistIfReady() } }

    // Tab: Label Appearance
    @Published var labelRadius: Double { didSet { persistIfReady() } }
    @Published var labelColorOpacity: Double { didSet { persistIfReady() } }
    @Published var labelTextOpaque: Bool { didSet { persistIfReady() } }
    @Published var labelSelectedHighlightStyle: LabelSelectedHighlightStyle { didSet { persistIfReady() } }

    var labelSelectedStroke: Bool {
        get { labelSelectedHighlightStyle != .none }
        set { labelSelectedHighlightStyle = newValue ? .stroke : .none }
    }

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let secretStore: SecretStoreProtocol
    private let persistDebounceInterval: TimeInterval
    private var isInitializing = true
    private var recentProgressByPath: [String: RecentFileProgress] = [:]
    private var proofreadCompanionLPByProjectPath: [String: String] = [:]
    private var hasPendingSettingsPersist = false
    private var hasPendingProgressPersist = false
    private var settingsPersistWorkItem: DispatchWorkItem?
    private var progressPersistWorkItem: DispatchWorkItem?
    private var willTerminateObserver: NSObjectProtocol?
    private var didResignActiveObserver: NSObjectProtocol?

    private(set) var settingsDiskWriteCount: Int = 0
    private(set) var progressDiskWriteCount: Int = 0

    private var progressStorageKey: String {
        "\(storageKey).recentProgress"
    }

    private var proofreadCompanionStorageKey: String {
        "\(storageKey).proofreadCompanions"
    }

    init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = AppSettingsStore.defaultStorageKey,
        secretStore: SecretStoreProtocol = KeychainSecretStore(),
        persistDebounceInterval: TimeInterval = 0.25
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.secretStore = secretStore
        self.persistDebounceInterval = max(0, persistDebounceInterval)

        let payload: PersistedSettingsPayload
        if let data = userDefaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(PersistedSettingsPayload.self, from: data) {
            payload = decoded
        } else {
            payload = PersistedSettingsPayload()
        }

        self.appLanguage = payload.appLanguage
        self.uiTheme = payload.uiTheme
        self.darkModeCanvasDimEnabled = payload.darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = payload.darkModeCanvasDimOpacity
        self.autoCheckUpdate = payload.autoCheckUpdate
        self.lastUpdateNoticeTimestamp = payload.lastUpdateNoticeTimestamp
        self.autoOpenLastFile = payload.autoOpenLastFile
        self.autoCheckBackup = payload.autoCheckBackup
        self.checkFormatWhenSave = payload.checkFormatWhenSave
        self.recentFiles = payload.recentFiles
        self.selectedTranslationAPI = payload.selectedTranslationAPI
        self.defaultSaveFormat = payload.defaultSaveFormat
        self.editorFontSize = payload.editorFontSize
        self.showStatsBar = payload.showStatsBar
        self.presetGroups = payload.presetGroups
        self.ligatureRules = payload.ligatureRules
        self.quickInputItems = payload.quickInputItems

        var normalizedShortcuts: [ShortcutActionID: KeyBinding] = [:]
        for action in ShortcutActionID.allCases {
            if let loaded = payload.shortcuts[action.rawValue],
               (!action.requiresGlobalMenuModifier || loaded.isSafeForGlobalMenu) {
                normalizedShortcuts[action] = loaded
            } else {
                normalizedShortcuts[action] = action.defaultBinding
            }
        }
        self.shortcuts = normalizedShortcuts

        self.useExportNameTemplate = payload.useExportNameTemplate
        self.exportNameTemplate = payload.exportNameTemplate
        self.inputModeDefaultViewMode = ViewMode(rawValue: payload.inputModeDefaultViewMode) ?? .index
        self.labelModeDefaultViewMode = ViewMode(rawValue: payload.labelModeDefaultViewMode) ?? .group
        self.newPictureScaleStrategy = payload.newPictureScaleStrategy
        self.useWheelToScale = payload.useWheelToScale
        self.instantTranslate = payload.instantTranslate
        self.autoCenterLabel = payload.autoCenterLabel
        self.labelRadius = payload.labelRadius
        self.labelColorOpacity = payload.labelColorOpacity
        self.labelTextOpaque = payload.labelTextOpaque
        self.labelSelectedHighlightStyle = payload.labelSelectedHighlightStyle

        // Seed volatile per-file reading progress from payload, then overlay the dedicated
        // lightweight progress store so frequent label clicks never rewrite full settings.
        var progressMap: [String: RecentFileProgress] = [:]
        for entry in payload.recentFiles {
            progressMap[entry.path] = RecentFileProgress(
                lastPageIndex: entry.lastPageIndex,
                lastLabelIndex: entry.lastLabelIndex
            )
        }
        if let progressData = userDefaults.data(forKey: "\(storageKey).recentProgress"),
           let decodedProgress = try? JSONDecoder().decode([String: RecentFileProgress].self, from: progressData) {
            for (path, progress) in decodedProgress {
                progressMap[path] = progress
            }
        }
        self.recentProgressByPath = progressMap

        if let compData = userDefaults.data(forKey: "\(storageKey).proofreadCompanions"),
           let decodedComp = try? JSONDecoder().decode([String: String].self, from: compData) {
            self.proofreadCompanionLPByProjectPath = decodedComp
        }

        self.isInitializing = false

        self.willTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushPendingPersistence()
            }
        }

        self.didResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushPendingPersistence()
            }
        }
    }

    deinit {
        settingsPersistWorkItem?.cancel()
        progressPersistWorkItem?.cancel()
        if let willTerminateObserver {
            NotificationCenter.default.removeObserver(willTerminateObserver)
        }
        if let didResignActiveObserver {
            NotificationCenter.default.removeObserver(didResignActiveObserver)
        }
    }

    // MARK: - Keychain Credentials (Baidu Translate)

    func loadBaiduCredentials() -> (appId: String, secretKey: String) {
        let appId = secretStore.readSecret(account: SecretAccount.baiduAppId) ?? ""
        let key = secretStore.readSecret(account: SecretAccount.baiduSecretKey) ?? ""
        return (appId, key)
    }

    @discardableResult
    func saveBaiduCredentials(appId: String, secretKey: String) -> Bool {
        let ok1 = secretStore.saveSecret(appId, account: SecretAccount.baiduAppId)
        let ok2 = secretStore.saveSecret(secretKey, account: SecretAccount.baiduSecretKey)
        objectWillChange.send()
        return ok1 && ok2
    }

    func clearBaiduCredentials() {
        _ = secretStore.deleteSecret(account: SecretAccount.baiduAppId)
        _ = secretStore.deleteSecret(account: SecretAccount.baiduSecretKey)
        objectWillChange.send()
    }

    var hasBaiduCredentials: Bool {
        let creds = loadBaiduCredentials()
        return !creds.appId.isEmpty && !creds.secretKey.isEmpty
    }

    // MARK: - Recent Files & Work Progress

    func recordRecentFile(url: URL, pageIndex: Int = 0, labelIndex: Int = 0) {
        let path = url.standardizedFileURL.path
        let existingProgress = recentProgressByPath[path] ?? recentFiles.first(where: { $0.path == path }).map {
            RecentFileProgress(lastPageIndex: $0.lastPageIndex, lastLabelIndex: $0.lastLabelIndex)
        }
        let resolvedProgress = existingProgress ?? RecentFileProgress(
            lastPageIndex: pageIndex,
            lastLabelIndex: labelIndex
        )
        recentProgressByPath[path] = resolvedProgress

        recentFiles.removeAll { $0.path == path }
        let entry = RecentFileEntry(
            path: path,
            lastPageIndex: resolvedProgress.lastPageIndex,
            lastLabelIndex: resolvedProgress.lastLabelIndex,
            lastOpenedAt: Date().timeIntervalSince1970
        )
        recentFiles.insert(entry, at: 0)
        if recentFiles.count > Self.maxRecentFilesCount {
            recentFiles = Array(recentFiles.prefix(Self.maxRecentFilesCount))
        }
        let validPaths = Set(recentFiles.map(\.path))
        recentProgressByPath = recentProgressByPath.filter { validPaths.contains($0.key) }
        scheduleProgressPersist()
    }

    func updateRecentProgress(url: URL, pageIndex: Int, labelIndex: Int?) {
        let path = url.standardizedFileURL.path
        guard recentFiles.contains(where: { $0.path == path }) else { return }
        let next = RecentFileProgress(lastPageIndex: pageIndex, lastLabelIndex: labelIndex ?? -1)
        // Short-circuit when page & label haven't changed (avoids redundant disk writes & view invalidations).
        if recentProgressByPath[path] == next {
            return
        }
        recentProgressByPath[path] = next
        scheduleProgressPersist()
    }

    func recentProgress(for url: URL) -> (pageIndex: Int, labelIndex: Int)? {
        let path = url.standardizedFileURL.path
        guard recentFiles.contains(where: { $0.path == path }) else { return nil }
        if let progress = recentProgressByPath[path] {
            return (progress.lastPageIndex, progress.lastLabelIndex)
        }
        guard let entry = recentFiles.first(where: { $0.path == path }) else { return nil }
        return (entry.lastPageIndex, entry.lastLabelIndex)
    }

    func removeRecentFile(path: String) {
        recentFiles.removeAll { $0.path == path }
        if recentProgressByPath.removeValue(forKey: path) != nil {
            scheduleProgressPersist()
        }
    }

    func clearRecentFiles() {
        recentFiles.removeAll()
        if !recentProgressByPath.isEmpty {
            recentProgressByPath.removeAll()
            scheduleProgressPersist()
        }
    }

    // MARK: - Custom Proofread Companion LP Path Bindings

    func recordProofreadCompanionLP(projectURL: URL, lpURL: URL) {
        let key = projectURL.standardizedFileURL.path
        let val = lpURL.standardizedFileURL.path
        guard proofreadCompanionLPByProjectPath[key] != val else { return }
        proofreadCompanionLPByProjectPath[key] = val
        if let encoded = try? JSONEncoder().encode(proofreadCompanionLPByProjectPath) {
            userDefaults.set(encoded, forKey: proofreadCompanionStorageKey)
        }
    }

    func savedProofreadCompanionLP(for projectURL: URL) -> URL? {
        let key = projectURL.standardizedFileURL.path
        guard let raw = proofreadCompanionLPByProjectPath[key], !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: raw)
    }

    func resolvedProofreadCompanionLP(for projectURL: URL) -> URL {
        if let custom = savedProofreadCompanionLP(for: projectURL) {
            return custom
        }
        return Self.defaultProofreadCompanionLP(for: projectURL)
    }

    nonisolated static func defaultProofreadCompanionLP(for projectURL: URL) -> URL {
        let name = projectURL.lastPathComponent
        let dir = projectURL.deletingLastPathComponent()
        if name.lowercased().hasSuffix(".proofread.json"), name.count > ".proofread.json".count {
            let stem = String(name.dropLast(".proofread.json".count))
            return dir.appendingPathComponent("\(stem).txt")
        }
        let stem = projectURL.deletingPathExtension().lastPathComponent
        return dir.appendingPathComponent("\(stem).txt")
    }

    func t(_ key: String) -> String {
        L10n.t(key, language: appLanguage)
    }

    func f(_ key: String, _ args: CVarArg...) -> String {
        let template = L10n.t(key, language: appLanguage)
        return String(format: template, arguments: args)
    }

    // MARK: - Helpers

    func binding(for action: ShortcutActionID) -> KeyBinding {
        shortcuts[action] ?? action.defaultBinding
    }

    func updateShortcut(_ action: ShortcutActionID, to newBinding: KeyBinding) -> [String] {
        var candidate = shortcuts
        candidate[action] = newBinding
        let conflicts = ShortcutConflictDetector.detectConflicts(in: candidate)
        if conflicts.isEmpty {
            shortcuts = candidate
        }
        return conflicts
    }

    func resetShortcut(_ action: ShortcutActionID) {
        shortcuts[action] = action.defaultBinding
    }

    func resetAllShortcuts() {
        var defaults: [ShortcutActionID: KeyBinding] = [:]
        for action in ShortcutActionID.allCases {
            defaults[action] = action.defaultBinding
        }
        shortcuts = defaults
    }

    /// Validated non-duplicate presets marked with `createOnNew == true` for new documents.
    var engineCreationPresets: [CategoryPreset] {
        var seen = Set<String>()
        var result: [CategoryPreset] = []
        for (idx, item) in presetGroups.enumerated() where item.createOnNew {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard PresetGroupItem.isValidGroupName(trimmed), !seen.contains(trimmed) else {
                continue
            }
            seen.insert(trimmed)
            result.append(
                CategoryPreset(
                    name: trimmed,
                    colorHex: PresetGroupItem.normalizeHex(item.colorHex, fallbackIndex: idx)
                )
            )
        }
        return result
    }

    /// All valid preset group colors for matching when opening colorless LP `.txt` files.
    var engineColorMatchingPresets: [CategoryPreset] {
        var seen = Set<String>()
        var result: [CategoryPreset] = []
        for (idx, item) in presetGroups.enumerated() {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard PresetGroupItem.isValidGroupName(trimmed), !seen.contains(trimmed) else {
                continue
            }
            seen.insert(trimmed)
            result.append(
                CategoryPreset(
                    name: trimmed,
                    colorHex: PresetGroupItem.normalizeHex(item.colorHex, fallbackIndex: idx)
                )
            )
        }
        return result
    }

    func adjustEditorFontSize(delta: Double) {
        editorFontSize = (editorFontSize + delta).clamped(to: 12.0...48.0)
    }

    /// Immediately flushes any debounced settings or reading-progress writes to `UserDefaults`.
    func flushPendingPersistence() {
        settingsPersistWorkItem?.cancel()
        settingsPersistWorkItem = nil
        if hasPendingSettingsPersist {
            writeSettingsNow()
        }

        progressPersistWorkItem?.cancel()
        progressPersistWorkItem = nil
        if hasPendingProgressPersist {
            writeRecentProgressNow()
        }
    }

    private func persistIfReady() {
        guard !isInitializing else { return }
        hasPendingSettingsPersist = true
        guard persistDebounceInterval > 0 else {
            writeSettingsNow()
            return
        }
        settingsPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.writeSettingsNow()
            }
        }
        settingsPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + persistDebounceInterval, execute: workItem)
    }

    private func scheduleProgressPersist() {
        guard !isInitializing else { return }
        hasPendingProgressPersist = true
        guard persistDebounceInterval > 0 else {
            writeRecentProgressNow()
            return
        }
        progressPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.writeRecentProgressNow()
            }
        }
        progressPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + persistDebounceInterval, execute: workItem)
    }

    private func writeSettingsNow() {
        hasPendingSettingsPersist = false
        settingsPersistWorkItem = nil

        let rawShortcuts = Dictionary(
            uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) }
        )
        let syncedRecentFiles = recentFiles.map { entry -> RecentFileEntry in
            var copy = entry
            if let progress = recentProgressByPath[entry.path] {
                copy.lastPageIndex = progress.lastPageIndex
                copy.lastLabelIndex = progress.lastLabelIndex
            }
            return copy
        }
        let payload = PersistedSettingsPayload(
            appLanguage: appLanguage,
            uiTheme: uiTheme,
            darkModeCanvasDimEnabled: darkModeCanvasDimEnabled,
            darkModeCanvasDimOpacity: darkModeCanvasDimOpacity,
            autoCheckUpdate: autoCheckUpdate,
            lastUpdateNoticeTimestamp: lastUpdateNoticeTimestamp,
            autoOpenLastFile: autoOpenLastFile,
            autoCheckBackup: autoCheckBackup,
            checkFormatWhenSave: checkFormatWhenSave,
            recentFiles: syncedRecentFiles,
            selectedTranslationAPI: selectedTranslationAPI,
            defaultSaveFormat: defaultSaveFormat,
            editorFontSize: editorFontSize,
            showStatsBar: showStatsBar,
            presetGroups: presetGroups,
            ligatureRules: ligatureRules,
            quickInputItems: quickInputItems,
            shortcuts: rawShortcuts,
            useExportNameTemplate: useExportNameTemplate,
            exportNameTemplate: exportNameTemplate,
            inputModeDefaultViewMode: inputModeDefaultViewMode.rawValue,
            labelModeDefaultViewMode: labelModeDefaultViewMode.rawValue,
            newPictureScaleStrategy: newPictureScaleStrategy,
            useWheelToScale: useWheelToScale,
            instantTranslate: instantTranslate,
            autoCenterLabel: autoCenterLabel,
            labelRadius: labelRadius,
            labelColorOpacity: labelColorOpacity,
            labelTextOpaque: labelTextOpaque,
            labelSelectedStroke: labelSelectedHighlightStyle != .none,
            labelSelectedHighlightStyle: labelSelectedHighlightStyle
        )
        if let encoded = try? JSONEncoder().encode(payload) {
            userDefaults.set(encoded, forKey: storageKey)
            settingsDiskWriteCount += 1
        }
    }

    private func writeRecentProgressNow() {
        hasPendingProgressPersist = false
        progressPersistWorkItem = nil

        if let encoded = try? JSONEncoder().encode(recentProgressByPath) {
            userDefaults.set(encoded, forKey: progressStorageKey)
            progressDiskWriteCount += 1
        }
    }
}

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}
