import AppKit
import Foundation
import SwiftUI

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
    case focusMirrorCard = "focus_mirror_card"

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
        case .focusMirrorCard:
            return KeyBinding(key: .character("l"), command: true, option: true)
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

