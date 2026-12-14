# LabelPlus App TODO

记录已规划的功能设计、待补齐模块与后续改进项。

## 菜单栏「设置」与偏好系统（参考 LabelPlusFX_New）

> **进度说明**：**第一阶段与第二阶段已全部完成**（菜单入口、本地偏好与 Keychain 凭据持久化、全部 9 个设置分页及底层业务联动均已实现并通过测试）。

### 0. 菜单入口与持久化基础设施

- [x] **接入 macOS 原生「设置…（`⌘,`）」菜单项与设置窗口**：已在 `LabelPlusApp.swift` 中新增 `Settings { SettingsView(...) }` Scene，采用 macOS 原生 `TabView` 偏好设置窗口承载全部 9 个设置分页。
- [x] **配置与运行期偏好持久化层（对应旧版 `Options` / `Settings` / `Preference`）**：
  - 已建立统一的 `AppSettingsStore`（基于 `UserDefaults` JSON 编解码，支持逐字段向前兼容回退、值域钳制与变更广播），敏感 API 凭据通过 `KeychainSecretStore` 安全存入 macOS Keychain。
  - 已持久化底部翻译编辑框字号（支持滑块调节与编辑框内 `⌘ + 滚轮` 缩放）与状态栏显隐（`showStatsBar`）。
- [x] **分栏比例与窗口尺寸记忆增强**：已接入原生 `NSWindow.setFrameAutosaveName` 与 `SplitViewAutosaveAnchor`（`HSplitView` / `VSplitView` 双向分栏比例记忆）。

### 1. 「通用」分页（General）

- [x] **界面语言切换（`CurrentLanguage`）**：支持跟随系统 / 简体中文 / 繁體中文 / English 切换（`AppLanguage` + `L10n` 即时更新菜单与设置页，并写入 `AppleLanguages` 对齐系统原生控件）。
- [x] **自动检查更新（`AutoCheckUpdate`）**：支持启动自动检查 GitHub Releases 新版本（`UpdateCheckerService`）与“7 天后提醒”（`lastUpdateNoticeTimestamp`），并在应用菜单与通用设置页补齐手动「检查更新…」入口。
- [x] **自动打开上一个翻译（`AutoOpenLastFile`）**：已实现 `RecentFileEntry` 最近打开记录（含页码/标号进度保存与恢复）、「文件 → 打开最近的翻译」子菜单及启动自动恢复最近文档。
- [x] **自动检查备份（`AutoCheckBackup`）**：已实现 `BackupManager`（每 3 分钟定时原子写入 `backup/*.bak` 且保留最近 20 份、状态栏显示上次备份时间），打开文件时若检测到更新且内容不同的有效备份则提示恢复（保留原文件保存格式），并补齐「文件 → 从备份中恢复…」。
- [x] **在保存时检查格式错误（`CheckFormatWhenSave`）**：已实现 `FormatCheckerService` 与 `FormatCheckerSheet`（扫描多余空行、英文点号与连续中文句号省略号），支持点击定位、单项更正、一键批量更正（单步 `⌘Z` 撤销）及忽略继续保存，并可在「工具 → 检查译文格式…」手动触发。
- [x] **默认保存格式设置（对应旧版 `UseMeoFileAsDefault`）**：支持配置未命名新翻译首次保存时的默认格式（LP `.txt` / MEO `.json` / SDK `.json`）。
  - *注：旧版“通用”页中的「图片渲染模式（`CurrentPrismMode`：硬件/软件/分块渲染）」系 JavaFX Prism 在 Windows 下的兼容开关，macOS 原生版无需迁移（超大尺寸条漫渲染见下方 #24 `CATiledLayer`）。*

### 2. 「分组」分页（Group — 预设分组管理）

- [x] **预设分组列表配置（`DefaultGroupNameList` / `DefaultGroupColorHexList` / `IsGroupCreateOnNewTrans`）**：
  - 支持增删预设分组行，编辑「分组名称」「分组颜色」及「新建翻译时创建」开关（默认预设：`框内 #FF0000`、`框外 #0000FF`），带实时重名与非法字符校验。
  - **联动新建与导入逻辑**：`DocumentSession.withPresets` 支持新建空白翻译时按勾选预设初始化分组与颜色且不污染撤销栈；打开不含颜色信息的 LP `.txt` 文件时通过 `applyPresetColors` 自动匹配预设同名分组颜色且不置脏文档。

### 3. 「转义」分页（Ligature — 输入转义规则）

- [x] **转义规则管理与编辑器实时替换（`LigatureRules`）**：
  - 设置页支持增删「从 `<触发词>` 到 `<目标字符>`」规则列表及恢复默认（默认：`(...)`→`「...」`、`（...）`→`『...』`、`star`→`⭐`、`square`→`♢`、`heart`→`♡`、`music`→`♪`、`cc`→`◎`、`*`→`※`）。
  - 已在 `MacTextEditor`（`NSTextView`）中实现 `\` 前缀触发的实时转义替换，在中文 IME `hasMarkedText()` 组词态及退格删除下不误触发，替换结果自动纳入 `DocumentSession` 撤销合并栈。

### 4. 「快捷输入」分页（Quick Input — 常用短语/符号）

- [x] **快捷输入列表管理与编辑框右键菜单集成（`QuickInputTexts`）**：
  - 设置页支持增删常用符号与短语及恢复默认。
  - 已定制 `LabelPlusNSTextView` 的右键上下文菜单，顶部挂载「快捷输入」子菜单，点击即可在当前光标/选区处插入。

### 5. 「快捷键」分页（Shortcut — 自定义键鼠绑定与冲突检测）

- [x] **自定义键盘快捷键录制、重置与冲突检测（`Shortcuts`）**：
  - 按「通用」与「图片查看区」分组展示，支持点击直接录制组合键、`Esc` 取消、`Delete`/重置按钮恢复默认，自动检测同作用域冲突、数字切组键冲突与系统保留菜单键冲突。
  - **已补齐并接入各快捷键对应的完整交互**：
    - **通用组**：切换工作模式（默认 `Tab`）、导出当前页为 LP 文件（默认 `⌘⇧E`，已在引擎与导出菜单补齐 `savePageLpText` 单页导出）、标记/取消标记当前标号（默认 `⌃X`，画布与列表均显示书签/圆点标记并随排序和删除同步）、上/下一条标号（`⌘↑`/`⌘↓`）、上/下一张图片（`⌘←`/`⌘→`）、跨图片上/下一条标号（`⌘⇧↩`/`⌘↩`）、前/后移动标号序号（`⌥↑`/`⌥↓`）、前/后切换标号分组（`⌥←`/`⌥→`）。
    - **图片查看区组**：数字键切换分组（`1-9` 直接切组、`10+` 使用 `0xx` 序列切组）、画布单键翻页（默认 `Q` 上一张 / `W` 下一张）。

### 6. 「导出」分页（Export — 导出命名模板）

- [x] **导出文件名预设模板（`UseExportNameTemplate` / `ExportNameTemplate`）**：
  - 支持开启「导出翻译文件时使用预设模板」并配置模板字符串（自动过滤 `:*?<>|/"\` 等非法文件名字符，附实时预览）。
  - 支持变量替换：`%FILE%`、`%DIR%`、`%PROJECT%`，在导出弹出 `NSSavePanel` 时自动生成默认导出文件名。

### 7. 「模式」分页（Mode — 浏览联动、缩放策略与打点行为）

- [x] **工作模式关联默认浏览模式（`ViewModes`）**：切换工作模式时自动同步切换到配置的默认浏览模式（输入模式默认顺序浏览、标号模式默认分组浏览）。
- [x] **切换新图片时的缩放比例策略（`NewPictureScale`）**：支持「使用初始值（80%）」「全尺寸（100%）」「适应窗口（Fit）」「使用上一张图片的缩放」4 种模式（画布底栏同步新增「适应」快捷按钮）。
- [x] **直接使用滚轮调整缩放（`UseWheelToScale`）**：支持配置滚轮直接缩放或修饰键+滚轮缩放，并原生支持 macOS 触控板双指捏合（`magnify`）无级缩放。
- [x] **放置 Label 后立刻翻译（`InstantTranslate`）**：开启后在「标号模式」下打点新增标号也会自动展开并聚焦底部翻译编辑框。

### 8. 「Label」分页（画布标号外观定制与实时预览）

- [x] **标号外观参数配置与交互式预览画布**：
  - 设置页左侧提供带漫画对话框/网点示例底图的可拖拽标号预览区，右侧调节半径（`8.0 ~ 48.0`）、透明度（`0x0D ~ 0xFF`）、文字不透明（镂空透底 vs 纯白不透明）、选中态外边框，并实时联动主画布 `LabelPinView`。

### 9. 「工具」分页（Tool — 繁简转换接口配置）

- [x] **繁简转换接口选择与密钥管理（`SelectedTranslationAPI` + Keychain 凭据存储）**：
  - 支持在「系统本地离线转换（macOS ICU）」「繁化姬（Fanhuaji API）」「百度翻译 API」之间切换；百度翻译 `APP ID` 与密钥安全存储于 macOS Keychain（`KeychainSecretStore`），不硬编码默认密钥、不以明文写入偏好文件；附繁化姬官网外链。
  - **配套工具菜单能力**：已在「工具」菜单补齐「繁体转简体（全项目）」「简体转繁体（全项目）」，通过引擎 `batch_set_translations` 支持单步 `⌘Z` 撤销并具备并发变更 revision 校验保护。

---

## 核心工作流功能（项目图片管理 / 拖放打开 / 全项目查找替换）

- [x] **从图片文件夹新建翻译 & 双框穿梭图片管理 / 外部图片缩略图冲突对比 / 缺失图片智能匹配**
  - 移除独立「新建空白翻译」与「切换图片目录」入口，统一以翻译文件所在目录自动绑定图片文件夹。
  - 「新建翻译…（`⌘N`）」采用两步原子落盘流程：先在原生系统保存面板选定目录、格式（LP `.txt` / MEO `.json` / SDK `.json`）与文件名，紧接着进入经典左右双框穿梭图片选择器（`>` / `>>` / `<` / `<<` + 顺序调整）；选定图片并点「创建并开始翻译」后才正式落盘并进入编辑界面，中途取消绝不残留空白文件。
  - 右下角 `+` 升级为项目图片管理菜单（管理项目图片 / 添加外部图片 / 匹配缺失图片文件名）；外部图片同名冲突支持双图缩略图对比、「自动重命名（共存）」与「确认」选择；缺失图片支持按同名换后缀、去前导零序号与顺序智能一键匹配并安全重命名（保留全部标号）。
  - 空白启动画布采用低调水印风格展示常用快捷键速查与使用小贴士，不再生成虚拟示例页。
- [x] **主窗口文件与文件夹拖放（Drag & Drop）**
  - 支持直接将 `.txt` / `.json` 翻译文件、`.bak` 备份文件、图片文件夹（直接引导新建翻译流程）或单张/多张图片拖入主窗口，带拖放高亮提示层。
- [x] **全项目查找与替换（`⌘F` / `⌘G` / `⇧⌘G`）**
  - 实现 `SearchReplaceService` 与非阻塞顶部内联栏 `SearchReplaceBarView`（不遮挡画布，支持忽略大小写、循环查找、正则表达式与捕获组 `$1`、实时匹配计数、可折叠匹配结果列表）。
  - 跳转匹配项自动跨页选中对应标号并在 `MacTextEditor` 内精准高亮滚动与闪烁原生查找指示器；全部替换通过 `batch_set_translations` 支持单步 `⌘Z` 撤销，并在快捷键冲突检测中保留 `⌘F` / `⌘G` / `⇧⌘G`。

---

## 审阅与校对功能

- [x] **双文件审阅 / 校对对比视图（第二步已完成）**
  - Rust 引擎新增 `diff.rs`（Hungarian 全局最小权二分图匹配 + Unicode 字符级 LCS Diff），结合归一化坐标距离与文本相似度精准对齐，彻底解决增删标号与移动坐标导致的后续标号错位。
  - 实现三态模式切换（翻译模式 / 校对模式 / 校对中·单栏伪翻译模式），支持基于当前翻译稿立即落盘创建 `<原名>_校对.<ext>` 副本、在独立双文件选择窗口中手动指定原翻译稿与已有校对稿（支持空白态进入与互换），或为当前校对稿加载只读参照翻译稿；严格锁定原翻译稿只读且自动备份仅作用于校对稿。
  - 校对完成进度持久化于 `backup/review_progress/<校对稿>.review.json`（不污染 `.txt` 格式），画布渲染右上角绿色完成小勾、位置移动虚影连线与红色虚线已删除标号（支持点击一键恢复），右侧提供差异筛选、只读字级红绿 Diff 与全键盘高频校对快捷键（`⌘↩` / `⌥⌘↩` / `⌥⌘↑↓` / `⌃⌥R`）。
- [x] **画布交互打磨（第一步已完成）**
  - 已解除主分栏与右侧栏不必要的最小/最大宽度限制，并优化底栏 `100%` / `适应` 为实体按钮；
  - 已重构为原生 AppKit `NSScrollView` 自由画布：支持双指 360° 无轴锁平移、触控板三指/空白处左键/Space+左键/中键抓取平移、以鼠标光标为锚点的滚轮与双指捏合缩放；
  - 设置页「模式」分页已新增「自动居中 Label」开关，切换标号时一次性平滑居中而不干扰中途手动拖动缩放。
- [x] **已确认校对字段（`proofread_confirmed = true`）的编辑与导出语义（原审阅报告 #1）**
  - 已确立「独立双文件校对 + `.review.json`」架构；同时编辑器已改为读取 `effectiveText`，引擎侧 `set_label_translation` / `batch_set_translations` 在修改译文时自动清零旧 `proofread_confirmed`（撤销时精准恢复），彻底确保界面展示、编辑与导出语义完全一致。

## 低优先级工程化与体验改进（来自代码审阅）

- [x] **#13 启动空白态不污染撤销栈与计时器**：已移除启动自动插入虚拟示例页，默认以干净空白水印引导画布启动（`pages.isEmpty`、`canUndo == false`、计时器不空跑）。
- [x] **#14 减少每次编辑的重复全量快照拷贝**：已在 `EngineEventBridge` 回调中按 `self.session === boundSession`（弱引用会话判等）与 `event.eventRevision <= snapshot.revision` 前置短路，彻底消除同步 `perform` + 异步监听的双次 FFI `session.snapshot()` 拷贝；同时 `applySnapshot` 仅在页面列表变化时刷新图片缓存与缺失检测，消除打字与拖拽标号时的不必要文件系统调用。
- [x] **#15 统一 LP 导出 UTF-8 BOM 契约**：已在 `engine/src/format.rs` 明确并统一契约——内存字符串导出 API（`export_lp_text` / `export_page_lp_text`）统一返回无 BOM 的规范 UTF-8 字符串（与 Apple Foundation 经 UniFFI 提升 `String` 时剥离前导 BOM 的语义一致），磁盘写入（`save_to_file(..., LpText)` / `save_page_lp_text`）统一通过 `UTF8_BOM` 常量前置单份 UTF-8 BOM（`0xEF 0xBB 0xBF`），并在 Rust 与 Swift FFI 两侧补齐字节级回归测试。
- [x] **#16 完善 `.app` Bundle 本地化并移除菜单标题递归替换 hack**：
  - 已在 `Resources/{zh-Hans,zh-Hant,en}.lproj/` 补齐 `InfoPlist.strings` 与 `Localizable.strings`，并新增 `scripts/build-macos-app.sh` 组装含完整 `.lproj` 与动态 `labelplus_engineFFI.framework` 的签名 `LabelPlus.app` Bundle。
  - 已重构 `AppMenuLocalizer` 与 `AppDelegate`：移除 `viewModel.objectWillChange` 全局订阅（仅监听 `$appLanguage`），`didBeginTrackingNotification` 严格限定仅作用于 `NSApp.mainMenu` 归属菜单，且跳过自定义菜单（导出/工具）与动态用户子菜单（最近打开等），彻底避免上下文菜单或用户分组/文件名 `"Close"` / `"Zoom"` / `"Center"` 被误改写。
- [x] **#17 构建依赖优化**：已将 `engine/Cargo.toml` 中 `uniffi` 的 `cli` feature 拆分为可选 feature `bindgen-cli`（仅 `[[bin]] name = "uniffi-bindgen"` 通过 `required-features = ["bindgen-cli"]` 启用，默认构建 `liblabelplus_engine` 不再编译/链接 CLI 依赖），并同步更新 `scripts/build-macos-engine.sh`。（`labelplus-sdk` 保留当前同级目录本地仓结构，待远端仓库确立后再按需切为 git submodule。）
- [x] **#18 Windows 子目录反斜杠路径兼容（`safeImageURL`）**：已在 `WorkspaceViewModel.safeImageURL` 中将页面名里的 `\` 归一化为 `/`，同时拦截 Windows 盘符绝对路径（如 `C:\...`）、POSIX 绝对路径、`..` 穿越与符号链接越界，兼容旧版 Windows 端带子文件夹的项目（如 `ch01\001.jpg`）。
- [x] **#19 页面名与注释的 LP 分隔符安全校验**：已在 `engine/src/model.rs`、`session.rs` 与 `format.rs` 统一校验页面名禁止包含 `\r`、`\n` 或 `]<<<<<<<<`（且禁止空白页面名），并禁止项目注释包含伪造的 `>>>>>>>>[...]` 页面头，避免导出 LP 文本后破坏重读解析。
- [x] **#20 底部页面下拉框切换状态同步**：已将 `macos/Sources/LabelPlusApp/Views/CanvasView.swift` 底部页面 `Picker` 统一收敛到 `selectPage(_:)`，同步重置文本撤销合并窗口、更新 `activeCategoryIndex` 并执行新页面缩放策略。
- [x] **#21 缓存当前页图片 `URL` 消除拖拽时每帧文件系统调用**：已在 `WorkspaceViewModel` 中维护 `cachedCurrentImageURL`，仅在页面切换或图片目录变化时解析并缓存。
- [x] **#22 拼音未上屏时删除当前标号的 `targetID` 区分**：已升级为基于引擎稳定 `runtimeId` 的 `targetID`（`"\(sessionGeneration)-\(currentLabel.runtimeId)"`），彻底消除索引顶替导致的未完成组词残留。
- [x] **#23 窗口模型对齐（单窗口 `Window`）**：已将 `LabelPlusApp.swift` 主场景从 `WindowGroup` 收敛为单实例 `Window("LabelPlus", id: "main-workspace")`，避免多开窗口镜像共享同一个 `WorkspaceViewModel`。
- [x] **#24 格式读写与超大画布细节打磨**：
  - `engine/src/format.rs`：已使用零 AST 分配的 `IgnoredAny` 探针与单遍 `MeoFile` 解析消除 `load_auto` / `load_meo_json` / `load_sdk_json` 的重复 JSON 解析；`write_atomic` 写盘前解析符号链接目标以保留原软链接；`validate_loaded_project` 自动将越界坐标安全钳制到 `[0.0, 1.0]`。
  - `macos/Sources/LabelPlusApp/Views/CanvasView.swift` & `PageImageLoader.swift`：已接入基于 `InstantTiledLayer`（`CATiledLayer` 零淡入延迟子类）的 `TiledPageImageNSView`（固定原图 `bounds` + GPU `CATransform3DMakeScale` 缩放，连续缩放不闪白，仅切图重绘），当图片原像素或缩放尺寸超过 `8192pt/px`（防 2x Retina 越过 Metal `16384px` 纹理上限）时自动无感切换瓦片渲染。
- [x] **#25 设置变更广播精细化与落盘防抖**：`AppSettingsStore` 已为 `persistIfReady()` 接入 0.25s 防抖，并在 `willTerminate`、`didResignActive` 及 `SettingsView.onDisappear` 时立即刷盘；`WorkspaceViewModel` 已改为仅定向转发影响主工作区外框的 4 个属性（`appLanguage` / `showStatsBar` / `shortcuts` / `defaultSaveFormat`），编辑转义/快捷输入/分组预设等设置不再触发主工作区重绘。
- [x] **#26 转义规则前缀遮蔽提示与项目注释编辑框配置联动**：
  - `LigatureEngine` 与 `SettingsView.swift`（「转义」分页）已增加实时短前缀遮蔽（如 `\c` 遮蔽 `\cc`）与相同触发词重复覆盖检测，并在顶部与对应行展示橙色警告提示。
  - `ContentView.swift`（`CommentEditorSheet`）已透传 `editorFontSize`、`ligatureRules`、`quickInputItems` 与 `⌘ + 滚轮` 字号缩放。
- [x] **#27 格式检查器 CRLF 空行兼容与另存/导出检查策略对齐**：
  - `FormatCheckerService.swift` 已在扫描、单条修复、批量修复与预览中统一归一化 `\r\n` / `\r`（且读取 `effectiveText`），完整支持 Windows 换行下的多余空行检测与折叠，同时不误改无格式问题的正常 CRLF 文本。
  - `WorkspaceViewModel.swift` 已通过 `interceptWithFormatCheckIfNeeded` 统一对齐「保存 / 另存为 / 导出为 / 导出当前页」的 `checkFormatWhenSave` 拦截语义（导出当前页仅扫描并修复当前页）。
- [x] **#28 格式检查弹窗行选中高亮与点击联动**：`FormatCheckerSheet.swift` 已移除与 `List(selection:)` 冲突的行内 `.onTapGesture`，改为由 `.onChange(of: selectedIssueID)` 驱动 `jumpToFormatIssue`，实现选中高亮与画布跳转完全同步。
- [x] **#29 自动备份差异指纹覆盖坐标、分组、颜色与项目备注**：`BackupManager.swift` 已升级为全量项目指纹（项目备注、分组名称及非 LP 格式下的分组配色、每页名称与标号量化坐标/分组索引/`effectiveText`），坐标微调、改分组/改配色或编辑备注均能准确触发备份恢复提示且不对 LP `.txt` 误报颜色差异。
- [x] **#30 手动「从备份中恢复…」的原格式推断与另存格式对齐**：`BackupManager` 与 `WorkspaceViewModel.loadBackupFile` 已支持按 `backup/<源文件名>/*.bak` 父目录自动推断原保存格式与建议文件名，且 `saveDocument` 未命名分支优先使用 `snapshot.sourceFormat`。
- [x] **#31 阅读进度更新短路去重与存储拆分**：已将高频阅读进度拆分至独立非 `@Published` 字典与轻量化 `UserDefaults` 键（`*.recentProgress` + 防抖写盘），`updateRecentProgress` 在页码与标号未变时立即短路，且跨页上下标号切换合并为单次更新，彻底消除切标号导致的全局重绘与全量配置 JSON 写盘。
- [x] **#32 补全剩余设置分页、工作区子视图与动态枚举的三语本地化**：已在 `AppLocalization.swift` 补齐 简体中文 / 繁體中文 / English 100% 键对齐的三语词条表，完整覆盖 `SettingsView.swift` 全部 9 个设置分页、`FormatCheckerSheet.swift`、`GroupBarView.swift`、`CanvasView.swift`（底栏、缺失提示与空白水印）、`LabelTreePanelView.swift`，以及全部动态枚举（`WorkMode` / `ViewMode` / `DefaultSaveFormat` / `NewPictureScaleStrategy` / `ScriptConversionAPI` / `ShortcutActionID` / `FormatIssueKind` / `ReviewFilterMode`），并新增三语键一致性自动化回归测试。

## 低优先级工程化与体验改进（来自实际测试）

- [x] **#1 图片栏、分组栏、编辑栏三个窗口应当存在某种焦点转移关系**：已在 `CanvasDocumentNSView.mouseDown` 主动收回第一响应者并配合画布快捷键体系解决，实测点击画布后 `1`/`2` 切组与 `Q`/`W` 翻页均恢复正常响应。

## 计划实现的功能

- [ ] **自动合并多个翻译文件** 在有的翻译项目中，会有多个翻译分工合作进行翻译工作，这时会产生多个翻译文件，导致后续校对的时候难以基于现有翻译文件开展校对工作。
入口：考虑在“文件”菜单栏加入一个“打开多个翻译文件”选项。或者在“打开翻译文件”功能中内置多选翻译文件的功能。当加载的翻译文件仅有一个时，按现有正常单文件加载，当用户选中了多个翻译文件时，自动进入多翻译文件整理模式。
业务逻辑：依然是先选择项目文件夹，再选择翻译文件（无论一个还是多个）。在选中多个翻译文件时，进入下一个窗口，以文字形式显示当前图片文件夹中的每个图片是否有对应的翻译内容加载，
- [x] **修改校对模式逻辑** 现有校对模式有三个选项，区分为了仅有翻译文件、有翻译和校对文件以及仅有校对文件。但无论如何，校对模式终究是一种双文件模式。既然如此，我认为就不必做成三个入口。在点击进入校对模式的时候，直接进入一个页面，可以在页面中分别选择翻译文件与校对文件。提供一个可选项：“当前文件是翻译文件/校对文件”，以便用户迅速填写文件而不必在目录中翻找。当仅有翻译文件时，亮起一个按钮，提供一个复制翻译文件的选项以便快速创建翻译文件。当仅有校对文件时，确认或完成的按钮应当是灰色，不允许进入编辑页面。
  - 已收敛为单页双槽位：翻译文件（只读参照）/ 校对文件（可编辑）两个槽，不再有四个入口与第二步向导；「当前打开的文档是」分段切换会把当前文档放进对应槽，并按校对历史自动回填另一侧；只有翻译文件时显示「创建校对副本并开始校对」（当前文档有未保存修改时用内存快照克隆，否则复制磁盘文件）；只有校对文件时「开始校对」置灰，不允许进入。
- [ ] **深色模式的进一步完善** 绝大多数漫画图片都是白底黑字，即使界面变为深色模式，屏幕中的漫画区域依然会有大片白色。我认为这会很影响具体的使用体验，特别是如果用户在一个周围比较暗的环境中的时候。因此我希望在进入深色模式的时候给画布区域也叠加一个半透明的中性灰的遮罩，降低白色区域的亮度来提供更柔和的显示效果。
- [ ] **校对工程自定义校对文件名** 当前校对模式下工程 JSON（`<stem>.proofread.json`）与配套校对 `.txt` 必须强制绑定同名，且命名强依赖原翻译文件生成的固定名称。应提供方式让用户自定义最终校对文件的文件名：既支持在创建校对工程时分别/自定义指定校对文件名（而不必与工程名或原翻译文件名绑定），也支持在保存/导出校对稿时便捷指定自定义输出文件名（如结合导出命名模板或自定义目标路径）。

### 校对工程（v2）后续计划

- [ ] **校对工程成对自动备份与恢复（P1）** 当前 P0 禁用了校对工程自动备份（状态栏标明不自动备份）。后续实现 `.proofread.json` 与配套压平 `.txt` 成对定时原子备份；打开工程时检测更新且内容不同的备份并提示按对恢复（仅 JSON 备份时自动重建压平 LP）。
- [ ] **校对工程批量改写支持（P1）** 在 Rust 引擎 `ProofreadState` 中补齐 `batch_set_translations`（单步 `⌘Z` 撤销，自动跳过软删标号），从而在校对工程中重新开放查找「全部替换」、格式检查「一键修复」与全项目「繁简转换」。
- [ ] **外部 LP 回流与对账（P1，`reconcile`）** 当外部工具修改了配套校对 `.txt` 后再打开 `.proofread.json` 时，按规范化 LP 文本（4 位小数）比对漂移；小改动自动回流并合并为单步可撤销命令，大改动/模糊匹配弹出「同步外部改动」面板逐条接受或忽略，结构性变更（增删页、分组集合变化）拒绝自动回流并给出明确出口。
- [ ] **旧双文件校对升级为 v2 校对工程（P1）** 提供入口将既有「翻译 `.txt` + 校对 `.txt` + `.review.json`」通过匹配器迁移生成 `.proofread.json`，保留已删记录与校对完成状态。
- [ ] **校对 UI 三语文案补齐（P1）** 将两列校对对照表、右键菜单、筛选提示与已删恢复等新增文案完整补齐到 `AppLocalization.swift` 的简体中文 / 繁體中文 / English 词条表并通过三语一致性测试。
- [ ] **校对工程低优先级增强与 P2 打磨（按需）** 校对模式下新增/重命名分组与删页的两层同步、打开 `.txt` 时同 stem 工程自动探测、重新挂基（把更新后的翻译稿合并进已有工程）、分组颜色持久化，以及大项目（多话/数百标号）开关与编辑性能/体积实测。

