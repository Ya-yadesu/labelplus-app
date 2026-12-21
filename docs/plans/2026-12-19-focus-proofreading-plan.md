# LabelPlus App 实现计划：自定义画布定位锚点与沉浸校对模式

2026-12-19 · 定稿计划（2026-12-22 **已完成并合入 `main`**）· macOS 客户端（SwiftUI / AppKit）· 基于 v2 `.proofread.json` 单轨校对架构

> **当前进度（已完成）**：
> - 阶段零（`feat/macos-canvas-custom-anchor` → `cc699e2`）已全部实现、通过双端测试并合入 `main`；同时已完成前置的「未完成筛选下撤销确认回选」（`ef48571`）与 v2 校对 Diff 引擎下沉（`90750fc`）。
> - 阶段一、阶段二与阶段三（`feat/macos-focus-proofreading` → `775be91`）已全部开发完成、通过实机手感验收与双端全量测试（macOS Swift `151/151`、Rust `75/75`，含与 `feat/versioning` `2.0.0-beta.1` 合并回归）并无冲突合入 `main`，特性分支已清理。

## 目标与核心原则

将校对工作流从「视线在漫画、右侧列表、右下编辑区三处来回搜寻」升级为**「让漫画移动，让视线停留」**：

1. **零数据割裂**：经典校对（`Classic`）与沉浸校对（`Focus`）共用同一份 `DocumentSession`、v2 `.proofread.json` 数据模型、确认状态、Undo/Redo 历史、自动备份与快捷键体系。
2. **前置通用能力先行**：先独立落地「自定义画布定位锚点 + 动态舞台留白 + 上下标号跨页修正」，让现有经典翻译与经典校对直接受益，再在其上构建沉浸校对工作空间。
3. **严格单编辑器约束**：经典模式与沉浸模式任何时候都只挂载一个活跃的 `MacTextEditor`（`NSTextView`），避免双实例同时绑定造成 IME 组合态错乱或 Undo 栈冲突。

---

## 阶段零（已完成 · 已合入 `main` `cc699e2`）：通用画布自定义锚点、舞台留白与导航修正

分支：`feat/macos-canvas-custom-anchor`（已通过 `--no-ff` 合入 `main` 并清理）

### 1. 动态舞台留白（融合方案）

- 已在 `CanvasViewportMath.swift` 中引入显式四边非对称 `CanvasStageInsets(top, leading, bottom, trailing)` 与 `CanvasViewportAnchor`（夹紧 `[0.15, 0.85]²`）的动态舞台留白（Overscroll Stage）：
  - `layoutMetrics` 与 `zoomAnchoredOrigin` 共用同一套非对称 `stageInsets` 计算 `imageOrigin`，自定义锚点下缩放不漂移。
  - 新增 `viewportResizeAnchoredOrigin`，在窗口缩放或侧栏开关导致 `viewportSize` 变化时按视口中心锚定重算 `clipOrigin`，保持 `CATiledLayer` 仅挂载在 `metrics.imageRect`。
- 已新增通用 `anchoredClipOrigin(normalizedX:normalizedY:anchorInViewport:...)`，将图片任意角落 `(0, 0) ~ (1, 1)` 精准推至目标锚点；`CanvasAppKitViewport` 已接入并自动响应系统「减弱动态效果」。
- 经典模式已在「设置 → 模式」提供“启用自由舞台留白（边缘越界定位）”开关（默认开启）；沉浸模式强制开启。

### 2. Excel 式自定义定位锚点选取

- **配置持久化**：已在 `AppSettingsStore` 中独立持久化 `classicCanvasAnchor` 与 `focusCanvasAnchor`（夹紧至 `[0.15, 0.85] × [0.15, 0.85]`，默认 `(0.5, 0.5)`）及 `overscrollStageEnabled`。
- **点选交互流程**：已落地 `CanvasAnchorPickerOverlay.swift` 与 `AppDelegate` 非破坏性窗口切换闭环，支持在设置页分别点选与重置经典模式与沉浸校对模式的画布定位锚点。

### 3. 统一导航队列抽象与快捷分组切换

- **统一导航队列（`LabelNavigationQueue.swift`）**：统一处理跨页连续遍历（自动跳过空页与全软删页）及四态 `reviewFilter` 筛选队列。
- **编辑态临时标号与数字切组**：补齐 `⌘ + 右键` 直接删除标号、`⌘ + 左键` 添加与 `⌘ + 1~9` 快捷切组（分组数 `< 9` 时保留 `⌘9` 适配窗口缩放）。

### 阶段零验收标准

- [x] `CanvasViewportMath` 单元测试覆盖四角坐标在任意非对称锚点下的精确落点、缩放锚定与视口尺寸变化稳定性。
- [x] 设置页 Excel 式点选流程在有工程、无工程空白页、全屏窗口及按 `Esc` / 失焦取消等路径下均正常恢复窗口状态。
- [x] `LabelNavigationQueue` 单元测试与双端全量回归通过。

---

## 阶段一（已完成 · 已合入 `main` `775be91`）：沉浸校对工作空间基础闭环

### 1. 工作空间呈现模式与视图架构

- 新增 `Models/ProofreadPresentation.swift`（`ProofreadPresentation` 与 `FocusCardSide`），并在 `AppSettingsStore` 持久化 `preferredProofreadPresentation` 与 `focusAutoConfirmOnNext`。
- **与 `reviewMode` 的状态矩阵**：
  - 打开普通 `.txt` / MEO `.json`（`reviewMode == .translation`）时始终展示经典工作区，同时保留 `preferredProofreadPresentation` 偏好，下次打开 `.proofread.json` 时自动恢复沉浸校对。
  - 处于 `.proofreadSingleHidden`（隐藏原翻译稿）且在沉浸模式下时，仅折叠 `FocusProofreadCard` 内的原译文只读区。
  - 打开任意已有文件（`.txt` / MEO `.json` / `.proofread.json` / `.bak` / 合并文件）默认进入**输入模式 + 顺序浏览**，省去反复切回顺序列表的步骤。
- 已新增目录 `Views/FocusProofread/`：
  - `FocusProofreadWorkspace.swift`：组合全幅画布、悬浮校对卡与左右比例推挤侧栏。
  - `FocusProofreadCard.swift`：独立生命周期的高可读性近不透明悬浮校对编辑器。
  - `FocusProofreadLayout.swift`：纯几何布局计算（锚点联动、相对偏移、窄窗口三级降级链、镜像翻转、固定边缘单向生长）。
  - `FocusOptionPreviewController.swift`：长按纯 `⌥` 原图预览状态机。

### 2. 比例推挤式可折叠左右侧栏 + 中心独立浮窗（实机打磨调整）

> **设计演进**：实机体验后发现，纯覆盖式抽屉在展开时会遮挡画布边缘与浮窗，迫使用户必须收起侧栏才能继续工作。因此改为直接复用经典模式的 `ProportionalWorkspaceSplitView`：默认双侧收起（100% 全幅画布），展开左侧页面导航或右侧标号列表时画布与浮窗区以 `0.22s easeInOut` 动画**按比例平滑让出宽度**，用户可按需常驻侧栏继续校对；左右边缘均配备对称的展开手柄与悬停显示隐藏收起手柄（`CanvasLeftCollapseHandle` / `CanvasRightCollapseHandle`）。

| 区域 | 默认状态 | 职责与约束 |
| :--- | :--- | :--- |
| **左侧页面导航栏** | 收起 | 复用 `PageThumbnailSidebarView`，按需滑出切页与查看整话进度；外沿配悬停隐藏收起手柄。 |
| **中央画布 + 独立浮窗** | 常驻 | 全幅画布 + `FocusProofreadCard`（原译文只读区 + 唯一活跃 `MacTextEditor`）；独立持久化 `focusRightRatio`（默认 `0.34`）。 |
| **右侧标号/搜索栏** | 收起 | 与左侧对称折叠；复用 `LabelTreePanelView(showsEditorSection: false)` **彻底卸载底部编辑区**；外沿配镜像隐藏收起手柄并支持拖动分隔线调宽。 |

### 3. `FocusProofreadCard`、列表多行换行与「上下堆叠」标签栏样式

- **固定边缘单向生长（防视线跳动）**：左右/自定义停靠锁定顶边向下生长，窄窗底部停靠锁定底边向上生长；总高上限为视口可用高度 `58%`，超限时参考区与编辑区各自内部滚动。
- **特殊状态闭环**：支持校对新增（轻量提示条）、软删幽灵钉恢复态、队列终点完成摘要态（「切回经典校对」/「切换为全部」/「回到第一条」）、以及沉浸模式下切换顶部筛选时自动定位至新队列首项（空队列直达完成摘要），并记忆切离前的标号位置，误点连切筛选后再切回原筛选自动回选（手动切标或编辑译文后清空）。
- **悬停与鼠标规则打磨**：
  - 沉浸模式下鼠标停留在当前已选中标号（或已选中软删幽灵钉）上时不再重复弹出悬停预览；悬停其他未选中标号仍正常预览。
  - 对齐标号模式右键行为：经典校对 + 标号模式下右键直接软删标号（与翻译模式一致）；输入模式与沉浸模式下普通右键弹出菜单、`⌘ + 左/右键` 临时增删。
- **标签栏多行自动换行 + 可选「上下堆叠」样式（通用同步受益）**：
  - 标准列表与双栏校对表全部移除 `.lineLimit(1)` 改为多行自动换行，窄栏下不再出现省略号截断，下方条目自然顺延。
  - 在「设置 → 通用 → 编辑器与工作区 → 列表密度」下方及「显示」菜单新增**标签栏样式（`DSLabelListStyle`：左右分栏 / 上下堆叠）**，全局生效于沉浸、经典校对与翻译模式；「上下堆叠」在窄栏下采用 `▾ 页面名` + 交替底色 + `● 01: 原译文` 与缩进 `✎ 校对稿` 垂直排布，充分利用竖向空间。

### 4. 画布平移与连续校对快捷键

- 复用 `ShortcutSystem.swift` 连续校对快捷键（`⌘↩` 确认并下一条，可在设置中关闭自动确认退回纯跳转；`⌘⇧↩` 上一条；`⌘↓/↑` 纯跨页移动；`⌘⌥↩` 仅切换确认态；`⌃X` 存疑标记；`⌘+1~9` 切组）。
- 沉浸模式同页切换 `140ms` 短距平滑过渡，连按立即取消过期动画，系统开启「减弱动态效果」时零动画。

---

## 阶段二（已完成 · 已合入 `main` `775be91`）：自由拖动浮窗、长按原图预览与搜索联动

### 1. 自由拖动浮窗、记住相对偏移与 `⌘⌥L` 快捷镜像

> **设计演进**：取消原计划的「设置页双元素摆放预览」，改为**直接在画布上通过浮窗顶部磨砂手柄自由拖动**并记住浮窗相对标号锚点的偏移量，交互更直观且所见即所得；「设置 → 模式」中保留经典与沉浸两套画布定位锚点的独立点选与重置入口。

- **浮窗顶部拖动手柄**：`FocusCardTopDragHandle` 复刻左侧抓手胶囊视觉语言，悬停抓手光标、拖动握持光标，释放后将浮窗相对标号锚点的偏移 `focusCardCustomOffset` 持久化至 `WorkspaceLayoutState`（切换标号、缩放窗口或重启后保持相对位置，支持拖入下半区且顶边仍锁定不跳动）；双击手柄或点击标题栏复位按钮一键回到默认停靠位。
- **快捷镜像翻转（`⌘⌥L`）**：新增可配置全局快捷键 `.focusMirrorCard`（默认 `⌘⌥L`），一键将浮窗围绕标号锚点水平镜像翻转至另一侧；窄窗口仍保留逐级降级链（压缩锚点间距至 `48pt` → 收窄浮窗至 `300pt` → 底部居中停靠并将锚点上移至视口 `32%` 高度）。

### 2. 长按纯 `⌥`（Option）临时预览纯粹原图

- 已实现 `FocusOptionPreviewController`（默认长按阈值 `230ms`），通过 `AppDelegate` 的 `.flagsChanged` 与 `.keyDown` 监听器驱动 `CanvasViewportState.isRawImagePreviewActive`：
  - 长按纯 `⌥`（无其他修饰键叠加）且无中文/日文 IME `markedText`、期间无任何普通按键时，同步淡出 `FocusProofreadCard`（不卸载 `MacTextEditor`，零焦点与输入态损失）与 `CanvasVisualLayer` 标号圆点/幽灵钉。
  - 按住 `⌥` 期间一旦触发任意普通按键（`⌥⌫`、`⌥←/→`、`⌥↑/↓`、`⌥;`、`⌥⌘L` 等）立即取消待触发或已激活预览并抑制至释放 `⌥`；监听窗口失焦与切应用强制复位，杜绝卡透明态。

### 3. 右侧栏承接 `⌘F` 跨页搜索与一键收起

- 修复沉浸模式浮窗 `editorTargetID` 与 `jumpToSearchMatch` 对齐问题，确保点击命中或按 `⌘G`/`⇧⌘G` 时中央浮窗同步触发金色弹跳定位气泡并滚动选中命中片段。
- **`⌘F` 双向开关 + 智能收起 + 焦点归还**：再次按下 `⌘F` 直接收起搜索栏并自动将输入焦点归还给中央浮窗 `MacTextEditor`；若搜索前右侧标号栏原本处于收起状态，收起搜索时自动帮用户收起右侧栏（若原本就已展开或用户手动操作过侧栏，则保持展开不动）。
- **整栏跨页结果视图**：在沉浸模式下输入搜索词后，右侧搜索框下方提供「当前页标号 | 搜索结果 (N)」轻量切换条，默认展开整栏全高搜索结果列表（含页码、序号、多行自动换行与精确 UTF-16 命中词琥珀高亮），跨页点击命中项直接原子定位至目标标号，画布与浮窗同步联动。

---

## 阶段三（已完成 · 已合入 `main` `775be91`）：三语本地化收口与实机验收

- [x] **布局与偏好持久化**：`AppSettingsStore`（`preferredProofreadPresentation`、`focusAutoConfirmOnNext`、`labelListStyle`、`focusCanvasAnchor`）与 `WorkspaceLayoutState`（`focusRightRatio`、`focusCardSide`、`focusCardCustomOffset`）全部落盘并通过重启恢复单测。
- [x] **三语本地化**：`L10n+{ZhHans,ZhHant,English}.swift` 已补齐全部新增词条并通过三语键一致性单元测试。
- [x] **自动化测试**：`swift test --package-path macos`（`151/151`）与 `cargo test --manifest-path engine/Cargo.toml`（`75/75`）全量通过。
- [x] **实机手感终验**：
  - [x] 连续 `⌘↩` 校对、筛选切换回选与中/日文 IME 选词测试：零误跳转、零丢焦点、零双编辑器状态错乱。
  - [x] 混合四角边缘气泡、超长旁白、新增标号、软删幽灵钉、跨页跳转与 `⌘F` 跨页搜索：浮窗不遮挡原文、不裁切、不抖动。
  - [x] 深色模式柔光遮罩下浮窗、上下堆叠标签栏与漫画原图对比度清晰，长按 `⌥` 预览与释放响应顺滑。

---

## 明确暂不纳入本计划的范围

- OCR 原文识别、气泡区域自动检测、AI 辅助校对或术语库。
- 新工程文件格式或对 v2 `.proofread.json` 的结构性破坏。
