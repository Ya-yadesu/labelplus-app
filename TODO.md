# LabelPlus App TODO

> 仅保留活跃待办；已完成的历史功能与重构归档已独立移至 [docs/DONE.md](docs/DONE.md)。

---

## 当前执行计划｜3 阶段收口（2026-12-22 审查修复 + UI 壳层微收口）

> 将 `ef48571` → `d778a63` 四轮提交审查发现（标注 `[R1]`–`[R4]`）与新一轮「工具栏瘦身 / 对称右拉手 / 全屏悬浮胶囊」（标注 `[New]`）按**零返工依赖顺序**整合为 3 个阶段，共 30 项：先锁绿非 UI 底座 → 再做 3 处外科手术式 UI 壳层微收口 → 最后清尾剩余点状精修。

---

### 阶段 1｜非 UI 底座与发布工具收口（零 UI 变动，先锁绿测试）

#### 1A. Rust 引擎 Diff 与校对撤销（`[R1]`）

- [x] **`[High][R1]` Rust `compute_text_diff` 字素簇切分、换行归一化与 DP 安全加固**（`engine/src/diff.rs`）：内联 Diff 改用 `unicode-segmentation` `graphemes(true)` 避免拆裂 Emoji ZWJ / 肤色 / NFD 浊音组合字符；`diff_v2_proofread_page_in_snapshot` 比较前统一 `\r\n`/`\r` → `\n`；将 `na * nb`（含 `normalized_text_similarity`）改为 `checked_mul` 并将 `Vec<Vec<u32>>` 扁平化为一维 `Vec<u32>`。
- [x] **`[Medium][R1]` 限制 `proofread_project_diff` / `proofread_page_diff` 仅用于校对后端**（`engine/src/session.rs`）：对 `Backend::Standard` 返回 `EngineError::InvalidArgument`，消除翻译会话静默产出 100% `Added` 的行为。
- [x] **`[Medium][R1]` 消除 `recomputeProjectDiff` 重复 COM 快照与异常吞没**（`WorkspaceViewModel+Proofread.swift`、`ProofreadTableRow.swift`）：直接基于已有 `snapshot`/`currPage` 调用 `diffV2Proofread*`（去掉对账后多余的 `recomputeProjectDiff(forceFull: true)`），改用 `UInt32(exactly:)` 并避免静默 `try?` 吞错。
- [x] **`[Medium][R1]` 修复 `undo()` 单条确认启发式误判与 `redo()` 在 `.unreviewed` 下的选区停滞**（`WorkspaceViewModel+Editing.swift`）：区分单条确认与仅剩 1 条时的批量 `confirmAll`/`confirmAllPages` 撤销；`redo()` 重新确认当前标号时在 `.unreviewed` 筛选下自动推进至下一条未完成。
- [x] **`[Low][R1]` 补齐 Rust Diff 与撤销/重做边界单测**（`engine/src/diff.rs`、`RecentInteractionRegressionTests.swift`）：覆盖精确 `DiffSegment` 序列、空串/同串/CRLF/ZWJ/NFD、超阈值回退、`Standard` 会话报错、仅剩 1 条批量确认撤销与 `redo()` 推进。

#### 1B. 单源版本管理与 SemVer 更新检查（`[R3]`）

- [x] **`[High][R3]` 修复 `UpdateCheckerService` 单对象 Release 响应未过滤 `draft`/`prerelease`**（`UpdateCheckerService.swift`）：单对象 JSON 分支补齐 `isDraft || (!allowPrereleases && isPrerelease)` 拦截（或稳定版统一查 `/releases?per_page=100` 客户端过滤），防止误标预发布泄漏给稳定版用户。
- [x] **`[High][R3]` 修复 `AppSemanticVersion` 违反严格弱序、大数溢出与宽松解析**（`UpdateCheckerService.swift`）：拒绝数字预发布号与核心段前导零（SemVer 2.0.0 §2/§9）、校验 build metadata 合法字符（§10）；纯数字段改用“先比长度再比字典序”消除 `UInt64` 溢出并确保相等时 `continue`。
- [x] **`[Medium][R3]` 修复测试环境下 `currentVersion`/`currentBuildNumber` 误读 `xctest` `Info.plist`**（`UpdateCheckerService.swift`）：校验 `Bundle.main.bundleIdentifier == "com.labelplus.app"`（或支持注入 `Bundle`），移除 L150 未被脚本同步的硬编码兜底版本。
- [x] **`[Medium][R3]` 加固 `UpdateCheckerService` 网络响应与安全校验**（`UpdateCheckerService.swift`）：将 `per_page=20` 提升至 `100`、`html_url` 限制为 `https` scheme、非 `HTTPURLResponse` 抛错而非默认 `200`、对 `403`/`429` 限流给出明确提示。
- [x] **`[Medium][R3]` 加固 `scripts/sync-version.sh` 浅克隆检测、参数校验与原子写入**（`scripts/sync-version.sh`）：检测 `git rev-parse --is-shallow-repository` 防止 CI 将 `CFBundleVersion` 静默降为 `1`；校验全部参数并拒绝 `--check NEW_VERSION` / 多模式冲突；改用 `${raw#[vV]}` 与首尾 trim；Python 先在内存中完成全部替换再原子落盘，正则补 `(?m)^` 锚定。
- [x] **`[Medium][R3]` 同步校验 `engine/Cargo.lock` 与 `--skip-engine` 预编译 Framework 版本**（`scripts/sync-version.sh`、`scripts/build-macos-app.sh`、`VersioningTests.swift`）：将 `Cargo.lock` 中 `labelplus-engine` 版本纳入同步检查；`build-macos-app.sh --skip-engine` 校验已有 `labelplus_engineFFI.framework` 版本与 `VERSION` 一致；补齐 SemVer/单对象过滤/HTTP 错误与脚本级回归测试。

> **阶段 1 验收门禁**：`1A` 新增 `unicode-segmentation` 依赖（当前不在 `engine/Cargo.lock` 中）后执行 `./scripts/build-macos-engine.sh` 重建 `labelplus_engineFFI.framework`，并确认 `cargo test`、`swift test` 与 `./scripts/sync-version.sh --check` 全量通过后再进入阶段 2。

---

### 阶段 2｜UI 壳层三处微收口 & 全屏/工具栏重构（连根拔除交互架构缝隙）

#### 2A. 缝隙 ①：画布互斥交互模态单一状态源

- [x] **`[High][R4]` 抽象 `CanvasInteractionOverlayMode` 互斥状态源并全面加固长按 `⌥` 原图预览**（`WorkspaceSubStates.swift`、`AppDelegate.swift`、`FocusOptionPreviewController.swift`、`CanvasAppKitViewport+Interactions.swift`、`WorkspaceViewModel+Proofread.swift`）：收敛 `.idle` / `.pickingAnchor(CanvasAnchorTarget)` / `.rawImagePreview` / `.draggingFocusCard` 为单一互斥状态；任意 `NSMenu.didBeginTrackingNotification`、滚轮（避让 `⌥ + 滚轮` 缩放）、鼠标按下及模式退出/`onDisappear` 均统一复位 `optionPreviewController`；230ms 延迟回调复检实时资格与 `NSEvent.modifierFlags`；`handleKeyDown` 仅在 `modifierFlags.contains(.option)` 时置抑制标志；原图预览激活时清空 `canvasHoverState` 并短路 `hitTestLabel`/`hitTestDeletedGhost`/`updateHoverPreview`。
- [x] **`[High][R2][R4]` 基于统一模态收口自定义锚点点选隔离与 `.focus` 预览联动**（`CanvasAnchorPickerOverlay.swift`、`AppDelegate.swift`、`WorkspaceViewModel+Navigation.swift`）：点选态统一拦截所有非 `Esc` 键盘及 `Space` 拖拽；`beginCanvasAnchorPickingFromSettings` 补 `attachedSheet == nil` 守卫；`DragGesture` 补 `.onChanged` 实时准星与顶栏胶囊点击吸收；`.focus` 点选时预览 `focusCanvasAnchor`（而非 `classicCanvasAnchor`），且提交 `.focus` 锚点不再误改经典模式 `autoCenterLabel = true`。
- [x] **`[High][R2][R4]` 收口 `AppDelegate` 全局快捷键边界**（`AppDelegate.swift`、`AppMenuCommands.swift`、`ShortcutHelpPopover.swift`、`L10n+*.swift`）：`⌘ + 1~9` 快速切组收窄至 `1...8`（不劫持 `⌘9` 适应窗口）并避让 `SearchReplaceBarView` 输入焦点，同步将 `9e99f81` 中说明书、速查 Popover 与契约单测里的 `⌘1–9` 文案对齐为 `⌘1–8`；Focus 模式下禁用 `Tab`/`⇧⌘M` 切换 `workMode`（隐藏 HUD 后不再弹误导 toast）。

#### 2B. 缝隙 ②：经典/沉浸共用画布外框 Z 序壳 + 工具栏瘦身 + 全屏悬浮胶囊

- [x] **`[High][R2][R4][New]` 抽出经典/沉浸共用画布外框 Z 序壳并补齐经典模式对称右拉手**（`CanvasView.swift`、`FocusProofreadWorkspace.swift`、`CanvasLeftGrabberHandle.swift`）：抽出统一的画布阶段外框容器，写死唯一 Z 序真源 `画布内容 < 左右对称边缘拉手 < 角落 HUD（含全屏工具胶囊） < 沉浸浮卡 < 锚点全屏点选遮罩`，一次根治锚点遮罩被 HUD/拉手压住与 Layer 3 拉手抢浮卡事件的问题；在 `.pickingAnchor` / `.rawImagePreview` 下自动隐藏禁点边缘拉手；同步为标准/经典模式补齐右侧中段 `CanvasRightCollapseHandle` / `CanvasRightGrabberHandle`（直接复用 `9e99f81` 的动态快捷键 Tooltip）。
- [x] **`[High][R4][New]` 右上角工具栏瘦身、改纯单体 `Menu` 并修复 Focus 单栏筛选器死锁**（`WorkspaceToolbar.swift`、`WorkspaceViewModel+Proofread.swift`）：移除标题栏 `sidebar.right` 按钮（统一走对称右拉手 + 快捷键）；撤掉独立的「写入目标（`doc.badge.gearshape`）」一级按钮，收归校对下拉菜单底部 `工程与写入目标 ▸` 子菜单（或一键唤起 `ProofreadTargetsPopover`）；将 `proofreadToolbarControl` 定案为**纯单体 `Menu`**（去掉 `primaryAction` 与分体竖线，点开首项即切换单/双栏 + 快捷键直达，清除菜单与外部按钮重复项），最终收敛为翻译态 1 颗、校对态 3 颗（`筛选` / `沉浸切换` / `校对`）；Focus + `.proofreadSingleHidden` 保持筛选菜单可见并按 `(snapshotRevision, diffCacheRevision, reviewFilter)` 缓存导航队列消除按键全量重算 Diff。
- [x] **`[New]` 全屏自动隐藏标题栏与右上角悬浮工具胶囊**（`ContentView.swift`、`CanvasCornerHUDViews.swift`、`WorkspaceToolbar.swift`）：在 `WindowCloseGuard.Coordinator` 中通过 `window(_:willUseFullScreenPresentationOptions:)` 启用 `.autoHideToolbar`，进入原生全屏时彻底收起顶部 52pt 标题栏让画布真正顶天立地；同步将瘦身后的 1/3 颗工具栏按钮按 B4 四层闲置淡化规范接入共用画布外框**固定画布右上角**的毛玻璃胶囊（标准模式紧邻「标号 | 输入」胶囊左侧、配窄画布防重叠紧凑策略，绝不遮挡右栏顶部；沉浸模式独享右上角；胶囊内附带极轻的**未保存脏状态圆点提醒**；`⌥` 原图预览时同步淡出，退出全屏自动还原原生 Unified Toolbar）。

#### 2C. 缝隙 ③：高频交互隔离与原生光标统一

- [x] **`[High][R4]` 拆离浮卡拖拽独立子视图、改 `@GestureState` 并修复起拖跳变与 `onAppear` 竞态**（`FocusProofreadWorkspace.swift`、`FocusProofreadCard.swift`、`WorkspaceViewModel+Proofread.swift`）：将浮卡及其拖拽 `@State` 抽入独立子视图并用 `@GestureState` 承载 `liveDragTranslation`（彻底修复拖拽中断卡死、消除 60Hz 拖拽拖累整窗重绘，并缓存 `estimateSectionHeights` / `attributedDiff` 且为 `reviewCompletionStats` 建立按页/修订号增量缓存）；底栏停靠起拖期间抑制 `syncEffectiveAnchor(..., recenterIfChanged: true)`（`onDragEnded` 再同步）防画布在鼠标下自动平移；修复 `onAppear` 异步写入 `focusEffectiveAnchor` 竞态导致首帧标号被底栏浮卡遮挡。
- [x] **`[Medium][R4]` 列表/搜索悬停状态行级下沉与原生光标统一**（`LabelTreePanelView*.swift`、`CanvasLeftGrabberHandle.swift`、`FocusProofreadCard.swift`）：将列表与搜索结果悬停 `@State` 下沉至行级视图、预分组减少 body 内遍历、`proofreadDualTable` 改 `@ViewBuilder` 替代 `AnyView`；边缘拉手 `dragOffset` 改 `@GestureState`；拉手与浮卡拖拽手柄统一使用原生 `resetCursorRects()`，消除 `NSCursor.push/pop` 与 `CanvasDocumentNSView` `set()` 混用串栈。

> **阶段 2 验收门禁（macOS 真机 5 项手测）**：`swift test` 通过外，必须在原生 macOS 窗口真机验证：① 原生全屏进出与退出后标题栏恢复（含未保存圆点联动）；② 全屏下经典↔沉浸切换与窄窗右栏展开时胶囊不撞车；③ 按住 `⌥` 原图预览时点开右键菜单或滚轮缩放不卡死；④ 拖拽浮卡中途 `⌘Tab` 切应用不卡死；⑤ 全屏下触发自定义锚点点选不穿透 HUD/拉手。

---

### 阶段 3｜画布、浮卡、编辑器与设置点状精修及测试收尾

#### 3A. 画布几何与 Overscroll 精度（`[R2]`）

- [x] **`[Critical][R2]` 修复 Overscroll 舞台首帧将空白页/未居中页推入右下角**（`CanvasAppKitViewport.swift`、`CanvasViewportMath.swift`）：拿到真实 `contentView.bounds.size > 1` 前禁止写入 `lastLayoutViewportSize`（消除 `600×600` 占位锁死图片左上角）；无标号居中请求时将初始 `clipOrigin` 定位至水平居中 + 顶部留白（或整页居中）。
- [x] **`[High][R2]` `CanvasViewportAnchor.clamped` 与 `clampScale` 防 `NaN`/非有限值**（`CanvasViewportMath.swift`、`AppSettingsStore.swift`）：对 `!isFinite` 值先回退 `.center` / `0.8`，杜绝 `AppSettingsStore` `didSet` 因 `.nan != .nan` 无限递归栈溢出及 `docView.frame` 污染。
- [x] **`[Medium][R2]` 修复 `handleViewportResize` 漂移与 `syncFromSwiftUI` 未取消在途动画**（`CanvasAppKitViewport.swift`）：缓存 resize 前 `lastKnownClipOrigin` 传入 `viewportResizeAnchoredOrigin`；`syncFromSwiftUI` 应用 `targetOrigin` 前先调用 `cancelOngoingClipAnimation()`。
- [x] **`[Medium][R2][R4]` 修复经典双栏校对下右键删除矩阵回归**（`CanvasAppKitViewport+Interactions.swift`）：统一条件为 `cmdPressed || (workMode == .label && !reviewMode.showsDualReviewUI && !isFocusProofreadActive)`，同时修复 Round 2 禁用 `⌘+右键` 与 Round 4 经典双栏普通右键误直接删标两处偏差。

#### 3B. 浮卡布局契约与编辑器 / IME（`[R4]`）

- [x] **`[High][R4]` 修复浮卡最小高度裁剪（`235pt > 184pt`）与 `260pt` 窄画布横向溢出**（`FocusProofreadLayout.swift`、`FocusProofreadCard.swift`）：保证 `estimateSectionHeights` 在任意 `maxCardHeight >= minCardHeight` 下严格满足 `totalCardHeight <= maxCardHeight`（编辑区弹性填充、空间不足按比例压缩，消除双栏 51pt 裁切与单栏 10pt 死白）；`computeLayout` 用真实 `viewportSize.width` 夹紧（消除 260pt 中栏下 42pt 溢出）。
- [x] **`[High][R4]` 修复 `MacTextEditor` 首次挂载丢焦点与中文 IME 组合态撤销覆盖**（`MacTextEditor.swift`、`WorkspaceViewModel+Proofread.swift`、`WorkspaceViewModel+Editing.swift`）：挂载时按请求异步 `makeFirstResponder`（修复切入 Focus 或离开完成卡/幽灵卡后无法直接打字）；显式 Undo/Revert/`⌘↩` 时同步提交或清理 `hasMarkedText()` 防止模型变更被旧输入法缓冲区覆盖。
- [x] **`[High][R4]` 修复 `confirmAndJumpToNextUnreviewed()` 完成态误报与 `⌘⌥L` 真实宽度镜像**（`WorkspaceViewModel+Proofread.swift`、`FocusProofreadCard.swift`、`AppMenuCommands.swift`）：区分全项目真完成、筛选队列末尾与 `!focusAutoConfirmOnNext` 到达末尾三种状态，修正状态栏文案与关闭自动确认时的按钮 Tooltip；`⌘⌥L` 菜单镜像读取真实卡片宽度并处理非对称锚点夹紧重叠。

#### 3C. 搜索、跨页导航与列表滚动同步（`[R4]`）

- [x] **`[High][R4]` 修复 `⌘F` 抽屉折叠误关、搜索栏 `Esc` 回归与 Focus 搜索结果 Tab 细节**（`AppMenuCommands.swift`、`SearchReplaceBarView.swift`、`LabelTreePanelView.swift`）：搜索已开但宿主面板/抽屉折叠时按 `⌘F` 改为展开聚焦而非关闭；Find/Replace 文本框补 `.onExitCommand` 恢复 `Esc` 关闭；修复重开 `⌘F` 停留在旧 Tab 及 `ForEach` `.id(idx)` 与 `match.id` 身份冲突。
- [x] **`[Medium][R4]` 修复 Focus 跨页导航与列表/校对表选中同步及自动滚动缺陷**（`WorkspaceViewModel+Navigation.swift`、`WorkspaceViewModel+Proofread.swift`、`LabelTreePanelView+StandardList.swift`、`LabelTreePanelView+ProofreadTable.swift`）：跨页 `selectPreviousLabel`/`selectNextLabel` 清空 `focusPreFilterAnchor`；`selectProofreadRow` 点击软删行清空 `isFocusQueueCompleted`；列表行点击传 `focusEditor: isFocusProofreadActive || workMode == .input`；观察 `(selectedPageIndex, selectedLabelIndex)` 组合键修复切页同索引不滚动，为 `groupModeTree` 补 `ScrollViewReader`，将 `isStackedPageExpanded` 改为按页独立状态。

#### 3D. 设置页、本地化与回归测试收尾（`[R2][R4]`）

- [ ] **`[Medium][R2]` 修复设置窗口同步注册/宽高夹紧、`\star` 迁移、快捷键录制/冲突自愈与 `560pt` 窄窗换行**（`SettingsView.swift`、`AppDelegate.swift`、`AppSettingsStore.swift`、`ShortcutSettingsTab.swift`、`ExportAndModeSettingsTabs.swift`）：自定义 `NSView` 覆写 `viewDidMoveToWindow()` 仅首次同步注册（消除 800pt 闪屏），改用 `frameRect(forContentRect:)` 同时夹紧宽高并约束在 `screen.visibleFrame` 内；为默认 `\star`（`⭐` → `☆`）补一次性老用户迁移并修孤立 `("", "⭐")`；修复 `9e99f81` 启动冲突自愈误杀无关两键合法互换（swap）的问题，以及 `ShortcutSettingsTab` 录制监听器在切回主窗时仍拦截按键的问题；优化 `ModeSettingsTab` 在 `560pt` 宽度下的按钮排布。
- [ ] **`[Low][R2][R4]` 补齐三语本地化、清理死代码与跨函数串联回归单测**（`L10n+*.swift`、`FocusProofreadLayout.swift`、`CanvasCustomAnchorAndNavigationTests.swift`、`FocusProofreadPhase1Tests.swift`）：清理 5 处视图硬编码中文并接入三语 `L10n`；移除 `FocusProofreadLayout` 未使用 `leftDrawerWidth`/`rightDrawerWidth` 死代码；补齐 `WorkspaceSplitMath` + `estimateSectionHeights` + `computeLayout` 极端尺寸串联测试、`NaN`/无标号首帧/`LabelNavigationQueue.step` 空态边界、及 `holdDelay > 0` 异步 `⌥` 预览回归单测。

---

## 远期专题与架构优化（按需 / 实测驱动）

- [ ] **性能与体积**：Release 实测大图、长条图、多话工程、密集标号、长时间内存与文件增长；按采样结果决定优化对象。
- [ ] **备份策略**：评估 `.bak` 格式、跨工程总占用、重复快照和保留周期。现有实现要求文件路径与脏状态，按源目录保留最近 20 份普通备份或校对备份组；先核实实际清理与孤立文件，再评估替代方案。工程当前状态不能替代历史恢复点。
- [ ] **校对增强（按需）**：跨层分组与删页同步、更新译稿重新挂基、SDK 工程显示名、分组颜色持久化。先收集真实阻塞案例再排期。
- [ ] **编辑/拖拽热路径单页增量快照 patch**：将 `DocumentSession::page_snapshot(page_index)` 扩展支持 `Proofread` 后端并附带轻量元状态，使 `WorkspaceViewModel.perform()` 在打字/60fps 拖拽时仅局部 patch 当前页，将 FFI 流量从 O(全工程) 降至 O(单页)（待 Release 大工程实测采样后按数据落地）。
- [ ] **拆分 `engine/src/session.rs` 标准后端**：将 `StandardBackend` 抽离至独立 `engine/src/standard_state.rs`（与 `proofread_state.rs` 对称），让 `session.rs` 收敛为纯锁控、双后端路由与 UniFFI 门面。
- [ ] **跨平台小边界收口（Windows 迁移前置）**：为 `DocumentSession` 补齐 `find_newer_different*Backup` 免整份 `ProjectSnapshot` 回传接口；将 `safeImageURL` 中的纯路径规整与越界校验规则抽入 Engine，确保 macOS / Windows 行为一致。
- [ ] **macOS 热点文件拆分**：将 `WorkspaceViewModel+FileIO.swift`（944 行）按普通文档与校对工程拆分。
