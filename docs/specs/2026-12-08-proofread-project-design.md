# 校对工程文件设计（LP 主干 + 旁路 JSON）

- 日期：2026-12-08（rev.3）
- 状态：待评审
- 关联：labelplus-sdk `feature/proofread-enhance`（双层校对模型）、labelplus-app TODO「修改校对模式逻辑」
- 决策基线：**LP `.txt` 仍是主干与交付物；双层校对模型的产物存为旁路 JSON 工程文件，按需加载；旧路径保留并可按不完善状态降级**

---

## 1. 背景

### 1.1 现状

校对走「双文件 + 运行时猜对齐」：只读参照文件提供基准、`_校对.txt` 存结果、`diff.rs`（639 行）用 Hungarian 匹配猜对应、`ReviewProgressStore`（245 行）用 FNV 指纹猜进度。三处复杂度都不是业务需求，而是**标号没有稳定身份**的衍生物。

### 1.2 SDK 双层模型提供的语义

- 文档 = **翻译层**（基准，校对模式下只读）+ **校对层**（结果）。
- 校对标签携带 `origin: Option<Shared<TranslationLabelData>>`：`None` = 校对新增；`Some` = 绑定某条翻译标签，且翻译层的值就是未被修改的原值。
- 差异可推导：文本、位置、分组分别与原值比较；删除 = `deleted == true`（软删，可 restore）。
- `proofread_confirmed` 随文件保存，不再需要指纹进度。
- `proofread_mode` 开启后翻译层只读，**没有 disable 接口**。
- 导出 LP 时按校对层压平（跳过软删）。

### 1.3 本次决策

- 翻译稿 `X.txt`：主干，校对流程绝不写入。
- 校对稿 `X_校对.txt`：压平后的 LP，交付面。
- 校对工程 `X_校对.proofread.json`：SDK v2 JSON，含基准层 + 结果层 + 确认状态 + 软删记录。
- 旧路径（纯 txt + `.review.json`）保留；纯 txt 无工程时提示「以不完善状态运行」。

---

## 2. 文件模型

```text
作品目录/
  ch01.txt                      # 翻译稿（主干；校对流程绝不写入）
  ch01_校对.txt                  # 校对稿：压平后的 LP（交付面）
  ch01_校对.proofread.json      # 校对工程：schema_version=2 的双层文档
```

配对规则：`<stem>.proofread.json` ↔ `<stem>.txt`，同目录同 stem。工程文件自包含（内嵌基准层 = 生成时翻译层的克隆）。

### 2.1 不变量

1. 翻译稿 `X.txt` 在校对流程中只读。
2. **JSON 是真源，LP 是派生视图**。保存顺序：先写 JSON（原子），再写 LP（原子）。
3. 工程不可退回单层（SDK 无 `disable_proofread_mode`）。退出校对 = 关闭文件。
4. 工程不携带分组颜色（颜色留在应用/中间层，作者已确认）；加载时按索引沿用预设颜色。
5. **自动备份与恢复按对处理**：工程 + 校对 LP 同批备份；仅 JSON 时可重建 LP。
6. **分组操作必须同时作用于两层并保持索引一致**；删除校验覆盖翻译层 + 校对层（**含 `deleted == true` 的软删标签**）。
7. **删除页面会丢弃该页的翻译层基准**（页面骨架由两层共享），因此页面删除在校对模式下是破坏性但可撤销的操作，需在 UI 明确提示。

### 2.2 漂移判定与回流

#### 判定：比文本，不比坐标

SDK 导出 LP 时坐标格式化为 4 位小数（`lp_text.rs:196` 的 `{:.4}`），而工程里存原始 f64（拖拽后可能是 `0.2500314159…`）。**任何基于 f64 相等的判定都会每次打开都误报漂移。**

因此：`B` = 工程压平后的 LP 文本；`T` = 磁盘 LP 去 BOM、`\r\n`→`\n` 后的文本；**直接比较字符串**。两者都由同一个导出函数产生，天然免疫精度问题。

若 `B == T` → 无漂移；不等 → 进入回流。回流对齐时若最终「改动 0 处」，说明外部只是重排/重写格式，视为无漂移，不打扰用户，下次保存自然规范化。

#### 对齐基准

- **分组**：按**名字**对齐（不是按索引）。名字集合不同、存在重名 → 归类为结构性变更。名字集合相同但顺序不同 → 按名字把外部标签的 `category_index` 重映射到工程索引空间，再比较。
- **页面**：按**名字**对齐。
- **标签**：复用 `diff.rs` 的匹配器，但需要暴露匹配代价（见 §4.4）。

#### 标签级分类

| 情况 | 归类 | 处理 |
|---|---|---|
| 文本与坐标都相同 | Unchanged | 照常显示 |
| 仅文本不同 | TextModified | 默认接受外部文本 |
| 仅坐标不同 | Moved | 默认接受外部坐标 |
| 文本与坐标都不同 | TextAndMoved | 同上合并 |
| B 有、T 无 | Deleted | 对应校对标签软删 |
| B 无、T 有 | Added | 导入为 `origin = None` 的校对标签 |
| 匹配代价 ≥ 0.70 且未达不可匹配阈值 | Ambiguous | 不自动处理，进面板 |

**软删标签被外部写回**：`B` 不含软删标签，外部在同位置用同文本重写会命中 `Added`（`origin = None`），而不是恢复原软删派生标签。**这是预期行为**，不视为 bug——回流的身份依据是文本可见内容，不是「用户意图」。

#### 结构性变更：不自动应用

以下变更一律归为结构性，**不自动回流**，面板只给两个出口（「以工程为准重导」/「按纯文本打开」）：

- 分组集合变化：外部新增、删除、改名分组（含重名）。
- 页面骨架变化：外部新增页、删除页、改页名、调整页序。

理由：页面与分组骨架**同时承载基准层**，回流只允许改校对层；若把骨架变更自动套用，要么改写已冻结的基准（破坏「校对基于哪一版翻译」的事实），要么产生无法解释的索引错位。这类改动的正确入口是正常编辑流程或重建工程，不是回流。

#### 自动接受条件

```text
无结构性变更 且 无 Ambiguous 且 改动条数 ≤ max(3, min(10, 可见标签总数 × 10%))
```

- 阈值按**整本**统计，但封顶 10 条：大项目里「10% = 上百条」不应静默吞掉。
- 不满足则打开「同步外部改动」面板，逐条接受/忽略。
- 接受后整批合并为**一条可撤销命令**「同步外部改动」。
- 回流**不自动写盘**，留到下次 `⌘S`，保持「打开无副作用」。

---

## 3. 工作流与入口

### 3.1 打开判定

**唯一可靠信号是「同 stem 是否存在 `.proofread.json`」，绝不依赖 `_校对` 文件名后缀**——用户可能把校对稿命名成 `ch01_pr.txt`。

| 打开的文件 | 判定 | 行为 |
|---|---|---|
| `X.txt` | 同 stem 有 `.proofread.json` | 双层校对模式（以工程为准，先回流） |
| `X.txt` | 无 | 翻译模式（现状，不变） |
| `*.proofread.json` | 内容 `schema_version == 2` | 双层校对模式；若同 stem LP 存在则回流 |
| `*.json`（Meo） | 有 `groupList` + `transMap` | 旧 Meo JSON（现状） |

`format::load_auto` 必须按 `schema_version` 分流：`2 → load_proofread_json`，并返回 `LoadedDocument` 枚举（详见 §4.1）。v1 SDK JSON 已移除，不保留分支；其它 `schema_version` 一律报 `InvalidFormat`。

### 3.2 创建校对工程与覆盖保护

1. 源文件仅支持 LP `.txt`（Meo 先导出为 LP）。
2. 复制 `X.txt` → `X_校对.txt`；`import_lp_text` + 初始化 → 生成 `X_校对.proofread.json`。
3. **目标文件已存在时不得静默覆盖**：返回 `AlreadyExists`，UI 提供「打开已有工程 / 另选文件名 / 覆盖重建」三选。

### 3.3 入口收敛（合并 TODO「修改校对模式逻辑」）

单页 + 文件选择器（支持拖放），按 §3.1 判定分流：

| 选中文件 | 页面行为 |
|---|---|
| `*.proofread.json` | 可直接确认；同 stem LP 存在时提示将执行回流 |
| `*.txt`（同 stem 有工程） | 可直接确认（双层模式） |
| `*.txt`（无工程） | 显示提示条「未找到校对工程：删除标记、移动标记、确认进度可能无法恢复」，并提供「去找同名 .proofread.json…」；用户确认后按不完善状态进入 |
| 其他 | 确认按钮置灰 |

选择器旁常驻一行「推荐选择 `.proofread.json` 校对工程」；旧双文件（翻译稿 + 校对稿）降级为「兼容模式」折叠区。

---

## 4. 引擎改动（Rust）

### 4.1 统一门面：一个 `DocumentSession`，两种后端

**不导出两个平行 Session 对象。** 原因：`WorkspaceViewModel`（近 3000 行）直接调用 28 个 `DocumentSession` 方法（含 `batchSetTranslations`、`restorePageWithLabels`、`syncPages`、`savePageLpText` 等次级路径），两个对象会让 Swift 侧到处分叉，或被迫新增一层 Protocol 适配器，且容易漏掉查找替换/格式检查这类路径。

```rust
pub struct DocumentSession { inner: Mutex<SessionInner> }

struct SessionInner {
    backend: Backend,
    listeners: Vec<ListenerEntry>,
    revision: u64,
    next_listener_token: u64,
}

enum Backend {
    Standard(StandardState),   // 现有 SessionInner + EngineState + Command
    Proofread(ProofreadState), // ProofreadDoc + ProofreadCommand
}
```

- `DocumentSession` 的既有方法全部改为分发：`match &mut inner.backend { Standard(s) => 既有逻辑, Proofread(p) => 校对逻辑 }`。既有逻辑**原样搬进** `StandardState` 的方法里，不改语义。
- 校对专属方法（`restore_label`、`set_proofread_confirmed`、`confirm_all`、`apply_reconcile`、`reconcile_external_lp`）在 Standard 后端返回 `InvalidArgument("not available in translation mode")`。
- 校对模式不支持的既有方法（`sync_pages`、`batch_rename_pages`、`restore_page_with_labels`、`mark_recovered`）返回 `InvalidArgument("not available in proofread mode")`。
- 新增构造器：`from_proofread_file(path)`、`from_any_file(path)`（按 §3.1 判定）、`create_proofread_from_lp_text(lp, json_path, lp_path, overwrite)`。
- `snapshot()` 返回同一 `ProjectSnapshot` 类型，校对后端填充 §4.3 的扩展字段。

| 文件 | 职责 | 估行数 |
|---|---|---|
| `engine/src/session.rs` | `SessionInner` 改为 backend 分发；既有逻辑抽到 `StandardState` | 重构 ~400 改 |
| `engine/src/proofread_session.rs` | `ProofreadState`（文档语义 + 命令栈 + 保存 + 回流应用） | 新建 ~600 |
| `engine/src/proofread_command.rs` | 校对层命令与撤销 | 新建 ~250 |
| `engine/src/reconcile.rs` | 漂移判定与分类（文本比较、分组/页面对齐、结构性判定） | 新建 ~250 |
| `engine/src/format.rs` | v2 读写、压平、`load_auto` 分流、`LoadedDocument` | +220 |
| `engine/src/diff.rs` | 暴露带 cost 的匹配；origin Diff | +180 |
| `engine/src/model.rs` | `LabelSnapshot` 扩展 | +40 |
| `engine/src/error.rs` | `AlreadyExists` | +5 |
| `engine/src/lib.rs` | 模块与导出 | +60 |

### 4.2 决策点 D1：engine 如何调用 SDK 双层模型

**采用：直接使用现有 COM ABI（已与 SDK 作者沟通）**。engine 通过 `ILpProofreadProject` / `ILpProofreadPage` / `ILpProofreadLabel` / `ILpTranslationLabel` 读写校对文档，不在 SDK 侧新增 Rust 专属 API，也不在 engine 复制领域语义。

理由：Rust 只是当前实现的便利选择，契约应停在跨语言的 COM ABI 上。初始化、软删/恢复、层锁、级联清理因此只有 SDK 内一份实现，SDK 保持现有 `pub(super)` 边界不变。

影响：

- `ProofreadState` 持有一个 `ILpProofreadProject`，打开、命令、快照、保存都经接口完成；不引入新的第三方 crate（`windows-core` 本就在依赖图中，engine 直接声明同版本以便命名 `HRESULT`）。COM 风格 vtable 在 macOS 上可用，不需要 Windows COM 运行时。
- 接口没有 origin 索引访问器：快照的 `origin_index`（§4.3）由 engine 用 `get_origin_translation_label` 取出 origin，再遍历翻译标签、按 `IUnknown` 身份比对得出。

### 4.3 快照扩展

`LabelSnapshot` 增加：`layer`、`origin_index`、`origin_x/origin_y`、`origin_category_index`、`origin_text`、`is_deleted`。翻译模式一律填默认值。校对模式下 `translation` 放校对层文本（编辑器直接编辑），基准值放 `origin_*`。

### 4.4 Diff 与匹配代价

- `diff_proofread_snapshot(snapshot)`：按 origin 直接比较，产出既有 `ProjectDiffSnapshot`。
- 把 `diff.rs` 内部的匹配（`cost_matrix` + `label_pair_cost`）抽成 `pub(crate) fn match_labels(...) -> Vec<MatchPair { reference_index, candidate_index, cost }>`，供 `diff_projects` 与 `reconcile` 共用。
- **Ambiguous 阈值**：`cost ≥ 0.70`（`MAX_MATCH_COST = 0.95`）。该值需用真实项目样本校准，先写常量 `AMBIGUOUS_COST_THRESHOLD`。

### 4.5 撤销

两个后端各自维护命令栈；`undo/redo/is_dirty/undo_description` 由门面统一转发。「进入校对模式」不是可撤销命令；回流与「全部确认」各合并为单条命令。

### 4.6 加载校验与两层一致性

SDK 的 `proofread::format::from_json_str` 允许 `proofread_mode: false`、空分组、重名页、越界 `category_index`、越界坐标。Engine 加载时必须补齐：

- `proofread_mode == true`；否则报格式错误（校对工程必须处于校对模式）。
- 分组非空、名字唯一（复用现有 `validate_loaded_project` 规则）。
- 页面名非空、唯一。
- 两层坐标 clamp 到 `[0.0, 1.0]`（沿用现有加载期钳制策略）。
- 两层 `category_index < categories.len()`。

分组/页面操作在 proofread 后端同样要做：删除分组时检查**两层 + 软删标签**的引用；删除页面时同步移除两层的该页数据（并记录可撤销的完整页面快照）。

---

## 5. UI 改动（macOS Swift）

| 位置 | 改动 | 估行数 |
|---|---|---|
| `EnterProofreadSheet.swift` | 按 §3.3 重写单页（判定、提示、推荐 JSON、兼容模式） | ~220 |
| `WorkspaceViewModel.swift` | 保存双文件、回流触发与结果、校对专属调用；**大部分既有调用不变** | ~200 |
| `ReconcileSheet.swift`（新） | 回流面板：标签级逐条、结构性变更的说明与两个出口 | ~240 |
| `LabelTreePanelView.swift` | 读 `is_deleted`/`origin_index`；新增/删除/移动徽标 | ~120 |
| `ReviewReferenceDiffPane.swift` | 数据源切换（结构不变） | ~60 |
| `BackupManager.swift` | 工程 + 校对 LP 成对备份/恢复 | ~80 |
| `ReviewProgressStore.swift` | 仅旧路径使用 | 保留 |

---

## 6. 分期

**P0 引擎**：① `format` v2 + `load_auto` 分流；② `ProofreadState` 语义与命令；③ `DocumentSession` 门面重构（既有逻辑迁到 `StandardState`）；④ origin Diff + 匹配 cost；⑤ 保存与校验；⑥ 回流（文本判定、分组/页面对齐、结构性拒绝）。

**P1 UI**：入口重写、回流面板、列表状态、备份成对。

**P2 打磨**：旧 `.review.json` 兼容提示、大项目性能与体积实测、三语文案、阈值校准。

工作量粗估：引擎约 1.6–1.9k 行（含 ~400 行门面重构）、Swift 约 900 行，含测试约 5–6 个工作日当量。

---

## 7. 验收标准

1. 真实 LP → 进入校对 → 改文本/移动/改分组/删/加/确认 → 保存 → 得到 `X_校对.txt` + `X_校对.proofread.json`。
2. 原 `X.txt` 哈希与 mtime 不变。
3. 重开工程：删除线、移动标记、新增标记、确认状态全部还原。
4. **反复开关同一工程不产生漂移误报**（4 位小数精度覆盖）。
5. 外部只改文本/坐标 → 自动回流 + 提示条数，`⌘Z` 整体撤销。
6. 外部改分组集合/页序/增删页 → 面板出现结构性说明，两个出口行为正确，不自动应用。
7. 外部把软删标签写回 → 归类为 Added，面板可见，不误判为恢复。
8. 纯 `X_校对.txt`（无工程）→ 旧路径可用 + 不完善状态提示。
9. 备份恢复成对；仅 JSON 时可重建 LP。
10. 翻译模式既有行为不被门面重构破坏（Rust 19 + Swift 44 用例全绿）。

---

## 8. 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| `session.rs` 门面重构触及翻译主流程 | 既有行为回归 | 既有逻辑原样搬迁、不改语义；19 Rust + 44 Swift 用例为闸门；先提交纯重构（行为不变）再叠加校对后端 |
| SDK 处于 feature 分支，接口会继续改 | 引擎返工 | 只接现有 COM ABI；语义集中在 SDK，`proofread_state.rs` 只做命令与快照 |
| 结构性变更无法回流 | 外部大改后用户需二选一 | 文档明确预期；面板给出清晰出口 |
| Ambiguous 阈值靠猜 | 误配进面板或漏配 | 常量集中、真实样本校准（P2） |
| 基准冻结：工程内基准是快照 | 翻译稿后续更新不同步 | 明确定义「工程 = 某一版翻译的快照」；「重新挂基」列为后续需求 |
| v2 JSON 未知字段不保真 | 不能塞自定义元数据 | 不做自定义字段；配对靠命名 + 内容比对 |
| 文件体积翻倍 | 大项目保存/打开变慢 | P2 实测 |

---

## 9. 已决事项与遗留问题

已决：

1. 命名 `X_校对.proofread.json`。
2. 备份成对；仅 JSON 可重建 LP。
3. 纯 txt 校对稿提示不完善状态，选择器旁常驻推荐 JSON。
4. 颜色不进 SDK，engine 按索引维护。
5. 漂移判定比规范化 LP 文本；回流复用匹配器，允许小差异自动兼容。
6. `Session` 采用 Rust 侧统一门面（一个对象 + 两种后端），不导出平行对象。
7. 分组按名字对齐；页面按名字对齐；结构性变更不自动回流。
8. 回流不自动写盘；导出默认校对层。

遗留：

- `AMBIGUOUS_COST_THRESHOLD` 与自动接受阈值的最终取值（真实样本校准）。
- 校对模式下页面删除的 UI 提示文案（破坏性但可撤销）。
- 「重新挂基」（把更新后的翻译稿合并进已有工程）是否立项。
