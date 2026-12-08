# 校对工程（P0 引擎）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Goal:** 在 labelplus-engine 内实现「LP 主干 + `.proofread.json` 工程」的双层校对闭环（打开、编辑、软删、恢复、确认、撤销、压平保存、外部改动回流），对外仍是**一个** `DocumentSession`。

**Architecture:** `DocumentSession` 内部改为 `Backend::Standard | Backend::Proofread` 分发；既有翻译逻辑原样搬进 `StandardState`（行为不变），校对逻辑放 `ProofreadState`。SDK 只经 `proofread::format` 使用，engine 自行实现三条语义。漂移判定比规范化 LP 文本，回流复用 `diff.rs` 的匹配器（暴露匹配代价）。

**Tech Stack:** Rust edition 2024、labelplus-sdk（path 依赖，分支 feature/proofread-enhance）、uniffi 0.29、serde_json。

**Spec:** labelplus-app/docs/specs/2026-12-08-proofread-project-design.md（rev.3）

## Global Constraints

- **Task 3 是纯重构**：行为零变化，只做结构迁移；重构提交与功能提交必须分开，重构后既有测试必须全绿才能继续。
- 不改 SDK 源码。需要 SDK 改动时停下报告，不要就地打补丁。
- LP 契约：内存字符串无 BOM；落盘 `.txt` 前置单个 `UTF8_BOM`。
- 坐标校验：有限值且 `[0.0, 1.0]`；加载期越界按现有策略 clamp。
- 坐标相等比较一律走「规范化 LP 文本」，**禁止比较 f64**（SDK 导出 `{:.4}`，工程存原始 f64）。
- 工程 JSON 不写自定义字段（SDK 读回丢未知字段）。
- 每个任务结束 `cargo test --manifest-path engine/Cargo.toml` 全绿。

## Out of Scope

- P1 Swift UI、备份成对、入口面板（另写计划）。
- 旧 `.review.json` 路径不动。
- 「重新挂基」、多翻译文件合并。

## File Structure

| 文件 | 职责 | 状态 |
|---|---|---|
| `engine/src/format.rs` | v2 读写、压平、`load_auto` 分流、`LoadedDocument` | 修改 |
| `engine/src/model.rs` | `LabelSnapshot` 扩展、`LabelLayer` | 修改 |
| `engine/src/error.rs` | `AlreadyExists` | 修改 |
| `engine/src/session.rs` | 门面：`SessionInner { backend, listeners }` + 两个后端的公开方法分发 | 重构 |
| `engine/src/proofread_state.rs` | `ProofreadState`：文档语义、命令栈、保存、回流应用 | 新建 |
| `engine/src/proofread_command.rs` | 校对层命令与撤销 | 新建 |
| `engine/src/reconcile.rs` | 文本级漂移判定、分组/页面对齐、分类、结构性拒绝 | 新建 |
| `engine/src/diff.rs` | 暴露 `match_labels`（带 cost）；`diff_proofread_snapshot` | 修改 |
| `engine/src/lib.rs` | 模块与 re-export | 修改 |

---

### Task 1: format 层支持 v2 工程 JSON 与自动分流

**Files:**
- Modify: `engine/src/format.rs`

**Interfaces:**
- Produces:
  - `pub(crate) enum LoadedDocument { Translation(LoadedProject), Proofread(LoadedProofreadProject) }`
  - `pub(crate) struct LoadedProofreadProject { pub project: ProofreadProjectData, pub category_colors: Vec<String> }`
  - `load_proofread_json/file`, `export_proofread_json`, `flatten_proofread_lp`, `default_colors_for_project`
  - `load_auto` 改返回 `Result<LoadedDocument, EngineError>`

- [ ] **Step 1: 写失败测试**（`format.rs` 末尾新测试模块）

```rust
#[cfg(test)]
mod proofread_format_tests {
    use super::*;

    const V2: &str = r#"{
  "schema_version": 2, "lp_version": [1, 0],
  "categories": ["框内", "框外"], "comment": "备注", "proofread_mode": true,
  "pages": [{ "name": "001.jpg", "proofread_initialized": true,
    "translation_labels": [{ "x": 0.2500314159, "y": 0.5, "category_index": 1, "text": "原文一" }],
    "proofread_labels": [
      { "x": 0.2500314159, "y": 0.5, "category_index": 1, "text": "校对后一",
        "proofread_confirmed": true, "deleted": false, "origin_translation_index": 0 },
      { "x": 0.6, "y": 0.7, "category_index": 0, "text": "新增",
        "proofread_confirmed": false, "deleted": false, "origin_translation_index": null }
    ] }] }"#;

    #[test]
    fn load_auto_routes_v2_to_proofread() {
        assert!(matches!(load_auto(V2).unwrap(), LoadedDocument::Proofread(_)));
        assert!(matches!(load_auto("1,0\n-\n框内\n-\n\n\n").unwrap(), LoadedDocument::Translation(_)));
    }

    #[test]
    fn v2_roundtrip_keeps_deleted_and_origin() {
        let LoadedDocument::Proofread(loaded) = load_auto(V2).unwrap() else { panic!() };
        assert_eq!(loaded.category_colors.len(), 2);
        let exported = export_proofread_json(&loaded.project).unwrap();
        assert!(exported.contains("\"schema_version\": 2"));
        let reloaded = load_proofread_json(&exported).unwrap();
        assert_eq!(flatten_proofread_lp(&loaded.project), flatten_proofread_lp(&reloaded.project));
    }

    #[test]
    fn flattening_formats_coordinates_with_four_decimals() {
        let LoadedDocument::Proofread(loaded) = load_auto(V2).unwrap() else { panic!() };
        let lp = flatten_proofread_lp(&loaded.project);
        assert!(lp.contains("0.2500,0.5000"));
        assert!(!lp.contains("校对后"));
    }
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_format_tests
```

Expected: 编译失败（`LoadedDocument` 未定义；`load_auto` 返回类型不匹配）。

- [ ] **Step 3: 实现**

```rust
use labelplus_sdk::proofread::format as proofread_format;
use labelplus_sdk::proofread::model::ProofreadProjectData;

pub(crate) enum LoadedDocument {
    Translation(LoadedProject),
    Proofread(LoadedProofreadProject),
}

pub(crate) struct LoadedProofreadProject {
    pub project: ProofreadProjectData,
    pub category_colors: Vec<String>,
}

pub(crate) fn load_proofread_json(input: &str) -> Result<LoadedProofreadProject, EngineError> {
    let project = proofread_format::from_json_str(input)?;
    Ok(LoadedProofreadProject { category_colors: default_colors_for_project(&project), project })
}

pub(crate) fn load_proofread_file(path: &Path) -> Result<LoadedProofreadProject, EngineError> {
    load_proofread_json(&fs::read_to_string(path)?)
}

pub(crate) fn export_proofread_json(p: &ProofreadProjectData) -> Result<String, EngineError> {
    Ok(proofread_format::to_json_string(p)?)
}

pub(crate) fn flatten_proofread_lp(p: &ProofreadProjectData) -> String {
    let raw = proofread_format::export_lp_text(p);
    raw.strip_prefix('\u{FEFF}').unwrap_or(&raw).to_string()
}

pub(crate) fn default_colors_for_project(p: &ProofreadProjectData) -> Vec<String> {
    default_colors_for_count(p.categories.len())
}
```

`load_auto` 改为：JSON 且 `schema_version == 2` → `LoadedDocument::Proofread(load_proofread_json(..)?)`；`== 1` → 既有 `load_sdk_json`，包成 `Translation`；Meo 分支不变；LP 分支包成 `Translation`。**不要**把 v2 丢给 `load_sdk_json`（会报 `UnsupportedSchemaVersion`）。

调用点修正：`session.rs` 的 `from_file` / `load_file` 暂时只接受 `LoadedDocument::Translation`，遇到 `Proofread` 返回 `EngineError::InvalidFormat { message: "proofread project must be opened as a proofread session" }`（Task 4 再接后端）。

- [ ] **Step 4: 运行测试并回归**

```bash
cargo test --manifest-path engine/Cargo.toml
```

Expected: 新测试 3 个通过，既有 19 个全绿。

- [ ] **Step 5: 提交**

```bash
git add engine/src/format.rs engine/src/session.rs
git commit -m "feat(engine): load and export proofread project JSON (schema v2)"
```

---

### Task 2: 校对文档语义（初始化、软删、恢复、级联）

**Files:**
- Create: `engine/src/proofread_state.rs`（本任务只放 `ProofreadDoc` + 测试）
- Modify: `engine/src/lib.rs`

**Interfaces:**
- Produces: `pub(crate) struct ProofreadDoc { project, category_colors, label_ids: Vec<Vec<u64>>, next_label_id }`
- 方法：`new`、`ensure_initialized`、`proofread_label_count`、`soft_delete(page,index) -> Result<bool>`、`restore(page,index)`、`remove_translation_label(page,index)`

实现与测试同上一版计划 Task 2（`ensure_initialized` 克隆翻译层并绑定 `origin`；派生标签删除走 `deleted=true`；新增标签删除走物理移除；`restore` 只对派生标签有效；移除翻译标签级联移除其派生校对标签）。

- [ ] **Step 1: 写失败测试**（4 个：克隆+origin、软删+恢复、新增标签物理删除+restore 报错、级联移除）

```rust
    const LP_SOURCE: &str = "1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一句\n\n----------------[2]----------------[0.6000,0.7000,0]\n第二句\n\n";

    fn doc_from_lp() -> ProofreadDoc {
        let project = labelplus_sdk::proofread::format::parse_lp_text(LP_SOURCE).unwrap();
        ProofreadDoc::new(LoadedProofreadProject {
            project,
            category_colors: vec!["FF0000".into(), "0000FF".into()],
        })
    }
```

（其余断言：`initialize` 后 2 条、`origin.is_some()`；`soft_delete(0,0)` 返回 true 且 `deleted`；`restore` 复位；新增后 `soft_delete` 返回 false 且数量减一；`restore` 对新增报 `InvalidArgument`；`remove_translation_label(0,0)` 后翻译层 1 条、校对层 1 条且文本为「第二句」。）

- [ ] **Step 2: 运行确认失败** → `cargo test proofread_state::tests` 编译失败。
- [ ] **Step 3: 实现**（同上一版计划 Task 2 的 `ProofreadDoc` 代码，`soft_delete` 注意先判定再 `drop(page)` 后移除 `label_ids` 以避免借用冲突）。
- [ ] **Step 4: 运行确认通过** → 4 passed。
- [ ] **Step 5: 提交**

```bash
git add engine/src/proofread_state.rs engine/src/lib.rs
git commit -m "feat(engine): proofread document semantics (initialize, soft delete, restore)"
```

---

### Task 3: 门面重构（纯重构，行为不变）

**Files:**
- Modify: `engine/src/session.rs`

**Interfaces:**
- Produces:
  - `enum Backend { Standard(StandardState), Proofread(ProofreadState) }`
  - `struct SessionInner { backend: Backend, listeners: Vec<ListenerEntry>, next_listener_token: u64 }`
  - `StandardState`：原 `SessionInner` 的 state/undo/redo/revision 等字段与方法（**原样搬迁**）
  - `DocumentSession::session_kind() -> SessionKind { Translation, Proofread }`（本任务恒为 `Translation`）

- [ ] **Step 1: 记录基线**

```bash
cargo test --manifest-path engine/Cargo.toml 2>&1 | tail -5
```

Expected: 全绿，记下用例数（19 + Task 1/2 新增 7 = 26）。

- [ ] **Step 2: 结构迁移**

1. 把现有 `SessionInner` 改名为 `StandardState`，字段与 `impl` 原封不动（`commit_command`、`snapshot`、`is_dirty` 等留在其中）。
2. 新增 `Backend` 枚举与 `SessionInner { backend, listeners, next_listener_token }`。
3. `DocumentSession` 的每个公开方法改为：

```rust
    pub fn set_comment(&self, comment: String) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let event = match &mut inner.backend {
                Backend::Standard(s) => s.set_comment(comment)?,
                Backend::Proofread(_) => return Err(EngineError::InvalidArgument {
                    message: "not available in proofread mode".into(),
                }),
            };
            (event, inner.listeners.iter().map(|e| Arc::clone(&e.listener)).collect::<Vec<_>>())
        };
        dispatch_event(event, listeners);
        Ok(())
    }
```

4. `add_listener`/`remove_listener` 留在 `DocumentSession`（监听器与后端无关）。
5. `snapshot()`、`is_dirty()`、`can_undo()` 等只读方法同样分发。

**约束**：此任务**不得**改变任何既有分支的判断、文案、事件顺序；只做移动与包装。任何看起来需要顺带修正的地方，记下来，另开任务。

- [ ] **Step 3: 运行全量测试**

```bash
cargo test --manifest-path engine/Cargo.toml
```

Expected: 用例数与 Step 1 完全一致，全绿。

- [ ] **Step 4: 提交**

```bash
git add engine/src/session.rs
git commit -m "refactor(engine): backend dispatch in DocumentSession (no behavior change)"
```

---

### Task 4: 校对后端接入门面（打开、快照、命令、撤销）

**Files:**
- Modify: `engine/src/proofread_state.rs`（`ProofreadState`）
- Create: `engine/src/proofread_command.rs`
- Modify: `engine/src/session.rs`（构造器与分发）
- Modify: `engine/src/model.rs`（`LabelSnapshot` 扩展）
- Modify: `engine/src/error.rs`（`AlreadyExists`）

**Interfaces:**
- Produces:
  - `DocumentSession::from_proofread_file(path)`, `from_any_file(path)`, `create_proofread_from_lp_text(lp, json_path, lp_path, overwrite)`
  - 会话方法（两种后端同名）：`set_label_translation`、`set_label_position`、`set_label_category`、`add_label`、`remove_label`、`restore_label`、`set_proofread_confirmed`、`confirm_all`、`undo`、`redo`、`snapshot`、`is_dirty`
  - `EngineError::AlreadyExists { path: String }`

- [ ] **Step 1: 写失败测试**（`session.rs` 测试模块或 `proofread_state.rs`）

```rust
    #[test]
    fn proofread_session_edits_soft_deletes_and_undoes() {
        let s = DocumentSession::create_proofread_from_lp_text(
            LP_SOURCE.into(), String::new(), String::new(), false,
        ).unwrap();
        assert_eq!(s.session_kind(), SessionKind::Proofread);

        s.set_label_translation(0, 0, "改后".into()).unwrap();
        assert_eq!(s.snapshot().pages[0].labels[0].translation, "改后");
        assert_eq!(s.snapshot().pages[0].labels[0].origin_text.as_deref(), Some("第一句"));

        s.remove_label(0, 0).unwrap();
        assert!(s.snapshot().pages[0].labels[0].is_deleted);
        s.undo().unwrap();
        assert!(!s.snapshot().pages[0].labels[0].is_deleted);

        s.confirm_all(0).unwrap();
        assert!(s.snapshot().pages[0].labels.iter().all(|l| l.proofread_confirmed));
    }

    #[test]
    fn translation_mode_rejects_proofread_only_methods() {
        let s = DocumentSession::from_lp_text(LP_SOURCE.into()).unwrap();
        assert!(s.restore_label(0, 0).is_err());
        assert_eq!(s.session_kind(), SessionKind::Translation);
    }

    #[test]
    fn create_proofread_refuses_to_overwrite() {
        let dir = std::env::temp_dir().join(format!("lp-overwrite-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let json_path = dir.join("a_校对.proofread.json");
        std::fs::write(&json_path, b"{}").unwrap();
        let err = DocumentSession::create_proofread_from_lp_text(
            LP_SOURCE.into(), json_path.to_string_lossy().into_owned(), String::new(), false,
        ).unwrap_err();
        assert!(matches!(err, EngineError::AlreadyExists { .. }));
        let _ = std::fs::remove_dir_all(&dir);
    }
```

- [ ] **Step 2: 运行确认失败** → 编译失败。
- [ ] **Step 3: 实现**

`proofread_command.rs`：`ProofreadCommand`（SetText/SetPosition/SetCategory/AddLabel/RemoveDerived/RemoveAdded/RestoreDerived/SetConfirmed/BatchConfirmed/ReplaceState），每条保存重建所需的旧值，`apply`/`invert` 对称。

`ProofreadState`：持 `ProofreadDoc`、`undo_stack`、`redo_stack`、`saved_depth`、`revision`；方法签名与 `StandardState` 对齐（返回 `DocumentEvent`）。

`model.rs`：`LabelLayer` 与 6 个新字段，`label_to_snapshot` 填默认值。

`session.rs`：
- `from_any_file` 用 `format::load_auto` 分流两种 `LoadedDocument`。
- `from_proofread_file` 只接受校对 JSON。
- `create_proofread_from_lp_text`：非空 `json_path` 且文件已存在且 `!overwrite` → `AlreadyExists`；随后 `parse_lp_text` → `ensure_initialized` → `proofread_mode = true`（**顺序不能反**）→ 若给了路径则落盘。
- 快照构造复用门面 `snapshot()`；校对后端按 §4.3 填 `origin_*`。
- `remove_category` 在 proofread 后端必须检查两层 + 软删标签引用；`remove_page` 同步移除两层该页数据并记入命令。

- [ ] **Step 4: 运行确认通过 + 全量回归** → 26 + 3 = 29 passed。
- [ ] **Step 5: 提交**

```bash
git add engine/src
git commit -m "feat(engine): proofread backend behind DocumentSession facade"
```

---
### Task 5: Diff（origin 比较）与匹配代价外露

**Files:**
- Modify: `engine/src/diff.rs`、`engine/src/lib.rs`

**Interfaces:**
- Produces:
  - `pub(crate) struct MatchPair { pub reference_index: u32, pub candidate_index: u32, pub cost: f64 }`
  - `pub(crate) fn match_labels(reference: &PageSnapshot, candidate: &PageSnapshot) -> Vec<MatchPair>`（从现有 `cost_matrix` 逻辑抽取，`diff_projects` 改用它）
  - `pub fn diff_proofread_snapshot(snapshot: &ProjectSnapshot) -> ProjectDiffSnapshot`

- [ ] **Step 1: 写失败测试**

```rust
#[test]
fn diff_proofread_classifies_by_origin() {
    // 构造 4 条：改过 / 未改 / 新增(origin_text=None) / 软删
    let snap = snapshot(vec![
        label(0, "改过", Some(("原文", 0.5, 0.5, 0)), false),
        label(1, "一样", Some(("一样", 0.5, 0.5, 0)), false),
        label(2, "新增", None, false),
        label(3, "已删", Some(("删掉的", 0.5, 0.5, 0)), true),
    ]);
    let page = &diff_proofread_snapshot(&snap).pages[0];
    assert_eq!((page.modified_count, page.unchanged_count, page.added_count, page.deleted_count), (1, 1, 1, 1));
}

#[test]
fn match_labels_reports_cost_for_close_and_far_pairs() {
    // 近邻同文本 → cost 低；远距离不同文本 → 不可匹配（cost == MAX_MATCH_COST）
}
```

（第二个测试用两条 `LabelSnapshot` 构造 `PageSnapshot`：近邻同文本断言 `cost < 0.3`；相距 0.8 且文本不同断言不产生 `MatchPair`。）

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml diff
```

- [ ] **Step 3: 实现**

- 抽取：把 `diff_projects` 里构造 `cost_matrix` 与 Hungarian 选择的那段搬进 `match_labels`，返回 `Vec<MatchPair>`；`diff_projects` 改为消费 `MatchPair`，**输出不变**（既有 diff 测试必须全绿）。
- `diff_proofread_snapshot`：`is_deleted` → `Deleted`；`origin_text == None` → `Added`；否则比较文本/坐标（阈值 `POSITION_CHANGED_EPSILON`）/分组决定 `Modified` 或 `Unchanged`；文本不同时调现有字级 diff。

- [ ] **Step 4: 运行确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml
```

Expected: 新增 2 个 + 既有全绿。

- [ ] **Step 5: 提交**

```bash
git add engine/src/diff.rs engine/src/lib.rs
git commit -m "feat(engine): origin-based proofread diff and reusable match cost"
```

---

### Task 6: 保存（JSON → 压平 LP）、加载校验与文本级一致性

**Files:**
- Modify: `engine/src/proofread_state.rs`、`engine/src/session.rs`、`engine/src/format.rs`

**Interfaces:**
- Produces:
  - `DocumentSession::save_to_files(json_path, lp_path)`、`export_proofread_json()`、`disk_lp_matches(lp_path) -> Result<bool>`（校对后端）
  - `fn validate_proofread_project(&ProofreadProjectData) -> Result<Vec<String>, EngineError>`（加载期补校验）

- [ ] **Step 1: 写失败测试**

```rust
#[test]
fn save_writes_json_then_bom_prefixed_lp_and_reenroots_without_drift() {
    let s = create_proofread(); // create_proofread_from_lp_text(LP_SOURCE, "", "", false)
    s.set_label_position(0, 0, 0.2500314159, 0.5).unwrap();
    let dir = temp_dir("lp-p0-save");
    let json_path = dir.join("a_校对.proofread.json");
    let lp_path = dir.join("a_校对.txt");
    s.save_to_files(json_path.display().to_string(), lp_path.display().to_string()).unwrap();

    let bytes = std::fs::read(&lp_path).unwrap();
    assert_eq!(&bytes[..3], crate::format::UTF8_BOM);
    assert!(String::from_utf8(bytes[3..].to_vec()).unwrap().contains("0.2500,0.5000"));

    let reopened = DocumentSession::from_proofread_file(json_path.display().to_string()).unwrap();
    // 4 位小数落盘 + 原始 f64 回读 → 必须判定为无漂移
    assert!(reopened.disk_lp_matches(&lp_path.display().to_string()).unwrap());
}

#[test]
fn proofread_load_rejects_mode_false_and_out_of_range_category() {
    // 用最小 v2 JSON 构造两种非法输入，断言 InvalidFormat
}
```

- [ ] **Step 2: 运行确认失败** → 编译失败。

- [ ] **Step 3: 实现**

- `save_to_files`：锁内取 `export_proofread_json` 与 `flatten_proofread_lp` → 先 `write_atomic(json)` → 再 `write_atomic(BOM + lp)` → `mark_saved()`。
- `disk_lp_matches`：读文件 → 去 BOM → `\r\n` 归一化 → 与 `flatten_proofread_lp` 做**字符串比较**（禁止 f64 比较）。
- `validate_proofread_project`：`proofread_mode == true`、分组非空唯一、页名非空唯一、两层坐标 clamp、两层 `category_index < categories.len()`。
- `from_proofread_file`/`from_json` 走该校验；失败返回 `InvalidFormat`。

- [ ] **Step 4: 运行确认通过 + 全量回归**
- [ ] **Step 5: 提交**

```bash
git add engine/src
git commit -m "feat(engine): save proofread project and validate on load"
```

---

### Task 7: 外部 LP 回流（文本判定 + 名字对齐 + 结构性拒绝）

**Files:**
- Create: `engine/src/reconcile.rs`
- Modify: `engine/src/proofread_state.rs`、`engine/src/session.rs`、`engine/src/lib.rs`

**Interfaces:**
- Produces:
  - `pub enum ReconcileKind { Unchanged, TextModified, Moved, TextAndMoved, Added, Deleted, Ambiguous }`
  - `pub struct ReconcileEntry { kind, page_index, label_index: Option<u32>, runtime_id: Option<u64>, old_text, new_text, old_x, old_y, new_x, new_y }`
  - `pub struct ReconcileReport { entries, auto_accept: bool, changed_count: u32, structural: Vec<String> }`
  - `pub(crate) fn plan_reconcile(base: &ProjectSnapshot, external_lp: &str) -> Result<ReconcileReport, EngineError>`
  - `DocumentSession::reconcile_external_lp(lp_text) -> Result<ReconcileReport, EngineError>`、`apply_reconcile(report) -> Result<u32, EngineError>`

- [ ] **Step 1: 写失败测试**

```rust
#[test]
fn unchanged_lp_text_produces_no_drift() {
    let s = create_proofread();
    let lp = s.export_lp_text();
    let report = s.reconcile_external_lp(lp).unwrap();
    assert_eq!(report.changed_count, 0);
    assert!(report.structural.is_empty());
}

#[test]
fn small_text_edit_is_auto_accepted() {
    let s = create_proofread();
    let lp = s.export_lp_text().replacen("第一句", "第一句改了", 1);
    let report = s.reconcile_external_lp(lp).unwrap();
    assert!(report.auto_accept);
    assert_eq!(report.changed_count, 1);
    assert_eq!(s.apply_reconcile(report).unwrap(), 1);
    assert_eq!(s.snapshot().pages[0].labels[0].translation, "第一句改了");
    s.undo().unwrap();
    assert_eq!(s.snapshot().pages[0].labels[0].translation, "第一句");
}

#[test]
fn added_page_or_category_rename_is_structural() {
    let s = create_proofread();
    let added_page = format!("{}\n>>>>>>>>[002.jpg]<<<<<<<<\n", s.export_lp_text());
    let report = s.reconcile_external_lp(added_page).unwrap();
    assert!(!report.structural.is_empty());
    assert!(!report.auto_accept);

    let renamed = s.export_lp_text().replacen("框外", "框外改", 1);
    let report = s.reconcile_external_lp(renamed).unwrap();
    assert!(!report.structural.is_empty());
}
```

- [ ] **Step 2: 运行确认失败** → 编译失败。

- [ ] **Step 3: 实现判定**

```rust
pub(crate) fn plan_reconcile(base: &ProjectSnapshot, external_lp: &str) -> Result<ReconcileReport, EngineError> {
    let external = crate::session::DocumentSession::from_lp_text(external_lp.to_string())?.snapshot();
    let mut structural = Vec::new();

    // 1. 分组按名字对齐
    let base_names: Vec<&str> = base.categories.iter().map(|c| c.name.as_str()).collect();
    let ext_names: Vec<&str> = external.categories.iter().map(|c| c.name.as_str()).collect();
    if base_names != ext_names {
        structural.push("categories changed".to_string());
    }

    // 2. 页面按名字对齐
    let base_pages: Vec<&str> = base.pages.iter().map(|p| p.name.as_str()).collect();
    let ext_pages: Vec<&str> = external.pages.iter().map(|p| p.name.as_str()).collect();
    if base_pages != ext_pages {
        structural.push("pages changed".to_string());
    }

    // 3. 同名页内做标签匹配（复用 match_labels 的 cost）
    //    配对后按 cost / text_changed / position_changed 归类；未配对分别归 Added / Deleted。
    //    cost >= AMBIGUOUS_COST_THRESHOLD => Ambiguous
    // ...
}
```

自动接受条件：

```rust
let visible: usize = base.pages.iter().map(|p| p.labels.len()).sum();
let cap = std::cmp::max(3, std::cmp::min(10, visible / 10));
let auto_accept = structural.is_empty()
    && !entries.iter().any(|e| e.kind == ReconcileKind::Ambiguous)
    && !entries.iter().any(|e| matches!(e.kind, ReconcileKind::Added | ReconcileKind::Deleted))
    && (changed_count as usize) <= cap;
```

`changed_count == 0` 时视为无漂移：不生成面板、`auto_accept = false`（无内容可应用），调用方直接当作无漂移处理。

- [ ] **Step 4: 实现应用**

`apply_reconcile`：同一把锁内按 `page_index`/`label_index` 写文本与坐标，`Added` 追加、`Deleted` 软删；整批压成**一条** `ProofreadCommand::ReplaceState { page, before, after }`，description = `"Sync External Changes"`。**不写盘**。

- [ ] **Step 5: 运行确认通过 + 全量回归**

```bash
cargo test --manifest-path engine/Cargo.toml reconcile
cargo test --manifest-path engine/Cargo.toml
```

- [ ] **Step 6: 提交**

```bash
git add engine/src/reconcile.rs engine/src
git commit -m "feat(engine): reconcile externally edited proofread LP"
```

---

### Task 8: UniFFI 导出与绑定冒烟

**Files:**
- Modify: `engine/src/lib.rs`、`engine/src/reconcile.rs`

**Interfaces:**
- Produces（Swift 可用）：`SessionKind`、`LabelLayer`、`ReconcileKind`/`ReconcileEntry`/`ReconcileReport`、`DocumentSession` 新增构造器与校对方法、`diffProofreadSnapshot`

- [ ] **Step 1: 补标注**

`reconcile.rs` 三个类型加 `uniffi::Enum` / `uniffi::Record`；`diff_proofread_snapshot` 加 `#[uniffi::export]`；`SessionKind` 加 `uniffi::Enum`；`DocumentSession` 的校对方法全部在 `#[uniffi::export] impl` 内。

- [ ] **Step 2: 生成绑定并编译**

```bash
./scripts/build-macos-engine.sh --debug --host-only
```

Expected: 成功，`Generated/` 出现 `sessionKind()`、`fromProofreadFile`、`reconcileExternalLp` 等声明。

- [ ] **Step 3: Swift 编译冒烟**

```bash
cd macos && swift build
```

Expected: 通过（`LabelSnapshot` 新增属性不破坏既有只读用法；若有 memberwise 构造的测试代码，改为读取属性）。

- [ ] **Step 4: 全量测试**

```bash
cargo test --manifest-path engine/Cargo.toml
cd macos && swift test
```

Expected: Rust 全绿；Swift 既有 44 个用例全绿。

- [ ] **Step 5: 提交**

```bash
git add engine macos/Packages/LabelPlusEngine/Sources/LabelPlusEngine/Generated
git commit -m "feat(engine): expose proofread backend over UniFFI"
```

---

## Self-Review 记录

- **Spec 覆盖（rev.3）**：§2 文件模型 → Task 1/6；§2.1 不变量 → Task 2（层锁）、Task 4（分组两层校验）、Task 6（JSON 先写 + BOM）；§2.2 判定与回流 → Task 6（文本比较）/ Task 7（对齐与结构性）；§3.1 判定 → Task 1（load_auto 分流）/ Task 4（from_any_file）；§3.2 覆盖保护 → Task 4（AlreadyExists）；§4.1 门面 → Task 3/4；§4.3 快照 → Task 4；§4.4 Diff+cost → Task 5；§4.5 撤销 → Task 4；§4.6 校验 → Task 6。P1 UI 属 Out of Scope。
- **占位符检查**：Task 7 Step 3 的匹配归类伪代码只给出了对齐骨架，落地时必须按 `diff.rs` 的 `MatchPair` 字段接线；`AMBIGUOUS_COST_THRESHOLD = 0.70` 需在实现时定为常量并加注释说明待校准。
- **类型一致性**：`SessionKind` 在 Task 3 定义、Task 4/8 使用；`MatchPair` 在 Task 5 定义、Task 7 使用；`ProofreadCommand::ReplaceState` 在 Task 7 引入（Task 4 的枚举先不写该变体，避免未实现分支）。

## 执行交接

1. **Subagent 驱动（推荐）**：每任务一个全新 subagent，任务间两阶段 review；Task 3 必须单独 review（纯重构）。
2. **本会话内联执行**：按 executing-plans 批量推进，检查点设在 Task 3（重构后）、Task 6（保存链路）、Task 8（绑定）。
