# LabelPlus App 已完成归档

> 本文件按时间倒序归档已完成并合入 `main` 的功能与重构记录；当前活跃待办请见 [TODO.md](../TODO.md)。

---

## 审查修复 3 阶段收口、UI 壳层重构与 2.0.0 正式版就绪（`fix/review-fixes-and-ui-polish`）

- [x] **阶段 1｜非 UI 底座与发布工具加固（1A–1B）**：Rust `engine/src/diff.rs` 改用 `unicode-segmentation` 字素簇切分、换行归一化、一维 DP 与 `checked_mul` 安全加固，限制 `proofread_*_diff` 仅作用于校对后端；消除 `recomputeProjectDiff` 重复快照与异常吞没，修复单条/批量确认撤销启发式与 `redo()` 在 `.unreviewed` 下的推进逻辑；加固 `UpdateCheckerService`（单对象 `draft`/`prerelease` 拦截、严格 SemVer 2.0.0 弱序与大数安全比较、App Bundle 身份校验、`per_page=100`、HTTPS 与限流提示）与 `scripts/sync-version.sh`（浅克隆检查、参数互斥、原子写入与 `Cargo.lock` 同步）及 `build-macos-app.sh --skip-engine` 预编译版本校验。
- [x] **阶段 2｜UI 壳层微收口、全屏悬浮胶囊与高频交互隔离（2A–2C）**：抽象画布唯一互斥交互状态 `CanvasInteractionOverlayMode`，全面加固长按 `⌥` 原图预览（菜单/滚轮/点击自动复位、230ms 实时资格复检、悬停短路）、自定义锚点点选隔离与 `.focus` 预览联动，收敛 `⌘1–8` 切组与 Focus 模式下 `Tab`/`⇧⌘M` 快捷键边界；抽出经典/沉浸共用画布阶段 Z 序外框并补齐经典模式对称右拉手；瘦身工具栏为翻译态 1 颗 / 校对态 3 颗（纯单体 `Menu` + 写入目标子菜单 + Focus 单栏筛选可见 + 导航队列记忆化），新增原生全屏自动隐藏标题栏与右上角 B4 悬浮工具胶囊（含未保存状态圆点）；拆离浮卡拖拽独立子视图并改用 `@GestureState`、记忆化布局/Diff/页级统计、行级悬停状态与全项目统一原生 `resetCursorRects()` 光标。
- [x] **阶段 3｜画布几何、浮卡/IME、搜索导航与设置页精修（3A–3D）**：修复 Overscroll 首帧定位、`NaN`/非有限值防护、`handleViewportResize` 锚点漂移、在途动画取消与经典双栏右键删除矩阵；严格约束 `FocusProofreadLayout` 高度不裁切与 `260pt` 窄画布不溢出，修复 `MacTextEditor` 首次挂载焦点与中文 IME 组合态撤销覆盖、3 态完成提示及 `⌘⌥L` 真实宽度镜像；修复 `⌘F` 抽屉折叠重开、`Esc` 退出、Focus 搜索结果 Tab 与 `(selectedPageIndex, selectedLabelIndex)` 滚动同步；修复设置窗口首次同步注册与宽高/屏幕边界夹紧、默认 `\star` 一次性迁移、快捷键录制切窗防拦截、合法两键互换自愈、`560pt` 窄窗排布与三语本地化收口（Rust `78/78`、Swift `159/159` 全量通过）。
- [x] **MPL-2.0 开源协议、原生「关于」与「帮助」系统及 2.0 使用指南翻新（`feat/license-about-help`）**：根目录新增 MPL-2.0 `LICENSE`（同步更新 `engine/Cargo.toml`）、完整 `THIRD_PARTY_LICENSES.md`（覆盖 `labelplus-sdk` BSD-2-Clause、`uniffi-rs` MPL-2.0 及全部直接/传递依赖与上游致谢）并翻新 `docs/USER_GUIDE.md`；在 macOS 端接管「关于 LabelPlus」与原生「帮助 (Help)」菜单，落地三语「关于 / 开源与致谢 / MPL-2.0 协议全文」窗口及 8 章节可搜索交互式帮助窗口（实时反映自定义快捷键绑定，Rust `78/78`、Swift `162/162` 全量通过）。

## 快捷键说明书升级、校对/视图自定义拓展与动态 Tooltip 同步（`9e99f81`）

- [x] **交互式快捷键说明书（`ShortcutGuideCatalog` + `ShortcutSettingsTab`）**：新增 `ShortcutCategory`（6 大工作流分类）、`ShortcutContextBadge` 与 21 项内置/鼠标/系统快捷键目录，将「设置 → 快捷键」升级为带实时搜索、分类胶囊筛选、自定义计数与冲突横幅的完整说明书，并补齐三语冲突提示与 `LocalizationAndContractTests` 契约单测。
- [x] **拓展可自定义校对/视图快捷键与全局动态 Tooltip**：新增 9 个可自定义快捷键动作（沉浸/经典切换、校对完成切换、上/下一条差异、还原原译文、左右侧栏开关、100%/适窗缩放），在 `AppSettingsStore` 加入旧配置碰撞自愈逻辑，并将菜单栏、角落 HUD、侧栏拉手、浮卡、编辑器与快捷键速查 Popover 全量接入动态绑定文案。

## 沉浸校对模式（阶段一–三）与标签栏体验升级（`feat/macos-focus-proofreading` / `775be91`）

- [x] **沉浸校对工作空间与严格单编辑器闭环**：新增 `ProofreadPresentation`（`.classic` / `.focus`）与 `Views/FocusProofread/`（`FocusProofreadWorkspace`、`FocusProofreadCard`、`FocusProofreadLayout`、`FocusOptionPreviewController`）；复用 `ProportionalWorkspaceSplitView` 实现默认全幅画布、左右侧栏按比例平滑推挤与对称外沿隐藏收起手柄（`CanvasLeftCollapseHandle` / `CanvasRightCollapseHandle`），右侧栏通过 `showsEditorSection: false` 彻底卸载底部 `MacTextEditor` 保障单编辑器约束。
- [x] **自由拖动悬浮校对卡、镜像翻转与长按 `⌥` 预览原图**：浮窗顶边集成磨砂拖动手柄（持久化相对标号锚点偏移 `focusCardCustomOffset`，支持下半区停靠、顶边锁定防跳动与双击/一键复位），新增可配置 `⌘⌥L` 快捷镜像翻转与窄窗三级降级链；长按纯 `⌥`（230ms，IME 组合态与任意组合键防误触，失焦自动复位）同步淡出浮窗与标号圆点预览原图。
- [x] **标签栏自动换行、「上下堆叠」样式与加载默认模式**：标准列表与双栏校对表全量改为多行自动换行不截断；「设置 → 通用 → 列表密度」下方与「显示」菜单新增全局标签栏样式（`DSLabelListStyle`：左右分栏 / 上下堆叠）；打开任意已有 `.txt`/`.json` 文件默认进入输入模式 + 顺序浏览；对齐经典校对标号模式右键直接软删，抑制沉浸模式下已选标号的重复悬停预览。
- [x] **跨页搜索结果与筛选回选闭环**：`⌘F` 支持再次按下双向开关、关闭自动归还浮窗焦点与智能收回自动拉开的右侧栏；沉浸模式搜索栏下方提供「当前页标号 | 搜索结果 (N)」全高切换与 UTF-16 精确高亮、跨页原子跳转定位；筛选切换自动跳至队列首项且支持误点切回自动恢复原标号；设置页补齐经典/沉浸双锚点点选与三语本地化（双端测试 Swift `151/151`、Rust `75/75` 全量通过）。

## 单源版本管理与 SemVer 预发布更新检查（`feat/versioning` / `9501e68`）

- [x] **仓库单源 `VERSION` 管理与同步脚本**：新增根目录 `VERSION`、`docs/VERSIONING.md` 与 `scripts/sync-version.sh`（支持 `--check`、`--print-version`、`--print-build`、`--build-number` 及 `LABELPLUS_BUILD_NUMBER` 覆盖，自动联动同步 `engine/Cargo.toml`、`macos/Sources/LabelPlusApp/Info.plist` 与 `UpdateCheckerService.swift`），集成至 `build-macos-app.sh` / `build-macos-engine.sh` 构建前校验并在 `README.md` 补齐版本同步与打包文档。
- [x] **SemVer 2.0.0 预发布版本解析与双通道更新检查**：升级 `AppSemanticVersion` 与 `UpdateCheckerService` 支持 `-alpha`/`-beta`/`-rc` 预发布号解析、构建元数据（`+...`）忽略与优先级比较；预发布构建自动查询 `/releases` 列表接收最新预发布与正式版，正式版保持查询 `/releases/latest`；补齐 `VersioningTests` 单元测试与 `EngineIntegrationTests` 版本契约校验。

## 自定义画布定位锚点（阶段零）与设置体验精修（`feat/macos-canvas-custom-anchor` / `cc699e2`）

- [x] **非对称动态舞台留白与自定义锚点点选**：升级 `CanvasViewportMath` 支持四边非对称 `CanvasStageInsets`、`anchoredClipOrigin` 与视口变化锚定；落地 `CanvasAnchorPickerOverlay` Excel 式交互点选（含 `[15%, 85%]²` 安全区、虚线模拟气泡与全屏安全窗口切换恢复），独立持久化经典/沉浸双套锚点。
- [x] **统一跨页导航队列与编辑态快捷操作**：新增 `LabelNavigationQueue` 统一处理跨空页/全软删页及校对四态筛选遍历，`⌘↓`/`⌘↑` 默认跨页；补齐编辑态 `⌘ + 右键` 直接删标与 `⌘ + 1~9` 快捷切组（不冲突 `⌘9` 适配窗口）。
- [x] **设置窗口收窄与转义/快捷输入统一表**：合并「转义」与「快捷输入」为单表 `LigatureRuleItem(showInQuickInput:)`（无损迁移旧 `quickInputItems`，`\star` 默认改 `☆`）；设置窗口收窄并封顶至 `560–640pt`（纵排标号外观预览），快捷键页启用原生交替行背景。
- [x] **v2 校对 Diff 引擎下沉（`90750fc`）**：将 `diff_v2_proofread_project`、`diff_v2_proofread_page` 与 `compute_inline_text_diff` 迁入 Rust `engine/src/diff.rs` 并在 `DocumentSession` 补齐单页增量 Diff 热路径，精简 `ProofreadTableRow.swift` ~230 行。

## 引擎审查二轮精修与校对交互修复

- [x] **未完成筛选下撤销确认自动回选**：在 `WorkspaceViewModel+Editing.swift` 的 `undo()` 中识别单条校对确认状态 `true -> false` 变更并按目标 `runtimeId` 恢复同页/跨页选区与画布居中定位（保留批量确认撤销的原有选区锚定），补齐 `RecentInteractionRegressionTests` 回归用例。
- [x] **引擎审查二轮修复（`fix/engine-review-round2` / `ea6711e`）**：修复 `multi_merge.rs` 子目录同名未消费页面被静默丢弃与 `is_deleted` 计数口径；将 `backup.rs` 后缀匹配改为 UTF-8 安全零分配实现并忽略同名 `.bak` 目录；完善 `search_replace.rs` ICU 模板 `${...}` 校验、单条失效匹配返回 `None` 与全部替换实际改动计数；macOS 端 `resolvePreferredImagesDirectory` 复用 `safeImageURL`，`LigatureEngine.matchReplacement` 恢复 17 字符窗口与 `\` 快路径。

## 核心业务服务下沉 Rust 引擎（`refactor/engine-core-services-batch1` / `bb729f8`）

- [x] **Batch 1（格式检查、连字/导出模板、图片匹配与 Windows 原子写加固）**：新增 `format_checker.rs`、`text_tools.rs`、`picture_match.rs`（含跨平台一致的 `natural_compare` / `natural_sort_strings`）；在 `format.rs` 补齐 Windows 原子替换瞬态锁退避重试与 FAT32/exFAT/SMB 硬链接错误码识别；Swift 侧收敛为薄 Facade。
- [x] **Batch 2（全项目搜索与替换）**：引入 `regex = "1"` 并新增 `search_replace.rs`，将字面量/正则查找、UTF-16 范围映射、单条/批量替换迁入引擎。
- [x] **Batch 3（多译文合并引擎）**：新增 `multi_merge.rs`，将多译稿相对路径/基名对齐、冲突检测、分组统一重映射与合并 `DocumentSession` 构建迁入引擎。
- [x] **Batch 4（备份管理与伴生校对工程探测）**：新增 `backup.rs`（备份目录布局、按桶留存清理、语义指纹比对）与 `proofread_meta.rs` 中的 `detect_companion_proofread_project`；同步修复 `11d3b9a` 3 处校对回归。

## 校对双轨状态机收敛与画布交互收窄（`refactor/proofread-single-track-and-canvas-delegate`）

- [x] **校对模式单轨收敛（v2 `.proofread.json` 统一）**：下线旧双文件在线编辑模式（`.txt` + `.review.json`），将校对会话统一收敛至 v2 `.proofread.json` 工程；保留基于坐标距离 + 文本相似度算法从双 `.txt` 匹配生成 `.proofread.json` 工程的兼容迁移路径（含只读 `.review.json` 进度导入）与独立 `.txt` 导出，精简 `WorkspaceViewModel+Proofread.swift`（1,256 → ~520 行）及 16 个相关源码文件并清理 6 条孤立三语文案（三语 577 键 100% 对齐）。
- [x] **画布交互委托边界收窄（`CanvasInteractionDelegate`）**：抽象 `@MainActor protocol CanvasInteractionDelegate: AnyObject` 并由 `WorkspaceViewModel` 遵循，保留 FFI `ProjectSnapshot` / `PageSnapshot` / `PageDiffSnapshot` 直读不做全量 DTO 拷贝，将 `InteractiveCanvasRepresentable.Coordinator` 与 `CanvasAppKitViewport+Interactions.swift` 彻底与 `WorkspaceViewModel` 解耦，新增轻量 stub 单元测试 `CanvasInteractionDelegateTests`。

## 架构解耦与可测试性重构（`bd05771`）

- [x] **状态广播隔离（`refactor/workspace-state-isolation`）**：抽出 `UpdateCheckState`、`ExportPreviewContextState`、`SettingsActions` 解除设置页对 `WorkspaceViewModel` 的直接依赖；将 `statusMessage` 迁入 `WorkspaceHUDState`；抽出 `CanvasViewportState`（`scale`、`viewportSize`、`centerRequest`）由画布与角落 HUD 直接观察；新增 `WorkspaceStateIsolationTests` 以 Combine 断言隔离边界。
- [x] **系统弹窗依赖注入与数据安全回归（`refactor/workspace-dialog-injection`）**：抽象 `@MainActor protocol WorkspaceDialogPresenting`（以独立 `present*` 需求 + 协议扩展默认参数消除同名转发风险），将 `WorkspaceDialogService` 转为无状态结构体并注入 `WorkspaceViewModel`；全量替换 ViewModel 与 Sheet 中的弹窗调用点；新增可脚本化替身 `StubWorkspaceDialogs`（默认拦截未预期信息弹窗）及 `WorkspaceDialogWorkflowTests` 覆盖未保存确认与写盘失败等核心数据安全流程。
- [x] **重量级向导 Sheet 业务下沉（`refactor/sheet-workflow-models`）**：为两个重型向导抽出临时 `@StateObject` 工作流模型——`MultiTranslationMergeSheetModel`（解耦 `MultiTranslationMergeService` 磁盘扫描并缓存 `diskImages`，`updatingSelection` 建下标映射实现 O(1) 定点更新，补齐刷新目录按钮）与 `EnterProofreadSheetModel`（消除 `canConfirm` 等视图求值期的 `FileManager.default.fileExists` 同步 I/O，清零残留原生 `NSSavePanel`）；同步补齐两个向导全部弹窗/错误文案的三语本地化（三语 583 键 100% 对齐），新增 `MultiTranslationMergeSheetModelTests` 与 `EnterProofreadSheetModelTests`。
- [x] **应用入口拆分与 Rust 引擎测试外迁（`refactor/app-entry-and-engine-tests`）**：从 `LabelPlusApp.swift` 拆出 `AppDelegate.swift` 与 `Views/AppMenuCommands.swift`；将 `engine/src/lib.rs` 中近两千行集成测试迁移至 `engine/tests/proofread_v2.rs` 与 `engine/tests/session_and_format.rs`（单元测试归位至 `format.rs` / `proofread_meta.rs`）。
- [x] **工作区历史存储解耦（`refactor/workspace-history-store`）**：从 `AppSettingsStore` 抽出独立 `WorkspaceHistoryStore` 管理最近文件与历史记录，隔离高频历史写入对全局设置观察者的广播，并补齐隔离单元测试。

## 原生 UI 精修与合并验收（`macos-native-ui-v1`）

- [x] **A1 / A2 标号对焦与复杂背景可读性**：为当前选中标号引入相机取景器风格四角圆弧取景框（`LabelSelectionCornerBracketsShape`，上下左右开口不遮挡竖排漫画文字，白底描边 + 阴影 + `0.80` 透明度下限）配合一次性 `0.85s` 锁定波纹（`sampleOneShot`，减弱动态效果时关闭、播完零空跑），未选标号保持用户设定的透明度不额外削弱。
- [x] **B1 / B2 校对上下文与进度条精修**：将原译文只读区改为轻底色上下文条 + 2pt 左侧色条，并新增可拖拽竖向分隔条（`ProofreadEditorVerticalSplitView`，默认 30%/70%、双击重置、高度比例夹紧 `0.16...0.65` 并持久化）；校对统计栏改用中性 `panelBackground` + 2pt 顶部进度细线，并补齐 16 条三语文案。
- [x] **B3 标号徽章对比评估**：完成选中态浅底对比实测，确认原实底徽章在列表扫描时辨识度更高，保留原设计。
- [x] **B4 角落 HUD 四层闲置透明度解耦**：将背景材质、主读数/激活模式、次级控件与禁用状态四层解耦，移除工作模式胶囊外层叠加透明，并补齐缩放边界禁用态。
- [x] **C1 / C2 / C3 / C4 / C5 体验细节打磨**：统一“绿色 = 完成/确认、紫色 = 进行中校对、灰色 = 未开始”语义，为「完成并下一条」补充动态快捷键提示；状态栏保留唯一坐标读数并支持成功提示 5s 自动淡出（错误/冲突不自动消失）；优化页面缩略图选中高亮、校对页进度副标题（`已完成` / 紫色 `已校 X/Y` / 灰色 `已校 0/Y` / 空页 `0/0`，排除软删）与左侧抽屉手柄热区及原生 `resetCursorRects()` 手型光标。
- [x] **多文件合并落盘闭环与三语补齐**：为「合并并进入编辑…」补齐原生保存面板（支持选目录、改名与 `.txt` / `.json` 格式切换）、只读参考稿覆盖拦截、写盘失败会话保护、跨目录保存后重开自动恢复原图片目录，以及 11 条三语 `merge.*` 词条（三语总计 563 键 100% 对齐）。
- [x] **R1–R5 代码审查修复与回归测试补齐**：修复缩略图缓存未感知同名文件修改时间、`MacTextEditor` 异步高亮弹跳竞态与分栏拖拽中断清理；新增 `RecentInteractionRegressionTests` 覆盖 7 项核心回归场景并通过全量构建与测试。

## 校对工程 P1 / P2 补齐

- [x] **校对工程批量改写支持（`batch_set_translations`）**：在 Rust 引擎 `ProofreadState` 中补齐事务化 `batch_set_translations`（预校验重复/越界、自动跳过软删标号、单步 `⌘Z` 撤销/重做）；在 macOS 端 `WorkspaceCapabilities` 与 `WorkspaceViewModel+Tools` 全面开放 v2 校对工程的查找「全部替换」、格式检查「一键修复」与全项目「繁简转换」。
- [x] **旧双文件校对升级为 v2 校对工程**：新增 Rust `DocumentSession::migrate_dual_file_to_proofread_project` 与 macOS 端多处升级入口（菜单栏「校对 → 升级为 v2 校对工程…」、旧双文件校对表顶栏按钮、以及 `EnterProofreadSheet` 旧双 `.txt` 槽位页），将既有「原翻译 `.txt` + 校对 `.txt` + `.review.json`」迁移生成 `.proofread.json`，保留改动、软删虚影、新增标号与确认勾选状态。
- [x] **打开 `.txt` 配套校对工程自动探测**：打开 `.txt` 文件时通过 `detectCompanionProofreadProject(forTextURL:)` 自动扫描同目录 `.proofread.json` 及其 `.meta.json` 绑定（优先匹配自定义配套校对稿，其次未绑定同 stem 工程，严格排除只读原翻译稿 `reference_lp_path`），弹出对话框供选择直接打开 v2 校对工程或仅按纯文本打开。
- [x] **校对 UI 与新增面板三语文案补齐**：在 `L10n+{ZhHans,ZhHant,English}.swift` 补齐 148 组三语词条，覆盖 `LabelTreePanelView+ProofreadTable`（两列对照表、右键菜单、筛选提示、已删恢复）、`CanvasHoverPreviewOverlay`、`ReconcileSheet`、`MultiTranslationMergeSheet` 与 `EnterProofreadSheet`，并通过三语键一致性单元测试。

## 性能优化、架构解耦与日常体验修复

- [x] **滑动窗口图片预加载（±3 页）**：升级 `PageImageLoader` 支持当前页前后各 3 页按邻近度（`+1/-1/+2/-2/+3/-3`）后台异步预解码与 `384 MB` `NSCache` 预算；支持并发上限节流（2 路 `.utility`）、滑出窗口自动取消陈旧任务、以及前景切页与在途预解码任务复用（In-flight Coalescing），消除大图（如 `macos/Tests/42`）切页空白期。
- [x] **主 ViewModel 状态收敛与视图重绘减负**：从 `WorkspaceViewModel` 抽出独立 `SearchReplaceState` 与 `WorkspaceSheetRouter`（`ViewModels/WorkspaceSubStates.swift`），将主 ViewModel 的 `@Published` 属性从 51 个压降至 30 个；在 `ContentView` 挂载独立 `SearchReplaceBarHost` 与 `WorkspaceSheetsHostModifier`，消除输入查找词或开关弹窗时的无关画布/列表重绘。
- [x] **超长热点文件模块化拆分**：将 `AppLocalization.swift`（1,565 → 360 行）按语种拆入 `Models/Localization/L10n+{ZhHans,ZhHant,English}.swift`；将 `AppSettingsStore.swift`（1,423 → 862 行）中的纯工具拆入 `LigatureAndTemplateEngines.swift` 与 `ShortcutSystem.swift`；将 `CanvasAppKitViewport.swift`（1,170 → 800 行）中的点击/右键菜单/悬停逻辑拆入 `CanvasAppKitViewport+Interactions.swift`。
- [x] **删除标号与撤回/重做的选区身份保持**：在 `removeLabel`、`undo`、`redo` 后基于引擎稳定 `runtimeId` 锚定 `selectedLabelIndex`，修复删除非当前标号后再按 `⌘Z` 导致高亮错位回已有译文标号的问题。
- [x] **画布悬停浮窗防闪烁与交互后抑制**：为 `CanvasHoverState` 引入 280ms 悬停停留延迟（快速划过标号不闪窗、已展开热态无缝切换）及离开前抑制机制（`suppressUntilExit`）；新增标号、点选/拖拽标号及点击/恢复已删虚影后均抑制至指针离开热区再恢复，右键前主动清窗。
- [x] **常驻高频快捷键速查（`ⓘ`）与空白画布快捷启动台**：在右侧「翻译编辑区」标题栏最右侧放置常驻 `ⓘ` 按钮（悬停自动弹出、点击固定展开，动态读取自定义快捷键，校对模式置顶高亮）；将空白画布升级为可交互启动台（`CanvasBlankStartView`），提供「新建翻译 / 打开文件 / 开始校对」3 张快捷入口与内置最多 10 条记录的「最近打开」卡片框，补齐简/繁/英三语词条。
- [x] **项目图片选择器单击选行与双击穿梭修复**：移除 `ProjectPicturesSheet` 左右两栏列表行内截获鼠标事件的 `TapGesture(count: 2)`，改用 macOS 原生 `List(selection:)` + `.contextMenu(forSelectionType:menu:primaryAction:)` 直连 `NSTableView.doubleAction`；抽出 `ProjectPicturesShuttleState` 补齐筛选可见选区校验与 O(1) 页码映射，彻底恢复单击选行、`⌘`/`⇧` 多选、双击移入移出与右键操作。

## 画布护眼、校对 P1 闭环与多文件工作流

- [x] **深色模式画布柔光遮罩**：在深色模式下为画布图片层（`Views/Canvas/CanvasVisualLayer.swift`，同时覆盖普通图片与 `CATiledLayer` 条漫）叠加不拦截点击且位于标号下方的半透明中性暗遮罩；支持设置页开关、5%–50% 强度滑块、重置与主题/标号预览联动。
- [x] **校对工程成对自动备份与恢复（P1）**：启用校对工程每 3 分钟自动备份（`.proofread.json.bak` + `.txt.bak` 原子成对写入）；打开工程时自动检测更新且有差异的有效备份并提示按对恢复，仅有 JSON 备份时自动重建压平 LP。
- [x] **校对工程自定义校对文件名**：解除 `.proofread.json` 与配套 `.txt` 强制同名的限制，支持创建工程时自定义校对稿名（可一键套用导出模板）及独立工程名，支持导出菜单「更改配套校对稿路径 (.txt)…」及独立副本导出，自定义绑定关系持久化留存。
- [x] **外部 LP 回流与对账（P1，`reconcile`）**：按 4 位小数规范化 LP 文本比对漂移、按名对齐分组、按页序校验结构性变更；小改动自动回流并合并为单步 `⌘Z` 可撤销命令（不自动写盘），大改动/模糊匹配（`cost ≥ 0.70`）弹出 `ReconcileSheet` 逐条勾选同步，结构性变更拒绝自动回流并提供「以校对工程为准」/「按纯文本打开外部 LP」双出口。
- [x] **自动合并多个翻译文件**：支持 `⌘O` 多选、「文件 → 打开多个翻译文件…（`⇧⌘O`）」及窗口多文件拖放；在 `MultiTranslationMergeSheet` 中先确定图片目录再载入多份翻译稿，清晰展示每张图的匹配状态/来源文件/重叠冲突选择（自动优先有标号页面、统一重映射分组），合并后可一键进入普通编辑或直接创建 v2 校对工程。
- [x] **画布标号悬停预览浮窗（含校对双层对照）**：独立 `CanvasHoverState` 驱动的深色低透明半透明浮窗（固定宽度自适应高度、靠近边缘自动翻转防裁切）；校对模式下上下分栏显示原翻译与当前校对内容，并对校对新增标号与已删虚影标号做明确状态提示。
- [x] **跨文件系统原子写入与校对交互稳定性加固**：macOS `write_new_atomic` 优先 `renamex_np(..., RENAME_EXCL)` 并兼容 exFAT/FAT32/SMB 回退、`AlreadyExists` 错误映射及二段失败孤儿 JSON 回滚；统一 v2 软删选中与 `⌘⌥↑/⌘⌥↓` 跳差异定位；切页/跨页/打开工程默认跳过软删槽位 0；校对表列宽分割线收敛为单全高热区并消除拖拽写 `UserDefaults`；恢复 4 态校对筛选菜单；补齐格式检查/查找替换有效序号展示与 `confirm_all_pages` 全项目单步撤销。

## 核心架构与工程化

- [x] **macOS 端模块化重构与热点优化**：抽象 `WorkspaceCapabilities` 与 `WorkspaceDialogService`，将 `WorkspaceViewModel` 按领域拆分为 7 个模块，`LabelTreePanelView` / `CanvasView` / `SettingsView` 按功能拆入子目录；缓存 `sessionKind`、分组颜色/名称表、O(1) `currentPageDiff`、增量 v2 页面 Diff 与记忆化 `proofreadTableRows`。
- [x] **统一 LP 导出 UTF-8 BOM 契约 & 原子保存**：内存导出统一无 BOM 规范 UTF-8，磁盘写入单份 UTF-8 BOM + 原子发布；支持 Windows 子目录反斜杠路径兼容（`safeImageURL`）与页面名/备注分隔符安全校验。
- [x] **完整 `.app` Bundle 本地化与单窗口模型**：补齐 `zh-Hans`/`zh-Hant`/`en` 三语 `.lproj` 与菜单本地化；收敛为单实例主窗口、零空跑启动空白态与防抖设置持久化。

## 审阅与校对模式（P0 + 两列表格）

- [x] **v2 双层校对工程（`.proofread.json` + 压平 `.txt`）**：基于 `labelplus-sdk` COM ABI 在 `DocumentSession` 中落地 `Backend::Proofread`，支持创建、加载校验、编辑/移动/改分组、派生标签软删与恢复、新增标签物理删、确认状态持久化、双文件安全落盘与独立 LP 副本导出。
- [x] **统一两列校对对照表（`翻译 | 校对`）**：统一适配 v2 校对工程与旧双文件校对（100% 保留 `.txt` + `.review.json` 兼容）；支持可拖动中间竖线调整列宽、顺序/分组折叠浏览、已删标号删除线与校对栏留空、有效校对序号在表格/画布/编辑区/导出全链路连续顺延、跨软删移序与整行右键菜单。
- [x] **单页校对入口**：收敛为单页双槽位入口（支持角色切换、直接导入 `.proofread.json` 工程、由翻译稿一键创建工程，或兼容打开旧双 `.txt` 文件对），已移除旧 SDK JSON v1。

## 画布、核心工作流与设置系统

- [x] **自由画布与超长条漫瓦片渲染**：原生 AppKit `NSScrollView` 360° 无轴锁平移、光标锚点缩放、自动居中开关与 `CATiledLayer`（`>8192pt/px`）无感切换瓦片渲染。
- [x] **项目图片管理、拖放与全项目查找替换**：两步原子新建翻译向导、双框穿梭图片选择、外部图片缩略图冲突对比、缺失图片智能重映射、主窗口文件/文件夹拖放、全项目正则查找替换（单步 `⌘Z` 撤销）。
- [x] **完整 9 分页偏好设置与工具集**：通用（三语、自动更新、最近打开、自动备份与格式检查、默认保存格式 LP `.txt` / MEO `.json`）、预设分组、转义规则（含前缀遮蔽提示）、快捷输入、自定义快捷键（含冲突检测与全套导航/移序/切组/单页导出）、导出命名模板、模式与缩放策略、标号外观预览、繁简转换工具（本地 ICU / 繁化姬 / 百度 API + Keychain 凭据）。
