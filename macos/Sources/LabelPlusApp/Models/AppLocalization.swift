import AppKit
import Foundation

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统 / System"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .english: return "English"
        }
    }

    /// Effective concrete language resolved when `.system` is selected.
    var resolved: AppLanguage {
        guard self == .system else { return self }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh-hans"
        if preferred.hasPrefix("zh-hant") || preferred.hasPrefix("zh-tw") || preferred.hasPrefix("zh-hk") || preferred.hasPrefix("zh-mo") {
            return .zhHant
        }
        if preferred.hasPrefix("zh") {
            return .zhHans
        }
        return .english
    }

    /// Persists macOS `AppleLanguages` preference so system menus and panels align after restart.
    func applyToAppleLanguages(userDefaults: UserDefaults = .standard) {
        switch self {
        case .system:
            userDefaults.removeObject(forKey: "AppleLanguages")
        case .zhHans:
            userDefaults.set(["zh-Hans"], forKey: "AppleLanguages")
        case .zhHant:
            userDefaults.set(["zh-Hant"], forKey: "AppleLanguages")
        case .english:
            userDefaults.set(["en"], forKey: "AppleLanguages")
        }
    }
}

/// Bidirectional tri-lingual localizer for standard AppKit system menus (`File` ↔ `文件` ↔ `檔案`, etc.)
/// so switching language in Settings updates the live menu bar in every direction without getting stuck.
enum AppMenuLocalizer {
    struct Entry {
        let en: String
        let zhHans: String
        let zhHant: String
        let extraAliases: [String]

        init(_ en: String, _ zhHans: String, _ zhHant: String, aliases: [String] = []) {
            self.en = en
            self.zhHans = zhHans
            self.zhHant = zhHant
            self.extraAliases = aliases
        }

        func title(for language: AppLanguage) -> String {
            switch language.resolved {
            case .english: return en
            case .zhHant: return zhHant
            case .zhHans, .system: return zhHans
            }
        }
    }

    private static let entries: [Entry] = [
        // Top-level menus
        Entry("LabelPlus", "LabelPlus", "LabelPlus", aliases: ["LabelPlusApp"]),
        Entry("File", "文件", "檔案"),
        Entry("Edit", "编辑", "編輯"),
        Entry("View", "显示", "顯示"),
        Entry("Window", "窗口", "視窗"),
        Entry("Help", "帮助", "輔助說明"),

        // App menu
        Entry("About LabelPlus", "关于 LabelPlus", "關於 LabelPlus", aliases: ["About LabelPlusApp"]),
        Entry("Settings…", "设置…", "設定…", aliases: ["Preferences…", "偏好设置…", "偏好設定…"]),
        Entry("Services", "服务", "服務"),
        Entry("Hide LabelPlus", "隐藏 LabelPlus", "隱藏 LabelPlus", aliases: ["Hide LabelPlusApp"]),
        Entry("Hide Others", "隐藏其他", "隱藏其他"),
        Entry("Show All", "全部显示", "顯示全部"),
        Entry("Quit LabelPlus", "退出 LabelPlus", "結束 LabelPlus", aliases: ["Quit LabelPlusApp"]),

        // File menu
        Entry("Close Window", "关闭窗口", "關閉視窗", aliases: ["Close"]),
        Entry("Close All", "全部关闭", "全部關閉"),
        Entry("Revert to Saved", "复原到已存储版本", "回復到已儲存版本"),
        Entry("Page Setup…", "页面设置…", "頁面設定…"),
        Entry("Print…", "打印…", "列印…"),

        // Edit menu (system items)
        Entry("Undo", "撤销", "還原"),
        Entry("Redo", "重做", "重做"),
        Entry("Cut", "剪切", "剪下"),
        Entry("Copy", "复制", "拷貝"),
        Entry("Paste", "粘贴", "貼上"),
        Entry("Paste and Match Style", "粘贴并匹配样式", "貼上並符合樣式"),
        Entry("Delete", "删除", "刪除"),
        Entry("Select All", "全选", "全選"),
        Entry("Find", "查找", "尋找"),
        Entry("Find…", "查找…", "尋找…"),
        Entry("Find and Replace…", "查找和替换…", "尋找與取代…"),
        Entry("Find Next", "查找下一个", "尋找下一個"),
        Entry("Find Previous", "查找上一个", "尋找上一個"),
        Entry("Use Selection for Find", "使用所选内容查找", "使用所選範圍尋找"),
        Entry("Jump to Selection", "跳到所选内容", "跳至所選範圍"),
        Entry("Spelling and Grammar", "拼写和语法", "拼字與文法"),
        Entry("Show Spelling and Grammar", "显示拼写和语法", "顯示拼字與文法"),
        Entry("Check Document Now", "立即检查文稿", "立即檢查文件"),
        Entry("Check Spelling While Typing", "键入时检查拼写", "輸入時檢查拼字"),
        Entry("Check Grammar With Spelling", "检查拼写和语法", "檢查拼字與文法"),
        Entry("Correct Spelling Automatically", "自动纠正拼写", "自動更正拼字"),
        Entry("Substitutions", "替换", "替代"),
        Entry("Show Substitutions", "显示替换", "顯示替代"),
        Entry("Smart Copy/Paste", "智能拷贝/粘贴", "智慧型拷貝／貼上"),
        Entry("Smart Quotes", "智能引号", "智慧型引號"),
        Entry("Smart Dashes", "智能破折号", "智慧型破折號"),
        Entry("Smart Links", "智能链接", "智慧型連結"),
        Entry("Data Detectors", "数据检测器", "資料偵測器"),
        Entry("Text Replacement", "文本替换", "文字替代"),
        Entry("Transformations", "转换", "轉換"),
        Entry("Make Upper Case", "变为大写", "轉換成大寫"),
        Entry("Make Lower Case", "变为小写", "轉換成小寫"),
        Entry("Capitalize", "首字母大写", "首字大寫"),
        Entry("Speech", "语音", "語音"),
        Entry("Start Speaking", "开始朗读", "開始朗讀"),
        Entry("Stop Speaking", "停止朗读", "停止朗讀"),
        Entry("Start Dictation…", "开始听写…", "開始聽寫…"),
        Entry("AutoFill", "自动填充", "自動填寫"),
        Entry("Writing Tools", "写作工具", "書寫工具"),
        Entry("Emoji & Symbols", "表情与符号", "表情符號與符號"),

        // View menu
        Entry("Show Toolbar", "显示工具栏", "顯示工具列"),
        Entry("Hide Toolbar", "隐藏工具栏", "隱藏工具列"),
        Entry("Customize Toolbar…", "自定工具栏…", "自訂工具列…"),
        Entry("Show Sidebar", "显示边栏", "顯示側邊欄"),
        Entry("Hide Sidebar", "隐藏边栏", "隱藏側邊欄"),
        Entry("Show Tab Bar", "显示标签页栏", "顯示標籤頁列"),
        Entry("Hide Tab Bar", "隐藏标签页栏", "隱藏標籤頁列"),
        Entry("Show All Tabs", "显示所有标签页", "顯示所有標籤頁"),
        Entry("Enter Full Screen", "进入全屏幕", "進入全螢幕"),
        Entry("Exit Full Screen", "退出全屏幕", "結束全螢幕"),

        // Window menu
        Entry("Minimize", "最小化", "縮到最小"),
        Entry("Zoom", "缩放", "縮放"),
        Entry("Fill", "填充", "填滿"),
        Entry("Center", "居中", "置中"),
        Entry("Move & Resize", "移动与调整大小", "移動與調整大小"),
        Entry("Full Screen Tile", "全屏平铺", "全螢幕並排"),
        Entry("Move Window to Left Side of Screen", "将窗口移到屏幕左侧", "將視窗移至螢幕左側"),
        Entry("Move Window to Right Side of Screen", "将窗口移到屏幕右侧", "將視窗移至螢幕右側"),
        Entry("Tile Window to Left Side of Screen", "将窗口拼贴到屏幕左侧", "將視窗並排至螢幕左側"),
        Entry("Tile Window to Right Side of Screen", "将窗口拼贴到屏幕右侧", "將視窗並排至螢幕右側"),
        Entry("Replace Tiled Window", "替换平铺窗口", "取代並排視窗"),
        Entry("Remove Window from Set", "从组合中移除窗口", "從組合中移除視窗"),
        Entry("Cycle Through Windows", "循环切换窗口", "循環切換視窗"),
        Entry("Show Progress Window", "显示进度窗口", "顯示進度視窗"),
        Entry("Bring All to Front", "前置全部窗口", "將此程式所有視窗移至最前"),

        // Help menu
        Entry("LabelPlus Help", "LabelPlus 帮助", "LabelPlus 輔助說明", aliases: ["LabelPlusApp Help"]),
    ]

    private static let lookup: [String: Entry] = {
        var map: [String: Entry] = [:]
        for entry in entries {
            map[entry.en] = entry
            map[entry.zhHans] = entry
            map[entry.zhHant] = entry
            for alias in entry.extraAliases {
                map[alias] = entry
            }
        }
        return map
    }()

    static func localizedTitle(for currentTitle: String, language: AppLanguage) -> String? {
        if let entry = lookup[currentTitle] {
            return entry.title(for: language)
        }
        let resolved = language.resolved
        if currentTitle.hasPrefix("About ") {
            return Entry("About LabelPlus", "关于 LabelPlus", "關於 LabelPlus").title(for: resolved)
        }
        if currentTitle.hasPrefix("Hide ") && currentTitle != "Hide Others" {
            return Entry("Hide LabelPlus", "隐藏 LabelPlus", "隱藏 LabelPlus").title(for: resolved)
        }
        if currentTitle.hasPrefix("Quit ") {
            return Entry("Quit LabelPlus", "退出 LabelPlus", "結束 LabelPlus").title(for: resolved)
        }
        if currentTitle.hasSuffix(" Help") {
            return Entry("LabelPlus Help", "LabelPlus 帮助", "LabelPlus 輔助說明").title(for: resolved)
        }
        return nil
    }

    /// Known AppKit system top-level menus and built-in submenus whose child items are
    /// system-provided (never user-supplied filenames, category names, or SwiftUI custom menus).
    private static let systemSubmenuTitles: Set<String> = {
        let canonical = [
            "LabelPlus", "LabelPlusApp",
            "File", "Edit", "View", "Window", "Help",
            "Services", "Find", "Spelling and Grammar", "Substitutions",
            "Transformations", "Speech", "Move & Resize",
        ]
        var all = Set<String>()
        for key in canonical {
            all.insert(key)
            if let entry = lookup[key] {
                all.insert(entry.en)
                all.insert(entry.zhHans)
                all.insert(entry.zhHant)
                for alias in entry.extraAliases {
                    all.insert(alias)
                }
            }
        }
        return all
    }()

    /// Returns `true` only if `menu` is `mainMenu` itself or a direct/nested submenu inside `mainMenu`,
    /// ensuring context menus (which may contain user category names like "Close" / "Zoom" / "Center")
    /// are never modified.
    @MainActor
    static func isMenuOwnedByMainMenu(_ menu: NSMenu, mainMenu: NSMenu?) -> Bool {
        guard let mainMenu else { return false }
        var current: NSMenu? = menu
        while let candidate = current {
            if candidate === mainMenu {
                return true
            }
            current = candidate.supermenu
        }
        return false
    }

    /// Localizes only built-in AppKit system menus inside `mainMenu`, skipping custom SwiftUI menus
    /// (`Export`, `Tools`) and dynamic user-content submenus (`Open Recent`, category pickers, etc.).
    @MainActor
    static func localizeMainMenu(_ mainMenu: NSMenu, language: AppLanguage) {
        for topItem in mainMenu.items {
            guard isSystemSubmenuTitle(topItem.title)
                    || topItem.submenu.map({ isSystemSubmenuTitle($0.title) }) == true else {
                continue
            }
            localizeMenuItem(topItem, language: language)
        }
    }

    private static func isSystemSubmenuTitle(_ title: String) -> Bool {
        systemSubmenuTitles.contains(title)
    }

    @MainActor
    static func localizeMenuItem(_ item: NSMenuItem, language: AppLanguage) {
        let originalTitle = item.title
        let originalSubmenuTitle = item.submenu?.title
        let mayRecurseIntoSubmenu = isSystemSubmenuTitle(originalTitle)
            || originalSubmenuTitle.map(isSystemSubmenuTitle) == true

        if let mapped = localizedTitle(for: originalTitle, language: language), mapped != item.title {
            item.title = mapped
        }
        if let submenu = item.submenu {
            if let mapped = localizedTitle(for: submenu.title, language: language), mapped != submenu.title {
                submenu.title = mapped
            }
            guard mayRecurseIntoSubmenu else {
                return
            }
            for subItem in submenu.items {
                localizeMenuItem(subItem, language: language)
            }
        }
    }
}

/// Lightweight live localization dictionary supporting instant switching across 简体中文 / 繁體中文 / English.
enum L10n {
    static func t(_ key: String, language: AppLanguage) -> String {
        let lang = language.resolved
        if let table = tables[lang], let value = table[key] {
            return value
        }
        return tables[.zhHans]?[key] ?? key
    }

    static func f(_ key: String, language: AppLanguage, _ args: CVarArg...) -> String {
        let template = t(key, language: language)
        return String(format: template, arguments: args)
    }

    /// Exposed for unit tests to verify 100% key parity across zh-Hans, zh-Hant, and English.
    static func allKeys(for language: AppLanguage) -> Set<String> {
        Set(tables[language]?.keys ?? [:].keys)
    }

    static func formatParen(_ base: String, detail: String, language: AppLanguage) -> String {
        switch language.resolved {
        case .english:
            return "\(base) (\(detail))"
        case .zhHans, .zhHant, .system:
            return "\(base)（\(detail)）"
        }
    }

    static func localizeCommandDescription(_ raw: String, language: AppLanguage) -> String {
        let prefixMap: [(String, String)] = [
            ("Add Category ", "cmd.add_category"),
            ("Update Category ", "cmd.update_category"),
            ("Remove Category ", "cmd.remove_category"),
            ("Add Page ", "cmd.add_page"),
            ("Rename Page ", "cmd.rename_page"),
            ("Remove Page ", "cmd.remove_page"),
        ]
        for (prefix, key) in prefixMap {
            if raw.hasPrefix(prefix) {
                let tail = String(raw.dropFirst(prefix.count))
                return "\(t(key, language: language)) \(tail)"
            }
        }
        switch raw {
        case "Edit Comment": return t("cmd.edit_comment", language: language)
        case "Move Page": return t("cmd.move_page", language: language)
        case "Add Label": return t("cmd.add_label", language: language)
        case "Remove Label": return t("cmd.remove_label", language: language)
        case "Move Label": return t("cmd.move_label", language: language)
        case "Edit Translation": return t("cmd.edit_translation", language: language)
        case "Edit Proofread": return t("cmd.edit_proofread", language: language)
        case "Change Label Category": return t("cmd.change_label_category", language: language)
        case "Reorder Label": return t("cmd.reorder_label", language: language)
        case "Batch Edit Translations": return t("cmd.batch_edit_translations", language: language)
        case "格式批量更正": return t("cmd.format_batch_fix", language: language)
        case "查找并全部替换": return t("cmd.replace_all", language: language)
        case "管理项目图片": return t("cmd.sync_pages", language: language)
        case "匹配图片文件名": return t("cmd.remap_pages", language: language)
        case "恢复缺失页面": return t("cmd.restore_missing_page", language: language)
        case "繁体转简体": return t("cmd.convert_to_simplified", language: language)
        case "简体转繁体": return t("cmd.convert_to_traditional", language: language)
        default: return raw
        }
    }

    private static let tables: [AppLanguage: [String: String]] = [
        .zhHans: zhHansTable,
        .zhHant: zhHantTable,
        .english: englishTable,
    ]
}
