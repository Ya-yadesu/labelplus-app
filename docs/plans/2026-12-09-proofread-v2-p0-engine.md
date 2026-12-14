# 校对 v2（单文件工程）P0 实施计划

> **已过时 / 已归档（2026-12-15）**：本 P0 实施计划中的全部任务已完成并合入 `main`（见 `ecb3c97`），后续 P1/P2 事项已迁移至 `TODO.md`。仅作历史参考，不要再按本计划实施。

> **取代**：`2026-12-08-proofread-project-p0-engine.md`（已标记弃用，仅作历史参考）。
> **For agentic workers**：按任务顺序执行，每个任务先写失败测试。Task 1 是纯重构，必须单独提交，且既有测试全绿后才能继续。

**Goal**：在 labelplus-engine 接入 v2 校对工程——打开 `.proofread.json` 单文件即进入校对模式，编辑写回工程，保存时输出工程 JSON + 压平 LP；旧的双 txt 校对模式保持原样，只在入口按文件类型分流。

**Architecture**：`DocumentSession` 内部 `Backend::Standard | Backend::Proofread`。Standard = 现有翻译模式 + 旧双文件校对（两个 Standard 会话 + `diff.rs`，不进入新后端）；Proofread = 持有 `ILpProofreadProject`（经现有 COM ABI），JSON 是真源，压平 LP 是导出视图。

**Tech Stack**：Rust edition 2024、labelplus-sdk（path 依赖，feature/proofread-enhance）、windows-core 0.100（直接声明，版本与 SDK 一致）、uniffi 0.29、serde_json。

**Spec**：`docs/specs/2026-12-08-proofread-project-design.md`（rev.3）。P0 入口、文件保护与导出见 §3，origin 例外见 §4.2。

## 入口契约（P0）

| 动作 | 结果 |
|---|---|
| 打开 / 拖入 `*.proofread.json` | 新模式（`from_proofread_file`）；图片目录 = JSON 所在目录 |
| 打开 `*.txt` | 现有翻译模式（行为不变） |
| 校对页，校对槽 = v2 JSON | 新模式；翻译槽可选，基准来自工程本身 |
| 校对页，校对槽 = txt，无同 stem 工程 | 旧模式（现状不变） |
| 校对页，校对槽 = txt，有同 stem 工程 | 拒绝并提示「请直接打开工程」；对账留给 P1 |
| 校对页，只选翻译稿 | 创建工程：写 `<stem>.proofread.json` + 压平 `<stem>.txt`，进新模式 |
| 打开 `*.txt` 且同 stem 有工程 | 仍按普通翻译打开（显式选择，不自动切换） |

工程绑定：`<校对稿 stem>.proofread.json` 与 `<校对稿 stem>.txt` 同目录。v2 JSON 自包含翻译层，翻译 txt 不是进入条件。

## Global Constraints

- 不改 SDK 源码；只经现有 COM ABI。
- `unsafe` 只允许出现在 `engine/src/proofread_com.rs`，不把接口类型带出模块。
- 旧模式冻结：Standard 后端行为零变化，只加门面分发。
- 保存顺序：先写工程 JSON，再写压平 LP，各自原子；LP 落盘带单个 UTF-8 BOM。
- 校对后端不提供翻译层写入口（SDK 的层锁已保证）。
- P0 的页 / 分组结构操作一律返回 `InvalidArgument("not available in proofread mode")`。
- 坐标 P0 不 clamp、不拒绝（SDK 解析已保证有限值）；越界策略留 P1。
- 差异比较一律按规范化 LP 文本（4 位小数），禁止 f64 比较。
- 每个任务结束 `cargo test --manifest-path engine/Cargo.toml` 全绿；Task 1 是纯重构。

## Out of Scope（P1）

- 旧 txt 对 → 工程升级、外部 LP 回流、逐标签合并。
- 同 stem 工程自动探测、页 / 分组结构操作、重新挂基、坐标策略、分组颜色持久化。

## File Structure

| 文件 | 职责 | 状态 |
|---|---|---|
| `engine/Cargo.toml` | 增加 `windows-core = "0.100"` | 修改 |
| `engine/src/proofread_com.rs` | COM 安全包装：`ProjectHandle`、页面/标签读取、`origin_index`、导出、HRESULT 映射；唯一出现 `unsafe` 与接口类型的文件 | 新建 |
| `engine/src/proofread_state.rs` | `ProofreadState` / `ProofreadDoc`：持有工程、运行时身份、快照、保存 | 新建 |
| `engine/src/proofread_command.rs` | 校对层命令与撤销 | 新建 |
| `engine/src/session.rs` | 门面：`Backend` 分发、新构造器、方法分发 | 重构 |
| `engine/src/format.rs` | v2 载入 / 导出、压平、`load_auto` 分流 | 修改 |
| `engine/src/model.rs` | `SessionKind`、`LabelSnapshot` 扩展 | 修改 |
| `engine/src/error.rs` | `AlreadyExists`、`From<HRESULT>` | 修改 |
| `engine/src/lib.rs` | 模块与 re-export | 修改 |
| `macos/.../WorkspaceViewModel.swift` | 打开/拖放分流、创建工程、保存 | 修改 |
| `macos/.../EnterProofreadSheet.swift` | 校对槽 JSON 分流、创建工程按钮 | 修改 |

---

## Task 1: 门面重构（纯重构，行为不变）

**Files**
- Modify: `engine/src/session.rs`
- Modify: `engine/src/model.rs`（`SessionKind`）

**Interfaces**
- `enum Backend { Standard(StandardState) }`（本任务只有一个变体，Task 2 再加 `Proofread`）
- `struct SessionInner { backend: Backend, listeners, next_listener_token }`
- 原 `SessionInner` 的字段与 `impl` 原样搬进 `StandardState`
- `enum SessionKind { Translation, Proofread }`；`DocumentSession::session_kind()`（本任务恒为 `Translation`）

**Steps**
1. 记录基线：`cargo test`（18 passed）、`swift test`（44 passed）。
2. 结构迁移：只做移动与包装，不改变任何分支判断、文案、事件顺序；看起来需要顺带修的地方记下来另开任务。
3. 全量测试，用例数与基线完全一致。
4. 提交：`refactor(engine): backend dispatch in DocumentSession (no behavior change)`。

**Gate**：既有 18 个 Rust 用例与 44 个 Swift 用例全绿；`git diff` 中不出现逻辑改动。

---

## Task 2: 工程载入与只读快照

**Files**
- Modify: `engine/Cargo.toml`、`engine/src/error.rs`、`engine/src/format.rs`、`engine/src/session.rs`、`engine/src/model.rs`、`engine/src/lib.rs`
- Create: `engine/src/proofread_com.rs`、`engine/src/proofread_state.rs`

**Interfaces**
- `proofread_com::ProjectHandle`（内部 `ILpProofreadProject`，模块内 `unsafe impl Send`）
- `proofread_com` 首批安全函数：`check`、`is_proofread_mode`、`page_count`、`category_count`、`page_name`、`translation_count/text`、`proofread_count/text/position/category`、`is_added/is_deleted/is_confirmed`、`export_json`、`export_lp_text`
- `format::load_proofread_json(input) -> LoadedProofreadProject`、`load_proofread_file(path)`
- `DocumentSession::from_proofread_json(json: String)`、`from_proofread_file(path: String)`
- `Backend::Proofread(ProofreadState)`；`ProofreadState { project, category_colors, project_path: Option<PathBuf>, lp_path: Option<PathBuf> }`（字符串入口没有路径，保存时要求已设置）
- `LabelSnapshot` 新增：`layer`、`origin_index`、`origin_x`、`origin_y`、`origin_category_index`、`origin_text`、`is_deleted`

**Steps**
1. 失败测试（4 个）：
   - 加载固定 v2 工程：`session_kind() == Proofread`、页数、校对层条数、文本正确；同测试内断言 `proofread_mode = false` 的 JSON 被拒绝（`InvalidFormat`）。
   - 派生标签的 `origin_index` 指向正确的翻译标签，`origin_text` 是基准文本。
   - 软删标签 `is_deleted == true`；新增标签 `origin_text == nil`。
   - 翻译层与校对层文本不同时，快照的 `translation` 是校对层文本、`origin_text` 是基准文本（§4.3）。
2. 运行确认失败。
3. 实现：
   - `proofread_com` 只暴露以 `(&ProjectHandle, page, label)` 索引为参数的安全函数；访问器每次新建包装对象，不能以指针判等。加载时只解析 `origin_translation_index`，用 COM 校验页、标签数量和索引范围。
   - `from_proofread_json` 走 `labelplus_sdk::proofread::load_json`（`LpFormatError` → `EngineError`），路径为 `None`，只用于测试 / 内存导入；`from_proofread_file` 由 JSON 路径推导工程路径，压平 LP 路径 = 去掉 `.proofread.json` 后缀再拼 `.txt`。
   - `ProofreadState::snapshot()` 只读、纯函数，不做缓存。
   - 载入时校验：`proofread_mode == true`、两层 `category_index < 分类数`；不满足返回 `InvalidFormat`。
4. 全量测试：18 + 4 = 22 passed。
5. 提交：`feat(engine): load proofread project over the sdk com abi`。

**Note**：本任务只做读取；编辑接口在 Task 4 才接，期间 UI 不进入新模式。

---

## Task 3: 保存（工程 JSON + 压平 LP）

**Files**
- Modify: `engine/src/proofread_state.rs`、`engine/src/session.rs`

**Interfaces**
- `DocumentSession::save_proofread() -> Result<(), EngineError>`：写 `project_path`（JSON）与 `lp_path`（压平 LP，BOM）；任一未设置时返回 `InvalidArgument`
- `DocumentSession::export_proofread_json() -> Result<String, EngineError>`
- `DocumentSession::export_lp_text() -> String`（Standard 不变；校对后端返回压平结果，SDK 导出失败视为工程内部不一致，返回空串——落盘路径走 `save_proofread`，错误会正常暴露）
- `export_proofread_lp_copy` 仅新建副本，不改变当前文档和保存点。
- 双文件保存成功后更新 `saved_undo_depth`，`is_dirty` 归零；分叉时作废被丢弃的保存点，保存、撤销和重做中断合并。

**Steps**
1. 失败测试（4 个）：
   - 保存后重开：快照的页 / 标签 / `is_deleted` / `origin_index` 完全一致。
   - 磁盘 LP 以单个 BOM 开头，坐标是 4 位小数。
   - 压平结果跳过软删标签。
   - 保存后 `is_dirty() == false`，再编辑变 true。
2. 运行确认失败。
3. 实现：先 `write_atomic(json)`，再 `write_atomic(BOM + lp)`；JSON 写入失败时保留原保存点；JSON 成功但 LP 失败时报告部分保存并使旧保存点失效。
4. 全量测试：22 + 4 = 26 passed。
5. 提交：`feat(engine): save proofread project and flattened lp`。

---

## Task 4: 标签编辑与撤销

**Files**
- Create: `engine/src/proofread_command.rs`
- Modify: `engine/src/proofread_state.rs`、`engine/src/proofread_com.rs`、`engine/src/session.rs`

**Interfaces**
- `ProofreadCommand`：`SetText`、`SetPosition`、`SetCategory`、`AddLabel`、`RemoveDerived`、`RemoveAdded`、`RestoreDerived`、`SetConfirmed`、`BatchConfirmed`；每条保存重建旧值，`apply` / `invert` 对称
- 门面方法（校对后端）：`set_label_translation`（改校对层文本，同时清 `proofread_confirmed`）、`set_label_position`、`set_label_category`、`add_label`、`remove_label`、`restore_label`、`set_proofread_confirmed`、`confirm_all`、`undo`、`redo`
- `remove_label`：派生标签 → 软删（`deleted = true`）；新增标签 → 物理移除；`restore_label` 只对派生标签有效
- 结构操作（页 / 分组增删改、页序、换组）→ `InvalidArgument { message: "not available in proofread mode" }`
- 运行时 ID：插入 / 物理移除时同步 `label_ids`，撤销 / 重做保持稳定

**Steps**
1. 失败测试（6 个）：
   - 改文本：快照文本更新、`proofread_confirmed` 清零、撤销恢复文本与确认。
   - 改坐标、改分组：各自可撤销。
   - 新增标签：`origin_text == nil`；删除被物理移除；撤销后回到原索引。
   - 派生标签删除是软删（条数不变、`is_deleted`）、`restore_label` 复位。
   - 对新增标签调用 `restore_label` 返回 `InvalidArgument`。
   - 结构操作全部返回 `InvalidArgument`，且文档不变。
2. 运行确认失败。
3. 实现：命令的 `invert` 用 SDK 的逆操作（软删 ↔ restore、物理移除 ↔ 按原索引 insert），不要整页重建。
4. 全量测试：26 + 6 = 32 passed。
5. 提交：`feat(engine): edit and undo proofread labels over the sdk com abi`。

---

## Task 5: 从翻译稿创建工程

**Files**
- Modify: `engine/src/session.rs`、`engine/src/error.rs`、`engine/src/format.rs`

**Interfaces**
- `EngineError::AlreadyExists { path: String }`
- `DocumentSession::create_proofread_from_lp_text(lp: String, proofread_path: String, presets: Vec<CategoryPreset>, overwrite: bool) -> Result<Arc<Self>, EngineError>`
- 流程：`import_lp_text` → `enable_proofread_mode`（SDK 一步完成逐页派生 + 置位）→ 按预设名匹配分组颜色 → 写工程 JSON（`<proofread stem>.proofread.json`）与压平 LP → 返回会话
- 工程或 LP 已存在且 `!overwrite` → `AlreadyExists`

**Steps**
1. 失败测试（3 个）：
   - 从 LP 创建：`session_kind() == Proofread`、校对层等于翻译层、磁盘上出现 JSON 与 LP。
   - 工程或 LP 已存在且 `!overwrite` → `AlreadyExists`，不覆盖。
   - 保存后重开，内容与创建时一致。
2. 运行确认失败。
3. 实现；创建时先写 JSON 再写 LP，失败不留下半成品（临时文件 + rename）。
4. 全量测试：32 + 3 = 35 passed。
5. 提交：`feat(engine): create proofread project from lp text`。

---

## Task 6: 入口分流

**Files**
- Modify: `engine/src/session.rs`（`from_any_file`）、`engine/src/format.rs`（v2 探针）
- Modify: `macos/Sources/LabelPlusApp/ViewModels/WorkspaceViewModel.swift`、`macos/Sources/LabelPlusApp/Views/EnterProofreadSheet.swift`

**Interfaces**
- `DocumentSession::from_any_file(path)`：v2 JSON → Proofread；Meo JSON / txt → Standard
- Swift 打开、拖放、最近文件统一走 `from_any_file`
- 校对页：
  - 校对槽选 v2 JSON → 新模式（翻译槽可选，仅校验基准）
  - 校对槽选 txt 且同 stem 有 `.proofread.json` → 报错提示直接打开工程
  - 校对槽选 txt 且无工程 → 旧模式（现状）
  - 只有翻译稿 → 「创建校对工程」：选校对 LP 路径 → `create_proofread_from_lp_text` → 新模式
- 保存 / 另存为：Proofread 走 `save_proofread`，不提供 Meo 导出
- 快照新字段接入画布与列表（最小：软删不显示、新增标记、基准文本可读）

**Steps**
1. Rust 测试：`from_any_file` 对 v2 / Meo / txt 三种输入分别得到 Proofread / Standard / Standard。
2. Swift 编译；既有 44 用例全绿。
3. 手工冒烟：打开 JSON → 编辑 → 保存 → 重开；只有翻译稿 → 创建工程 → 重开。
4. 提交：`feat(engine): single-file proofread entry and creation flow`。

---

## Task 7: UniFFI 与绑定

**Files**
- Modify: `engine/src/lib.rs`；重生成 `macos/Packages/LabelPlusEngine/Sources/LabelPlusEngine/Generated`

**Steps**
1. 确认 `SessionKind`、新构造器、`save_proofread`、`export_proofread_json` 均在 `#[uniffi::export]` 内。
2. `./scripts/build-macos-engine.sh --debug --host-only` 重生成绑定。
3. `cd macos && swift build && swift test`。
4. 提交：`feat(engine): expose proofread sessions over uniffi`。

---

## P1 交接

- 成对自动备份与恢复。P0 在状态栏标明校对工程不自动备份，不调用 Standard 备份路径。
- 旧 txt 对 → 工程升级：用 `diff.rs` 匹配两份 txt，映射 `deleted` 与 `proofread_confirmed`，生成工程。
- 外部 LP 回流：规范化文本比较、分组/页名对齐、结构性变更拒绝、逐标签面板。
- 同 stem 工程自动探测与对账；页 / 分组结构操作；重新挂基；坐标策略；分组颜色持久化。

## Self-Review

- **与 spec 的差异**：入口改为显式选择（不做同 stem 自动探测）；结构操作 P0 拒绝；坐标不 clamp。入口与保存策略已同步至 spec §3。
- **类型一致性**：`SessionKind` 在 Task 1 定义；`LabelSnapshot` 字段在 Task 2；`ProofreadCommand` 在 Task 4；`AlreadyExists` 在 Task 5。
- **未决**：分组颜色在工程中的持久化方式（P0 沿用预设，不写 JSON）；外部校对 txt 与工程不一致时的对账（P1）。
