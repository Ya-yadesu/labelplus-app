# 校对工程文件设计（LP 主干 + 旁路 JSON）

- 日期：2026-12-08（rev.2）
- 状态：待评审
- 关联：labelplus-sdk `feature/proofread-enhance`（双层校对模型）、labelplus-app TODO「修改校对模式逻辑」
- 决策基线：**LP `.txt` 仍是主干与交付物；双层校对模型的产物存为旁路 JSON 工程文件，按需加载；旧路径保留并可按不完善状态降级**

---

## 1. 背景

### 1.1 现状（labelplus-app 当前实现）

校对走「双文件 + 运行时猜对齐」：

| 组件 | 作用 | 代价 |
|---|---|---|
| 只读参照文件（翻译稿） | 提供基准 | 基准在**磁盘另一份文件**里，随时可能被改动 |
| 可编辑校对稿（`_校对.txt`） | 校对结果 | 删除标号是**物理删除**，恢复要靠 Diff 反推 |
| `engine/src/diff.rs`（639 行） | Hungarian 全局最小权匹配 + 字符级 LCS | 两文件无标号对应关系，只能靠坐标 + 文本相似度猜 |
| `ReviewProgressStore`（245 行） | 确认进度存 `backup/review_progress/*.review.json` | 用 FNV 指纹 + 空间校验把进度「猜回」标号上 |

这三处复杂度都不是业务需求，而是**标号没有稳定身份**的衍生物。

### 1.2 SDK 双层模型提供的语义

`labelplus-sdk/src/proofread/model.rs`：

- 文档 = **翻译层**（基准，校对模式下只读）+ **校对层**（结果）。
- 每条校对标签携带 `origin: Option<Shared<TranslationLabelData>>`：
  - `None` → 校对新增（`is_added()`）；
  - `Some` → 绑定某条翻译标签，且翻译层的值就是**未被修改的原值**。
- 差异由此**推导**（无需匹配）：文本、位置、分组分别与原值比较；删除 = `deleted == true`（软删，可 restore）。
- `proofread_confirmed` 是模型内字段，随文件保存，不再需要指纹。
- `proofread_mode` 一旦开启，翻译层只读；**没有 disable 接口**。
- 导出 LP 文本时若处于校对模式，按校对层压平（跳过软删）。

### 1.3 本次决策

双层模型不取代 LP，而是作为**校对的工程记录**：

- 翻译稿 `X.txt` —— 主干，永远不被校对流程写入。
- 校对稿 `X_校对.txt` —— 校对层压平后的 LP，交付面，旧版应用与协作者可直接打开。
- 校对工程 `X_校对.proofread.json` —— SDK v2 JSON，含基准层 + 结果层 + 确认状态 + 软删记录，按需加载。

旧路径（双文件 + `.review.json`）继续可用；当校对文件是**纯 txt、无配对工程**时自动退化到旧路径，并提示「当前校对功能会以不完善状态运行」。

---

## 2. 文件模型

```text
作品目录/
  ch01.txt                      # 翻译稿（主干；校对流程绝不写入）
  ch01_校对.txt                  # 校对稿：压平后的 LP（交付面）
  ch01_校对.proofread.json      # 校对工程：schema_version=2 的双层文档
```

配对规则：`<stem>.proofread.json` 与 `<stem>.txt` 同目录同 stem（例如 `ch01_校对.proofread.json` ↔ `ch01_校对.txt`）。工程文件本身**自包含**（内嵌基准层 = 生成工程时翻译层的克隆），即使原翻译稿被移动或后续被改写，已存校对工程仍可正确解释。

### 2.1 不变量

1. 翻译稿 `X.txt` 在校对流程中只读（应用层不写、也不通过 SDK 改写）。
2. **JSON 是真源，LP 是派生视图**。保存顺序：先写 JSON（原子），再写 LP（原子）。中途崩溃时 LP 落后，下次打开由一致性校验发现并处理。
3. 校对工程不可「退回单层」（SDK 无 `disable_proofread_mode`）。退出校对 = 关闭文件；要重新校对只能从 LP 重新生成工程。
4. 工程文件不携带分组颜色（SDK categories 只有名字；作者已确认颜色只留在应用/中间层）。颜色继续由 engine 按索引维护，加载时复用 `apply_preset_colors`。
5. **自动备份与恢复按对处理**：`X_校对.proofread.json` 与 `X_校对.txt` 同批备份；恢复时若只有 JSON，可即时重建 LP。

### 2.2 LP 与工程漂移：复用现有匹配算法做「回流」

校对稿 LP 可能被外部工具（旧版应用、文本编辑器）改写。打开工程时执行回流（reconcile），**不再只弹三选一**：

设：

- `B` = 由工程压平出的可见标签序列（软删标签不参与，文本取校对层）。
- `T` = 磁盘上 `X_校对.txt` 的标签序列（去 BOM、归一化 CRLF）。

若 `B == T`，无漂移。否则**直接复用 `diff.rs` 的现有匹配器**（Hungarian 最小权匹配，代价函数为归一化坐标距离 + 文本相似度；`MAX_MATCH_COST = 0.95`，位置阈值 `POSITION_CHANGED_EPSILON = 0.015`），把 `B` 与 `T` 配对后逐条分类：

| 情况 | 归类 | 处理 |
|---|---|---|
| 配对成功，文本与坐标均相同 | 未改动 | 照常显示，不打扰 |
| 配对成功，仅文本不同 | 外部改写 | 标「外部改写」，默认接受外部文本 |
| 配对成功，仅坐标不同 | 外部移动 | 标「外部移动」，默认接受外部坐标 |
| 配对成功，文本与坐标都不同 | 外部改写 + 移动 | 同上合并 |
| `B` 有、`T` 无 | 外部删除 | 对应校对标签软删（派生标签）或移除（新增标签） |
| `B` 无、`T` 有 | 外部新增 | 导入为 `origin = None` 的校对标签 |
| 匹配代价贴近阈值 | 待确认 | 不自动处理，进入面板 |

**「差异不大」自动接受**：无「待确认」、无外部新增/删除，且改动标签数 ≤ max(3, 可见标签数的 10%) → 整批应用为**一条可撤销命令**「同步外部改动」，并轻提示「已同步 N 处外部修改」。

其余情况打开「同步外部改动」面板：逐条列出状态、旧值/新值、字级 Diff，可单条接受/忽略；接受后同样合并为一条撤销。面板另提供两个出口：

- 「以工程为准，重新导出校对稿」——覆盖 LP 的外部改动（工程不受影响）。
- 「按纯文本打开」——进入不完善状态，工程文件在磁盘上保持不动。

**不变量**：回流只改校对层，**永不改翻译层基准**；因此外部改动同样可撤销、可回看，不会悄悄改变「校对基于哪一版翻译」的事实。

### 2.3 为什么允许回流，而不把 LP 当只读产物

LP 是交付面，必然会被外部工具碰。把漂移当错误（只弹「以谁为准」）会把用户逼到二选一；用现有匹配器做回流，则把「猜测」限制在**只在漂移发生时、只为了把外部改动接回有身份模型**这一件事上，主路径仍然零猜测。这是对现有 `diff.rs` 的复用，不是对它的复活。

---

## 3. 工作流与入口

### 3.1 打开

| 打开的文件 | 同 stem 有工程？ | 行为 |
|---|---|---|
| `X.txt` | — | 翻译模式（现状，不变） |
| `X_校对.proofread.json` | — | 双层校对模式；若 `X_校对.txt` 存在则走 §2.2 回流 |
| `X_校对.txt` | 有 | 双层校对模式（以工程为准，先回流） |
| `X_校对.txt` | 无 | **旧路径**：普通文件 + 双文件 Diff；提示「当前校对功能会以不完善状态运行」 |

### 3.2 进入校对（从翻译稿）

0. 源文件仅支持 LP `.txt`。Meo `.json` 属旧协作格式，先按现状导出/另存为 LP 再进入校对（不阻塞本设计）。
1. 复制 `X.txt` → `X_校对.txt`（沿用现有 `suggestedProofreadCopyURL` 命名规则）。
2. `proofread::import_lp_text` + `enable_proofread_mode` → 生成 `X_校对.proofread.json`。
3. 之后所有编辑写工程；`⌘S` 同时写工程与压平后的 LP。

### 3.3 校对入口收敛（合并 TODO「修改校对模式逻辑」）

现状是三个入口（仅翻译 / 双文件 / 仅校对），用户先声明模式。本设计把它改为**一页 + 自动判断**，因为工程文件自包含后，「有没有基准」不再由用户口头声明决定：

**单一文件选择器（支持拖放）**

| 选中的文件 | 页面行为 |
|---|---|
| `*.proofread.json` | 直接可确认；若同 stem LP 存在，进入时做回流 |
| `*.txt` | 显示「这是翻译稿 / 这是校对稿」二选一 |
| ├ 翻译稿 | 显示「创建校对工程并进入」；生成 `<stem>_校对.proofread.json` + `<stem>_校对.txt` |
| └ 校对稿 | 有同 stem 工程 → 直接加载；无 → 显示提示条，并可「去找同名 .proofread.json…」 |
| 其他/无损 | 确认按钮置灰 |

**提示与引导**

- 校对稿是纯 txt 且无工程时：提示「未找到校对工程：删除标记、移动标记、确认进度可能无法恢复，当前将以不完善状态运行」，并在文件选择器旁常驻一行「推荐选择 `.proofread.json` 校对工程，可完整还原校对状态」。
- 旧的双文件（翻译稿 + 校对稿）保留为「兼容模式」折叠区，供存量 `.review.json` 流程继续使用。
- 「仅有校对稿」不再一律禁用确认：有工程即可进入；只有「纯 txt 且用户拒绝进入不完善状态」时按钮才置灰。

---

## 4. 引擎改动（Rust）

### 4.1 新增模块

| 文件 | 内容 | 估行数 |
|---|---|---|
| `engine/src/proofread_session.rs` | `ProofreadSession`：加载/保存工程、双层快照、命令执行、撤销重做 | ~550 |
| `engine/src/proofread_command.rs` | 校对层命令（文本/位置/分组、增、软删、恢复、确认、重排） | ~250 |
| `engine/src/reconcile.rs` | §2.2 回流：复用 `diff.rs` 匹配，产出「未改动/外部改写/外部移动/外部新增/外部删除/待确认」并生成批量命令 | ~200 |
| `engine/src/diff.rs` | 新增 `diff_proofread_project`（origin 比较，复用 `LabelDiffEntry` 形状），保留旧实现 | +150 |
| `engine/src/format.rs` | v2 读写（`load_proofread_json` / `export_proofread_json`）、`flatten_lp_text`、`.proofread.json` 识别 | +200 |
| `engine/src/lib.rs` | UniFFI 导出 `ProofreadSession` 与相关类型 | +120 |

改动面刻意**不触碰** `session.rs` / `command.rs`（翻译主流程），保持隔离。

### 4.2 决策点 D1：engine 如何调用 SDK 双层模型

已核实：`proofread::model` 虽是 `pub mod`，但 `ProofreadPageData::initialize()`、`shared()`、`LpProofreadProject::from_data()` 均为 `pub(super)`。engine 能用的入口只有 `format` 的 parse/export 函数（拿到裸数据结构），或 COM 接口。

**为什么这构成问题**：「校对层从翻译层克隆、删除是软删、校对模式下翻译层只读」这三条规则不是数据结构自带的，而是 `proofread/com.rs` 里方法实现的一部分（`initialize()`、`remove_proofread_label()` 对 origin 的判断、`Handle::edit()` 的模式检查）。只拿数据结构，就只拿到「一堆 `Arc<RwLock<…>>`」，拿不到「会守规矩的对象」。

**方案 a（推荐）：数据模型 + format 函数**
- engine 自行实现约 60 行语义（初始化克隆、软删/恢复、层锁校验）。
- 优点：不引入 `windows-core` 到 engine，无 `unsafe` COM 调用；快照直接读 `Arc<RwLock<…>>`。
- 代价：语义复制一份，SDK 改规则时要同步（「语义漂移」风险）。

**方案 b：COM 接口层**
- 入口：`proofread::load_json` / `import_lp_text` 返回 `ILpProofreadProject`。
- 优点：语义由 SDK 保证，不复制。
- 代价：engine 需 `windows-core` 依赖 + 大量 `unsafe`/`HRESULT` 样板；快照需逐标签 get；错误映射繁琐。

**取舍**：先用 a。抄的规则只有三条、集中在一个文件、有单测锁住；若日后 SDK 语义频繁变动，优先请作者提供安全 Rust 门面（`pub` 的 `initialize` / `from_data` / 只读迭代器），而不是让 engine 全面改走 COM。

### 4.3 快照扩展

`LabelSnapshot` 增加层信息（翻译模式下填默认值）：

```rust
pub enum LabelLayer { Translation, Proofread }

pub struct LabelSnapshot {
    // ...现有字段
    pub layer: LabelLayer,
    pub origin_index: Option<u32>,   // 绑定的翻译标签索引；None = 校对新增
    pub origin_x: Option<f64>,
    pub origin_y: Option<f64>,
    pub origin_category_index: Option<u32>,
    pub origin_text: Option<String>,
    pub is_deleted: bool,
}
```

`effective_text` 在校对模式下 = 校对层文本；软删标签不参与导出与画布绘制，但保留在快照里以便列表显示删除线与恢复。

### 4.4 Diff

`diff_proofread_project` 输出复用现有 `ProjectDiffSnapshot` / `LabelDiffEntry`，`ReviewReferenceDiffPane`、`LabelTreePanelView` 的筛选与字级 Diff 几乎不用改；区别只在来源：旧路径两份快照 → Hungarian，新路径同文档两层 → 按 `origin_index` 配对。

### 4.5 撤销与确认

- 撤销：沿用现有命令栈模式，每条校对命令保存旧值，undo 反向应用。
- 「进入校对模式」不是可撤销命令（`enable_proofread_mode` 不可逆），作为文件级动作记录。
- 回流（§2.2）与「全部确认」都合并为单条可撤销命令。

---

## 5. UI 改动（macOS Swift）

| 位置 | 改动 | 估行数 |
|---|---|---|
| `EnterProofreadSheet.swift` | 按 §3.3 重写为单页（类型判断、提示条、推荐 JSON、兼容模式折叠区） | ~220 改 |
| `WorkspaceViewModel.swift` | 工程路径与保存（JSON→LP）、回流触发与结果、校对快照接线 | ~350 改 |
| `ReconcileSheet.swift`（新） | 「同步外部改动」面板：状态列表、旧/新文本、字级 Diff、接受/忽略、两个出口 | ~220 |
| `LabelTreePanelView.swift` | 状态改读 `is_deleted` / `origin_index`（不再从 Diff 反推）；新增/删除/移动徽标 | ~120 改 |
| `ReviewReferenceDiffPane.swift` | 数据源切换（结构不变） | ~60 改 |
| `ReviewProgressStore.swift` | 仅旧路径使用；新路径写模型内 `proofread_confirmed` | 保留，不新增 |
| `BackupManager.swift` | 工程与校对 LP 成对备份/恢复；仅 JSON 时可重建 LP | ~80 改 |

保存语义：校对新路径下 `⌘S` = 写 `X_校对.proofread.json` → 压平 → 写 `X_校对.txt`。

---

## 6. 分期

### P0 引擎（先跑通闭环，不接 UI）
1. `format.rs`：v2 读写、flatten、`.proofread.json` 识别。
2. `ProofreadSession`：打开工程 → 快照 → 改文本/位置/分组/增/软删/恢复/确认 → 保存。
3. origin-based Diff。
4. `reconcile.rs`：回流分类 + 自动接受阈值 + 批量命令。
5. Rust 单测：LP → 进入校对 → 各类修改 → 保存 → 重载一致；外部改动 LP → 回流结果符合分类。

### P1 UI（可用）
6. 入口重写（§3.3）+ 提示与推荐 JSON。
7. 列表、Diff 面板、回流面板接新快照。
8. 保存/另存/备份/恢复适配双文件。

### P2 打磨
9. 旧 `.review.json` 一次性提示与兼容模式入口。
10. 大项目性能与体积实测（双层 JSON）。
11. 三语文案、快捷键、空态与错误态核对。

工作量粗估：引擎约 1.4–1.6k 行、Swift 约 800–900 行，含测试约 4–5 个工作日当量。

---

## 7. 验收标准

1. 打开真实 LP 翻译稿 → 进入校对 → 改文本、移动、改分组、删除、新增、确认 → 保存。
2. 产物：`X_校对.txt`（旧版 LabelPlusFX 可直接打开、内容为校对结果）+ `X_校对.proofread.json`。
3. 原 `X.txt` 的哈希与 mtime 不变。
4. 重新打开工程：删除线、移动标记、新增标记、确认状态全部还原。
5. 外部改 `X_校对.txt` 后打开工程：
   - 小改动 → 自动回流，提示同步条数，`⌘Z` 可整体撤销；
   - 结构性改动 → 面板逐条列出，接受后 `⌘Z` 可整体撤销；
   - 「以工程为准重导」与「按纯文本打开」两条出口行为正确。
6. 纯 `X_校对.txt`（无工程）打开 → 旧路径可用，并出现过「不完善状态」提示与「推荐选择 .proofread.json」引导。
7. 备份恢复同时还原工程与校对 LP；仅有 JSON 时 LP 可重建。
8. 校对模式保存/撤销/恢复/备份不破坏翻译模式的既有测试（现有 Rust 19 + Swift 44 用例）。

---

## 8. 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| SDK 处于 `feature/proofread-enhance`，接口会继续改 | engine 直接依赖，编译期暴露，但可能反复返工 | P0 只接 `format` + 数据模型最小面；语义集中在 `proofread_session.rs` |
| `pub(super)` 阻止复用 SDK 语义 | 需复制 initialize/软删规则 | 见 D1；必要时向作者要安全门面 |
| 基线下沉：工程内基准是快照，翻译稿后续更新不会自动同步 | 校对基于旧翻译 | 明确定义「工程 = 某一版翻译的快照」；「重新挂基」列为后续独立需求（SDK 无接口） |
| 回流匹配误判（外部改动大时） | 把外部标签错配到别的标号 | 只在结构无增删且改动占比小时自动接受；其余强制走面板；面板展示字级 Diff 供确认 |
| v2 JSON 未知字段不保真 | 不能塞自定义元数据（配对哈希等） | 不做自定义字段；配对靠命名 + 内容比对 |
| 文件体积翻倍 | 大项目保存/打开变慢 | P2 实测；必要时压缩（不在本期） |
| 双轨维护（旧 `.review.json` + 新工程） | 长期成本 | 旧路径标记为「兼容模式」，不再演进 |

---

## 9. 已决事项与遗留问题

已决：

1. 工程文件命名：`X_校对.proofread.json`（显式类型，便于识别与配对）。
2. 备份：工程与校对 LP 成对备份，仅 JSON 时可重建 LP。
3. 导入入口：纯 txt 校对稿给出不完善状态提示，并在选择器旁常驻「推荐 .proofread.json」引导。
4. 颜色：不进入 SDK；engine 按索引维护，加载时套用预设。
5. 漂移处理：复用 `diff.rs` 匹配器做回流，允许小差异自动兼容（§2.2）。

遗留（实现前或 P2 再定）：

- 回流自动接受阈值的具体取值（当前建议 `max(3, 10%)`），需要真实项目样本校对。
- 「打开已有校对工程」与「从翻译稿新建」是否拆成两个明确动作（当前合并在一页内按文件类型分流）。
- 回流后是否自动重写 LP 以消除漂移（当前设计：不改写，等下次保存统一写出）。
- 校对模式下「导出当前页」与「导出为 LP」的默认层（应为校对层，需与现有导出菜单文案核对）。
