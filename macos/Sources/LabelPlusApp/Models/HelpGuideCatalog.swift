import Foundation

enum HelpChapterID: String, CaseIterable, Identifiable {
    case overview
    case translation
    case proofread
    case focus
    case tools
    case canvasAndSettings
    case shortcuts
    case faq

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .overview: return "macwindow"
        case .translation: return "doc.text"
        case .proofread: return "checkmark.shield"
        case .focus: return "sparkles.rectangle.stack"
        case .tools: return "wrench.and.screwdriver"
        case .canvasAndSettings: return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .faq: return "questionmark.circle"
        }
    }
}

struct HelpShortcutRow: Identifiable, Equatable {
    let id: String
    let keys: String
    let description: String
}

struct HelpSection: Identifiable, Equatable {
    let id: String
    let heading: String
    let paragraphs: [String]
    let bullets: [String]
    let tip: String?
    let shortcutRows: [HelpShortcutRow]

    init(
        id: String,
        heading: String,
        paragraphs: [String] = [],
        bullets: [String] = [],
        tip: String? = nil,
        shortcutRows: [HelpShortcutRow] = []
    ) {
        self.id = id
        self.heading = heading
        self.paragraphs = paragraphs
        self.bullets = bullets
        self.tip = tip
        self.shortcutRows = shortcutRows
    }

    func matches(lowercasedQuery query: String) -> Bool {
        if heading.localizedCaseInsensitiveContains(query) { return true }
        if paragraphs.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        if bullets.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        if let tip, tip.localizedCaseInsensitiveContains(query) { return true }
        if shortcutRows.contains(where: {
            $0.keys.localizedCaseInsensitiveContains(query)
                || $0.description.localizedCaseInsensitiveContains(query)
        }) {
            return true
        }
        return false
    }
}

struct HelpChapter: Identifiable, Equatable {
    let id: HelpChapterID
    let title: String
    let summary: String
    let sections: [HelpSection]
}

enum HelpGuideCatalog {
    static func chapters(
        language: AppLanguage,
        bindings: [ShortcutActionID: KeyBinding] = [:]
    ) -> [HelpChapter] {
        let lang = language.resolved
        func bind(_ action: ShortcutActionID) -> String {
            (bindings[action] ?? action.defaultBinding).displayString
        }

        switch lang {
        case .english:
            return englishChapters(bind: bind)
        case .zhHant:
            return zhHantChapters(bind: bind)
        case .zhHans, .system:
            return zhHansChapters(bind: bind)
        }
    }

    static func filteredChapters(
        query: String,
        language: AppLanguage,
        bindings: [ShortcutActionID: KeyBinding] = [:]
    ) -> [HelpChapter] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = chapters(language: language, bindings: bindings)
        guard !trimmed.isEmpty else { return all }
        let lowered = trimmed.lowercased()

        return all.compactMap { chapter in
            let titleHit = chapter.title.localizedCaseInsensitiveContains(lowered)
                || chapter.summary.localizedCaseInsensitiveContains(lowered)
            let matchedSections = chapter.sections.filter { $0.matches(lowercasedQuery: lowered) }
            if titleHit {
                return chapter
            }
            if !matchedSections.isEmpty {
                return HelpChapter(
                    id: chapter.id,
                    title: chapter.title,
                    summary: chapter.summary,
                    sections: matchedSections
                )
            }
            return nil
        }
    }

    // MARK: - 简体中文

    private static func zhHansChapters(bind: (ShortcutActionID) -> String) -> [HelpChapter] {
        [
            HelpChapter(
                id: .overview,
                title: "界面与核心概念",
                summary: "快速熟悉 LabelPlus 2.0 的三栏可折叠工作区、原生全屏模式与支持的文件格式。",
                sections: [
                    HelpSection(
                        id: "ov-layout",
                        heading: "三栏可折叠工作区与原生全屏",
                        paragraphs: [
                            "LabelPlus 采用原生 macOS 三栏布局，所有侧栏宽度与分栏比例均会自动记忆。未打开文件时，主画布展示空白启动台，可直接新建翻译、打开文档、开始校对或点选最近打开记录。",
                        ],
                        bullets: [
                            "左侧页面缩略图侧栏（\(bind(.toggleLeftSidebar))）：带边缘隐藏拉手，显示页码缩略图、校对进度副标题，并启用 ±3 页后台滑动窗口预加载。",
                            "中央自由画布舞台：360° 无轴锁平移、光标锚点缩放、超长条漫自动切换瓦片渲染（>8192pt）与四角圆弧取景器式标号高亮。",
                            "右侧标号与编辑面板（\(bind(.toggleRightPanel))）：支持顺序/分组浏览、左右分栏或上下堆叠样式；底部为原生 NSTextView 编辑器，常驻 ⓘ 高频快捷键速查按钮。",
                            "原生全屏自动隐藏标题栏：进入全屏后自动隐藏顶部标题栏，并在画布右上角呈现闲置淡化的毛玻璃工具胶囊（含未保存圆点提醒）。",
                        ],
                        tip: "将 .txt、.json、.proofread.json、.bak、图片文件夹或单张图片直接拖入主窗口即可快速打开或导入。"
                    ),
                    HelpSection(
                        id: "ov-formats",
                        heading: "支持的文件格式",
                        bullets: [
                            "LabelPlus 纯文本（.txt）：单份 UTF-8 BOM、4 位小数归一化坐标，兼容 Photoshop LabelPlus 脚本与各平台嵌字工具。",
                            "MEO JSON（.json）：兼容带分组颜色与页面顺序的 MEO 翻译工程格式。",
                            "v2 校对工程（.proofread.json）：双层校对工程，内部冻结原翻译基准层并记录可编辑校对层，按 ⌘S 自动双写工程与配套 .txt。",
                            "自动备份（.bak / .proofread.json.bak）：按源文件独立存放于 backup/<文件名>/ 目录，自动保留最近 20 份。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .translation,
                title: "一般翻译工作流",
                summary: "从新建文档、管理图片、高效打标录入到按模板导出嵌字稿的完整流程。",
                sections: [
                    HelpSection(
                        id: "tr-create",
                        heading: "新建、打开与项目图片管理",
                        bullets: [
                            "新建翻译（⌘N）：选择图片文件夹后按自然顺序（1.jpg, 2.jpg, 10.jpg）自动建页，并套用「设置 → 分组」中的预设分组与颜色。",
                            "打开文档（⌘O）：自动识别 .txt / .json / .proofread.json 并恢复上次停留页码与标号；打开 .txt 时自动探测同目录伴生 .proofread.json 校对工程。",
                            "图片工具：在「编辑」菜单中可打开原生双框穿梭器管理项目图片、添加外部图片（含重名缩略图对比冲突解决），或使用「智能匹配图片文件名」批量对齐改名后的图源。",
                        ]
                    ),
                    HelpSection(
                        id: "tr-label-input",
                        heading: "标号模式与输入模式高效节奏",
                        paragraphs: [
                            "常规与经典模式下，画布聚焦时按 \(bind(.modeToggle))（任意时刻按 ⇧⌘M）在「标号模式」与「输入模式」之间切换。",
                        ],
                        bullets: [
                            "标号模式：左键单击空白处直接新增标号；画布聚焦时按数字键 1–9（10 组以上按 0xx）快速切组；普通右键点标号直接删除（双栏校对下为弹出菜单）。",
                            "输入模式：双击或 ⌘ + 单击空白处新增标号；打字过程中可直接按 ⌘1–⌘8 快速切换当前标号分组（不冲突 ⌘9 适应窗口）。",
                            "连续录入：写完一条按 \(bind(.labelNextCross)) 自动跳至下一条并跨页；拖动标号圆点移动位置，\(bind(.labelIndexPrev)) / \(bind(.labelIndexNext)) 调序，\(bind(.labelGroupPrev)) / \(bind(.labelGroupNext)) 换组，\(bind(.labelMarkToggle)) 打书签标记。",
                            "连字与快捷输入：输入反斜杠 \\ 触发词即时替换（如 \\( → 「、\\) → 」、\\star → ☆），或在编辑框右键唤起「快捷输入」菜单。",
                        ]
                    ),
                    HelpSection(
                        id: "tr-export",
                        heading: "保存与模板导出",
                        bullets: [
                            "保存（⌘S）与另存为（⇧⌘S）：全程采用原子写入，防止异常中断损坏原稿。",
                            "导出 LP（⌘E）与导出当前页（\(bind(.exportCurrentPageLP))）：支持「设置 → 导出」中的命名模板（%FILE%、%DIR%、%PROJECT%），一键输出标准嵌字交付稿。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .proofread,
                title: "v2 校对工程",
                summary: "双层无损校对、逐字 Diff 高亮、软删恢复与外部 LP 对账回流。",
                sections: [
                    HelpSection(
                        id: "pr-create",
                        heading: "创建、打开或迁移校对工程",
                        bullets: [
                            "由翻译稿创建：点击工具栏「校对」进入单页入口，自动锁定原翻译稿为只读基准层，生成 .proofread.json 与配套 .txt（支持自定义输出文件名与独立工程名，严禁覆盖原稿）。",
                            "旧双 .txt 升级迁移：可将既有的原翻译 .txt + 校对 .txt（及可选 .review.json）通过坐标与文本相似度匹配一键升级为 v2 校对工程。",
                            "视图切换：工具栏提供「筛选（全部/差异/未校对/已完成）」、「沉浸切换（\(bind(.proofreadTogglePresentation))）」与纯单体「校对」菜单（含切换隐藏参照单栏、批量确认、写入目标子菜单）。",
                        ]
                    ),
                    HelpSection(
                        id: "pr-workflow",
                        heading: "逐条核对、Diff 跳转与软删恢复",
                        bullets: [
                            "确认并下一条（\(bind(.labelNextCross))）：将当前标号标为已确认 ✓ 并跳至下一条未校对标号（可在「设置 → 模式」中关闭自动确认改为仅跳转）。",
                            "切换确认（\(bind(.proofreadToggleDone))）与差异跳转（\(bind(.proofreadPrevDiff)) / \(bind(.proofreadNextDiff))）：快速定位所有改动、新增与软删条目；修改已确认标号译文会自动取消确认防漏检。",
                            "一键还原原译文（\(bind(.proofreadRevertRef))）：立即恢复为冻结的原翻译稿内容；编辑区上方提供基于 Unicode 字素簇切分的逐字 Diff 对比区（竖向分隔条可拖曳调高、双击复位）。",
                            "无损软删除：删除来自原翻译稿的标号会转为软删（活跃标号序号自动连续顺延，画布保留红色虚线残影）；双击红虚线残影或在列表中点击「恢复标号」即可原位还原。校对期新增的标号则直接物理移除。",
                        ]
                    ),
                    HelpSection(
                        id: "pr-reconcile",
                        heading: "外部 LP 对账回流（Reconcile）",
                        paragraphs: [
                            "若协作者在外部修改了配套 .txt，再次打开 .proofread.json 时引擎会自动执行对账：",
                        ],
                        bullets: [
                            "小幅明确改动自动回流至内存并合并为单步 ⌘Z 可撤销命令，绝不自动写盘。",
                            "大幅改动、模糊匹配或增删标号弹出逐条勾选审核窗，由你决定采纳哪些修改。",
                            "隐藏元数据 .<工程名>.meta.json 以相对路径记录绑定关系与上次同步摘要，跨目录/发给队友协作仍持续保护原翻译稿，并防止过期的旧 .txt 反向覆盖新工程。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .focus,
                title: "沉浸校对模式",
                summary: "全幅无干扰画布、自由拖动悬浮校对卡、镜像翻转与长按 ⌥ 原图预览。",
                sections: [
                    HelpSection(
                        id: "fc-enter",
                        heading: "进入与核心布局",
                        paragraphs: [
                            "在任意校对工程中按 \(bind(.proofreadTogglePresentation)) 或点击工具栏切换按钮进入沉浸校对模式。左右侧栏默认收起，画面铺满整个窗口，原译 Diff 与单编辑器收敛进锚定于标号旁的悬浮校对卡。",
                        ],
                        bullets: [
                            "自由拖动与复位：拖动浮卡顶边手柄微调相对标号的偏移并自动记忆，双击手柄或点击复位按钮回到默认位置。",
                            "一键镜像翻转（\(bind(.focusMirrorCard))）：瞬间将浮卡翻转至标号定位锚点的另一侧，彻底避开关键漫画画面。",
                            "按需抽屉与搜索结果：通过画布左右边缘拉手（或 \(bind(.toggleLeftSidebar)) / \(bind(.toggleRightPanel))）随时拉出缩略图与标号抽屉；按 ⌘F 搜索时右侧抽屉支持「当前页标号 | 搜索结果」全高切换。",
                        ]
                    ),
                    HelpSection(
                        id: "fc-preview",
                        heading: "长按 ⌥ 原图预览与防误触机制",
                        bullets: [
                            "长按纯 ⌥（Option）约 230ms：悬浮校对卡、角落 HUD 与标号圆点同步淡出，方便查看纯净原图；松手即刻恢复（在中文输入法组合态、滚轮缩放或点开菜单时自动安全抑制）。",
                            "防误触打点：沉浸模式下画布普通单击不会误添标号，固定使用 ⌘ + 左键新增标号、⌘ + 右键直接软删，并禁用 Tab / ⇧⌘M 切换工作模式。",
                        ],
                        tip: "配合「设置 → 模式 → 沉浸校对标号定位锚点」，可将目标标号固定定位在画布偏左或偏右，让悬浮卡天然落在大片留白区。"
                    ),
                ]
            ),
            HelpChapter(
                id: .tools,
                title: "查找替换与效率工具",
                summary: "全项目正则查找替换、多引擎简繁转换、格式检查与多译文合并（均支持单步撤销）。",
                sections: [
                    HelpSection(
                        id: "tl-snr",
                        heading: "全项目查找与替换（⌘F）",
                        bullets: [
                            "按 ⌘F 双向展开/收起内联查找栏（宿主面板折叠时自动展开并聚焦，按 Esc 关闭）；⌘G / ⇧⌘G 跨页跳转命中标号并高亮精确文本片段。",
                            "支持忽略大小写、循环查找与正则表达式（含捕获组替换与语法实时提示）。",
                            "普通翻译与 v2 校对工程均支持「全部替换」（校对工程自动跳过软删标号），合并为单步 ⌘Z 撤销。",
                        ]
                    ),
                    HelpSection(
                        id: "tl-script-format",
                        heading: "简繁转换与格式检查",
                        bullets: [
                            "简繁转换（工具 → 繁体转简体 / 简体转繁体）：支持本地离线 macOS ICU、繁化姬 API（zhconvert.org）与百度翻译 API（密钥加密存放于系统钥匙串 Keychain），普通文档与 v2 校对工程均支持单步撤销。",
                            "格式检查（工具 → 格式检查）：自动检测并一键修复多余空行、连续半角句点（../...）与连续全角句号（。。/。。。）；可在「设置 → 常规」开启保存前自动检查。",
                        ]
                    ),
                    HelpSection(
                        id: "tl-merge",
                        heading: "合并多个翻译文件（⇧⌘O）",
                        bullets: [
                            "通过「文件 → 打开多个翻译文件…」或一次拖入多份翻译稿启动合并向导。",
                            "先选定图片目录再载入多份 .txt / MEO .json，按相对路径优先、基名兜底自动对齐（兼容 Windows 反斜杠路径与子目录同名页），重叠冲突页可视化挑选来源并自动重映射分组。",
                            "合并后可直接「合并并进入编辑」或「合并并创建校对工程…」。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .canvasAndSettings,
                title: "画布锚点与偏好设置",
                summary: "自由舞台留白、自定义定位锚点、三套画布舞台样式与 8 项原生设置分组。",
                sections: [
                    HelpSection(
                        id: "cs-anchor",
                        heading: "自由舞台留白与自定义标号定位锚点",
                        paragraphs: [
                            "在「设置（⌘,）→ 模式」中可分别配置经典模式与沉浸校对模式的标号定位锚点，点击「在画布上点选位置…」即可进入可视化全屏安全十字准星点选。",
                        ],
                        bullets: [
                            "启用「自由舞台留白（Overscroll）」后，即便位于漫画四角边缘的气泡也能无阻拦平滑居中至目标锚点。",
                            "经典与沉浸两套锚点互不干扰，随时可一键重置居中。",
                        ]
                    ),
                    HelpSection(
                        id: "cs-appearance",
                        heading: "外观、护眼压暗与 8 项设置总览",
                        bullets: [
                            "通用：三语即时切换（简/繁/英）、浅/深/跟随系统外观、3 套独立画布舞台（系统默认 / 暗房模式 / 暖纸模式 + 暖色编辑区）、列表密度与标签栏样式（左右分栏 / 上下堆叠）、深色模式画布压暗（5%–50%，默认 15%）、编辑器字号（12–48 pt，亦可在编辑区 ⌘/⌃ + 滚轮缩放）。",
                            "分组 / 标号外观：管理默认预设分组并一键同步颜色至当前文档；在实时预览画布上调节圆点半径、透明度与四角取景框/锁定波纹选中高亮。",
                            "连字与快捷输入 / 快捷键：单表统一管理 \\ 连字与右键快捷输入项（自动提示前缀遮蔽）；交互式快捷键说明书支持 6 大分类筛选、搜索、冲突横幅与录制自定义。",
                            "导出 / 模式 / 工具：导出命名模板实时预览、缩放策略、双自定义锚点、校对 ⌘↩ 自动确认开关及简繁转换引擎设置。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .shortcuts,
                title: "快捷键与鼠标手势",
                summary: "实时反映你当前生效的自定义快捷键绑定，可在「设置（⌘,）→ 快捷键」自由修改。",
                sections: [
                    HelpSection(
                        id: "sc-files",
                        heading: "文件、视图与窗口",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-new", keys: "⌘N / ⌘O / ⇧⌘O", description: "新建翻译 / 打开文档 / 合并多个翻译文件"),
                            HelpShortcutRow(id: "s-save", keys: "⌘S / ⇧⌘S", description: "保存 / 另存为"),
                            HelpShortcutRow(id: "s-export", keys: "⌘E / \(bind(.exportCurrentPageLP))", description: "导出 LP 文件 / 导出当前页为 LP"),
                            HelpShortcutRow(id: "s-undo", keys: "⌘Z / ⇧⌘Z", description: "撤销 / 重做（含批量替换、简繁转换、格式修复与对账回流）"),
                            HelpShortcutRow(id: "s-find", keys: "⌘F / ⌘G / ⇧⌘G", description: "开关查找替换栏 / 下一个 / 上一个匹配"),
                            HelpShortcutRow(id: "s-panels", keys: "\(bind(.toggleLeftSidebar)) / \(bind(.toggleRightPanel))", description: "展开或收起左侧缩略图侧栏 / 右侧面板"),
                            HelpShortcutRow(id: "s-zoom", keys: "\(bind(.canvasZoom100)) / \(bind(.canvasZoomFit))", description: "画布缩放到 100% / 适应窗口"),
                            HelpShortcutRow(id: "s-prefs", keys: "⌘,", description: "打开偏好设置（含完整快捷键说明书与自定义录制）"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-nav",
                        heading: "标号导航、编辑与分组",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-mode", keys: "\(bind(.modeToggle)) / ⇧⌘M", description: "切换标号模式 ↔ 输入模式（沉浸模式下禁用）"),
                            HelpShortcutRow(id: "s-digit", keys: "1–9 / 0xx", description: "画布聚焦时快速切换当前激活分组"),
                            HelpShortcutRow(id: "s-cmd-digit", keys: "⌘1–⌘8", description: "编辑时快速更改当前标号所属分组（1–8 组）"),
                            HelpShortcutRow(id: "s-lbl", keys: "\(bind(.labelPrev)) / \(bind(.labelNext))", description: "上一条 / 下一条标号（支持跨页）"),
                            HelpShortcutRow(id: "s-cross", keys: "\(bind(.labelNextCross)) / \(bind(.labelPrevCross))", description: "下一条（校对模式自动确认并跳下一未校对）/ 上一条标号"),
                            HelpShortcutRow(id: "s-pic", keys: "\(bind(.picPrevArrow)) / \(bind(.picNextArrow)) 或 \(bind(.picPrevCanvas)) / \(bind(.picNextCanvas))", description: "上一张 / 下一张图片"),
                            HelpShortcutRow(id: "s-order", keys: "\(bind(.labelIndexPrev)) / \(bind(.labelIndexNext))", description: "将当前标号顺序前移 / 后移一位"),
                            HelpShortcutRow(id: "s-group", keys: "\(bind(.labelGroupPrev)) / \(bind(.labelGroupNext))", description: "切换当前标号至上一 / 下一分组"),
                            HelpShortcutRow(id: "s-mark", keys: bind(.labelMarkToggle), description: "标记 / 取消标记当前标号（书签）"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-proofread",
                        heading: "校对与沉浸模式专属",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-focus", keys: bind(.proofreadTogglePresentation), description: "切换沉浸校对模式 ↔ 经典分栏校对模式"),
                            HelpShortcutRow(id: "s-mirror", keys: bind(.focusMirrorCard), description: "沉浸模式：镜像翻转悬浮校对卡至锚点另一侧"),
                            HelpShortcutRow(id: "s-raw", keys: "长按 ⌥ (230ms)", description: "沉浸模式：临时淡出浮卡与标号预览纯净原图"),
                            HelpShortcutRow(id: "s-done", keys: bind(.proofreadToggleDone), description: "切换当前标号「已确认 ✓」状态"),
                            HelpShortcutRow(id: "s-diff", keys: "\(bind(.proofreadPrevDiff)) / \(bind(.proofreadNextDiff))", description: "跳至上一条 / 下一条差异标号"),
                            HelpShortcutRow(id: "s-revert", keys: bind(.proofreadRevertRef), description: "还原当前标号为原翻译稿文本"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-mouse",
                        heading: "画布与编辑器鼠标手势",
                        shortcutRows: [
                            HelpShortcutRow(id: "m-add", keys: "单击 / 双击 / ⌘+单击", description: "标号模式单击、输入模式双击或 ⌘+单击、沉浸模式 ⌘+单击新增标号"),
                            HelpShortcutRow(id: "m-del", keys: "右键 / ⌘+右键", description: "普通标号模式右键直接删标；输入/双栏/沉浸模式右键开菜单、⌘+右键直接删标"),
                            HelpShortcutRow(id: "m-pan", keys: "Space+拖动 / 中键 / 空白拖动", description: "360° 自由平移画布"),
                            HelpShortcutRow(id: "m-zoom", keys: "捏合 / ⌘+滚轮", description: "以光标为中心缩放画布（按住 ⇧ 加速）"),
                            HelpShortcutRow(id: "m-restore", keys: "双击红色虚线残影", description: "原位无损恢复被软删的原翻译标号"),
                            HelpShortcutRow(id: "m-font", keys: "编辑框 ⌘/⌃+滚轮", description: "实时放大 / 缩小译文编辑器字号"),
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .faq,
                title: "自动备份与常见问题",
                summary: "了解成对备份机制、跨设备协作注意事项以及常见提示的处理方式。",
                sections: [
                    HelpSection(
                        id: "faq-backup",
                        heading: "自动备份与数据安全",
                        bullets: [
                            "开启「自动备份」后，文档处于未保存修改状态时每 3 分钟自动写入 <目录>/backup/<原文件名>/，按文件隔离滚动保留最近 20 份。",
                            "v2 校对工程自动按同一时间戳成对备份 .proofread.json.bak 与 .txt.bak；打开文档时若发现更新且内容不同的备份会自动提示恢复，也可随时通过「文件 → 从备份中恢复…」手动选取。",
                            "原子写入兼容 exFAT / FAT32 / SMB 外接盘与共享卷，异常中断自动回滚临时文件。",
                        ]
                    ),
                    HelpSection(
                        id: "faq-qa",
                        heading: "常见问题解答",
                        bullets: [
                            "为什么 v2 校对工程不能增删页或增删分组？——因为内部冻结了原翻译基准层以保证映射精确；但查找全部替换、格式一键修复、全项目简繁转换均已全面开放并支持单步撤销。",
                            "打开校对工程顶部弹出橙色警示条并锁定保存？——同目录存在同名 .txt 但缺少 .<工程名>.meta.json 元数据，系统怀疑该 .txt 为只读原稿并主动拦截防覆盖。点击警示条右侧「指定配套校对稿路径…」即可恢复。",
                            "如何把校对工程打包发给队友？——直接打包整个章节文件夹（包含隐藏的 .<工程名>.meta.json），队友打开 .proofread.json 即可保留相对路径绑定与原稿保护。",
                            "误删原翻译标号怎么办？——按 ⌘Z 撤销，或在画布双击红色虚线残影 / 在列表选中后点击「恢复标号」即可原位无损还原。",
                        ]
                    ),
                ]
            ),
        ]
    }

    // MARK: - 繁體中文

    private static func zhHantChapters(bind: (ShortcutActionID) -> String) -> [HelpChapter] {
        [
            HelpChapter(
                id: .overview,
                title: "介面與核心概念",
                summary: "快速熟悉 LabelPlus 2.0 的三欄可收合工作區、原生全螢幕模式與支援的檔案格式。",
                sections: [
                    HelpSection(
                        id: "ov-layout",
                        heading: "三欄可收合工作區與原生全螢幕",
                        paragraphs: [
                            "LabelPlus 採用原生 macOS 三欄佈局，所有側欄寬度與分欄比例皆會自動記憶。未開啟檔案時，主畫布顯示空白啟動台，可直接新建翻譯、開啟文件、開始校對或點選最近開啟紀錄。",
                        ],
                        bullets: [
                            "左側頁面縮圖側欄（\(bind(.toggleLeftSidebar))）：附帶邊緣隱藏拉手，顯示頁碼縮圖、校對進度副標題，並啟用 ±3 頁背景滑動視窗預載。",
                            "中央自由畫布舞台：360° 無軸鎖平移、游標錨點縮放、超長條漫自動切換瓦片渲染（>8192pt）與四角圓弧取景器式標號高亮。",
                            "右側標號與編輯面板（\(bind(.toggleRightPanel))）：支援順序/分組瀏覽、左右分欄或上下堆疊樣式；底部為原生 NSTextView 編輯器，常駐 ⓘ 高頻快速鍵速查按鈕。",
                            "原生全螢幕自動隱藏標題列：進入全螢幕後自動隱藏頂部標題列，並在畫布右上角呈現閒置淡化的毛玻璃工具膠囊（含未儲存圓點提醒）。",
                        ],
                        tip: "將 .txt、.json、.proofread.json、.bak、圖片資料夾或單張圖片直接拖入主視窗即可快速開啟或匯入。"
                    ),
                    HelpSection(
                        id: "ov-formats",
                        heading: "支援的檔案格式",
                        bullets: [
                            "LabelPlus 純文字（.txt）：單份 UTF-8 BOM、4 位小數正規化座標，相容 Photoshop LabelPlus 腳本與各平台嵌字工具。",
                            "MEO JSON（.json）：相容含分組顏色與頁面順序的 MEO 翻譯專案格式。",
                            "v2 校對專案（.proofread.json）：雙層校對專案，內部凍結原翻譯基準層並記錄可編輯校對層，按 ⌘S 自動雙寫專案與配套 .txt。",
                            "自動備份（.bak / .proofread.json.bak）：依來源檔獨立存放於 backup/<檔名>/ 目錄，自動保留最近 20 份。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .translation,
                title: "一般翻譯工作流程",
                summary: "從新建文件、管理圖片、高效打標錄入到依範本匯出嵌字稿的完整流程。",
                sections: [
                    HelpSection(
                        id: "tr-create",
                        heading: "新建、開啟與專案圖片管理",
                        bullets: [
                            "新建翻譯（⌘N）：選擇圖片資料夾後依自然順序自動建頁，並套用「設定 → 分組」中的預設分組與顏色。",
                            "開啟文件（⌘O）：自動辨識 .txt / .json / .proofread.json 並恢復上次停留頁碼與標號；開啟 .txt 時自動偵測同目錄伴生 .proofread.json 校對專案。",
                            "圖片工具：在「編輯」選單中可開啟原生雙框穿梭器管理專案圖片、加入外部圖片（含重名縮圖對比衝突處理），或使用「智慧比對圖片檔名」批次對齊改名後的圖源。",
                        ]
                    ),
                    HelpSection(
                        id: "tr-label-input",
                        heading: "標號模式與輸入模式高效節奏",
                        paragraphs: [
                            "一般與經典模式下，畫布聚焦時按 \(bind(.modeToggle))（任意時刻按 ⇧⌘M）在「標號模式」與「輸入模式」之間切換。",
                        ],
                        bullets: [
                            "標號模式：左鍵單擊空白處直接新增標號；畫布聚焦時按數字鍵 1–9（10 組以上按 0xx）快速切組；一般右鍵點標號直接刪除（雙欄校對下為開啟右鍵選單）。",
                            "輸入模式：雙擊或 ⌘ + 單擊空白處新增標號；打字過程中可直接按 ⌘1–⌘8 快速切換目前標號分組（不衝突 ⌘9 適應視窗）。",
                            "連續錄入：寫完一條按 \(bind(.labelNextCross)) 自動跳至下一條並跨頁；拖曳標號圓點移動位置，\(bind(.labelIndexPrev)) / \(bind(.labelIndexNext)) 調序，\(bind(.labelGroupPrev)) / \(bind(.labelGroupNext)) 換組，\(bind(.labelMarkToggle)) 切換書籤標記。",
                            "連字與快捷輸入：輸入反斜線 \\ 觸發詞即時替換（如 \\( → 「、\\) → 」、\\star → ☆），或在編輯框右鍵喚起「快捷輸入」選單。",
                        ]
                    ),
                    HelpSection(
                        id: "tr-export",
                        heading: "儲存與範本匯出",
                        bullets: [
                            "儲存（⌘S）與另存新檔（⇧⌘S）：全程採用原子寫入，避免異常中斷損毀原稿。",
                            "匯出 LP（⌘E）與匯出目前頁（\(bind(.exportCurrentPageLP))）：支援「設定 → 匯出」中的命名範本（%FILE%、%DIR%、%PROJECT%），一鍵輸出標準嵌字交付稿。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .proofread,
                title: "v2 校對專案",
                summary: "雙層無損校對、逐字 Diff 高亮、軟刪還原與外部 LP 對帳回流。",
                sections: [
                    HelpSection(
                        id: "pr-create",
                        heading: "建立、開啟或升級校對專案",
                        bullets: [
                            "由翻譯稿建立：點擊工具列「校對」進入單頁入口，自動鎖定原翻譯稿為唯讀基準層，產生 .proofread.json 與配套 .txt（支援自訂輸出檔名與獨立專案名，嚴禁覆蓋原稿）。",
                            "舊雙 .txt 升級遷移：可將既有的原翻譯 .txt + 校對 .txt（及選用 .review.json）透過座標與文字相似度比對一鍵升級為 v2 校對專案。",
                            "檢視切換：工具列提供「篩選（全部/差異/未校對/已完成）」、「沉浸切換（\(bind(.proofreadTogglePresentation))）」與純單體「校對」選單。",
                        ]
                    ),
                    HelpSection(
                        id: "pr-workflow",
                        heading: "逐條核對、Diff 跳轉與軟刪還原",
                        bullets: [
                            "確認並下一條（\(bind(.labelNextCross))）：將目前標號標為已確認 ✓ 並跳至下一條未校對標號（可在「設定 → 模式」關閉自動確認改為僅跳轉）。",
                            "切換確認（\(bind(.proofreadToggleDone))）與差異跳轉（\(bind(.proofreadPrevDiff)) / \(bind(.proofreadNextDiff))）：快速定位所有改動、新增與軟刪項目；修改已確認譯文會自動取消確認防漏檢。",
                            "一鍵還原原譯文（\(bind(.proofreadRevertRef))）：立即回復為凍結的原翻譯稿文字；編輯區上方提供基於 Unicode 字素簇切分的逐字 Diff 對比區。",
                            "無損軟刪除：刪除來自原翻譯稿的標號會轉為軟刪（活躍標號序號連續順延，畫布保留紅色虛線殘影）；雙擊紅虛線殘影或在列表點擊「還原標號」即可原位復原。",
                        ]
                    ),
                    HelpSection(
                        id: "pr-reconcile",
                        heading: "外部 LP 對帳回流（Reconcile）",
                        bullets: [
                            "小幅明確改動自動回流至記憶體並合併為單步 ⌘Z 可還原指令，絕不自動寫入磁碟。",
                            "大幅改動、模糊比對或增刪標號會彈出逐條勾選審核視窗，由你決定採納項目。",
                            "隱藏中繼資料 .<專案名>.meta.json 以相對路徑記錄綁定關係與上次同步摘要，跨目錄協作持續保護原翻譯稿，並防止過期舊 .txt 覆蓋新專案。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .focus,
                title: "沉浸校對模式",
                summary: "全幅無干擾畫布、自由拖曳懸浮校對卡、鏡像翻轉與長按 ⌥ 原圖預覽。",
                sections: [
                    HelpSection(
                        id: "fc-enter",
                        heading: "進入與核心佈局",
                        paragraphs: [
                            "在任意校對專案中按 \(bind(.proofreadTogglePresentation)) 或點擊工具列按鈕進入沉浸校對模式。左右側欄預設收合，原譯 Diff 與單一編輯器收斂至錨定於標號旁的懸浮校對卡。",
                        ],
                        bullets: [
                            "自由拖曳與重設：拖曳浮卡頂邊手柄微調相對標號的偏移並自動記憶，雙擊手柄或點擊重設按鈕回復預設位置。",
                            "一鍵鏡像翻轉（\(bind(.focusMirrorCard))）：瞬間將浮卡翻轉至標號定位錨點的另一側，徹底避開關鍵畫面。",
                            "按需抽屜與搜尋結果：透過畫布左右邊緣拉手（或 \(bind(.toggleLeftSidebar)) / \(bind(.toggleRightPanel))）拉出抽屜；按 ⌘F 搜尋時右側抽屜支援「目前頁標號 | 搜尋結果」全高切換。",
                        ]
                    ),
                    HelpSection(
                        id: "fc-preview",
                        heading: "長按 ⌥ 原圖預覽與防誤觸機制",
                        bullets: [
                            "長按純 ⌥（Option）約 230ms：懸浮校對卡、角落 HUD 與標號圓點同步淡出以檢視純淨原圖；放開立即恢復。",
                            "防誤觸打點：沉浸模式下畫布一般單擊不會誤添標號，固定使用 ⌘ + 左鍵新增標號、⌘ + 右鍵直接軟刪，並停用 Tab / ⇧⌘M 切換工作模式。",
                        ],
                        tip: "搭配「設定 → 模式 → 沉浸校對標號定位錨點」，可將目標標號固定於畫布偏左或偏右，讓浮卡自然落在留白區。"
                    ),
                ]
            ),
            HelpChapter(
                id: .tools,
                title: "尋找取代與效率工具",
                summary: "全專案正規表示式尋找取代、多引擎簡繁轉換、格式檢查與多譯文合併。",
                sections: [
                    HelpSection(
                        id: "tl-snr",
                        heading: "全專案尋找與取代（⌘F）",
                        bullets: [
                            "按 ⌘F 雙向展開/收合內嵌尋找列（宿主面板收合時自動展開並聚焦，按 Esc 關閉）；⌘G / ⇧⌘G 跨頁跳轉命中並精準高亮。",
                            "支援忽略大小寫、循環尋找與正規表示式；一般翻譯與 v2 校對專案皆支援「全部取代」（單步 ⌘Z 還原）。",
                        ]
                    ),
                    HelpSection(
                        id: "tl-script-format",
                        heading: "簡繁轉換與格式檢查",
                        bullets: [
                            "簡繁轉換：支援本機離線 macOS ICU、繁化姬 API（zhconvert.org）與百度翻譯 API（金鑰加密儲存於系統鑰匙圈 Keychain），支援單步還原。",
                            "格式檢查：自動偵測並一鍵修正多餘空行、連續半形句點（../...）與連續全形句號（。。/。。。），可於「設定 → 一般」啟用儲存前自動檢查。",
                        ]
                    ),
                    HelpSection(
                        id: "tl-merge",
                        heading: "合併多個翻譯檔案（⇧⌘O）",
                        bullets: [
                            "透過「檔案 → 開啟多個翻譯檔案…」或一次拖入多份翻譯稿啟動合併精靈，自動依相對路徑與檔名對齊圖片、處理重疊衝突並重映射分組。",
                            "合併後可直接「合併並進入編輯」或「合併並建立校對專案…」。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .canvasAndSettings,
                title: "畫布錨點與偏好設定",
                summary: "自由舞台留白、自訂定位錨點、三套畫布舞台樣式與 8 項原生設定分組。",
                sections: [
                    HelpSection(
                        id: "cs-anchor",
                        heading: "自由舞台留白與自訂定位錨點",
                        paragraphs: [
                            "在「設定（⌘,）→ 模式」中可分別設定經典模式與沉浸校對模式的標號定位錨點，點擊「在畫布上點選位置…」進入視覺化十字準星點選。",
                        ],
                        bullets: [
                            "啟用「自由舞台留白（Overscroll）」後，角落邊緣氣泡也能無阻攔平滑平移至目標錨點。",
                            "經典與沉浸兩套錨點各自獨立，隨時可一鍵重設置中。",
                        ]
                    ),
                    HelpSection(
                        id: "cs-appearance",
                        heading: "外觀、護眼壓暗與 8 項設定總覽",
                        bullets: [
                            "一般：三語即時切換、淺/深/跟隨系統外觀、3 套獨立畫布舞台（系統預設 / 暗房模式 / 暖紙模式）、列表密度與標籤欄樣式（左右分欄 / 上下堆疊）、深色模式畫布壓暗（5%–50%）、編輯器字級（12–48 pt）。",
                            "分組 / 標號外觀：管理預設分組並一鍵同步顏色至目前文件；在即時預覽畫布調整圓點半徑、透明度與選取高亮樣式。",
                            "連字與快捷輸入 / 快速鍵：單表管理 \\ 連字與右鍵快捷輸入；互動式快速鍵說明書支援 6 大分類篩選、搜尋與錄製自訂。",
                            "匯出 / 模式 / 工具：匯出命名範本即時預覽、縮放策略、雙自訂錨點、校對 ⌘↩ 自動確認開關及簡繁轉換引擎設定。",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .shortcuts,
                title: "快速鍵與滑鼠手勢",
                summary: "即時反映你目前生效的自訂快速鍵綁定，可於「設定（⌘,）→ 快速鍵」自由修改。",
                sections: [
                    HelpSection(
                        id: "sc-files",
                        heading: "檔案、檢視與視窗",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-new", keys: "⌘N / ⌘O / ⇧⌘O", description: "新建翻譯 / 開啟文件 / 合併多個翻譯檔案"),
                            HelpShortcutRow(id: "s-save", keys: "⌘S / ⇧⌘S", description: "儲存 / 另存新檔"),
                            HelpShortcutRow(id: "s-export", keys: "⌘E / \(bind(.exportCurrentPageLP))", description: "匯出 LP 檔案 / 匯出目前頁為 LP"),
                            HelpShortcutRow(id: "s-undo", keys: "⌘Z / ⇧⌘Z", description: "還原 / 重做"),
                            HelpShortcutRow(id: "s-find", keys: "⌘F / ⌘G / ⇧⌘G", description: "開關尋找取代列 / 下一個 / 上一個項目"),
                            HelpShortcutRow(id: "s-panels", keys: "\(bind(.toggleLeftSidebar)) / \(bind(.toggleRightPanel))", description: "展開或收合左側縮圖側欄 / 右側面板"),
                            HelpShortcutRow(id: "s-zoom", keys: "\(bind(.canvasZoom100)) / \(bind(.canvasZoomFit))", description: "畫布縮放到 100% / 符合視窗"),
                            HelpShortcutRow(id: "s-prefs", keys: "⌘,", description: "開啟偏好設定（含完整快速鍵說明書與自訂錄製）"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-nav",
                        heading: "標號導覽、編輯與分組",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-mode", keys: "\(bind(.modeToggle)) / ⇧⌘M", description: "切換標號模式 ↔ 輸入模式（沉浸模式停用）"),
                            HelpShortcutRow(id: "s-digit", keys: "1–9 / 0xx", description: "畫布聚焦時快速切換目前啟用分組"),
                            HelpShortcutRow(id: "s-cmd-digit", keys: "⌘1–⌘8", description: "編輯時快速變更目前標號所屬分組（1–8 組）"),
                            HelpShortcutRow(id: "s-lbl", keys: "\(bind(.labelPrev)) / \(bind(.labelNext))", description: "上一條 / 下一條標號（支援跨頁）"),
                            HelpShortcutRow(id: "s-cross", keys: "\(bind(.labelNextCross)) / \(bind(.labelPrevCross))", description: "下一條（校對模式自動確認並跳下一未校對）/ 上一條標號"),
                            HelpShortcutRow(id: "s-pic", keys: "\(bind(.picPrevArrow)) / \(bind(.picNextArrow)) 或 \(bind(.picPrevCanvas)) / \(bind(.picNextCanvas))", description: "上一張 / 下一張圖片"),
                            HelpShortcutRow(id: "s-order", keys: "\(bind(.labelIndexPrev)) / \(bind(.labelIndexNext))", description: "上移 / 下移目前標號順序"),
                            HelpShortcutRow(id: "s-group", keys: "\(bind(.labelGroupPrev)) / \(bind(.labelGroupNext))", description: "切換目前標號至上一 / 下一分組"),
                            HelpShortcutRow(id: "s-mark", keys: bind(.labelMarkToggle), description: "標記 / 取消標記目前標號（書籤）"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-proofread",
                        heading: "校對與沉浸模式專屬",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-focus", keys: bind(.proofreadTogglePresentation), description: "切換沉浸校對模式 ↔ 經典分欄校對模式"),
                            HelpShortcutRow(id: "s-mirror", keys: bind(.focusMirrorCard), description: "沉浸模式：鏡像翻轉懸浮校對卡至錨點另一側"),
                            HelpShortcutRow(id: "s-raw", keys: "長按 ⌥ (230ms)", description: "沉浸模式：暫時淡出浮卡與標號預覽純淨原圖"),
                            HelpShortcutRow(id: "s-done", keys: bind(.proofreadToggleDone), description: "切換目前標號「已確認 ✓」狀態"),
                            HelpShortcutRow(id: "s-diff", keys: "\(bind(.proofreadPrevDiff)) / \(bind(.proofreadNextDiff))", description: "跳至上一條 / 下一條差異標號"),
                            HelpShortcutRow(id: "s-revert", keys: bind(.proofreadRevertRef), description: "還原目前標號為原翻譯稿文字"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-mouse",
                        heading: "畫布與編輯器滑鼠手勢",
                        shortcutRows: [
                            HelpShortcutRow(id: "m-add", keys: "單擊 / 雙擊 / ⌘+單擊", description: "標號模式單擊、輸入模式雙擊或 ⌘+單擊、沉浸模式 ⌘+單擊新增標號"),
                            HelpShortcutRow(id: "m-del", keys: "右鍵 / ⌘+右鍵", description: "一般標號模式右鍵直接刪標；輸入/雙欄/沉浸模式右鍵開選單、⌘+右鍵直接刪標"),
                            HelpShortcutRow(id: "m-pan", keys: "Space+拖曳 / 中鍵 / 空白拖曳", description: "360° 自由平移畫布"),
                            HelpShortcutRow(id: "m-zoom", keys: "捏合 / ⌘+滾輪", description: "以游標為中心縮放畫布（按住 ⇧ 加速）"),
                            HelpShortcutRow(id: "m-restore", keys: "雙擊紅色虛線殘影", description: "原位無損還原被軟刪的原翻譯標號"),
                            HelpShortcutRow(id: "m-font", keys: "編輯框 ⌘/⌃+滾輪", description: "即時放大 / 縮小譯文編輯器字級"),
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .faq,
                title: "自動備份與常見問題",
                summary: "了解成對備份機制、跨裝置協作注意事項與常見提示的處理方式。",
                sections: [
                    HelpSection(
                        id: "faq-backup",
                        heading: "自動備份與資料安全",
                        bullets: [
                            "啟用「自動備份」後，文件處於未儲存修改狀態時每 3 分鐘自動寫入 <目錄>/backup/<原檔名>/，依檔案隔離捲動保留最近 20 份。",
                            "v2 校對專案自動依同一時間戳記成對備份 .proofread.json.bak 與 .txt.bak；開啟文件時若偵測到較新且內容不同的備份會主動提示還原。",
                            "原子寫入相容 exFAT / FAT32 / SMB 外接硬碟與網路磁碟，異常中斷會自動回復暫存檔。",
                        ]
                    ),
                    HelpSection(
                        id: "faq-qa",
                        heading: "常見問題解答",
                        bullets: [
                            "為何 v2 校對專案無法增刪頁面或分組？——因內部凍結了原翻譯基準層以維持精確對應；但尋找全部取代、格式一鍵修正與全專案簡繁轉換均已開放並支援單步還原。",
                            "開啟校對專案頂部出現橘色警示列並鎖定儲存？——目錄下存在同名 .txt 但缺少 .<專案名>.meta.json，系統懷疑其為唯讀原稿而主動攔截。點擊右側「指定配套校對稿路徑…」即可恢復。",
                            "打包傳給隊友時需注意什麼？——建議打包整個章節資料夾（包含隱藏的 .<專案名>.meta.json），即可保留相對路徑綁定與原稿保護。",
                            "誤刪原翻譯標號怎麼辦？——按 ⌘Z 還原，或在畫布雙擊紅色虛線殘影／於列表點選「還原標號」即可原位復原。",
                        ]
                    ),
                ]
            ),
        ]
    }

    // MARK: - English

    private static func englishChapters(bind: (ShortcutActionID) -> String) -> [HelpChapter] {
        [
            HelpChapter(
                id: .overview,
                title: "Workspace & Concepts",
                summary: "Explore LabelPlus 2.0's collapsible 3-pane layout, native full-screen mode, and supported formats.",
                sections: [
                    HelpSection(
                        id: "ov-layout",
                        heading: "Collapsible Workspace & Native Full Screen",
                        paragraphs: [
                            "LabelPlus uses a native macOS 3-pane workspace that remembers panel widths and split ratios automatically. When no document is open, an interactive launchpad offers quick entry to New Translation, Open File, Start Proofreading, and recent documents.",
                        ],
                        bullets: [
                            "Left Thumbnail Sidebar (\(bind(.toggleLeftSidebar))): Symmetric edge grabber, per-page proofreading progress subtitles, and ±3-page sliding-window background image preloading.",
                            "Center Free Canvas: 360° unconstrained panning, cursor-anchored zooming, automatic CATiledLayer tiling for tall webtoons (>8192pt), and viewfinder-style corner brackets around the active pin.",
                            "Right Label & Editor Panel (\(bind(.toggleRightPanel))): Order or Group browsing, side-by-side or stacked list style, native NSTextView with IME support, and a persistent ⓘ Quick Shortcuts popover.",
                            "Full-Screen Auto-Hide Toolbar: Entering macOS full screen hides the top toolbar and reveals a subtle frosted floating capsule in the top-right corner of the canvas (with an unsaved dirty dot).",
                        ],
                        tip: "Drag any .txt, .json, .proofread.json, .bak file, image folder, or single image directly onto the main window to open or import it."
                    ),
                    HelpSection(
                        id: "ov-formats",
                        heading: "Supported Formats",
                        bullets: [
                            "LabelPlus Text (.txt): Single UTF-8 BOM with 4-decimal normalized coordinates, compatible with Photoshop LabelPlus scripts and scanlation tools.",
                            "MEO JSON (.json): Preserves category colors and page ordering.",
                            "v2 Proofread Project (.proofread.json): Dual-layer project storing a frozen reference translation layer alongside the editable proofread layer; ⌘S atomically writes both JSON and its companion flattened .txt.",
                            "Automatic Backups (.bak / .proofread.json.bak): Isolated per source file under backup/<filename>/, retaining the 20 most recent snapshots.",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .translation,
                title: "Translation Workflow",
                summary: "Create projects, manage images, place labels quickly, and export using naming templates.",
                sections: [
                    HelpSection(
                        id: "tr-create",
                        heading: "Creating, Opening & Managing Images",
                        bullets: [
                            "New Translation (⌘N): Pick an image folder to generate pages in natural sort order (1.jpg, 2.jpg, 10.jpg) using preset categories from Settings → Groups.",
                            "Open Document (⌘O): Automatically detects .txt / .json / .proofread.json, restores your last page and label, and checks for companion .proofread.json projects when opening a .txt file.",
                            "Image Management: Use the Edit menu to manage project pictures with a native dual-list shuttle, import external images with thumbnail conflict resolution, or fuzzy-remap mismatched filenames.",
                        ]
                    ),
                    HelpSection(
                        id: "tr-label-input",
                        heading: "Label Mode vs. Input Mode",
                        paragraphs: [
                            "Press \(bind(.modeToggle)) (when canvas is focused) or ⇧⌘M (anywhere) to toggle between Label Mode and Input Mode in standard and classic workflows.",
                        ],
                        bullets: [
                            "Label Mode: Left-click blank canvas to add a pin; press digits 1–9 (or 0xx for 10+) while canvas is focused to switch groups; plain right-click deletes a pin (outside dual proofread).",
                            "Input Mode: Double-click or ⌘+click canvas to add a pin; press ⌘1–⌘8 while typing to reassign the active label's category without conflicting with ⌘9 Zoom to Fit.",
                            "Rapid Flow: Press \(bind(.labelNextCross)) to advance across pages; drag pins to reposition; use \(bind(.labelIndexPrev))/\(bind(.labelIndexNext)) to reorder, \(bind(.labelGroupPrev))/\(bind(.labelGroupNext)) to cycle groups, and \(bind(.labelMarkToggle)) to bookmark.",
                            "Ligatures & Quick Input: Type \\ triggers (e.g. \\( → 「, \\) → 」, \\star → ☆) for instant replacement, or right-click inside the editor for Quick Input symbols.",
                        ]
                    ),
                    HelpSection(
                        id: "tr-export",
                        heading: "Saving & Template Export",
                        bullets: [
                            "Save (⌘S) & Save As (⇧⌘S): Uses atomic replacement writes to safeguard work against power loss.",
                            "Export LP (⌘E) & Export Current Page (\(bind(.exportCurrentPageLP))): Supports naming templates (%FILE%, %DIR%, %PROJECT%) configured in Settings → Export.",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .proofread,
                title: "v2 Proofread Projects",
                summary: "Dual-layer non-destructive proofreading, grapheme diffing, soft-delete recovery, and external LP reconciliation.",
                sections: [
                    HelpSection(
                        id: "pr-create",
                        heading: "Creating, Opening & Migrating",
                        bullets: [
                            "Create from Translation: Click Proofread in the toolbar to freeze the original translation as a read-only reference layer and create .proofread.json + companion .txt (custom names supported; overwriting the reference file is blocked).",
                            "Migrate Legacy Dual .txt: Upgrade an existing original .txt + proofread .txt pair (plus optional .review.json) into a v2 .proofread.json project in one step.",
                            "Streamlined Toolbar: Filter (All / Diff Only / Unreviewed / Confirmed), Focus toggle (\(bind(.proofreadTogglePresentation))), and a unified Proofread menu with write-target controls.",
                        ]
                    ),
                    HelpSection(
                        id: "pr-workflow",
                        heading: "Review Pipeline, Diffs & Soft Delete",
                        bullets: [
                            "Confirm & Next (\(bind(.labelNextCross))): Marks the current label confirmed ✓ and jumps to the next unreviewed item (auto-confirm can be disabled in Settings → Mode).",
                            "Toggle Confirm (\(bind(.proofreadToggleDone))) & Diff Navigation (\(bind(.proofreadPrevDiff)) / \(bind(.proofreadNextDiff))): Jump directly across modified, added, or soft-deleted labels.",
                            "Revert to Reference (\(bind(.proofreadRevertRef))): Restores the original translation text; the inline diff pane highlights grapheme-level additions and deletions.",
                            "Non-Destructive Soft Delete: Deleting an original label turns it into a red dashed ghost while keeping active label numbers contiguous; double-click the ghost or click Restore in the list to recover it.",
                        ]
                    ),
                    HelpSection(
                        id: "pr-reconcile",
                        heading: "External LP Reconciliation",
                        bullets: [
                            "Small unambiguous edits made to the companion .txt outside LabelPlus reconcile cleanly into memory as a single ⌘Z undoable action without auto-saving.",
                            "Large edits, fuzzy matches, or additions/deletions open a per-item review sheet so you choose what to accept.",
                            "Hidden portable metadata (.<project>.meta.json) stores relative bindings and sync digests to protect reference files across folders and devices.",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .focus,
                title: "Focus Proofreading Mode",
                summary: "Full-bleed distraction-free canvas with a draggable floating card, mirror flip, and hold-⌥ raw preview.",
                sections: [
                    HelpSection(
                        id: "fc-enter",
                        heading: "Full-Bleed Canvas & Floating Card",
                        paragraphs: [
                            "Press \(bind(.proofreadTogglePresentation)) in any proofread project to enter Focus Proofreading. Sidebars collapse away while the diff context and single editor dock cleanly beside your target label.",
                        ],
                        bullets: [
                            "Drag & Reset: Drag the card's top handle to fine-tune its offset relative to the pin (persisted automatically); double-click the handle or click Reset to restore default placement.",
                            "Mirror Flip (\(bind(.focusMirrorCard))): Instantly flips the floating card to the opposite side of the anchor so artwork is never blocked.",
                            "On-Demand Drawers & Search Tab: Pull out left/right drawers via edge grabbers (\(bind(.toggleLeftSidebar)) / \(bind(.toggleRightPanel))); pressing ⌘F lets the right drawer switch full-height between Current Page Labels and Search Results.",
                        ]
                    ),
                    HelpSection(
                        id: "fc-preview",
                        heading: "Hold ⌥ Raw-Image Preview & Accidental-Click Guard",
                        bullets: [
                            "Hold pure ⌥ (Option) for ~230ms to smoothly fade out the floating card, HUD, and pins to inspect raw artwork; release to restore (safely suppressed during IME composition, zoom scrolling, or menu tracking).",
                            "Plain canvas clicks never add accidental pins in Focus Mode: use ⌘+Left Click to add and ⌘+Right Click to soft-delete.",
                        ],
                        tip: "Configure a dedicated Focus Anchor in Settings → Mode to keep target pins anchored on one side while the card rests cleanly on the other."
                    ),
                ]
            ),
            HelpChapter(
                id: .tools,
                title: "Search & Productivity Tools",
                summary: "Project-wide regex search/replace, script conversion, format checker, and multi-file merge.",
                sections: [
                    HelpSection(
                        id: "tl-snr",
                        heading: "Project-Wide Search & Replace (⌘F)",
                        bullets: [
                            "Press ⌘F to toggle the inline search bar (automatically expands and focuses if its host drawer is collapsed; Esc closes); use ⌘G / ⇧⌘G to step through matches across pages.",
                            "Supports case-insensitive search, wrap-around, and regular expressions with capture-group replacement; Replace All works in both translation and v2 proofread projects as a single ⌘Z undo step.",
                        ]
                    ),
                    HelpSection(
                        id: "tl-script-format",
                        heading: "Script Conversion & Format Checker",
                        bullets: [
                            "Simplified ↔ Traditional Conversion: Choose between offline macOS ICU, Fanhuaji API (zhconvert.org), or Baidu Translate API (credentials stored securely in macOS Keychain).",
                            "Format Checker: Scans and one-click fixes extra blank lines, repeated ASCII dots (../...), and repeated CJK periods (。。/。。。); optional pre-save check in Settings → General.",
                        ]
                    ),
                    HelpSection(
                        id: "tl-merge",
                        heading: "Multi-Translation Merge (⇧⌘O)",
                        bullets: [
                            "Combine chapters translated by multiple collaborators via File → Open Multiple Translation Files… or multi-file drag & drop.",
                            "Aligns pages by relative path or basename (Windows backslash compatible), flags overlaps for per-page selection, merges categories cleanly, and lets you open directly for editing or create a v2 proofread project.",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .canvasAndSettings,
                title: "Canvas Anchors & Settings",
                summary: "Free overscroll stage, dual custom anchors, 3 canvas stage styles, and 8 preference sections.",
                sections: [
                    HelpSection(
                        id: "cs-anchor",
                        heading: "Overscroll Stage & Custom Label Anchors",
                        paragraphs: [
                            "Open Settings (⌘,) → Mode to pick independent visual anchors for Classic and Focus proofreading modes via an interactive crosshair overlay on your live canvas.",
                        ],
                        bullets: [
                            "Enabling Free Overscroll Stage allows bubbles near page corners to scroll effortlessly right onto your target anchor.",
                            "Reset either anchor to center at any time.",
                        ]
                    ),
                    HelpSection(
                        id: "cs-appearance",
                        heading: "Appearance & 8 Settings Sections",
                        bullets: [
                            "General: Live language switching (Simplified / Traditional / English), System/Light/Dark appearance, 3 Canvas Stage styles (Default / Darkroom / Warm Paper), list density & stacked/split list style, dark-mode canvas dimming (5%–50%, default 15%), and editor font size (12–48 pt).",
                            "Groups & Label Appearance: Manage preset categories with one-click color sync to the active document; preview pin radius, opacity, and selection highlight live.",
                            "Ligatures & Shortcuts: Unified table for \\ ligatures and Quick Input menu items; interactive Shortcut Guide with 6 categories, search, conflict banners, and live recording.",
                            "Export, Mode & Tools: Export filename templates, zoom strategy, dual anchors, ⌘↩ auto-confirm toggle, and script conversion engines.",
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .shortcuts,
                title: "Shortcuts & Mouse Gestures",
                summary: "Reflects your active custom bindings live. Customize any shortcut in Settings (⌘,) → Shortcuts.",
                sections: [
                    HelpSection(
                        id: "sc-files",
                        heading: "Files, View & Windows",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-new", keys: "⌘N / ⌘O / ⇧⌘O", description: "New Translation / Open / Merge Multiple Files"),
                            HelpShortcutRow(id: "s-save", keys: "⌘S / ⇧⌘S", description: "Save / Save As"),
                            HelpShortcutRow(id: "s-export", keys: "⌘E / \(bind(.exportCurrentPageLP))", description: "Export LP Text / Export Current Page as LP"),
                            HelpShortcutRow(id: "s-undo", keys: "⌘Z / ⇧⌘Z", description: "Undo / Redo (including batch replace, script convert, format fix & reconcile)"),
                            HelpShortcutRow(id: "s-find", keys: "⌘F / ⌘G / ⇧⌘G", description: "Toggle Search & Replace / Next / Previous Match"),
                            HelpShortcutRow(id: "s-panels", keys: "\(bind(.toggleLeftSidebar)) / \(bind(.toggleRightPanel))", description: "Toggle Left Thumbnail Sidebar / Right Inspector Panel"),
                            HelpShortcutRow(id: "s-zoom", keys: "\(bind(.canvasZoom100)) / \(bind(.canvasZoomFit))", description: "Zoom to 100% / Zoom to Fit Window"),
                            HelpShortcutRow(id: "s-prefs", keys: "⌘,", description: "Open Settings (with full interactive Shortcut Guide)"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-nav",
                        heading: "Label Navigation, Editing & Groups",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-mode", keys: "\(bind(.modeToggle)) / ⇧⌘M", description: "Toggle Label Mode ↔ Input Mode (disabled in Focus Mode)"),
                            HelpShortcutRow(id: "s-digit", keys: "1–9 / 0xx", description: "Switch active group when canvas is focused"),
                            HelpShortcutRow(id: "s-cmd-digit", keys: "⌘1–⌘8", description: "Assign current label to group 1–8 while editing"),
                            HelpShortcutRow(id: "s-lbl", keys: "\(bind(.labelPrev)) / \(bind(.labelNext))", description: "Previous / Next Label (cross-page)"),
                            HelpShortcutRow(id: "s-cross", keys: "\(bind(.labelNextCross)) / \(bind(.labelPrevCross))", description: "Next (confirm & jump next unreviewed in proofread) / Previous Label"),
                            HelpShortcutRow(id: "s-pic", keys: "\(bind(.picPrevArrow)) / \(bind(.picNextArrow)) or \(bind(.picPrevCanvas)) / \(bind(.picNextCanvas))", description: "Previous / Next Page"),
                            HelpShortcutRow(id: "s-order", keys: "\(bind(.labelIndexPrev)) / \(bind(.labelIndexNext))", description: "Move current label earlier / later in page order"),
                            HelpShortcutRow(id: "s-group", keys: "\(bind(.labelGroupPrev)) / \(bind(.labelGroupNext))", description: "Cycle current label to previous / next category"),
                            HelpShortcutRow(id: "s-mark", keys: bind(.labelMarkToggle), description: "Toggle bookmark mark on current label"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-proofread",
                        heading: "Proofreading & Focus Mode",
                        shortcutRows: [
                            HelpShortcutRow(id: "s-focus", keys: bind(.proofreadTogglePresentation), description: "Toggle Focus Proofreading ↔ Classic Split Proofreading"),
                            HelpShortcutRow(id: "s-mirror", keys: bind(.focusMirrorCard), description: "Focus Mode: Mirror floating card to opposite side of anchor"),
                            HelpShortcutRow(id: "s-raw", keys: "Hold ⌥ (230ms)", description: "Focus Mode: Fade UI & pins to preview raw artwork"),
                            HelpShortcutRow(id: "s-done", keys: bind(.proofreadToggleDone), description: "Toggle Confirmed ✓ status on current label"),
                            HelpShortcutRow(id: "s-diff", keys: "\(bind(.proofreadPrevDiff)) / \(bind(.proofreadNextDiff))", description: "Jump to Previous / Next Diff Entry"),
                            HelpShortcutRow(id: "s-revert", keys: bind(.proofreadRevertRef), description: "Revert current label to reference translation"),
                        ]
                    ),
                    HelpSection(
                        id: "sc-mouse",
                        heading: "Canvas & Editor Mouse Gestures",
                        shortcutRows: [
                            HelpShortcutRow(id: "m-add", keys: "Click / Double-Click / ⌘+Click", description: "Add pin (Label click, Input double-click or ⌘+click, Focus ⌘+click)"),
                            HelpShortcutRow(id: "m-del", keys: "Right-Click / ⌘+Right-Click", description: "Direct delete in Label mode; context menu in Input/Dual/Focus (⌘+Right-Click deletes directly)"),
                            HelpShortcutRow(id: "m-pan", keys: "Space+Drag / Middle / Blank Drag", description: "360° free canvas panning"),
                            HelpShortcutRow(id: "m-zoom", keys: "Pinch / ⌘+Scroll", description: "Cursor-anchored zoom (hold ⇧ for faster zoom)"),
                            HelpShortcutRow(id: "m-restore", keys: "Double-Click Red Ghost", description: "Non-destructively restore a soft-deleted reference label"),
                            HelpShortcutRow(id: "m-font", keys: "Editor ⌘/⌃+Scroll", description: "Adjust editor font size on the fly"),
                        ]
                    ),
                ]
            ),
            HelpChapter(
                id: .faq,
                title: "Backups & FAQ",
                summary: "Automatic paired backups, cross-device collaboration tips, and common questions.",
                sections: [
                    HelpSection(
                        id: "faq-backup",
                        heading: "Automatic Backups & Atomic Saves",
                        bullets: [
                            "When enabled, modified documents auto-backup every 3 minutes to <dir>/backup/<filename>/, retaining the 20 latest snapshots per file.",
                            "v2 proofread projects save timestamp-paired .proofread.json.bak + .txt.bak snapshots and prompt for recovery if a newer differing backup is found on open.",
                            "Atomic writes automatically adapt to exFAT, FAT32, and SMB shares and roll back cleanly on failure.",
                        ]
                    ),
                    HelpSection(
                        id: "faq-qa",
                        heading: "Frequently Asked Questions",
                        bullets: [
                            "Why are page add/remove and category structure edits locked in v2 proofread projects? — To keep the frozen reference layer aligned 1:1 with the proofread layer. Replace All, Format Fix, and Script Conversion are all supported with single-step undo.",
                            "Why is there an orange warning banner locking Save on a proofread project? — A same-stem .txt exists without .<project>.meta.json metadata, so LabelPlus protects it in case it is your read-only reference translation. Click Retarget Companion LP Path to pick a distinct output .txt.",
                            "How should I share a proofread project with teammates? — Zip the whole chapter folder including the hidden .<project>.meta.json file so relative bindings and reference protection stay intact.",
                            "How do I recover an accidentally deleted reference label? — Press ⌘Z, double-click the red dashed ghost on the canvas, or select it in the table and click Restore.",
                        ]
                    ),
                ]
            ),
        ]
    }
}
