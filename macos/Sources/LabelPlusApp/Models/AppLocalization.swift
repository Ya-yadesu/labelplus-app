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
        .zhHans: [
            // File menu
            "menu.new": "新建翻译…",
            "menu.open": "打开翻译…",
            "menu.open_multiple": "打开多个翻译文件…",
            "menu.recent": "打开最近的翻译",
            "menu.recent.empty": "（无最近记录）",
            "menu.recent.clear": "清空最近记录",
            "menu.choose_images": "选择图片文件夹…",
            "menu.save": "保存",
            "menu.save_as": "另存为…",
            "menu.recover_backup": "从备份中恢复…",
            "menu.check_update": "检查更新…",

            // Edit menu
            "menu.edit.undo": "撤销",
            "menu.edit.redo": "重做",
            "menu.edit.find_replace": "查找与替换…",
            "menu.edit.project_pics": "管理项目图片…",
            "menu.edit.add_external_pics": "添加外部图片…",
            "menu.edit.remap_pics": "匹配缺失图片文件名…",
            "menu.edit.comment": "编辑注释…",
            "menu.edit.toggle_mark": "标记 / 取消标记当前标号",
            "menu.edit.move_index_prev": "向前移动标号序号",
            "menu.edit.move_index_next": "向后移动标号序号",
            "menu.edit.cycle_group_prev": "向前切换标号分组",
            "menu.edit.cycle_group_next": "向后切换标号分组",
            "menu.edit.delete_label": "删除当前标号",
            "menu.edit.remove_page": "移除当前页面",

            // Export menu
            "menu.export": "导出",
            "menu.export.lp": "导出为 LP 文件 (.txt)…",
            "menu.export.retarget_proofread_lp": "更改配套校对稿路径 (.txt)…",
            "menu.export.lp_page": "导出当前页为 LP 文件 (.txt)…",
            "menu.export.meo": "导出为 MEO 文件 (.json)…",

            // Tools menu
            "menu.tools": "工具",
            "menu.tools.toggle_work_mode": "切换工作模式",
            "menu.tools.toggle_view_mode": "切换浏览模式",
            "menu.tools.cht2zh": "繁体转简体（全项目）",
            "menu.tools.zh2cht": "简体转繁体（全项目）",
            "menu.tools.format_check": "检查译文格式…",
            "menu.review.enter": "进入双文件审阅校对模式…",
            "menu.review.hide_ref": "隐藏原翻译稿（单栏编辑校对稿）",
            "menu.review.resume_dual": "恢复双文件校对对照",
            "menu.review.toggle_done": "标记 / 取消当前标号校对完成",
            "menu.review.confirm_next": "标记校对完成并跳至下一条未完成",
            "menu.review.prev_diff": "上一条差异标号",
            "menu.review.next_diff": "下一条差异标号",
            "menu.review.revert_ref": "还原当前标号为原翻译稿",
            "menu.review.exit": "退出双文件校对模式",
            "menu.tools.prev_label": "上一条标号",
            "menu.tools.next_label": "下一条标号",
            "menu.tools.next_label_cross": "跨页下一条标号",
            "menu.tools.prev_label_cross": "跨页上一条标号",
            "menu.tools.prev_pic": "上一张图片",
            "menu.tools.next_pic": "下一张图片",
            "menu.tools.stats_bar": "显示状态栏",

            // Settings tabs
            "tab.general": "通用",
            "tab.group": "分组",
            "tab.ligature": "转义",
            "tab.quick_input": "快捷输入",
            "tab.shortcut": "快捷键",
            "tab.export": "导出",
            "tab.mode": "模式",
            "tab.label": "Label",
            "tab.tool": "工具",

            // Settings: General
            "settings.general.sec_lang_update": "语言与更新",
            "settings.general.language": "界面语言",
            "settings.general.language_hint": "菜单与设置分页会立即切换，部分 macOS 系统原生按钮与文件面板在重启应用后生效。",
            "settings.general.auto_update": "启动时自动检查更新",
            "settings.general.check_update_now": "立即检查更新",
            "settings.general.checking_update": "正在检查…",
            "settings.general.sec_file": "文件、备份与保存",
            "settings.general.default_format": "新建翻译默认保存格式",
            "settings.general.auto_open_last": "启动时自动打开上一个翻译",
            "settings.general.auto_backup": "自动检查备份（每 3 分钟自动备份至 backup/ 目录）",
            "settings.general.check_format": "在保存时检查格式错误（多余空行 / 不规范省略号）",
            "settings.general.sec_editor": "编辑器与工作区",
            "settings.general.font_size": "翻译编辑框字号",
            "settings.general.reset": "重置",
            "settings.general.font_hint": "提示：在底部翻译编辑框中按住 ⌘ 并滚动滚轮，也可快速缩放字号。",
            "settings.general.show_stats_bar": "显示底部状态栏",
            "settings.general.ui_theme": "界面视觉主题",
            "settings.general.canvas_dim_enabled": "深色模式画布柔光遮罩",
            "settings.general.canvas_dim_opacity": "遮罩强度",
            "settings.general.canvas_dim_hint": "仅在系统深色模式下生效：在漫画图片上方叠加柔和中性灰遮罩以减轻白底刺眼，不影响标号与导出文件。",
            "theme.native_studio.name": "现代原生工作室",
            "theme.native_studio.desc": "通透轻材质与柔和胶囊控件，浅色/深色自然协调",
            "theme.darkroom_focus.name": "极简暗房专注",
            "theme.darkroom_focus.desc": "沉稳暗灰画布舞台与锐利描边，突出黑白漫画与标号",
            "theme.warm_paper.name": "柔和暖纸护眼",
            "theme.warm_paper.desc": "微暖纸面与舒展阅读留白，适合长时间译校",

            // Settings: Tool
            "settings.tool.sec_api": "繁简转换服务（菜单栏「工具 → 繁体转简体 / 简体转繁体」）",
            "settings.tool.api_picker": "繁简转换接口",
            "settings.tool.sec_baidu": "百度翻译自定义密钥（存储于 macOS 钥匙串 Keychain）",
            "settings.tool.save_keychain": "保存到钥匙串",
            "settings.tool.clear_keychain": "清除已存密钥",
            "settings.tool.configured": "已配置",

            // Modes
            "mode.work.label": "标号模式",
            "mode.work.input": "输入模式",
            "mode.view.index": "顺序浏览",
            "mode.view.group": "分组浏览",

            // Undo / Redo command descriptions
            "cmd.add_category": "新增分组",
            "cmd.update_category": "修改分组",
            "cmd.remove_category": "删除分组",
            "cmd.add_page": "新增页面",
            "cmd.rename_page": "重命名页面",
            "cmd.remove_page": "删除页面",
            "cmd.edit_comment": "编辑注释",
            "cmd.move_page": "移动页面",
            "cmd.add_label": "添加标号",
            "cmd.remove_label": "删除标号",
            "cmd.move_label": "移动标号",
            "cmd.edit_translation": "编辑翻译",
            "cmd.edit_proofread": "编辑校对",
            "cmd.change_label_category": "修改标号分组",
            "cmd.reorder_label": "调整标号序号",
            "cmd.batch_edit_translations": "批量编辑译文",
            "cmd.format_batch_fix": "格式批量更正",
            "cmd.replace_all": "查找并全部替换",
            "cmd.sync_pages": "管理项目图片",
            "cmd.remap_pages": "匹配图片文件名",
            "cmd.restore_missing_page": "恢复缺失页面",
            "cmd.convert_to_simplified": "繁体转简体",
            "cmd.convert_to_traditional": "简体转繁体",

            // Search & Replace
            "snr.find_placeholder": "查找译文内容…",
            "snr.replace_placeholder": "替换为…",
            "snr.find_next": "查找下一个",
            "snr.find_prev": "查找上一个",
            "snr.replace": "替换",
            "snr.replace_all": "全部替换",
            "snr.ignore_case": "忽略大小写",
            "snr.wrap_find": "循环查找",
            "snr.use_regex": "正则",
            "snr.no_match": "无匹配",

            // Stats bar
            "stats.dirty": "未保存改动",
            "stats.saved": "已保存",
            "stats.not_backed": "未进行过备份",
            "stats.proofread_no_backup": "校对工程不自动备份",
            "proofread.restore_label": "恢复已删除标号",
            "stats.last_backup": "上次备份于：",
            "stats.elapsed": "累计编辑时间：",
            "stats.char_count": "当前翻译字数：",

            // Dynamic enums
            "enum.save_format.lp": "LP 文本 (.txt)",
            "enum.save_format.meo": "喵版翻译文件 MEO (.json)",
            "enum.scale.default": "使用初始值（80%）",
            "enum.scale.full": "全尺寸（100%）",
            "enum.scale.fit": "适应窗口",
            "enum.scale.previous": "使用上一张图片的缩放",
            "enum.script_api.local": "系统本地离线转换（推荐）",
            "enum.script_api.fanhuaji": "繁化姬（Fanhuaji API）",
            "enum.script_api.baidu": "百度翻译 API",

            // Shortcut action titles
            "shortcut.action.mode_toggle": "切换工作模式",
            "shortcut.action.export_current_page_lp": "导出当前页为 LP 文件",
            "shortcut.action.label_mark_toggle": "标记 / 取消标记当前标号",
            "shortcut.action.label_prev": "上一条标号",
            "shortcut.action.label_next": "下一条标号",
            "shortcut.action.pic_prev_arrow": "上一张图片",
            "shortcut.action.pic_next_arrow": "下一张图片",
            "shortcut.action.label_next_cross": "下一条标号（跨图片）",
            "shortcut.action.label_prev_cross": "上一条标号（跨图片）",
            "shortcut.action.label_index_prev": "向前移动标号序号",
            "shortcut.action.label_index_next": "向后移动标号序号",
            "shortcut.action.label_group_prev": "向前切换标号分组",
            "shortcut.action.label_group_next": "向后切换标号分组",
            "shortcut.action.pic_prev_q": "上一张图片（画布单键）",
            "shortcut.action.pic_next_w": "下一张图片（画布单键）",

            // Common buttons
            "common.cancel": "取消",
            "common.ok": "确定",
            "common.done": "完成",
            "common.save": "保存",
            "common.restore_defaults": "恢复默认",
            "common.actions": "操作",

            // Settings: Group
            "settings.group.desc": "配置新建翻译时自动创建的预设分组，以及打开无颜色信息的 LP (.txt) 文件时的同名分组配色。",
            "settings.group.col_name": "分组名称",
            "settings.group.col_color": "分组颜色",
            "settings.group.col_create_on_new": "新建翻译时创建",
            "settings.group.empty": "没有预设分组，点击下方「添加分组」创建一个",
            "settings.group.placeholder": "请输入分组名",
            "settings.group.delete_help": "删除预设分组",
            "settings.group.sync_colors": "同步同名配色到当前文档",
            "settings.group.sync_colors_help": "按上方预设名称更新当前已打开文档中同名分组的显示颜色（不产生未保存修改）",
            "settings.group.add": "添加分组",
            "settings.group.default_new_name": "分组%d",
            "settings.group.warn_empty": "存在空白分组名称，空白项在新建翻译时将被跳过。",
            "settings.group.warn_invalid": "分组名称「%@」不可包含空格或竖线 '|'。",
            "settings.group.warn_duplicate": "存在重复的预设分组名称「%@」。",
            "settings.group.warn_none_selected": "未勾选任何「新建翻译时创建」的有效分组，新建翻译将回退使用默认分组（框内 / 框外）。",

            // Settings: Ligature
            "settings.ligature.desc": "例如：从 * 到 ※，在翻译编辑框中输入 \\* 会自动变成 ※（拼音组词未上屏时不会误触发）。",
            "settings.ligature.col_from": "从（触发词，无需含 \\）",
            "settings.ligature.col_to": "到（替换文本）",
            "settings.ligature.empty": "没有转义规则，点击下方「添加规则」创建一个",
            "settings.ligature.trigger_placeholder": "触发词",
            "settings.ligature.replacement_placeholder": "替换后文本",
            "settings.ligature.add": "添加规则",
            "settings.ligature.warn_dup_banner": "检测到重复触发词（%@）：相同触发词存在多条规则时，较前规则会被最后一条覆盖。",
            "settings.ligature.warn_shadow_banner": "检测到短前缀遮蔽（%@）：实时转义在短触发词输入完成时即刻替换，较长规则将无法通过顺序输入触发。",
            "settings.ligature.warn_dup_row": "触发词「\\%@」存在重复，仅最后一条规则生效",
            "settings.ligature.warn_shadow_row": "被「\\%@」前缀遮蔽，顺序输入「\\%@」时将提前触发前者",

            // Settings: Quick Input
            "settings.quick_input.desc": "编辑翻译时，右键点击底部翻译编辑框 →「快捷输入」即可插入下列常用符号或短语。",
            "settings.quick_input.empty": "没有快捷输入短语，点击下方「添加短语」创建一个",
            "settings.quick_input.placeholder": "常用符号或短语",
            "settings.quick_input.add": "添加短语",

            // Settings: Shortcuts
            "settings.shortcut.desc": "点击右侧快捷键按钮后直接按下新组合键即可修改；录制时按 Esc 取消，点击重置图标恢复单项默认。",
            "settings.shortcut.sec_global": "通用",
            "settings.shortcut.sec_canvas": "图片查看区（画布聚焦时生效）",
            "settings.shortcut.digit_switch": "切换分组（1-9，10+ 输入 0xx）",
            "settings.shortcut.digit_badge": "数字键 1-9 / 0xx",
            "settings.shortcut.mouse_ops": "添加 / 删除标号（鼠标交互）",
            "settings.shortcut.mouse_desc": "输入模式 ⌘+左键或双击添加 · 标号模式左键添加 / 右键删除",
            "settings.shortcut.conflict_header": "检测到快捷键冲突（未保存该次修改）：",
            "settings.shortcut.reset_all": "全部恢复默认",
            "settings.shortcut.recording_hint": "正在为「%@」录制快捷键…（按 Esc 取消）",
            "settings.shortcut.press_keys": "按下快捷键…",
            "settings.shortcut.reset_single_help": "恢复默认（%@）",

            // Settings: Export
            "settings.export.sec_template": "导出文件名预设模板",
            "settings.export.use_template": "导出翻译文件时使用预设命名模板",
            "settings.export.template_placeholder": "预设命名模板",
            "settings.export.vars_title": "可用变量说明：",
            "settings.export.var_file": "• %FILE% — 当前翻译文件名称（不含扩展名）",
            "settings.export.var_dir": "• %DIR% — 当前翻译文件所在文件夹名称",
            "settings.export.var_project": "• %PROJECT% — 项目图片所在文件夹名称",
            "settings.export.illegal_chars": "自动过滤非法文件名字符：* : ? < > | / \" \\",
            "settings.export.preview_label": "导出默认文件名预览：",
            "settings.export.reset_template": "恢复默认模板",

            // Settings: Mode
            "settings.mode.sec_view_binding": "工作模式关联浏览方式",
            "settings.mode.input_default": "切换到「输入模式」时默认使用",
            "settings.mode.label_default": "切换到「标号模式」时默认使用",
            "settings.mode.sec_canvas": "画布缩放与打点行为",
            "settings.mode.new_pic_scale": "切换到新图片时的缩放比例",
            "settings.mode.use_wheel_scale": "直接使用滚轮调整缩放",
            "settings.mode.use_wheel_hint": "未开启时，滚动滚轮用于平移画布，按住 ⌘ / ⌥ + 滚轮（或双指捏合）可缩放画布。",
            "settings.mode.instant_translate": "放置 Label 后立刻翻译",
            "settings.mode.instant_translate_hint": "开启后，即使处于「标号模式」，在画布打点新增标号后也会自动展开并聚焦底部翻译编辑框。",
            "settings.mode.auto_center": "自动居中 Label（选中标号时自动定位到画布中央）",
            "settings.mode.auto_center_hint": "开启后，通过列表、快捷键或查找跳转切换标号时，画布会一次性将该标号平滑居中；不影响中途自由拖动或缩放图片。",

            // Settings: Label Appearance
            "settings.label.preview_hint": "拖动预览标号以确认大小、文字穿透度与选中提示效果",
            "settings.label.radius": "半径（Radius）",
            "settings.label.alpha": "透明度（Alpha）",
            "settings.label.text_opaque": "Label 内文字不透明",
            "settings.label.selected_highlight": "选中标签提示样式",
            "settings.label.selected_highlight_hint": "水波纹会在选中瞬间清晰扩散并转为柔和慢涟漪，既易定位又不遮挡底图文字。",
            "enum.label_highlight.ripple": "水波纹",
            "enum.label_highlight.stroke": "外边框",
            "enum.label_highlight.none": "关闭",
            "settings.label.reset_appearance": "恢复默认外观",
            "settings.label.sample_line1": "台词预览",
            "settings.label.sample_line2": "透底效果测试",

            // Settings: Tool details
            "settings.tool.desc_local": "使用 macOS 内置 ICU 引擎本地离线转换，速度快且无需网络连接。",
            "settings.tool.desc_fanhuaji_prefix": "通过在线",
            "settings.tool.desc_fanhuaji_link": "繁化姬（zhconvert.org）",
            "settings.tool.desc_fanhuaji_suffix": "API 进行语境与地区词汇优化的繁简转换。",
            "settings.tool.desc_baidu": "使用百度通用翻译开放平台接口进行繁简转换，需在下方填写你自己的 APP ID 与密钥。",
            "settings.tool.secret_placeholder": "密钥（Secret Key）",
            "settings.tool.keychain_saved": "已安全保存至 macOS 钥匙串。",
            "settings.tool.keychain_failed": "保存至钥匙串失败，请检查系统权限。",
            "settings.tool.keychain_cleared": "已从钥匙串清除百度翻译密钥。",
            "settings.tool.security_note": "安全说明：密钥仅保存在本机 macOS Keychain，不会以明文写入偏好配置文件。",

            // Format Checker Sheet
            "format.title": "译文格式检查",
            "format.subtitle_clean": "所有格式问题已修复完成。",
            "format.subtitle_count": "共检测到 %d 处格式问题，点击条目可定位到对应标号。",
            "format.empty": "未发现多余空行或不规范省略号",
            "format.kind.extra_blank": "多余的空行",
            "format.kind.ascii_dots": "不正确的省略号（英文点号）",
            "format.kind.fullwidth_dots": "不正确的省略号（连续句号）",
            "format.fix_one": "更正",
            "format.fix_all": "一键更正全部",
            "format.fix_all_help": "将所有不规范省略号和多余空行批量更正（支持单步 ⌘Z 撤销）",
            "format.ignore_and_save": "忽略并保存",
            "format.rescan": "重新扫描",

            // Canvas & GroupBar
            "canvas.reset_100_help": "重置缩放到 100%",
            "canvas.fit": "适应",
            "canvas.fit_help": "缩放至适应当前画布窗口",
            "canvas.prev_pic_help": "上一张图片 (%@)",
            "canvas.next_pic_help": "下一张图片 (%@)",
            "canvas.no_images": "无图片",
            "canvas.menu.manage_pics": "管理项目图片…",
            "canvas.menu.add_external": "添加外部图片…",
            "canvas.menu.remap_missing": "匹配缺失图片文件名（%d 页）…",
            "canvas.menu.remap_all": "匹配项目图片文件名…",
            "canvas.menu.plus_help": "管理项目图片 / 添加外部图片 / 匹配缺失图片文件名",
            "canvas.loading_image": "正在加载 %@…",
            "canvas.missing_image_hint": "未在当前项目目录中找到该图片文件。\n可点击右下角「+ → 匹配项目图片文件名…」自动匹配文件名差异（如 002.jpg ↔ 02.jpg）。",
            "canvas.blank.subtitle": "拖入 .txt / .json 翻译文件或漫画图片文件夹即可开始工作",
            "canvas.blank.tip1": "小贴士：画布支持双指 360° 滑动、触控板三指 / 空白区左键拖动平移，以及以光标为中心的捏合/滚轮缩放。",
            "canvas.blank.tip2": "收到图片名不一致的翻译稿时，可通过右下角「+ → 匹配项目图片文件名…」一键修复。",
            "canvas.blank.action.new_desc": "从图片文件夹创建",
            "canvas.blank.action.open_desc": "打开 .txt / .json / 校对工程",
            "canvas.blank.action.proofread": "开始校对",
            "canvas.blank.action.proofread_desc": "导入翻译稿或校对工程",
            "canvas.blank.recent.title": "最近打开",
            "canvas.blank.recent.empty": "暂无最近打开的记录",
            "canvas.blank.recent.clear": "清空",
            "canvas.blank.recent.proofread_badge": "校对",
            "canvas.blank.recent.missing": "文件已移动或删除",
            "shortcut.help.button_help": "查看高频快捷键（悬停预览 / 点击固定）",
            "shortcut.help.title": "高频快捷键速查",
            "shortcut.help.customize_hint": "可在「设置 (⌘,) → 快捷键」自定义",
            "shortcut.help.section.canvas": "画布与标号",
            "shortcut.help.section.navigation": "导航与分组",
            "shortcut.help.section.proofread": "校对模式",
            "shortcut.help.canvas.add_label": "添加标号（标号模式单击 / 输入模式双击或 ⌘+单击）",
            "shortcut.help.canvas.add_label_key": "左键点击",
            "shortcut.help.canvas.secondary": "删除标号（标号模式）或打开右键菜单",
            "shortcut.help.canvas.secondary_key": "右键 / ⌃点击",
            "shortcut.help.canvas.pan": "拖动画布平移",
            "shortcut.help.canvas.pan_key": "空格 / 中键拖动",
            "shortcut.help.canvas.zoom": "以光标为中心缩放画布",
            "shortcut.help.canvas.zoom_key": "⌘滚轮 / 捏合",
            "shortcut.help.nav.switch_page": "上一张 / 下一张图片",
            "shortcut.help.nav.switch_label": "上一条 / 下一条标号",
            "shortcut.help.nav.reorder_label": "上移 / 下移当前标号序号",
            "shortcut.help.nav.switch_group": "切换当前标号所属分组",
            "shortcut.help.proofread.confirm": "切换当前标号校对完成状态",
            "shortcut.help.proofread.diff_nav": "跳转到上一条 / 下一条差异标号",
            "shortcut.help.proofread.revert": "还原为原翻译稿文本",
            "groupbar.rename_color": "重命名 / 修改颜色…",
            "groupbar.delete": "删除分组",
            "groupbar.add_help": "新增分组",
            "groupbar.add_title": "新增分组",
            "groupbar.edit_title": "编辑分组",
            "groupbar.new_default_name": "新分组%d",
            "groupbar.name_placeholder": "请输入分组名称",

            // LabelTreePanel & Review
            "panel.toggle_work_mode_help": "切换工作模式（画布聚焦时按 %@）",
            "panel.change_group_help": "修改当前选中标号的分组",
            "panel.toggle_view_mode_help": "在顺序浏览与分组浏览之间切换",
            "panel.single_hidden_banner": "校对中·单栏（正在编辑校对稿，原翻译稿已隐藏）",
            "panel.resume_dual_short": "恢复对照",
            "panel.label_count": "%d 条标号",
            "panel.no_pages": "暂无页面",
            "panel.review.btn_enter": "校对",
            "panel.review.btn_enter_help": "进入双文件审阅校对模式（只读翻译稿 + 可编辑校对稿）",
            "panel.review.btn_dual": "校对模式",
            "panel.review.btn_dual_help": "双文件校对中：点击可暂时隐藏原翻译稿切回单栏编辑",
            "panel.review.btn_single": "校对中·单栏",
            "panel.review.btn_single_help": "伪翻译单栏模式（正在编辑校对稿）：点击恢复双文件对照并延续当前校对进度",
            "panel.review.mark_page_done": "标记当前页全部完成 ✓",
            "panel.review.mark_project_done": "标记全项目全部完成 ✓",
            "panel.review.menu_help": "校对会话选项",
            "panel.review.page_done_stats": "本页已完成 %d/%d",
            "panel.review.col_translation": "翻译",
            "panel.review.col_proofread": "校对",
            "panel.review.col_divider_help": "拖动调整列宽，双击恢复默认比例",
            "panel.editor.label_title": "标号 %d",
            "panel.editor.empty_header": "翻译编辑区（未选中标号）",
            "panel.editor.empty_body": "请在左侧画布打点或在上方选择一个标号",
            "panel.editor.confirm_next": "完成并下一条",
            "panel.editor.confirm_next_help": "标记当前标号为已完成并跳至下一条未完成 (⌘↩)",
            "panel.editor.mark_done": "标为完成",
            "panel.editor.unmark_done": "取消完成",
            "panel.editor.toggle_done_help": "切换当前标号的校对完成状态 (⌥⌘↩)",
            "panel.editor.prev_diff_help": "上一条差异标号 (⌥⌘↑)",
            "panel.editor.next_diff_help": "下一条差异标号 (⌥⌘↓)",
            "review.filter.all": "全部",
            "review.filter.changed": "仅看差异",
            "review.filter.unreviewed": "未完成",
            "review.filter.completed": "已完成",
        ],
        .zhHant: [
            // File menu
            "menu.new": "新建翻譯…",
            "menu.open": "開啟翻譯…",
            "menu.open_multiple": "開啟多個翻譯檔案…",
            "menu.recent": "開啟最近的翻譯",
            "menu.recent.empty": "（無最近記錄）",
            "menu.recent.clear": "清除最近記錄",
            "menu.choose_images": "選擇圖片資料夾…",
            "menu.save": "儲存",
            "menu.save_as": "另存新檔…",
            "menu.recover_backup": "從備份中恢復…",
            "menu.check_update": "檢查更新…",

            // Edit menu
            "menu.edit.undo": "還原",
            "menu.edit.redo": "重做",
            "menu.edit.find_replace": "尋找與取代…",
            "menu.edit.project_pics": "管理專案圖片…",
            "menu.edit.add_external_pics": "加入外部圖片…",
            "menu.edit.remap_pics": "比對遺失圖片檔名…",
            "menu.edit.comment": "編輯註釋…",
            "menu.edit.toggle_mark": "標記 / 取消標記目前標號",
            "menu.edit.move_index_prev": "向前移動標號序號",
            "menu.edit.move_index_next": "向後移動標號序號",
            "menu.edit.cycle_group_prev": "向前切換標號分組",
            "menu.edit.cycle_group_next": "向後切換標號分組",
            "menu.edit.delete_label": "刪除目前標號",
            "menu.edit.remove_page": "移除目前頁面",

            // Export menu
            "menu.export": "匯出",
            "menu.export.lp": "匯出為 LP 檔案 (.txt)…",
            "menu.export.retarget_proofread_lp": "變更配套校對稿路徑 (.txt)…",
            "menu.export.lp_page": "匯出目前頁為 LP 檔案 (.txt)…",
            "menu.export.meo": "匯出為 MEO 檔案 (.json)…",

            // Tools menu
            "menu.tools": "工具",
            "menu.tools.toggle_work_mode": "切換工作模式",
            "menu.tools.toggle_view_mode": "切換瀏覽模式",
            "menu.tools.cht2zh": "繁體轉簡體（全專案）",
            "menu.tools.zh2cht": "簡體轉繁體（全專案）",
            "menu.tools.format_check": "檢查譯文格式…",
            "menu.review.enter": "進入雙檔案審閱校對模式…",
            "menu.review.hide_ref": "隱藏原翻譯稿（單欄編輯校對稿）",
            "menu.review.resume_dual": "恢復雙檔案校對對照",
            "menu.review.toggle_done": "標記 / 取消目前標號校對完成",
            "menu.review.confirm_next": "標記校對完成並跳至下一條未完成",
            "menu.review.prev_diff": "上一條差異標號",
            "menu.review.next_diff": "下一條差異標號",
            "menu.review.revert_ref": "還原目前標號為原翻譯稿",
            "menu.review.exit": "結束雙檔案校對模式",
            "menu.tools.prev_label": "上一條標號",
            "menu.tools.next_label": "下一條標號",
            "menu.tools.next_label_cross": "跨頁下一條標號",
            "menu.tools.prev_label_cross": "跨頁上一條標號",
            "menu.tools.prev_pic": "上一張圖片",
            "menu.tools.next_pic": "下一張圖片",
            "menu.tools.stats_bar": "顯示狀態列",

            // Settings tabs
            "tab.general": "一般",
            "tab.group": "分組",
            "tab.ligature": "轉義",
            "tab.quick_input": "快捷輸入",
            "tab.shortcut": "快捷鍵",
            "tab.export": "匯出",
            "tab.mode": "模式",
            "tab.label": "Label",
            "tab.tool": "工具",

            // Settings: General
            "settings.general.sec_lang_update": "語言與更新",
            "settings.general.language": "介面語言",
            "settings.general.language_hint": "選單與設定分頁會立即切換，部分 macOS 系統原生按鈕與檔案面板在重新啟動應用程式後生效。",
            "settings.general.auto_update": "啟動時自動檢查更新",
            "settings.general.check_update_now": "立即檢查更新",
            "settings.general.checking_update": "正在檢查…",
            "settings.general.sec_file": "檔案、備份與儲存",
            "settings.general.default_format": "新建翻譯預設儲存格式",
            "settings.general.auto_open_last": "啟動時自動開啟上一個翻譯",
            "settings.general.auto_backup": "自動檢查備份（每 3 分鐘自動備份至 backup/ 目錄）",
            "settings.general.check_format": "在儲存時檢查格式錯誤（多餘空行 / 不規範省略號）",
            "settings.general.sec_editor": "編輯器與工作區",
            "settings.general.font_size": "翻譯編輯框字型大小",
            "settings.general.reset": "重設",
            "settings.general.font_hint": "提示：在底部翻譯編輯框中按住 ⌘ 並捲動滾輪，也可快速縮放字型大小。",
            "settings.general.show_stats_bar": "顯示底部狀態列",
            "settings.general.ui_theme": "介面視覺主題",
            "settings.general.canvas_dim_enabled": "深色模式畫布柔光遮罩",
            "settings.general.canvas_dim_opacity": "遮罩強度",
            "settings.general.canvas_dim_hint": "僅在系統深色模式下生效：在漫畫圖片上方疊加柔和中性灰遮罩以減輕白底刺眼，不影響標號與匯出檔案。",
            "theme.native_studio.name": "現代原生工作室",
            "theme.native_studio.desc": "通透輕材質與柔和膠囊控制項，淺色/深色自然協調",
            "theme.darkroom_focus.name": "極簡暗房專注",
            "theme.darkroom_focus.desc": "沉穩暗灰畫布舞台與銳利描邊，突出黑白漫畫與標號",
            "theme.warm_paper.name": "柔和暖紙護眼",
            "theme.warm_paper.desc": "微暖紙面與舒展閱讀留白，適合長時間譯校",

            // Settings: Tool
            "settings.tool.sec_api": "繁簡轉換服務（選單列「工具 → 繁體轉簡體 / 簡體轉繁體」）",
            "settings.tool.api_picker": "繁簡轉換介面",
            "settings.tool.sec_baidu": "百度翻譯自訂金鑰（儲存於 macOS 鑰匙圈 Keychain）",
            "settings.tool.save_keychain": "儲存至鑰匙圈",
            "settings.tool.clear_keychain": "清除已存金鑰",
            "settings.tool.configured": "已設定",

            // Modes
            "mode.work.label": "標號模式",
            "mode.work.input": "輸入模式",
            "mode.view.index": "順序瀏覽",
            "mode.view.group": "分組瀏覽",

            // Undo / Redo command descriptions
            "cmd.add_category": "新增分組",
            "cmd.update_category": "修改分組",
            "cmd.remove_category": "刪除分組",
            "cmd.add_page": "新增頁面",
            "cmd.rename_page": "重新命名頁面",
            "cmd.remove_page": "刪除頁面",
            "cmd.edit_comment": "編輯註釋",
            "cmd.move_page": "移動頁面",
            "cmd.add_label": "新增標號",
            "cmd.remove_label": "刪除標號",
            "cmd.move_label": "移動標號",
            "cmd.edit_translation": "編輯翻譯",
            "cmd.edit_proofread": "編輯校對",
            "cmd.change_label_category": "修改標號分組",
            "cmd.reorder_label": "調整標號序號",
            "cmd.batch_edit_translations": "批次編輯譯文",
            "cmd.format_batch_fix": "格式批次更正",
            "cmd.replace_all": "尋找並全部取代",
            "cmd.sync_pages": "管理專案圖片",
            "cmd.remap_pages": "比對圖片檔名",
            "cmd.restore_missing_page": "恢復遺失頁面",
            "cmd.convert_to_simplified": "繁體轉簡體",
            "cmd.convert_to_traditional": "簡體轉繁體",

            // Search & Replace
            "snr.find_placeholder": "尋找譯文內容…",
            "snr.replace_placeholder": "取代為…",
            "snr.find_next": "尋找下一個",
            "snr.find_prev": "尋找上一個",
            "snr.replace": "取代",
            "snr.replace_all": "全部取代",
            "snr.ignore_case": "忽略大小寫",
            "snr.wrap_find": "循環尋找",
            "snr.use_regex": "正規表示式",
            "snr.no_match": "無符合項目",

            // Stats bar
            "stats.dirty": "未儲存變更",
            "stats.saved": "已儲存",
            "stats.not_backed": "尚未備份",
            "stats.proofread_no_backup": "校對工程不自動備份",
            "proofread.restore_label": "還原已刪除標號",
            "stats.last_backup": "上次備份於：",
            "stats.elapsed": "累計編輯時間：",
            "stats.char_count": "目前翻譯字數：",

            // Dynamic enums
            "enum.save_format.lp": "LP 文字 (.txt)",
            "enum.save_format.meo": "喵版翻譯檔案 MEO (.json)",
            "enum.scale.default": "使用初始值（80%）",
            "enum.scale.full": "全尺寸（100%）",
            "enum.scale.fit": "符合視窗",
            "enum.scale.previous": "使用上一張圖片的縮放",
            "enum.script_api.local": "系統本機離線轉換（推薦）",
            "enum.script_api.fanhuaji": "繁化姬（Fanhuaji API）",
            "enum.script_api.baidu": "百度翻譯 API",

            // Shortcut action titles
            "shortcut.action.mode_toggle": "切換工作模式",
            "shortcut.action.export_current_page_lp": "匯出目前頁為 LP 檔案",
            "shortcut.action.label_mark_toggle": "標記 / 取消標記目前標號",
            "shortcut.action.label_prev": "上一條標號",
            "shortcut.action.label_next": "下一條標號",
            "shortcut.action.pic_prev_arrow": "上一張圖片",
            "shortcut.action.pic_next_arrow": "下一張圖片",
            "shortcut.action.label_next_cross": "下一條標號（跨圖片）",
            "shortcut.action.label_prev_cross": "上一條標號（跨圖片）",
            "shortcut.action.label_index_prev": "向前移動標號序號",
            "shortcut.action.label_index_next": "向後移動標號序號",
            "shortcut.action.label_group_prev": "向前切換標號分組",
            "shortcut.action.label_group_next": "向後切換標號分組",
            "shortcut.action.pic_prev_q": "上一張圖片（畫布單鍵）",
            "shortcut.action.pic_next_w": "下一張圖片（畫布單鍵）",

            // Common buttons
            "common.cancel": "取消",
            "common.ok": "確定",
            "common.done": "完成",
            "common.save": "儲存",
            "common.restore_defaults": "恢復預設",
            "common.actions": "操作",

            // Settings: Group
            "settings.group.desc": "設定新建翻譯時自動建立的預設分組，以及開啟無顏色資訊的 LP (.txt) 檔案時的同名分組配色。",
            "settings.group.col_name": "分組名稱",
            "settings.group.col_color": "分組顏色",
            "settings.group.col_create_on_new": "新建翻譯時建立",
            "settings.group.empty": "沒有預設分組，點擊下方「新增分組」建立一個",
            "settings.group.placeholder": "請輸入分組名",
            "settings.group.delete_help": "刪除預設分組",
            "settings.group.sync_colors": "同步同名配色到目前文件",
            "settings.group.sync_colors_help": "按上方預設名稱更新目前已開啟文件中同名分組的顯示顏色（不產生未儲存變更）",
            "settings.group.add": "新增分組",
            "settings.group.default_new_name": "分組%d",
            "settings.group.warn_empty": "存在空白分組名稱，空白項在新建翻譯時將被略過。",
            "settings.group.warn_invalid": "分組名稱「%@」不可包含空格或豎線 '|'。",
            "settings.group.warn_duplicate": "存在重複的預設分組名稱「%@」。",
            "settings.group.warn_none_selected": "未勾選任何「新建翻譯時建立」的有效分組，新建翻譯將回退使用預設分組（框內 / 框外）。",

            // Settings: Ligature
            "settings.ligature.desc": "例如：從 * 到 ※，在翻譯編輯框中輸入 \\* 會自動變成 ※（輸入法組字未上屏時不會誤觸發）。",
            "settings.ligature.col_from": "從（觸發詞，無需含 \\）",
            "settings.ligature.col_to": "到（取代文字）",
            "settings.ligature.empty": "沒有轉義規則，點擊下方「新增規則」建立一個",
            "settings.ligature.trigger_placeholder": "觸發詞",
            "settings.ligature.replacement_placeholder": "取代後文字",
            "settings.ligature.add": "新增規則",
            "settings.ligature.warn_dup_banner": "偵測到重複觸發詞（%@）：相同觸發詞存在多條規則時，較前規則會被最後一條覆蓋。",
            "settings.ligature.warn_shadow_banner": "偵測到短前綴遮蔽（%@）：即時轉義在短觸發詞輸入完成時即刻取代，較長規則將無法透過順序輸入觸發。",
            "settings.ligature.warn_dup_row": "觸發詞「\\%@」存在重複，僅最後一條規則生效",
            "settings.ligature.warn_shadow_row": "被「\\%@」前綴遮蔽，順序輸入「\\%@」時將提前觸發前者",

            // Settings: Quick Input
            "settings.quick_input.desc": "編輯翻譯時，右鍵點擊底部翻譯編輯框 →「快捷輸入」即可插入下列常用符號或短語。",
            "settings.quick_input.empty": "沒有快捷輸入短語，點擊下方「新增短語」建立一個",
            "settings.quick_input.placeholder": "常用符號或短語",
            "settings.quick_input.add": "新增短語",

            // Settings: Shortcuts
            "settings.shortcut.desc": "點擊右側快捷鍵按鈕後直接按下新組合鍵即可修改；錄製時按 Esc 取消，點擊重設圖示恢復單項預設。",
            "settings.shortcut.sec_global": "一般",
            "settings.shortcut.sec_canvas": "圖片檢視區（畫布聚焦時生效）",
            "settings.shortcut.digit_switch": "切換分組（1-9，10+ 輸入 0xx）",
            "settings.shortcut.digit_badge": "數字鍵 1-9 / 0xx",
            "settings.shortcut.mouse_ops": "新增 / 刪除標號（滑鼠互動）",
            "settings.shortcut.mouse_desc": "輸入模式 ⌘+左鍵或雙擊新增 · 標號模式左鍵新增 / 右鍵刪除",
            "settings.shortcut.conflict_header": "偵測到快捷鍵衝突（未儲存此次修改）：",
            "settings.shortcut.reset_all": "全部恢復預設",
            "settings.shortcut.recording_hint": "正在為「%@」錄製快捷鍵…（按 Esc 取消）",
            "settings.shortcut.press_keys": "按下快捷鍵…",
            "settings.shortcut.reset_single_help": "恢復預設（%@）",

            // Settings: Export
            "settings.export.sec_template": "匯出檔名預設範本",
            "settings.export.use_template": "匯出翻譯檔案時使用預設命名範本",
            "settings.export.template_placeholder": "預設命名範本",
            "settings.export.vars_title": "可用變數說明：",
            "settings.export.var_file": "• %FILE% — 目前翻譯檔案名稱（不含副檔名）",
            "settings.export.var_dir": "• %DIR% — 目前翻譯檔案所在資料夾名稱",
            "settings.export.var_project": "• %PROJECT% — 專案圖片所在資料夾名稱",
            "settings.export.illegal_chars": "自動過濾非法檔名字元：* : ? < > | / \" \\",
            "settings.export.preview_label": "匯出預設檔名預覽：",
            "settings.export.reset_template": "恢復預設範本",

            // Settings: Mode
            "settings.mode.sec_view_binding": "工作模式關聯瀏覽方式",
            "settings.mode.input_default": "切換到「輸入模式」時預設使用",
            "settings.mode.label_default": "切換到「標號模式」時預設使用",
            "settings.mode.sec_canvas": "畫布縮放與打點行為",
            "settings.mode.new_pic_scale": "切換到新圖片時的縮放比例",
            "settings.mode.use_wheel_scale": "直接使用滾輪調整縮放",
            "settings.mode.use_wheel_hint": "未開啟時，捲動滾輪用於平移畫布，按住 ⌘ / ⌥ + 滾輪（或雙指捏合）可縮放畫布。",
            "settings.mode.instant_translate": "放置 Label 後立刻翻譯",
            "settings.mode.instant_translate_hint": "開啟後，即使處於「標號模式」，在畫布打點新增標號後也會自動展開並聚焦底部翻譯編輯框。",
            "settings.mode.auto_center": "自動置中 Label（選取標號時自動定位到畫布中央）",
            "settings.mode.auto_center_hint": "開啟後，透過清單、快捷鍵或尋找跳轉切換標號時，畫布會一次性將該標號平滑置中；不影響中途自由拖曳或縮放圖片。",

            // Settings: Label Appearance
            "settings.label.preview_hint": "拖曳預覽標號以確認大小、文字穿透度與選取提示效果",
            "settings.label.radius": "半徑（Radius）",
            "settings.label.alpha": "透明度（Alpha）",
            "settings.label.text_opaque": "Label 內文字不透明",
            "settings.label.selected_highlight": "選取標籤提示樣式",
            "settings.label.selected_highlight_hint": "水波紋會在選取瞬間清晰擴散並轉為柔和慢漣漪，既易定位又不遮擋底圖文字。",
            "enum.label_highlight.ripple": "水波紋",
            "enum.label_highlight.stroke": "外框",
            "enum.label_highlight.none": "關閉",
            "settings.label.reset_appearance": "恢復預設外觀",
            "settings.label.sample_line1": "台詞預覽",
            "settings.label.sample_line2": "透底效果測試",

            // Settings: Tool details
            "settings.tool.desc_local": "使用 macOS 內建 ICU 引擎本機離線轉換，速度快且無需網路連線。",
            "settings.tool.desc_fanhuaji_prefix": "透過線上",
            "settings.tool.desc_fanhuaji_link": "繁化姬（zhconvert.org）",
            "settings.tool.desc_fanhuaji_suffix": "API 進行語境與地區詞彙最佳化的繁簡轉換。",
            "settings.tool.desc_baidu": "使用百度通用翻譯開放平台介面進行繁簡轉換，需在下方填寫你自己的 APP ID 與金鑰。",
            "settings.tool.secret_placeholder": "金鑰（Secret Key）",
            "settings.tool.keychain_saved": "已安全儲存至 macOS 鑰匙圈。",
            "settings.tool.keychain_failed": "儲存至鑰匙圈失敗，請檢查系統權限。",
            "settings.tool.keychain_cleared": "已從鑰匙圈清除百度翻譯金鑰。",
            "settings.tool.security_note": "安全說明：金鑰僅儲存在本機 macOS Keychain，不會以明文寫入偏好設定檔。",

            // Format Checker Sheet
            "format.title": "譯文格式檢查",
            "format.subtitle_clean": "所有格式問題已修復完成。",
            "format.subtitle_count": "共偵測到 %d 處格式問題，點擊條目可定位到對應標號。",
            "format.empty": "未發現多餘空行或不規範省略號",
            "format.kind.extra_blank": "多餘的空行",
            "format.kind.ascii_dots": "不正確的省略號（英文點號）",
            "format.kind.fullwidth_dots": "不正確的省略號（連續句號）",
            "format.fix_one": "更正",
            "format.fix_all": "一鍵更正全部",
            "format.fix_all_help": "將所有不規範省略號與多餘空行批次更正（支援單步 ⌘Z 還原）",
            "format.ignore_and_save": "忽略並儲存",
            "format.rescan": "重新掃描",

            // Canvas & GroupBar
            "canvas.reset_100_help": "重設縮放到 100%",
            "canvas.fit": "適應",
            "canvas.fit_help": "縮放至符合目前畫布視窗",
            "canvas.prev_pic_help": "上一張圖片 (%@)",
            "canvas.next_pic_help": "下一張圖片 (%@)",
            "canvas.no_images": "無圖片",
            "canvas.menu.manage_pics": "管理專案圖片…",
            "canvas.menu.add_external": "加入外部圖片…",
            "canvas.menu.remap_missing": "比對遺失圖片檔名（%d 頁）…",
            "canvas.menu.remap_all": "比對專案圖片檔名…",
            "canvas.menu.plus_help": "管理專案圖片 / 加入外部圖片 / 比對遺失圖片檔名",
            "canvas.loading_image": "正在載入 %@…",
            "canvas.missing_image_hint": "未在目前專案目錄中找到該圖片檔案。\n可點擊右下角「+ → 比對專案圖片檔名…」自動比對檔名差異（如 002.jpg ↔ 02.jpg）。",
            "canvas.blank.subtitle": "拖入 .txt / .json 翻譯檔案或漫畫圖片資料夾即可開始工作",
            "canvas.blank.tip1": "小提示：畫布支援雙指 360° 滑動、觸控板三指 / 空白區左鍵拖曳平移，以及以游標為中心的捏合/滾輪縮放。",
            "canvas.blank.tip2": "收到圖片名不一致的翻譯稿時，可透過右下角「+ → 比對專案圖片檔名…」一鍵修復。",
            "canvas.blank.action.new_desc": "從圖片資料夾建立",
            "canvas.blank.action.open_desc": "開啟 .txt / .json / 校對工程",
            "canvas.blank.action.proofread": "開始校對",
            "canvas.blank.action.proofread_desc": "匯入翻譯稿或校對工程",
            "canvas.blank.recent.title": "最近開啟",
            "canvas.blank.recent.empty": "尚無最近開啟的紀錄",
            "canvas.blank.recent.clear": "清空",
            "canvas.blank.recent.proofread_badge": "校對",
            "canvas.blank.recent.missing": "檔案已移動或刪除",
            "shortcut.help.button_help": "檢視高頻快速鍵（懸停預覽 / 點擊固定）",
            "shortcut.help.title": "高頻快速鍵速查",
            "shortcut.help.customize_hint": "可在「設定 (⌘,) → 快速鍵」自訂",
            "shortcut.help.section.canvas": "畫布與標號",
            "shortcut.help.section.navigation": "導覽與分組",
            "shortcut.help.section.proofread": "校對模式",
            "shortcut.help.canvas.add_label": "新增標號（標號模式單擊 / 輸入模式雙擊或 ⌘+單擊）",
            "shortcut.help.canvas.add_label_key": "左鍵點擊",
            "shortcut.help.canvas.secondary": "刪除標號（標號模式）或開啟右鍵選單",
            "shortcut.help.canvas.secondary_key": "右鍵 / ⌃點擊",
            "shortcut.help.canvas.pan": "拖曳畫布平移",
            "shortcut.help.canvas.pan_key": "空白鍵 / 中鍵拖曳",
            "shortcut.help.canvas.zoom": "以游標為中心縮放畫布",
            "shortcut.help.canvas.zoom_key": "⌘滾輪 / 捏合",
            "shortcut.help.nav.switch_page": "上一張 / 下一張圖片",
            "shortcut.help.nav.switch_label": "上一條 / 下一條標號",
            "shortcut.help.nav.reorder_label": "上移 / 下移目前標號序號",
            "shortcut.help.nav.switch_group": "切換目前標號所屬分組",
            "shortcut.help.proofread.confirm": "切換目前標號校對完成狀態",
            "shortcut.help.proofread.diff_nav": "跳轉到上一條 / 下一條差異標號",
            "shortcut.help.proofread.revert": "還原為原翻譯稿文字",
            "groupbar.rename_color": "重新命名 / 修改顏色…",
            "groupbar.delete": "刪除分組",
            "groupbar.add_help": "新增分組",
            "groupbar.add_title": "新增分組",
            "groupbar.edit_title": "編輯分組",
            "groupbar.new_default_name": "新分組%d",
            "groupbar.name_placeholder": "請輸入分組名稱",

            // LabelTreePanel & Review
            "panel.toggle_work_mode_help": "切換工作模式（畫布聚焦時按 %@）",
            "panel.change_group_help": "修改目前選取標號的分組",
            "panel.toggle_view_mode_help": "在順序瀏覽與分組瀏覽之間切換",
            "panel.single_hidden_banner": "校對中·單欄（正在編輯校對稿，原翻譯稿已隱藏）",
            "panel.resume_dual_short": "恢復對照",
            "panel.label_count": "%d 條標號",
            "panel.no_pages": "暫無頁面",
            "panel.review.btn_enter": "校對",
            "panel.review.btn_enter_help": "進入雙檔案審閱校對模式（唯讀翻譯稿 + 可編輯校對稿）",
            "panel.review.btn_dual": "校對模式",
            "panel.review.btn_dual_help": "雙檔案校對中：點擊可暫時隱藏原翻譯稿切回單欄編輯",
            "panel.review.btn_single": "校對中·單欄",
            "panel.review.btn_single_help": "偽翻譯單欄模式（正在編輯校對稿）：點擊恢復雙檔案對照並延續目前校對進度",
            "panel.review.mark_page_done": "標記目前頁全部完成 ✓",
            "panel.review.mark_project_done": "標記全專案全部完成 ✓",
            "panel.review.menu_help": "校對工作階段選項",
            "panel.review.page_done_stats": "本頁已完成 %d/%d",
            "panel.review.col_translation": "翻譯",
            "panel.review.col_proofread": "校對",
            "panel.review.col_divider_help": "拖曳調整欄寬，雙擊恢復預設比例",
            "panel.editor.label_title": "標號 %d",
            "panel.editor.empty_header": "翻譯編輯區（未選取標號）",
            "panel.editor.empty_body": "請在左側畫布打點或在上方選擇一個標號",
            "panel.editor.confirm_next": "完成並下一條",
            "panel.editor.confirm_next_help": "標記目前標號為已完成並跳至下一條未完成 (⌘↩)",
            "panel.editor.mark_done": "標為完成",
            "panel.editor.unmark_done": "取消完成",
            "panel.editor.toggle_done_help": "切換目前標號的校對完成狀態 (⌥⌘↩)",
            "panel.editor.prev_diff_help": "上一條差異標號 (⌥⌘↑)",
            "panel.editor.next_diff_help": "下一條差異標號 (⌥⌘↓)",
            "review.filter.all": "全部",
            "review.filter.changed": "僅看差異",
            "review.filter.unreviewed": "未完成",
            "review.filter.completed": "已完成",
        ],
        .english: [
            // File menu
            "menu.new": "New Translation…",
            "menu.open": "Open Translation…",
            "menu.open_multiple": "Open Multiple Translation Files…",
            "menu.recent": "Open Recent",
            "menu.recent.empty": "(No Recent Files)",
            "menu.recent.clear": "Clear Recent",
            "menu.choose_images": "Choose Images Folder…",
            "menu.save": "Save",
            "menu.save_as": "Save As…",
            "menu.recover_backup": "Recover from Backup…",
            "menu.check_update": "Check for Updates…",

            // Edit menu
            "menu.edit.undo": "Undo",
            "menu.edit.redo": "Redo",
            "menu.edit.find_replace": "Find and Replace…",
            "menu.edit.project_pics": "Manage Project Images…",
            "menu.edit.add_external_pics": "Add External Images…",
            "menu.edit.remap_pics": "Match Missing Image Filenames…",
            "menu.edit.comment": "Edit Comment…",
            "menu.edit.toggle_mark": "Toggle Mark on Current Label",
            "menu.edit.move_index_prev": "Move Label Index Up",
            "menu.edit.move_index_next": "Move Label Index Down",
            "menu.edit.cycle_group_prev": "Previous Label Group",
            "menu.edit.cycle_group_next": "Next Label Group",
            "menu.edit.delete_label": "Delete Current Label",
            "menu.edit.remove_page": "Remove Current Page",

            // Export menu
            "menu.export": "Export",
            "menu.export.lp": "Export as LP File (.txt)…",
            "menu.export.retarget_proofread_lp": "Set Companion Proofread LP Path (.txt)…",
            "menu.export.lp_page": "Export Current Page as LP (.txt)…",
            "menu.export.meo": "Export as MEO File (.json)…",

            // Tools menu
            "menu.tools": "Tools",
            "menu.tools.toggle_work_mode": "Toggle Work Mode",
            "menu.tools.toggle_view_mode": "Toggle View Mode",
            "menu.tools.cht2zh": "Traditional → Simplified (Project)",
            "menu.tools.zh2cht": "Simplified → Traditional (Project)",
            "menu.tools.format_check": "Check Translation Format…",
            "menu.review.enter": "Enter Dual-File Proofread Mode…",
            "menu.review.hide_ref": "Hide Reference Translation (Single-Pane Proofread)",
            "menu.review.resume_dual": "Resume Dual-File Proofread View",
            "menu.review.toggle_done": "Toggle Label Proofread Completed",
            "menu.review.confirm_next": "Confirm & Next Unreviewed Label",
            "menu.review.prev_diff": "Previous Diff Label",
            "menu.review.next_diff": "Next Diff Label",
            "menu.review.revert_ref": "Revert Label to Reference Translation",
            "menu.review.exit": "Exit Proofread Mode",
            "menu.tools.prev_label": "Previous Label",
            "menu.tools.next_label": "Next Label",
            "menu.tools.next_label_cross": "Next Label (Cross Page)",
            "menu.tools.prev_label_cross": "Previous Label (Cross Page)",
            "menu.tools.prev_pic": "Previous Image",
            "menu.tools.next_pic": "Next Image",
            "menu.tools.stats_bar": "Show Status Bar",

            // Settings tabs
            "tab.general": "General",
            "tab.group": "Groups",
            "tab.ligature": "Ligature",
            "tab.quick_input": "Quick Input",
            "tab.shortcut": "Shortcuts",
            "tab.export": "Export",
            "tab.mode": "Mode",
            "tab.label": "Label",
            "tab.tool": "Tools",

            // Settings: General
            "settings.general.sec_lang_update": "Language & Updates",
            "settings.general.language": "Interface Language",
            "settings.general.language_hint": "Menus and settings switch immediately; some native macOS system dialogs update after relaunch.",
            "settings.general.auto_update": "Automatically check for updates on launch",
            "settings.general.check_update_now": "Check Now",
            "settings.general.checking_update": "Checking…",
            "settings.general.sec_file": "Files, Backups & Saving",
            "settings.general.default_format": "Default Save Format for New Files",
            "settings.general.auto_open_last": "Reopen last translation on launch",
            "settings.general.auto_backup": "Automatic backup check (every 3 min to backup/)",
            "settings.general.check_format": "Check formatting issues before saving",
            "settings.general.sec_editor": "Editor & Workspace",
            "settings.general.font_size": "Editor Font Size",
            "settings.general.reset": "Reset",
            "settings.general.font_hint": "Tip: Hold ⌘ and scroll over the translation editor to resize font size.",
            "settings.general.show_stats_bar": "Show Status Bar",
            "settings.general.ui_theme": "Visual Theme",
            "settings.general.canvas_dim_enabled": "Dark Mode Canvas Soft Dimming",
            "settings.general.canvas_dim_opacity": "Dimming Intensity",
            "settings.general.canvas_dim_hint": "Active in Dark Mode only: applies a gentle neutral overlay over comic pages to reduce white glare without affecting pins or exports.",
            "theme.native_studio.name": "Native Studio",
            "theme.native_studio.desc": "Translucent macOS surfaces & soft pills for Light and Dark mode",
            "theme.darkroom_focus.name": "Darkroom Focus",
            "theme.darkroom_focus.desc": "Charcoal canvas stage & crisp edges to make manga pages pop",
            "theme.warm_paper.name": "Warm Paper",
            "theme.warm_paper.desc": "Low-glare warm ivory reading surfaces for long sessions",

            // Settings: Tool
            "settings.tool.sec_api": "Script Conversion Service (Tools → Traditional / Simplified)",
            "settings.tool.api_picker": "Conversion Provider",
            "settings.tool.sec_baidu": "Baidu Translate Custom Credentials (Stored in macOS Keychain)",
            "settings.tool.save_keychain": "Save to Keychain",
            "settings.tool.clear_keychain": "Clear Credentials",
            "settings.tool.configured": "Configured",

            // Modes
            "mode.work.label": "Label Mode",
            "mode.work.input": "Input Mode",
            "mode.view.index": "Index View",
            "mode.view.group": "Group View",

            // Undo / Redo command descriptions
            "cmd.add_category": "Add Category",
            "cmd.update_category": "Update Category",
            "cmd.remove_category": "Remove Category",
            "cmd.add_page": "Add Page",
            "cmd.rename_page": "Rename Page",
            "cmd.remove_page": "Remove Page",
            "cmd.edit_comment": "Edit Comment",
            "cmd.move_page": "Move Page",
            "cmd.add_label": "Add Label",
            "cmd.remove_label": "Remove Label",
            "cmd.move_label": "Move Label",
            "cmd.edit_translation": "Edit Translation",
            "cmd.edit_proofread": "Edit Proofread",
            "cmd.change_label_category": "Change Label Category",
            "cmd.reorder_label": "Reorder Label",
            "cmd.batch_edit_translations": "Batch Edit Translations",
            "cmd.format_batch_fix": "Batch Fix Format",
            "cmd.replace_all": "Find & Replace All",
            "cmd.sync_pages": "Manage Project Images",
            "cmd.remap_pages": "Remap Image Filenames",
            "cmd.restore_missing_page": "Restore Missing Page",
            "cmd.convert_to_simplified": "Traditional to Simplified",
            "cmd.convert_to_traditional": "Simplified to Traditional",

            // Search & Replace
            "snr.find_placeholder": "Find in translations…",
            "snr.replace_placeholder": "Replace with…",
            "snr.find_next": "Find Next",
            "snr.find_prev": "Find Previous",
            "snr.replace": "Replace",
            "snr.replace_all": "Replace All",
            "snr.ignore_case": "Ignore Case",
            "snr.wrap_find": "Wrap Around",
            "snr.use_regex": "Regex",
            "snr.no_match": "No Matches",

            // Stats bar
            "stats.dirty": "Unsaved",
            "stats.saved": "Saved",
            "stats.not_backed": "Not Backed Up",
            "stats.proofread_no_backup": "No auto-backup for proofread projects",
            "proofread.restore_label": "Restore deleted label",
            "stats.last_backup": "Last Backup: ",
            "stats.elapsed": "Editing Time: ",
            "stats.char_count": "Characters: ",

            // Dynamic enums
            "enum.save_format.lp": "LP Text (.txt)",
            "enum.save_format.meo": "MEO Translation (.json)",
            "enum.scale.default": "Default Scale (80%)",
            "enum.scale.full": "Actual Size (100%)",
            "enum.scale.fit": "Fit to Window",
            "enum.scale.previous": "Keep Previous Zoom",
            "enum.script_api.local": "Local Offline ICU (Recommended)",
            "enum.script_api.fanhuaji": "Fanhuaji (zhconvert.org API)",
            "enum.script_api.baidu": "Baidu Translate API",

            // Shortcut action titles
            "shortcut.action.mode_toggle": "Toggle Work Mode",
            "shortcut.action.export_current_page_lp": "Export Current Page as LP",
            "shortcut.action.label_mark_toggle": "Toggle Mark on Current Label",
            "shortcut.action.label_prev": "Previous Label",
            "shortcut.action.label_next": "Next Label",
            "shortcut.action.pic_prev_arrow": "Previous Image",
            "shortcut.action.pic_next_arrow": "Next Image",
            "shortcut.action.label_next_cross": "Next Label (Cross Page)",
            "shortcut.action.label_prev_cross": "Previous Label (Cross Page)",
            "shortcut.action.label_index_prev": "Move Label Index Up",
            "shortcut.action.label_index_next": "Move Label Index Down",
            "shortcut.action.label_group_prev": "Previous Label Group",
            "shortcut.action.label_group_next": "Next Label Group",
            "shortcut.action.pic_prev_q": "Previous Image (Canvas Key)",
            "shortcut.action.pic_next_w": "Next Image (Canvas Key)",

            // Common buttons
            "common.cancel": "Cancel",
            "common.ok": "OK",
            "common.done": "Done",
            "common.save": "Save",
            "common.restore_defaults": "Restore Defaults",
            "common.actions": "Actions",

            // Settings: Group
            "settings.group.desc": "Configure default groups created for new projects and color matching when opening colorless LP (.txt) files.",
            "settings.group.col_name": "Group Name",
            "settings.group.col_color": "Color",
            "settings.group.col_create_on_new": "Create on New",
            "settings.group.empty": "No preset groups. Click \"Add Group\" below to create one.",
            "settings.group.placeholder": "Enter group name",
            "settings.group.delete_help": "Delete preset group",
            "settings.group.sync_colors": "Sync Matching Colors to Current Document",
            "settings.group.sync_colors_help": "Apply preset colors to matching group names in the open document without marking it dirty",
            "settings.group.add": "Add Group",
            "settings.group.default_new_name": "Group%d",
            "settings.group.warn_empty": "Empty group names exist and will be skipped when creating new projects.",
            "settings.group.warn_invalid": "Group name \"%@\" cannot contain spaces or '|'.",
            "settings.group.warn_duplicate": "Duplicate preset group name \"%@\".",
            "settings.group.warn_none_selected": "No valid preset is checked for \"Create on New\"; new projects will fall back to defaults.",

            // Settings: Ligature
            "settings.ligature.desc": "Example: from * to ※. Typing \\* in the editor replaces it with ※ immediately (inactive during IME composition).",
            "settings.ligature.col_from": "From (trigger without \\)",
            "settings.ligature.col_to": "To (replacement)",
            "settings.ligature.empty": "No ligature rules. Click \"Add Rule\" below to create one.",
            "settings.ligature.trigger_placeholder": "Trigger",
            "settings.ligature.replacement_placeholder": "Replacement",
            "settings.ligature.add": "Add Rule",
            "settings.ligature.warn_dup_banner": "Duplicate triggers detected (%@): when multiple rules share a trigger, only the last one applies.",
            "settings.ligature.warn_shadow_banner": "Prefix shadowing detected (%@): shorter triggers fire immediately as you type, preventing longer triggers from firing.",
            "settings.ligature.warn_dup_row": "Duplicate trigger \"\\%@\" — only the last rule takes effect",
            "settings.ligature.warn_shadow_row": "Shadowed by prefix \"\\%@\" — typing \"\\%@\" will trigger the shorter rule first",

            // Settings: Quick Input
            "settings.quick_input.desc": "Right-click the translation editor → \"Quick Input\" to insert these frequently used symbols or phrases.",
            "settings.quick_input.empty": "No quick input phrases. Click \"Add Phrase\" below to create one.",
            "settings.quick_input.placeholder": "Symbol or phrase",
            "settings.quick_input.add": "Add Phrase",

            // Settings: Shortcuts
            "settings.shortcut.desc": "Click a shortcut button on the right and press a new key combination; press Esc to cancel or click reset.",
            "settings.shortcut.sec_global": "General",
            "settings.shortcut.sec_canvas": "Image Canvas (Active When Focused)",
            "settings.shortcut.digit_switch": "Switch Group (1–9, or 0xx for 10+)",
            "settings.shortcut.digit_badge": "Digits 1-9 / 0xx",
            "settings.shortcut.mouse_ops": "Add / Delete Labels (Mouse)",
            "settings.shortcut.mouse_desc": "Input Mode: ⌘+Click or Double-Click to add · Label Mode: Left-Click add / Right-Click delete",
            "settings.shortcut.conflict_header": "Shortcut conflict detected (change not saved):",
            "settings.shortcut.reset_all": "Reset All to Defaults",
            "settings.shortcut.recording_hint": "Recording shortcut for \"%@\"… (Esc to cancel)",
            "settings.shortcut.press_keys": "Press shortcut…",
            "settings.shortcut.reset_single_help": "Reset to default (%@)",

            // Settings: Export
            "settings.export.sec_template": "Export Filename Template",
            "settings.export.use_template": "Use filename template when exporting translations",
            "settings.export.template_placeholder": "Filename template",
            "settings.export.vars_title": "Available placeholders:",
            "settings.export.var_file": "• %FILE% — Current translation filename (without extension)",
            "settings.export.var_dir": "• %DIR% — Folder containing the current translation file",
            "settings.export.var_project": "• %PROJECT% — Folder containing project images",
            "settings.export.illegal_chars": "Illegal filename characters are stripped automatically: * : ? < > | / \" \\",
            "settings.export.preview_label": "Export filename preview:",
            "settings.export.reset_template": "Restore Default Template",

            // Settings: Mode
            "settings.mode.sec_view_binding": "Default View Mode per Work Mode",
            "settings.mode.input_default": "Default view when entering Input Mode",
            "settings.mode.label_default": "Default view when entering Label Mode",
            "settings.mode.sec_canvas": "Canvas Zoom & Placement",
            "settings.mode.new_pic_scale": "Zoom behavior on switching images",
            "settings.mode.use_wheel_scale": "Zoom directly with scroll wheel",
            "settings.mode.use_wheel_hint": "When off, scrolling pans the canvas and ⌘ / ⌥ + scroll (or pinch) zooms.",
            "settings.mode.instant_translate": "Focus editor immediately after placing a label",
            "settings.mode.instant_translate_hint": "When enabled, placing a new label in Label Mode expands and focuses the translation editor automatically.",
            "settings.mode.auto_center": "Auto-center selected label on canvas",
            "settings.mode.auto_center_hint": "Smoothly centers the canvas once when switching labels via list, shortcuts, or search without interrupting manual panning.",

            // Settings: Label Appearance
            "settings.label.preview_hint": "Drag the preview pin to inspect size, transparency, and selection highlight",
            "settings.label.radius": "Radius",
            "settings.label.alpha": "Opacity (Alpha)",
            "settings.label.text_opaque": "Opaque label number text",
            "settings.label.selected_highlight": "Selected label highlight",
            "settings.label.selected_highlight_hint": "Ripple emits a crisp ring on selection then settles into a soft slow pulse without obscuring manga text.",
            "enum.label_highlight.ripple": "Ripple",
            "enum.label_highlight.stroke": "Stroke",
            "enum.label_highlight.none": "Off",
            "settings.label.reset_appearance": "Reset Appearance",
            "settings.label.sample_line1": "Dialogue",
            "settings.label.sample_line2": "Transparency Test",

            // Settings: Tool details
            "settings.tool.desc_local": "Uses macOS built-in ICU engine offline — fast and requires no internet connection.",
            "settings.tool.desc_fanhuaji_prefix": "Uses online",
            "settings.tool.desc_fanhuaji_link": "Fanhuaji (zhconvert.org)",
            "settings.tool.desc_fanhuaji_suffix": "API for context-aware regional script conversion.",
            "settings.tool.desc_baidu": "Uses Baidu Translate API for script conversion. Enter your own APP ID and Secret Key below.",
            "settings.tool.secret_placeholder": "Secret Key",
            "settings.tool.keychain_saved": "Saved securely to macOS Keychain.",
            "settings.tool.keychain_failed": "Failed to save to Keychain. Please check system permissions.",
            "settings.tool.keychain_cleared": "Cleared Baidu Translate credentials from Keychain.",
            "settings.tool.security_note": "Security: credentials are stored only in macOS Keychain, never written in plain text to preferences.",

            // Format Checker Sheet
            "format.title": "Translation Format Checker",
            "format.subtitle_clean": "All formatting issues have been resolved.",
            "format.subtitle_count": "Found %d formatting issue(s). Select an item to jump to the label.",
            "format.empty": "No extra blank lines or malformed ellipses found",
            "format.kind.extra_blank": "Extra blank lines",
            "format.kind.ascii_dots": "Malformed ellipsis (ASCII dots)",
            "format.kind.fullwidth_dots": "Malformed ellipsis (consecutive periods)",
            "format.fix_one": "Fix",
            "format.fix_all": "Fix All",
            "format.fix_all_help": "Fix all malformed ellipses and extra blank lines in one undoable step (⌘Z)",
            "format.ignore_and_save": "Ignore & Save",
            "format.rescan": "Rescan",

            // Canvas & GroupBar
            "canvas.reset_100_help": "Reset zoom to 100%",
            "canvas.fit": "Fit",
            "canvas.fit_help": "Zoom to fit current canvas window",
            "canvas.prev_pic_help": "Previous Image (%@)",
            "canvas.next_pic_help": "Next Image (%@)",
            "canvas.no_images": "No Images",
            "canvas.menu.manage_pics": "Manage Project Images…",
            "canvas.menu.add_external": "Add External Images…",
            "canvas.menu.remap_missing": "Match Missing Image Filenames (%d pages)…",
            "canvas.menu.remap_all": "Match Project Image Filenames…",
            "canvas.menu.plus_help": "Manage project images / Add external images / Match missing filenames",
            "canvas.loading_image": "Loading %@…",
            "canvas.missing_image_hint": "Image file not found in the project folder.\nClick \"+ → Match Project Image Filenames…\" at the bottom right to auto-match filename differences (e.g. 002.jpg ↔ 02.jpg).",
            "canvas.blank.subtitle": "Drop a .txt / .json translation file or a manga image folder here to start",
            "canvas.blank.tip1": "Tip: Two-finger 360° scroll, three-finger / left-drag on empty canvas to pan, and cursor-anchored pinch or wheel zoom.",
            "canvas.blank.tip2": "When image filenames don't match a translation file, click \"+ → Match Project Image Filenames…\" to fix them in one step.",
            "canvas.blank.action.new_desc": "Start from image folder",
            "canvas.blank.action.open_desc": "Open .txt / .json / proofread",
            "canvas.blank.action.proofread": "Start Proofreading",
            "canvas.blank.action.proofread_desc": "Import translation or project",
            "canvas.blank.recent.title": "Recent Files",
            "canvas.blank.recent.empty": "No recent files yet",
            "canvas.blank.recent.clear": "Clear",
            "canvas.blank.recent.proofread_badge": "Proofread",
            "canvas.blank.recent.missing": "File moved or missing",
            "shortcut.help.button_help": "Show frequent shortcuts (hover to preview / click to pin)",
            "shortcut.help.title": "Shortcut Quick Reference",
            "shortcut.help.customize_hint": "Customize in Settings (⌘,) → Shortcuts",
            "shortcut.help.section.canvas": "Canvas & Labels",
            "shortcut.help.section.navigation": "Navigation & Groups",
            "shortcut.help.section.proofread": "Proofread Mode",
            "shortcut.help.canvas.add_label": "Add label (click in Label mode / double-click or ⌘+click in Input)",
            "shortcut.help.canvas.add_label_key": "Left Click",
            "shortcut.help.canvas.secondary": "Delete label (Label mode) or open context menu",
            "shortcut.help.canvas.secondary_key": "Right / ⌃Click",
            "shortcut.help.canvas.pan": "Pan canvas",
            "shortcut.help.canvas.pan_key": "Space / Mid-Drag",
            "shortcut.help.canvas.zoom": "Cursor-anchored zoom",
            "shortcut.help.canvas.zoom_key": "⌘Wheel / Pinch",
            "shortcut.help.nav.switch_page": "Previous / Next image",
            "shortcut.help.nav.switch_label": "Previous / Next label",
            "shortcut.help.nav.reorder_label": "Move label index up / down",
            "shortcut.help.nav.switch_group": "Cycle selected label group",
            "shortcut.help.proofread.confirm": "Toggle proofread confirmed",
            "shortcut.help.proofread.diff_nav": "Jump to previous / next diff",
            "shortcut.help.proofread.revert": "Revert to original translation",
            "groupbar.rename_color": "Rename / Change Color…",
            "groupbar.delete": "Delete Group",
            "groupbar.add_help": "Add Group",
            "groupbar.add_title": "Add Group",
            "groupbar.edit_title": "Edit Group",
            "groupbar.new_default_name": "Group%d",
            "groupbar.name_placeholder": "Enter group name",

            // LabelTreePanel & Review
            "panel.toggle_work_mode_help": "Toggle Work Mode (press %@ on canvas)",
            "panel.change_group_help": "Change group of selected label",
            "panel.toggle_view_mode_help": "Toggle between Index View and Group View",
            "panel.single_hidden_banner": "Proofread · Single Pane (editing proofread file; reference hidden)",
            "panel.resume_dual_short": "Show Diff",
            "panel.label_count": "%d labels",
            "panel.no_pages": "No Pages",
            "panel.review.btn_enter": "Review",
            "panel.review.btn_enter_help": "Enter Dual-File Proofread Mode (read-only reference + editable proofread)",
            "panel.review.btn_dual": "Proofread",
            "panel.review.btn_dual_help": "Dual-File Proofread active: click to hide reference and edit single-pane",
            "panel.review.btn_single": "Single Pane",
            "panel.review.btn_single_help": "Editing proofread file in single-pane mode: click to restore dual-file diff",
            "panel.review.mark_page_done": "Mark Current Page Completed ✓",
            "panel.review.mark_project_done": "Mark Entire Project Completed ✓",
            "panel.review.menu_help": "Proofread Session Options",
            "panel.review.page_done_stats": "Page Done %d/%d",
            "panel.review.col_translation": "Translation",
            "panel.review.col_proofread": "Proofread",
            "panel.review.col_divider_help": "Drag to resize columns, double-click to reset",
            "panel.editor.label_title": "Label %d",
            "panel.editor.empty_header": "Translation Editor (No Label Selected)",
            "panel.editor.empty_body": "Click on the canvas to place a label or select one above",
            "panel.editor.confirm_next": "Done & Next",
            "panel.editor.confirm_next_help": "Mark completed and jump to next unreviewed label (⌘↩)",
            "panel.editor.mark_done": "Mark Done",
            "panel.editor.unmark_done": "Unmark Done",
            "panel.editor.toggle_done_help": "Toggle proofread completed state (⌥⌘↩)",
            "panel.editor.prev_diff_help": "Previous Diff Label (⌥⌘↑)",
            "panel.editor.next_diff_help": "Next Diff Label (⌥⌘↓)",
            "review.filter.all": "All",
            "review.filter.changed": "Changed",
            "review.filter.unreviewed": "Unreviewed",
            "review.filter.completed": "Completed",
        ],
    ]
}
