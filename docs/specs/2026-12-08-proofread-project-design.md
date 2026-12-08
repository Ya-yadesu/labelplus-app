# 校对工程文件设计（LP 主干 + 旁路 JSON）

- 日期：2026-12-08
- 状态：待评审
- 关联：labelplus-sdk `feature/proofread-enhance`（双层校对模型）、labelplus-app TODO「修改校对模式逻辑」
- 决策基线：**LP `.txt` 仍是主干与交付物；双层校对模型的产物存为旁路 JSON 工程文件，按需加载**

---

## 1. 背景

### 1.1 现状（labelplus-app 当前实现）

校对走的是「双文件 + 运行时猜对齐」：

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
  - `Some` → 绑定到某条翻译标签，且翻译层的值就是**未被修改的原值**。
- 差异由此**推导**（无需匹配）：
  - 文本变化 = `proofread.text != origin.text`
  - 位置移动 = `(x,y) != origin.(x,y)`
  - 分组变化 = `category_index != origin.category_index`
  - 删除 = `deleted == true`（软删，仍在列表，可 restore）
- `proofread_confirmed` 是模型内字段，随文件保存，不再需要指纹。
- `proofread_mode` 一旦开启，翻译层只读（`LP_E_PROOFREAD_MODE_ACTIVE`），校对层可自由增删改；**没有 disable 接口**。
- 导出 LP 文本时若处于校对模式，按校对层压平（跳过软删）。

### 1.3 本次决策

双层模型不取代 LP，而是作为**校对的工程记录**：

- 翻译稿 `X.txt` —— 主干，永远不被校对流程写入。
- 校对稿 `X_校对.txt` —— 校对层压平后的 LP，交付面，旧版应用与协作者可直接打开。
- 校对工程 `X_校对.json` —— SDK v2 JSON，含基准层 + 结果层 + 确认状态 + 软删记录，按需加载。

旧路径（双文件 + `.review.json`）继续可用；当校对文件是**纯 txt、无配对 JSON** 时自动退化到旧路径，并提示「当前校对功能会以不完善状态运行」。

---

## 2. 文件模型

```text
作品目录/
  ch01.txt                # 翻译稿（主干；校对流程绝不写入）
  ch01_校对.txt            # 校对稿：压平后的 LP（交付面）
  ch01_校对.json          # 校对工程：schema_version=2 的双层文档
```

配对规则：`<stem>.txt` 与 `<stem>.json` 同目录同 stem。工程文件本身**自包含**（内嵌基准层 = 生成工程时翻译层的克隆），即使原翻译稿被移动或后续被改写，已存校对工程仍可正确解释。

### 2.1 不变量

1. 翻译稿 `X.txt` 在校对流程中只读（应用层不写、也不通过 SDK 改写）。
2. **JSON 是真源，LP 是派生视图**。保存顺序：先写 JSON（原子），再写 LP（原子）。中途崩溃时 LP 落后，下次打开由一致性校验发现并提示。
3. 校对工程不可「退回单层」（SDK 无 `disable_proofread_mode`）。退出校对 = 关闭文件；要重新校对只能从 LP 重新生成工程。
4. 工程文件不携带分组颜色（SDK categories 只有名字）。颜色继续由 engine 按索引维护，加载时复用现有 `apply_preset_colors`。

### 2.2 一致性校验（防 LP 与工程漂移）

校对稿 LP 可能被外部工具（旧版应用、文本编辑器）改写。打开时：

```
flatten(JSON) 与 LP 内容（去 BOM、归一化 CRLF）比较
├── 一致 → 正常进入双层模式
└── 不一致 → 弹窗三选一
     ├── 以工程为准，重新导出校对稿（丢弃 LP 上的外部改动）
     ├── 放弃基准，按普通 LP 打开（不完善状态，走旧路径）
     └── 取消
```

注意：没有「以 LP 为准重建身份」这个选项——那等于重新做一次 Hungarian 匹配，也就是要消灭的那个东西。

---

## 3. 工作流与入口

### 3.1 打开

| 打开的文件 | 同 stem 有 JSON？ | 行为 |
|---|---|---|
| `X.txt` | — | 翻译模式（现状，不变） |
| `X_校对.json` | — | 双层校对模式；若 `X_校对.txt` 存在则做一致性校验 |
| `X_校对.txt` | 有 | 双层校对模式（以 JSON 为准） |
| `X_校对.txt` | 无 | **旧路径**：普通文件 + 双文件 Diff 校对；入口处提示「当前校对功能会以不完善状态运行」 |

### 3.2 进入校对（从翻译稿）

0. 源文件仅支持 LP `.txt`。Meo `.json` 属旧协作格式，先按现状导出/另存为 LP 再进入校对（不阻塞本设计）。
1. 复制 `X.txt` → `X_校对.txt`（沿用现有 `suggestedProofreadCopyURL` 命名规则）。
2. `proofread::import_lp_text` + `enable_proofread_mode` → 生成 `X_校对.json`。
3. 之后所有编辑写工程；`⌘S` 同时写 JSON 与压平后的 LP。

### 3.3 入口收敛

TODO 里「三入口（仅翻译 / 双文件 / 仅校对）→ 一页」与本设计是同一件事：入口只需选一个文件，由「有无配对工程」决定走双层还是旧路径，不再让用户先声明模式。用户手动选中纯 txt 作为校对文件时，显示不完善状态提示后允许继续。

---

## 4. 引擎改动（Rust）

### 4.1 新增模块

| 文件 | 内容 | 估行数 |
|---|---|---|
| `engine/src/proofread_session.rs` | `ProofreadSession`：加载/保存工程、双层快照、命令执行、撤销重做 | ~550 |
| `engine/src/proofread_command.rs` | 校对层命令（改文本/位置/分组、增、软删、恢复、确认、重排） | ~250 |
| `engine/src/diff.rs` | 新增 `diff_proofread_project`（origin 比较，复用 `LabelDiffEntry` 形状），保留旧实现 | +150 |
| `engine/src/format.rs` | v2 读写（`load_proofread_json` / `export_proofread_json`）、`flatten_lp_text`、v2 识别 | +200 |
| `engine/src/lib.rs` | UniFFI 导出 `ProofreadSession` 与相关类型 | +120 |

改动面刻意**不触碰** `session.rs` / `command.rs`（翻译主流程），保持路线 B 的隔离。

### 4.2 决策点 D1：engine 如何调用 SDK 双层模型

已核实：`proofread::model` 虽为 `pub mod`，但 `ProofreadPageData::initialize()`、`shared()`、`LpProofreadProject::from_data()` 都是 `pub(super)`，engine **无法**复用它们构造数据；能用的入口只有：

**方案 a（推荐）：数据模型 + format 函数**
- 入口：`proofread::format::parse_lp_text` / `from_json_str` / `to_json_string` / `export_lp_text`。
- engine 自行实现约 60 行语义：`initialize`（校对层按翻译层克隆）、软删/恢复、层锁校验。
- 优点：不引入 `windows-core` 到 engine，不需要 unsafe COM 调用；快照构造直接读 `Arc<RwLock<...>>`。
- 代价：语义复制一份，SDK 改规则时要同步。

**方案 b：COM 接口层**
- 入口：`proofread::load_json` / `import_lp_text` 返回 `ILpProofreadProject`，全部操作走 `unsafe` trait 方法 + `HRESULT`。
- 优点：软删/级联/层锁语义由 SDK 保证，不复制。
- 代价：engine 需要 `windows-core` 依赖与大量 unsafe/HRESULT 样板；快照需逐标签 get 调用；错误映射更繁琐。

**倾向 a**。若后续 SDK 语义开始频繁变动（feature 分支正是这个阶段），再评估向 SDK 作者申请一个安全的 Rust 门面（`pub` 的 `initialize` / `from_data` / 只读迭代器），这比 engine 走 COM 更划算。

### 4.3 快照扩展

`LabelSnapshot` 增加层信息（字段可选，翻译模式填 `None`）：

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

`diff_proofread_project` 输出复用现有 `ProjectDiffSnapshot` / `LabelDiffEntry`，这样 `ReviewReferenceDiffPane`、`LabelTreePanelView` 的差异筛选与字级 Diff 几乎不用改。区别只在来源：

- 旧路径：两份快照 → Hungarian。
- 新路径：同一文档两层 → 按 `origin_index` 配对，零猜测。

### 4.5 撤销与确认

- 撤销：沿用现有命令栈模式，每条校对命令保存旧值，undo 反向应用。
- 「进入校对模式」不是可撤销命令（`enable_proofread_mode` 不可逆），作为文件级动作记录。
- 确认状态是普通命令（可批量，对应「全部确认」按钮），走同一撤销栈。

---

## 5. UI 改动（macOS Swift）

| 位置 | 改动 | 估行数 |
|---|---|---|
| `EnterProofreadSheet.swift` | 三入口收敛为一页；选中纯 txt 时显示不完善状态提示 | ~150 改 |
| `WorkspaceViewModel.swift` | 工程文件路径与保存（JSON→LP）、漂移检测与提示、校对模式快照接线 | ~300 改 |
| `LabelTreePanelView.swift` | 列表状态改为读 `is_deleted` / `origin_index`（不再从 Diff 反推）；新增/删除/移动徽标 | ~120 改 |
| `ReviewReferenceDiffPane.swift` | 数据源切换（结构不变） | ~60 改 |
| `ReviewProgressStore.swift` | 仅旧路径使用；新路径写模型内 `proofread_confirmed` | 保留，不新增 |

保存语义：校对新路径下 `⌘S` = 写 `X_校对.json` → 压平 → 写 `X_校对.txt`；备份（`BackupManager`）需同时覆盖两个文件，恢复时成对恢复。

---

## 6. 分期

### P0 引擎（先跑通闭环，不接 UI）
1. `format.rs`：v2 读写、flatten、一致性比对工具。
2. `ProofreadSession`：打开工程 → 快照 → 改文本/位置/分组/增/软删/恢复/确认 → 保存。
3. origin-based Diff。
4. Rust 单测：LP → 进入校对 → 各类修改 → 保存 → 重新加载 → 状态与压平 LP 一致。

### P1 UI（可用）
5. 入口收敛 + 不完善状态提示。
6. 列表与 Diff 面板接新快照。
7. 保存/另存/备份/恢复适配双文件。

### P2 打磨
8. 漂移检测交互、旧 `.review.json` 一次性提示。
9. 大项目性能与体积实测。
10. 三语文案与快捷键核对。

工作量粗估：引擎约 1.2–1.4k 行、Swift 约 500–600 行，含测试约 3–4 个工作日当量。

---

## 7. 验收标准

1. 打开真实 LP 翻译稿 → 进入校对 → 改文本、移动、改分组、删除、新增、确认 → 保存。
2. 产物：`X_校对.txt`（旧版 LabelPlusFX 可直接打开、内容为校对结果）+ `X_校对.json`。
3. 原 `X.txt` 的哈希与 mtime 不变。
4. 重新打开 `X_校对.json`：删除线、移动标记、新增标记、确认状态全部还原。
5. 外部改动 `X_校对.txt` 后再打开工程 → 出现漂移提示，三个选项行为正确。
6. 纯 `X_校对.txt`（无 JSON）打开 → 旧路径可用，并出现过「不完善状态」提示。
7. 校对模式保存/撤销/恢复/备份不破坏翻译模式的既有测试（现有 Rust 19 + Swift 44 用例）。

---

## 8. 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| SDK 处于 `feature/proofread-enhance`，接口会继续改 | engine 直接依赖，编译期暴露，但可能反复返工 | P0 先只接 `format` + 数据模型这一最小面；语义集中在 `proofread_session.rs` 一个文件 |
| `pub(super)` 阻止复用 SDK 语义 | 需复制 initialize/软删规则 | 见 D1；必要时向作者要安全门面 |
| 基线冻结：翻译稿后续更新，工程内基准是旧快照 | 校对基于旧翻译，可能与最新稿不一致 | 明确定义「工程 = 某一版翻译的快照」；后续可做「重新挂基」功能（SDK 无接口，需自研或上游） |
| LP 与 JSON 漂移 | 显示与交付不一致 | 打开时 flatten 比对 + 三选一提示 |
| v2 JSON 未知字段不保真 | 不能塞自定义元数据（如颜色、配对哈希） | 不做自定义字段；配对靠命名 + 内容比对 |
| 文件体积翻倍 | 大项目保存/打开变慢 | P2 实测；必要时压缩或分页存储（不在本期） |
| 双轨维护（旧 `.review.json` + 新工程） | 长期成本 | 旧路径标记为「兼容模式」，不再演进；新功能只在新路径 |

---

## 9. 未决问题

1. 工程文件命名的最终形态：`X_校对.json`（与 LP 同 stem）还是 `X_校对.proofread.json`（更明确的类型）。
2. 校对稿 LP 是否也参与「自动备份 / 从备份恢复」的成对语义，还是只备份 JSON（LP 可随时由 JSON 重建）。
3. 进入校对时是否允许选择已有 JSON 工程（即「打开已有校对工程」与「从翻译稿新建」两个动作是否分开）。
4. D1 最终取舍（数据模型 vs COM）：建议 P0 先用数据模型，若发现语义漂移再改。
5. 分组颜色是否要顺带提议给 SDK 作者（categories 增加可选 color 字段），还是长期留在 engine 侧。
