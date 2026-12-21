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

/// Semantic workflow categories used to organize Settings → Shortcuts as an interactive manual.
enum ShortcutCategory: String, CaseIterable, Identifiable, Hashable {
    case navigation
    case editing
    case proofread
    case view
    case canvas
    case system

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .navigation: return "arrow.left.arrow.right"
        case .editing: return "tag"
        case .proofread: return "checkmark.shield"
        case .view: return "sidebar.squares.left"
        case .canvas: return "hand.draw"
        case .system: return "doc.text.magnifyingglass"
        }
    }

    func localizedTitle(for language: AppLanguage) -> String {
        L10n.t("shortcut.cat.\(rawValue)", language: language)
    }

    func localizedChipTitle(for language: AppLanguage) -> String {
        L10n.t("shortcut.chip.\(rawValue)", language: language)
    }
}

enum ShortcutContextBadge: String, Hashable {
    case canvasFocus = "canvas_focus"
    case editorOnly = "editor_only"
    case proofreadMode = "proofread_mode"
    case focusMode = "focus_mode"
    case anchorPick = "anchor_pick"
    case builtIn = "built_in"

    func localizedTitle(for language: AppLanguage) -> String {
        L10n.t("shortcut.badge.\(rawValue)", language: language)
    }

    var isProofreadAccent: Bool {
        self == .proofreadMode || self == .focusMode
    }
}

enum ShortcutActionID: String, Codable, CaseIterable, Identifiable {
    // Navigation & Pages
    case labelPrev = "label_prev"
    case labelNext = "label_next"
    case labelNextCross = "label_next_cross"
    case labelPrevCross = "label_prev_cross"
    case picPrevArrow = "pic_prev_arrow"
    case picNextArrow = "pic_next_arrow"
    case picPrevCanvas = "pic_prev_q"
    case picNextCanvas = "pic_next_w"

    // Label & Group Editing
    case modeToggle = "mode_toggle"
    case labelMarkToggle = "label_mark_toggle"
    case labelIndexPrev = "label_index_prev"
    case labelIndexNext = "label_index_next"
    case labelGroupPrev = "label_group_prev"
    case labelGroupNext = "label_group_next"

    // Proofreading & Focus Mode
    case proofreadTogglePresentation = "proofread_toggle_presentation"
    case proofreadToggleDone = "proofread_toggle_done"
    case proofreadPrevDiff = "proofread_prev_diff"
    case proofreadNextDiff = "proofread_next_diff"
    case proofreadRevertRef = "proofread_revert_ref"
    case focusMirrorCard = "focus_mirror_card"

    // View & Workspace Panels
    case toggleLeftSidebar = "toggle_left_sidebar"
    case toggleRightPanel = "toggle_right_panel"
    case canvasZoom100 = "canvas_zoom_100"
    case canvasZoomFit = "canvas_zoom_fit"

    // Files & Export
    case exportCurrentPageLP = "export_current_page_lp"

    var id: String { rawValue }

    var title: String {
        localizedTitle(for: .zhHans)
    }

    func localizedTitle(for language: AppLanguage) -> String {
        L10n.t("shortcut.action.\(rawValue)", language: language)
    }

    func localizedDetail(for language: AppLanguage) -> String {
        L10n.t("shortcut.detail.\(rawValue)", language: language)
    }

    var category: ShortcutCategory {
        switch self {
        case .labelPrev, .labelNext, .labelNextCross, .labelPrevCross,
             .picPrevArrow, .picNextArrow, .picPrevCanvas, .picNextCanvas:
            return .navigation
        case .modeToggle, .labelMarkToggle,
             .labelIndexPrev, .labelIndexNext, .labelGroupPrev, .labelGroupNext:
            return .editing
        case .proofreadTogglePresentation, .proofreadToggleDone,
             .proofreadPrevDiff, .proofreadNextDiff, .proofreadRevertRef, .focusMirrorCard:
            return .proofread
        case .toggleLeftSidebar, .toggleRightPanel, .canvasZoom100, .canvasZoomFit:
            return .view
        case .exportCurrentPageLP:
            return .system
        }
    }

    var contextBadge: ShortcutContextBadge? {
        switch self {
        case .picPrevCanvas, .picNextCanvas:
            return .canvasFocus
        case .proofreadTogglePresentation, .proofreadToggleDone,
             .proofreadPrevDiff, .proofreadNextDiff, .proofreadRevertRef:
            return .proofreadMode
        case .focusMirrorCard:
            return .focusMode
        default:
            return nil
        }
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
        case .proofreadTogglePresentation:
            return KeyBinding(key: .character("f"), command: true, option: true)
        case .proofreadToggleDone:
            return KeyBinding(key: .returnKey, command: true, option: true)
        case .proofreadPrevDiff:
            return KeyBinding(key: .upArrow, command: true, option: true)
        case .proofreadNextDiff:
            return KeyBinding(key: .downArrow, command: true, option: true)
        case .proofreadRevertRef:
            return KeyBinding(key: .character("r"), option: true, control: true)
        case .focusMirrorCard:
            return KeyBinding(key: .character("l"), command: true, option: true)
        case .toggleLeftSidebar:
            return KeyBinding(key: .character("s"), command: true, control: true)
        case .toggleRightPanel:
            return KeyBinding(key: .character("s"), command: true, option: true)
        case .canvasZoom100:
            return KeyBinding(key: .character("0"), command: true)
        case .canvasZoomFit:
            return KeyBinding(key: .character("9"), command: true)
        case .picPrevCanvas:
            return KeyBinding(key: .character("q"))
        case .picNextCanvas:
            return KeyBinding(key: .character("w"))
        }
    }
}

/// Built-in keyboard shortcut, gesture, or mouse interaction documented in Settings → Shortcuts.
struct BuiltInShortcutSpec: Identifiable, Equatable {
    let id: String
    let category: ShortcutCategory
    let titleKey: String
    let detailKey: String
    let keysKey: String
    let badge: ShortcutContextBadge?

    func localizedTitle(for language: AppLanguage) -> String {
        L10n.t(titleKey, language: language)
    }

    func localizedDetail(for language: AppLanguage) -> String {
        L10n.t(detailKey, language: language)
    }

    func localizedKeys(for language: AppLanguage) -> String {
        L10n.t(keysKey, language: language)
    }
}

enum ShortcutGuideEntry: Identifiable, Equatable {
    case customizable(ShortcutActionID)
    case builtIn(BuiltInShortcutSpec)

    var id: String {
        switch self {
        case .customizable(let action): return "custom.\(action.rawValue)"
        case .builtIn(let spec): return "builtin.\(spec.id)"
        }
    }

    var category: ShortcutCategory {
        switch self {
        case .customizable(let action): return action.category
        case .builtIn(let spec): return spec.category
        }
    }

    var badge: ShortcutContextBadge? {
        switch self {
        case .customizable(let action): return action.contextBadge
        case .builtIn(let spec): return spec.badge
        }
    }

    func localizedTitle(for language: AppLanguage) -> String {
        switch self {
        case .customizable(let action): return action.localizedTitle(for: language)
        case .builtIn(let spec): return spec.localizedTitle(for: language)
        }
    }

    func localizedDetail(for language: AppLanguage) -> String {
        switch self {
        case .customizable(let action): return action.localizedDetail(for: language)
        case .builtIn(let spec): return spec.localizedDetail(for: language)
        }
    }

    func displayKeys(
        using bindings: [ShortcutActionID: KeyBinding],
        language: AppLanguage
    ) -> String {
        switch self {
        case .customizable(let action):
            return (bindings[action] ?? action.defaultBinding).displayString
        case .builtIn(let spec):
            return spec.localizedKeys(for: language)
        }
    }
}

struct ShortcutGuideSection: Identifiable, Equatable {
    let category: ShortcutCategory
    let entries: [ShortcutGuideEntry]

    var id: ShortcutCategory { category }
}

/// Complete catalog driving Settings → Shortcuts as both customizer and built-in manual.
enum ShortcutGuideCatalog {
    static let builtInItems: [BuiltInShortcutSpec] = [
        // Editing
        BuiltInShortcutSpec(
            id: "cmd_digit_group",
            category: .editing,
            titleKey: "shortcut.builtin.cmd_digit_group.title",
            detailKey: "shortcut.builtin.cmd_digit_group.detail",
            keysKey: "shortcut.builtin.cmd_digit_group.keys",
            badge: nil
        ),
        BuiltInShortcutSpec(
            id: "canvas_digit_group",
            category: .editing,
            titleKey: "settings.shortcut.digit_switch",
            detailKey: "shortcut.builtin.canvas_digit_group.detail",
            keysKey: "settings.shortcut.digit_badge",
            badge: .canvasFocus
        ),
        BuiltInShortcutSpec(
            id: "editor_font_zoom",
            category: .editing,
            titleKey: "shortcut.builtin.editor_font_zoom.title",
            detailKey: "shortcut.builtin.editor_font_zoom.detail",
            keysKey: "shortcut.builtin.editor_font_zoom.keys",
            badge: .editorOnly
        ),
        BuiltInShortcutSpec(
            id: "editor_ligature_quick",
            category: .editing,
            titleKey: "shortcut.builtin.editor_ligature_quick.title",
            detailKey: "shortcut.builtin.editor_ligature_quick.detail",
            keysKey: "shortcut.builtin.editor_ligature_quick.keys",
            badge: .editorOnly
        ),

        // Proofreading & Focus
        BuiltInShortcutSpec(
            id: "focus_raw_preview",
            category: .proofread,
            titleKey: "shortcut.builtin.focus_raw_preview.title",
            detailKey: "shortcut.builtin.focus_raw_preview.detail",
            keysKey: "shortcut.help.proofread.raw_preview_key",
            badge: .focusMode
        ),
        BuiltInShortcutSpec(
            id: "focus_drag_card",
            category: .proofread,
            titleKey: "shortcut.builtin.focus_drag_card.title",
            detailKey: "shortcut.builtin.focus_drag_card.detail",
            keysKey: "shortcut.builtin.focus_drag_card.keys",
            badge: .focusMode
        ),

        // View & Panels
        BuiltInShortcutSpec(
            id: "cancel_anchor_pick",
            category: .view,
            titleKey: "shortcut.builtin.cancel_anchor_pick.title",
            detailKey: "shortcut.builtin.cancel_anchor_pick.detail",
            keysKey: "shortcut.builtin.cancel_anchor_pick.keys",
            badge: .anchorPick
        ),

        // Canvas Mouse & Trackpad
        BuiltInShortcutSpec(
            id: "canvas_add_label",
            category: .canvas,
            titleKey: "shortcut.builtin.canvas_add_label.title",
            detailKey: "shortcut.builtin.canvas_add_label.detail",
            keysKey: "shortcut.builtin.canvas_add_label.keys",
            badge: nil
        ),
        BuiltInShortcutSpec(
            id: "canvas_delete_context",
            category: .canvas,
            titleKey: "shortcut.builtin.canvas_delete_context.title",
            detailKey: "shortcut.builtin.canvas_delete_context.detail",
            keysKey: "shortcut.builtin.canvas_delete_context.keys",
            badge: nil
        ),
        BuiltInShortcutSpec(
            id: "canvas_drag_pin",
            category: .canvas,
            titleKey: "shortcut.builtin.canvas_drag_pin.title",
            detailKey: "shortcut.builtin.canvas_drag_pin.detail",
            keysKey: "shortcut.builtin.canvas_drag_pin.keys",
            badge: nil
        ),
        BuiltInShortcutSpec(
            id: "canvas_pan",
            category: .canvas,
            titleKey: "shortcut.builtin.canvas_pan.title",
            detailKey: "shortcut.builtin.canvas_pan.detail",
            keysKey: "shortcut.builtin.canvas_pan.keys",
            badge: nil
        ),
        BuiltInShortcutSpec(
            id: "canvas_zoom",
            category: .canvas,
            titleKey: "shortcut.builtin.canvas_zoom.title",
            detailKey: "shortcut.builtin.canvas_zoom.detail",
            keysKey: "shortcut.builtin.canvas_zoom.keys",
            badge: nil
        ),
        BuiltInShortcutSpec(
            id: "canvas_hover_preview",
            category: .canvas,
            titleKey: "shortcut.builtin.canvas_hover_preview.title",
            detailKey: "shortcut.builtin.canvas_hover_preview.detail",
            keysKey: "shortcut.builtin.canvas_hover_preview.keys",
            badge: nil
        ),

        // System: Files, Search & Undo
        BuiltInShortcutSpec(
            id: "sys_find_replace",
            category: .system,
            titleKey: "shortcut.builtin.sys_find_replace.title",
            detailKey: "shortcut.builtin.sys_find_replace.detail",
            keysKey: "shortcut.builtin.sys_find_replace.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_find_next_prev",
            category: .system,
            titleKey: "shortcut.builtin.sys_find_next_prev.title",
            detailKey: "shortcut.builtin.sys_find_next_prev.detail",
            keysKey: "shortcut.builtin.sys_find_next_prev.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_undo_redo",
            category: .system,
            titleKey: "shortcut.builtin.sys_undo_redo.title",
            detailKey: "shortcut.builtin.sys_undo_redo.detail",
            keysKey: "shortcut.builtin.sys_undo_redo.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_new_open",
            category: .system,
            titleKey: "shortcut.builtin.sys_new_open.title",
            detailKey: "shortcut.builtin.sys_new_open.detail",
            keysKey: "shortcut.builtin.sys_new_open.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_open_multi",
            category: .system,
            titleKey: "shortcut.builtin.sys_open_multi.title",
            detailKey: "shortcut.builtin.sys_open_multi.detail",
            keysKey: "shortcut.builtin.sys_open_multi.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_save",
            category: .system,
            titleKey: "shortcut.builtin.sys_save.title",
            detailKey: "shortcut.builtin.sys_save.detail",
            keysKey: "shortcut.builtin.sys_save.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_export_lp",
            category: .system,
            titleKey: "shortcut.builtin.sys_export_lp.title",
            detailKey: "shortcut.builtin.sys_export_lp.detail",
            keysKey: "shortcut.builtin.sys_export_lp.keys",
            badge: .builtIn
        ),
        BuiltInShortcutSpec(
            id: "sys_settings",
            category: .system,
            titleKey: "shortcut.builtin.sys_settings.title",
            detailKey: "shortcut.builtin.sys_settings.detail",
            keysKey: "shortcut.builtin.sys_settings.keys",
            badge: .builtIn
        ),
    ]

    static func sections(
        bindings: [ShortcutActionID: KeyBinding],
        language: AppLanguage,
        selectedCategory: ShortcutCategory? = nil,
        searchQuery: String = ""
    ) -> [ShortcutGuideSection] {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let categoriesToShow: [ShortcutCategory] = selectedCategory.map { [$0] } ?? ShortcutCategory.allCases

        var result: [ShortcutGuideSection] = []
        for cat in categoriesToShow {
            var entries: [ShortcutGuideEntry] = ShortcutActionID.allCases
                .filter { $0.category == cat }
                .map { .customizable($0) }
            entries.append(
                contentsOf: builtInItems
                    .filter { $0.category == cat }
                    .map { .builtIn($0) }
            )

            if !trimmedQuery.isEmpty {
                let catTitle = cat.localizedTitle(for: language).lowercased()
                let catChip = cat.localizedChipTitle(for: language).lowercased()
                let categoryMatches = catTitle.contains(trimmedQuery) || catChip.contains(trimmedQuery)
                if !categoryMatches {
                    entries = entries.filter { entry in
                        let title = entry.localizedTitle(for: language).lowercased()
                        let detail = entry.localizedDetail(for: language).lowercased()
                        let keys = entry.displayKeys(using: bindings, language: language).lowercased()
                        let badge = entry.badge?.localizedTitle(for: language).lowercased() ?? ""
                        return title.contains(trimmedQuery)
                            || detail.contains(trimmedQuery)
                            || keys.contains(trimmedQuery)
                            || badge.contains(trimmedQuery)
                    }
                }
            }

            if !entries.isEmpty {
                result.append(ShortcutGuideSection(category: cat, entries: entries))
            }
        }
        return result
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

    /// `⌘1`–`⌘8` are reserved by `AppDelegate` for instant group switching even while typing.
    /// (`⌘9` is reserved for Zoom-to-Fit when `< 9` groups exist and is owned by `.canvasZoomFit`.)
    var isReservedQuickGroupCommandDigit: Bool {
        guard command && !shift && !option && !control,
              case .character(let ch) = key,
              ch.count == 1 else {
            return false
        }
        return ("1"..."8").contains(ch)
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
        (KeyBinding(key: .character("n"), command: true), "shortcut.reserved.new"),
        (KeyBinding(key: .character("o"), command: true), "shortcut.reserved.open"),
        (KeyBinding(key: .character("o"), command: true, shift: true), "shortcut.reserved.open_multi"),
        (KeyBinding(key: .character("s"), command: true), "shortcut.reserved.save"),
        (KeyBinding(key: .character("s"), command: true, shift: true), "shortcut.reserved.save_as"),
        (KeyBinding(key: .character("e"), command: true), "shortcut.reserved.export_lp"),
        (KeyBinding(key: .character("f"), command: true), "shortcut.reserved.find_replace"),
        (KeyBinding(key: .character("g"), command: true), "shortcut.reserved.find_next"),
        (KeyBinding(key: .character("g"), command: true, shift: true), "shortcut.reserved.find_prev"),
        (KeyBinding(key: .character("z"), command: true), "shortcut.reserved.undo"),
        (KeyBinding(key: .character("z"), command: true, shift: true), "shortcut.reserved.redo"),
        (KeyBinding(key: .character(","), command: true), "shortcut.reserved.settings"),
        (KeyBinding(key: .character("q"), command: true), "shortcut.reserved.quit"),
        (KeyBinding(key: .character("w"), command: true), "shortcut.reserved.close"),
    ]

    static func detectConflicts(
        in bindings: [ShortcutActionID: KeyBinding],
        language: AppLanguage = .zhHans
    ) -> [String] {
        var conflicts: [String] = []
        let allActions = ShortcutActionID.allCases
        let modeBinding = bindings[.modeToggle] ?? ShortcutActionID.modeToggle.defaultBinding
        let usesModeFallback = !modeBinding.isSafeForGlobalMenu

        for i in allActions.indices {
            let leftAction = allActions[i]
            let leftBinding = bindings[leftAction] ?? leftAction.defaultBinding
            let leftTitle = leftAction.localizedTitle(for: language)

            // Enforce safe modifiers on menu-bound global actions so text input is never hijacked
            if leftAction.requiresGlobalMenuModifier && !leftBinding.isSafeForGlobalMenu {
                conflicts.append(
                    String(
                        format: L10n.t("shortcut.conflict.unsafe_global_fmt", language: language),
                        leftTitle
                    )
                )
            }

            // Check bare digit conflict with built-in digit group switcher (1-9 / 0xx)
            if leftBinding.isBareDigit {
                conflicts.append(
                    String(
                        format: L10n.t("shortcut.conflict.bare_digit_fmt", language: language),
                        leftTitle
                    )
                )
            }

            // Check ⌘1-8 conflict with built-in quick category switching
            if leftBinding.isReservedQuickGroupCommandDigit {
                conflicts.append(
                    String(
                        format: L10n.t("shortcut.conflict.cmd_digit_fmt", language: language),
                        leftTitle,
                        leftBinding.displayString
                    )
                )
            }

            // Check fallback ⇧⌘M reservation when modeToggle uses a non-menu shortcut (e.g. bare Tab)
            if usesModeFallback,
               leftAction != .modeToggle,
               leftBinding == ShortcutActionID.modeToggleFallbackBinding {
                conflicts.append(
                    String(
                        format: L10n.t("shortcut.conflict.mode_fallback_fmt", language: language),
                        leftTitle
                    )
                )
            }

            // Check reserved system / menu shortcuts
            for (reserved, titleKey) in reservedSystemShortcuts where leftBinding == reserved {
                let reservedTitle = L10n.t(titleKey, language: language)
                conflicts.append(
                    String(
                        format: L10n.t("shortcut.conflict.system_fmt", language: language),
                        leftTitle,
                        reservedTitle
                    )
                )
            }

            // Check pairwise action conflicts
            for j in (i + 1)..<allActions.count {
                let rightAction = allActions[j]
                guard leftAction.scope.overlaps(with: rightAction.scope) else { continue }
                let rightBinding = bindings[rightAction] ?? rightAction.defaultBinding
                if leftBinding == rightBinding {
                    let rightTitle = rightAction.localizedTitle(for: language)
                    conflicts.append(
                        String(
                            format: L10n.t("shortcut.conflict.duplicate_fmt", language: language),
                            leftTitle,
                            rightTitle,
                            leftBinding.displayString
                        )
                    )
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
