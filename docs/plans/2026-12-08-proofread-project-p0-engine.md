# 校对工程（P0 引擎）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Goal:** 在 labelplus-engine 内实现「LP 主干 + .proofread.json 工程」的双层校对闭环（打开、编辑、软删、恢复、确认、撤销、压平保存、外部改动回流），不接 UI。

**Architecture:** 新增独立的 ProofreadSession，与现有 DocumentSession 并存且互不影响（翻译主流程零改动）。SDK 只通过 proofread::format 的 parse/export 函数使用，engine 自行实现三条语义（校对层克隆初始化、软删/恢复、层锁）。快照复用 ProjectSnapshot 并扩展 LabelSnapshot；Diff 复用 LabelDiffEntry 形状；回流复用 diff.rs 的匹配器。

**Tech Stack:** Rust edition 2024、labelplus-sdk（path 依赖，分支 feature/proofread-enhance）、uniffi 0.29、serde_json。

**Spec:** labelplus-app/docs/specs/2026-12-08-proofread-project-design.md

## Global Constraints

- 不改动 engine/src/session.rs 与 engine/src/command.rs（翻译主流程保持原样）；model.rs 只做「加字段 + 默认值」的增量修改。
- SDK 以 labelplus-sdk = { path = "../../labelplus-sdk" } 引用；**不修改 SDK 源码**。若发现必须改 SDK，停下并报告，不要就地打补丁。
- LP 文本契约（沿用 #15）：内存字符串 API 返回**无 BOM** 的 UTF-8；落盘 .txt 一律前置单个 UTF8_BOM（0xEF 0xBB 0xBF）。
- 坐标必须为有限值且落在 [0.0, 1.0]，越界返回 EngineError::InvalidArgument。
- 工程文件名固定 <stem>.proofread.json；JSON 采用 SDK schema v2，**不写自定义字段**（SDK 读回会丢弃未知字段）。
- 命令描述文案沿用现有英文风格（"Edit Translation" / "Move Label" 等）。
- 每个任务结束时 cargo test --manifest-path engine/Cargo.toml 必须全绿（现有 19 个用例 + 新增用例）。

## Out of Scope

- P1 UI（Swift）：等本计划产出 UniFFI 接口后另写计划（spec §6）。
- 旧的 .review.json 双文件路径：保持现状不动。
- 「重新挂基」（把后续更新过的翻译稿合并进已有工程）：SDK 无接口，独立需求。
- 多翻译文件合并（TODO 另一条）：与本计划无关。

## File Structure

| 文件 | 职责 | 状态 |
|---|---|---|
| engine/src/format.rs | v2 JSON 读写、压平 LP、.proofread.json 识别、原子写 | 修改 |
| engine/src/model.rs | LabelSnapshot 扩展（层、origin、软删）；ProjectSnapshot 不变 | 修改 |
| engine/src/proofread_session.rs | ProofreadDoc（语义层）+ ProofreadSession（UniFFI 对象、命令栈、保存） | 新建 |
| engine/src/reconcile.rs | 外部 LP 回流：分类、自动接受阈值、批量命令 | 新建 |
| engine/src/diff.rs | 新增 diff_proofread_snapshot | 修改 |
| engine/src/lib.rs | 模块声明与 re-export | 修改 |

---

### Task 1: format 层支持 v2 工程 JSON

**Files:**
- Modify: engine/src/format.rs（在 load_auto 之后新增函数；文件末尾新增 #[cfg(test)] mod proofread_format_tests）

**Interfaces:**
- Produces:
  - pub(crate) struct LoadedProofreadProject { pub project: ProofreadProjectData, pub category_colors: Vec<String> }
  - pub(crate) fn load_proofread_json(input: &str) -> Result<LoadedProofreadProject, EngineError>
  - pub(crate) fn load_proofread_file(path: &Path) -> Result<LoadedProofreadProject, EngineError>
  - pub(crate) fn export_proofread_json(project: &ProofreadProjectData) -> Result<String, EngineError>
  - pub(crate) fn flatten_proofread_lp(project: &ProofreadProjectData) -> String
  - pub(crate) fn is_proofread_json(input: &str) -> bool

- [ ] **Step 1: 写失败测试**

在 engine/src/format.rs 末尾追加：

```rust
#[cfg(test)]
mod proofread_format_tests {
    use super::*;

    pub(crate) const V2_SAMPLE: &str = r#"{
  "schema_version": 2,
  "lp_version": [1, 0],
  "categories": ["框内", "框外"],
  "comment": "测试备注",
  "proofread_mode": true,
  "pages": [
    {
      "name": "001.jpg",
      "proofread_initialized": true,
      "translation_labels": [
        { "x": 0.25, "y": 0.5, "category_index": 1, "text": "原文一" }
      ],
      "proofread_labels": [
        {
          "x": 0.3, "y": 0.5, "category_index": 1, "text": "校对后一",
          "proofread_confirmed": true, "deleted": false, "origin_translation_index": 0
        },
        {
          "x": 0.6, "y": 0.7, "category_index": 0, "text": "校对新增",
          "proofread_confirmed": false, "deleted": false, "origin_translation_index": null
        }
      ]
    }
  ]
}"#;

    #[test]
    fn detects_v2_proofread_json() {
        assert!(is_proofread_json(V2_SAMPLE));
        assert!(!is_proofread_json("{\"schema_version\": 1, \"pages\": []}"));
        assert!(!is_proofread_json(">>>>>>>>[001.jpg]<<<<<<<<\n"));
    }

    #[test]
    fn loads_v2_and_flattens_visible_proofread_layer() {
        let loaded = load_proofread_json(V2_SAMPLE).unwrap();
        assert_eq!(loaded.category_colors.len(), 2);
        let lp = flatten_proofread_lp(&loaded.project);
        assert!(lp.contains("校对后一"));
        assert!(lp.contains("校对新增"));
        assert!(!lp.contains("原文一"));
    }

    #[test]
    fn v2_json_roundtrip_preserves_soft_delete_and_origin() {
        let loaded = load_proofread_json(V2_SAMPLE).unwrap();
        let exported = export_proofread_json(&loaded.project).unwrap();
        let reloaded = load_proofread_json(&exported).unwrap();
        assert_eq!(flatten_proofread_lp(&loaded.project), flatten_proofread_lp(&reloaded.project));
        assert!(exported.contains("\"schema_version\": 2"));
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_format_tests
```

Expected: 编译失败，cannot find function is_proofread_json。

- [ ] **Step 3: 实现**

在 format.rs 顶部补 use：

```rust
use labelplus_sdk::proofread::format as proofread_format;
use labelplus_sdk::proofread::model::ProofreadProjectData;
```

在 load_auto 之后追加：

```rust
pub(crate) struct LoadedProofreadProject {
    pub project: ProofreadProjectData,
    pub category_colors: Vec<String>,
}

/// True when the text is a schema v2 proofread project JSON (not LP text, not SDK v1 JSON).
pub(crate) fn is_proofread_json(input: &str) -> bool {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let trimmed = stripped.trim_start();
    if !trimmed.starts_with('{') {
        return false;
    }
    #[derive(Deserialize)]
    struct VersionProbe {
        schema_version: Option<u32>,
    }
    matches!(
        serde_json::from_str::<VersionProbe>(stripped),
        Ok(VersionProbe { schema_version: Some(2) })
    )
}

pub(crate) fn load_proofread_json(input: &str) -> Result<LoadedProofreadProject, EngineError> {
    let project = proofread_format::from_json_str(input)?;
    let category_colors = default_colors_for_count(project.categories.len());
    Ok(LoadedProofreadProject { project, category_colors })
}

pub(crate) fn load_proofread_file(path: &Path) -> Result<LoadedProofreadProject, EngineError> {
    let content = fs::read_to_string(path)?;
    load_proofread_json(&content)
}

pub(crate) fn export_proofread_json(project: &ProofreadProjectData) -> Result<String, EngineError> {
    Ok(proofread_format::to_json_string(project)?)
}

/// Flattens the visible proofread layer to BOM-free LP text (soft-deleted labels excluded).
pub(crate) fn flatten_proofread_lp(project: &ProofreadProjectData) -> String {
    let raw = proofread_format::export_lp_text(project);
    raw.strip_prefix('\u{FEFF}').unwrap_or(&raw).to_string()
}

pub(crate) fn default_colors_for_project(project: &ProofreadProjectData) -> Vec<String> {
    default_colors_for_count(project.categories.len())
}
```

- [ ] **Step 4: 运行测试确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_format_tests
```

Expected: 3 passed。

- [ ] **Step 5: 回归全量测试**

```bash
cargo test --manifest-path engine/Cargo.toml
```

Expected: 全部通过（19 + 3）。

- [ ] **Step 6: 提交**

```bash
git add engine/src/format.rs
git commit -m "feat(engine): load and export proofread project JSON (schema v2)"
```

---
### Task 3: 快照扩展与会话打开

**Files:**
- Modify: `engine/src/model.rs`（`LabelSnapshot` 增字段；`label_to_snapshot` 填默认）
- Modify: `engine/src/proofread_session.rs`（`ProofreadSession` + 快照测试）

**Interfaces:**
- Produces:
  - `pub enum LabelLayer { Translation, Proofread }`（`uniffi::Enum`）
  - `LabelSnapshot` 新字段：`layer`, `origin_index: Option<u32>`, `origin_x/origin_y: Option<f64>`, `origin_category_index: Option<u32>`, `origin_text: Option<String>`, `is_deleted: bool`
  - `ProofreadSession::from_json(json: String)`、`from_file(path: String)`、`create_from_lp_text(lp_text: String)`、`snapshot() -> ProjectSnapshot`

**快照语义（关键）**：校对模式下 `pages[i].labels` 只暴露**校对层**（含软删标签，按索引序）；`translation` 字段放校对层文本（Swift 编辑器直接编辑它），`origin_text`/`origin_x`/`origin_y`/`origin_category_index` 放基准值。

- [ ] **Step 1: 写失败测试**

```rust
    #[test]
    fn snapshot_exposes_origin_text_and_deleted_state() {
        let mut doc = doc_from_lp();
        doc.ensure_initialized();
        doc.project.pages[0].write().unwrap().proofread_labels[0]
            .write().unwrap().label.text = "改后一".into();
        doc.soft_delete(0, 1).unwrap();

        let session = ProofreadSession::from_seeded_doc_for_test(doc);
        let snap = session.snapshot();
        let page = &snap.pages[0];
        assert_eq!(page.labels.len(), 2);
        assert_eq!(page.labels[0].translation, "改后一");
        assert_eq!(page.labels[0].origin_text.as_deref(), Some("第一句"));
        assert_eq!(page.labels[0].origin_index, Some(0));
        assert!(!page.labels[0].is_deleted);
        assert!(page.labels[1].is_deleted);
        assert_eq!(page.labels[1].origin_text.as_deref(), Some("第二句"));
        assert_eq!(page.labels[0].layer, crate::model::LabelLayer::Proofread);
    }
```

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml snapshot_exposes_origin_text
```

Expected: 编译失败（`origin_text` 字段不存在）。

- [ ] **Step 3: 扩展 `LabelSnapshot`**

`model.rs` 增加 `LabelLayer` 与 6 个新字段；`label_to_snapshot` 统一填 `LabelLayer::Translation` / `None` / `None` / `None` / `None` / `None` / `false`，保证 `session.rs` 无需改动即可编译。

- [ ] **Step 4: 实现 `ProofreadSession`**

```rust
pub struct ProofreadSession { inner: Mutex<ProofreadInner> }
pub(crate) struct ProofreadInner {
    pub doc: ProofreadDoc,
    pub revision: u64,
    pub undo_stack: Vec<ProofreadCommand>,
    pub redo_stack: Vec<ProofreadCommand>,
    pub saved_depth: Option<usize>,
}
```

- `#[uniffi::constructor] from_json` → `format::load_proofread_json` → `from_doc`
- `#[uniffi::constructor] from_file` → `format::load_proofread_file`
- `#[uniffi::constructor] create_from_lp_text` → `proofread::format::parse_lp_text` → `ProofreadDoc::new` → `ensure_initialized()` → **再**置 `proofread_mode = true`（顺序不能反，导出按模式位选层）
- `snapshot()`：逐页读校对层，`origin` 用 `Arc::ptr_eq` 在 `translation_labels` 里反查索引；分类快照按名字 + `category_colors` 手工构造（不要为它伪造 `ProjectData`）

- [ ] **Step 5: 运行确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_session
```

Expected: 5 passed。

- [ ] **Step 6: 回归 + 提交**

```bash
cargo test --manifest-path engine/Cargo.toml
git add engine/src/model.rs engine/src/proofread_session.rs engine/src/format.rs
git commit -m "feat(engine): proofread session snapshot with origin and deleted state"
```

---

### Task 4: 校对层命令与撤销

**Files:**
- Modify: `engine/src/proofread_session.rs`

**Interfaces:**
- Produces（`ProofreadSession` 方法）:
  - `set_label_text(page, index, text)` / `set_label_position(page, index, x, y)` / `set_label_category(page, index, category_index)`
  - `add_label(page, x, y, category_index, text) -> Result<u32, EngineError>`（返回新索引）
  - `remove_label(page, index)`（派生 → 软删；新增 → 物理移除）、`restore_label(page, index)`
  - `set_confirmed(page, index, confirmed)`、`confirm_all(page) -> Result<u32, EngineError>`
  - `undo()` / `redo()` / `can_undo()` / `can_redo()` / `is_dirty()`

- [ ] **Step 1: 写失败测试**

```rust
    fn session_from_lp() -> std::sync::Arc<ProofreadSession> {
        ProofreadSession::create_from_lp_text(LP_SOURCE.into()).unwrap()
    }

    #[test]
    fn edit_text_move_and_undo_restore_previous_values() {
        let s = session_from_lp();
        s.set_label_text(0, 0, "改后".into()).unwrap();
        s.set_label_position(0, 0, 0.4, 0.45).unwrap();
        let snap = s.snapshot();
        assert_eq!(snap.pages[0].labels[0].translation, "改后");
        assert_eq!(snap.pages[0].labels[0].x, 0.4);
        assert!(snap.is_dirty);
        s.undo().unwrap();
        s.undo().unwrap();
        let snap = s.snapshot();
        assert_eq!(snap.pages[0].labels[0].translation, "第一句");
        assert_eq!(snap.pages[0].labels[0].x, 0.25);
        assert!(!snap.is_dirty);
        s.redo().unwrap();
        assert_eq!(s.snapshot().pages[0].labels[0].translation, "改后");
    }

    #[test]
    fn add_label_gets_runtime_id_and_remove_is_undoable() {
        let s = session_from_lp();
        s.add_label(0, 0.8, 0.2, 0, "新增".into()).unwrap();
        let snap = s.snapshot();
        assert_eq!(snap.pages[0].labels.len(), 3);
        assert_eq!(snap.pages[0].labels[2].origin_index, None);
        s.remove_label(0, 2).unwrap();
        assert_eq!(s.snapshot().pages[0].labels.len(), 2);
        s.undo().unwrap();
        assert_eq!(s.snapshot().pages[0].labels.len(), 3);
    }

    #[test]
    fn delete_derived_then_undo_restores_not_deleted() {
        let s = session_from_lp();
        s.remove_label(0, 0).unwrap();
        assert!(s.snapshot().pages[0].labels[0].is_deleted);
        s.undo().unwrap();
        assert!(!s.snapshot().pages[0].labels[0].is_deleted);
    }

    #[test]
    fn confirm_all_marks_every_label_and_is_single_undo_step() {
        let s = session_from_lp();
        assert_eq!(s.confirm_all(0).unwrap(), 2);
        assert!(s.snapshot().pages[0].labels.iter().all(|l| l.proofread_confirmed));
        s.undo().unwrap();
        assert!(s.snapshot().pages[0].labels.iter().all(|l| !l.proofread_confirmed));
    }

    #[test]
    fn rejects_out_of_range_coordinates_and_unknown_category() {
        let s = session_from_lp();
        assert!(s.set_label_position(0, 0, 1.2, 0.5).is_err());
        assert!(s.set_label_category(0, 0, 9).is_err());
    }
```

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_session::tests
```

Expected: 编译失败（方法未定义）。

- [ ] **Step 3: 实现命令**

```rust
pub(crate) enum ProofreadCommand {
    SetText { page: u32, index: u32, old: String, new: String },
    SetPosition { page: u32, index: u32, old: (f64, f64), new: (f64, f64) },
    SetCategory { page: u32, index: u32, old: u32, new: u32 },
    AddLabel { page: u32, index: u32, record: ProofreadLabelRecord },
    RemoveDerived { page: u32, index: u32 },
    RemoveAdded { page: u32, index: u32, record: ProofreadLabelRecord },
    RestoreDerived { page: u32, index: u32 },
    SetConfirmed { page: u32, index: u32, old: bool, new: bool },
    BatchConfirmed { page: u32, old: Vec<bool> },
}
```

`ProofreadLabelRecord` 保存重建一条校对标签所需的全部字段（x/y/category/text/confirmed/deleted/origin_index）。实现要点：

- 每个公开方法：校验（页/索引/坐标/分组）→ 读旧值 → 修改 → 压栈 → 清空 redo → revision +1。
- `add_label` 追加到末尾，`label_ids` 同步 push 新 runtime id。
- `confirm_all` 只改未确认项，一条命令覆盖整批，返回改动数。
- undo/redo 只交换数据，不重建 `Arc`（`RemoveDerived`/`RestoreDerived` 只需翻转 `deleted`）。

- [ ] **Step 4: 运行确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_session::tests
```

Expected: 10 passed。

- [ ] **Step 5: 提交**

```bash
git add engine/src/proofread_session.rs
git commit -m "feat(engine): proofread layer commands with undo/redo"
```

---
### Task 5: 基于 origin 的 Diff

**Files:**
- Modify: `engine/src/diff.rs`（新增函数 + 测试模块）
- Modify: `engine/src/lib.rs`（re-export）

**Interfaces:**
- Produces: `pub fn diff_proofread_snapshot(snapshot: &ProjectSnapshot) -> ProjectDiffSnapshot`
- 复用 `LabelDiffEntry` / `LabelDiffStatus` / `ProjectDiffSnapshot`，**不新增类型**，这样 P1 的 Diff 面板无需改结构

- [ ] **Step 1: 写失败测试**

```rust
#[cfg(test)]
mod proofread_diff_tests {
    use super::*;
    use crate::model::{LabelLayer, LabelSnapshot, PageSnapshot, ProjectSnapshot};

    fn label(index: u32, text: &str, origin: Option<(&str, f64, f64, u32)>, deleted: bool) -> LabelSnapshot {
        LabelSnapshot {
            index, runtime_id: index as u64 + 1, x: 0.5, y: 0.5, category_index: 0,
            translation: text.into(), proofread_text: text.into(), proofread_confirmed: false,
            effective_text: text.into(), layer: LabelLayer::Proofread,
            origin_index: origin.map(|_| 0),
            origin_x: origin.map(|o| o.1), origin_y: origin.map(|o| o.2),
            origin_category_index: origin.map(|o| o.3),
            origin_text: origin.map(|o| o.0.to_string()),
            is_deleted: deleted,
        }
    }

    fn snapshot(labels: Vec<LabelSnapshot>) -> ProjectSnapshot {
        ProjectSnapshot {
            lp_version_major: 1, lp_version_minor: 0, comment: String::new(), categories: Vec::new(),
            pages: vec![PageSnapshot { index: 0, name: "001.jpg".into(), labels }],
            source_format: crate::model::DocumentFormat::LpText,
            is_dirty: false, can_undo: false, can_redo: false,
            undo_description: None, redo_description: None, revision: 1,
        }
    }

    #[test]
    fn classifies_modified_added_deleted_and_unchanged() {
        let snap = snapshot(vec![
            label(0, "改过", Some(("原文", 0.5, 0.5, 0)), false),
            label(1, "完全一样", Some(("完全一样", 0.5, 0.5, 0)), false),
            label(2, "新增", None, false),
            label(3, "已删", Some(("删掉的", 0.5, 0.5, 0)), true),
        ]);
        let page = &diff_proofread_snapshot(&snap).pages[0];
        assert_eq!(page.modified_count, 1);
        assert_eq!(page.unchanged_count, 1);
        assert_eq!(page.added_count, 1);
        assert_eq!(page.deleted_count, 1);
    }

    #[test]
    fn moved_and_recategorized_are_modified_but_flagged() {
        let mut moved = label(0, "同文本", Some(("同文本", 0.2, 0.2, 1)), false);
        moved.x = 0.6;
        moved.y = 0.6;
        let diff = diff_proofread_snapshot(&snapshot(vec![moved]));
        let entry = &diff.pages[0].entries[0];
        assert_eq!(entry.status, LabelDiffStatus::Modified);
        assert!(entry.position_changed);
        assert!(entry.category_changed);
        assert!(!entry.text_changed);
    }
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_diff_tests
```

Expected: 编译失败（函数未定义）。

- [ ] **Step 3: 实现**

按 `is_deleted` / `origin_text` 是否为空分三支：

- `is_deleted` → `Deleted`，`reference_index = origin_index`，`reference_text = origin_text`，`candidate_index = None`
- `origin_text == None` → `Added`，`candidate_index = index`
- 其余 → 比较文本、坐标（阈值 `POSITION_CHANGED_EPSILON`）、分组，任一不同则 `Modified`，否则 `Unchanged`；文本不同时调**现有的**字级 Diff 函数生成 `text_diff`（先确认其真实函数名，勿新建重复实现）

最后汇总 `unchanged/modified/added/deleted` 计数到 `PageDiffSnapshot` 与 `ProjectDiffSnapshot`。

- [ ] **Step 4: 运行确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_diff_tests
cargo test --manifest-path engine/Cargo.toml
```

Expected: 2 passed；全量绿。

- [ ] **Step 5: 提交**

```bash
git add engine/src/diff.rs engine/src/lib.rs
git commit -m "feat(engine): origin-based diff for proofread snapshots"
```

---

### Task 6: 保存（JSON → 压平 LP）与一致性比对

**Files:**
- Modify: `engine/src/proofread_session.rs`
- Modify: `engine/src/format.rs`（若 `write_atomic` 不是 `pub(crate)`，改为 `pub(crate)`）

**Interfaces:**
- Produces: `save_to_files(json_path, lp_path)`, `export_lp_text()`, `export_proofread_json()`, `is_dirty()`, `mark_saved()`, `pub(crate) disk_lp_matches(&self, lp_path: &str) -> Result<bool, EngineError>`

- [ ] **Step 1: 写失败测试**

```rust
    #[test]
    fn save_writes_json_then_bom_prefixed_lp() {
        let s = session_from_lp();
        s.set_label_text(0, 0, "改后".into()).unwrap();
        let dir = std::env::temp_dir().join(format!("lp-p0-save-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let json_path = dir.join("001_校对.proofread.json");
        let lp_path = dir.join("001_校对.txt");
        s.save_to_files(json_path.to_string_lossy().into_owned(), lp_path.to_string_lossy().into_owned()).unwrap();

        let json = std::fs::read_to_string(&json_path).unwrap();
        assert!(json.contains("\"schema_version\": 2"));
        assert!(json.contains("改后"));

        let bytes = std::fs::read(&lp_path).unwrap();
        assert_eq!(&bytes[..3], crate::format::UTF8_BOM);
        let text = String::from_utf8(bytes[3..].to_vec()).unwrap();
        assert!(text.contains("改后"));
        assert!(!text.contains("第一句"));
        assert!(!s.is_dirty());

        let reopened = ProofreadSession::from_file(json_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(reopened.export_lp_text(), s.export_lp_text());
        assert!(reopened.disk_lp_matches(&lp_path.to_string_lossy()).unwrap());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn soft_deleted_labels_are_absent_from_flattened_lp_but_survive_in_json() {
        let s = session_from_lp();
        s.remove_label(0, 0).unwrap();
        assert!(!s.export_lp_text().contains("第一句"));
        assert!(s.export_proofread_json().unwrap().contains("\"deleted\": true"));
    }
```

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml save_writes_json_then_bom_prefixed_lp
```

Expected: 编译失败。

- [ ] **Step 3: 实现**

```rust
    pub fn save_to_files(&self, json_path: String, lp_path: String) -> Result<(), EngineError> {
        let (json, lp) = {
            let inner = self.inner.lock().unwrap();
            (crate::format::export_proofread_json(&inner.doc.project)?,
             crate::format::flatten_proofread_lp(&inner.doc.project))
        };
        crate::format::write_atomic(std::path::Path::new(&json_path), json.as_bytes())?;
        let mut bytes = Vec::with_capacity(crate::format::UTF8_BOM.len() + lp.len());
        bytes.extend_from_slice(crate::format::UTF8_BOM);
        bytes.extend_from_slice(lp.as_bytes());
        crate::format::write_atomic(std::path::Path::new(&lp_path), &bytes)?;
        self.mark_saved();
        Ok(())
    }
```

`disk_lp_matches`：读文件 → 去 BOM → `\r\n` 归一化为 `\n` → 与 `export_lp_text()` 比较。JSON 先写、LP 后写；崩溃时 LP 落后由该方法在打开时发现（Task 7 使用）。

- [ ] **Step 4: 运行确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_session
```

Expected: 12 passed。

- [ ] **Step 5: 提交**

```bash
git add engine/src/proofread_session.rs engine/src/format.rs
git commit -m "feat(engine): save proofread project (JSON truth + flattened LP)"
```

---

### Task 7: 外部 LP 回流（reconcile）

**Files:**
- Create: `engine/src/reconcile.rs`
- Modify: `engine/src/lib.rs`（`pub mod reconcile;`）
- Modify: `engine/src/proofread_session.rs`（`reconcile_external_lp` / `apply_reconcile`）

**Interfaces:**
- Produces:
  - `pub enum ReconcileKind { Unchanged, TextModified, Moved, TextAndMoved, Added, Deleted, Ambiguous }`
  - `pub struct ReconcileEntry { pub kind, pub page_index: u32, pub label_index: Option<u32>, pub runtime_id: Option<u64>, pub old_text: String, pub new_text: String, pub old_x: Option<f64>, pub old_y: Option<f64>, pub new_x: Option<f64>, pub new_y: Option<f64> }`
  - `pub struct ReconcileReport { pub entries: Vec<ReconcileEntry>, pub auto_accept: bool, pub changed_count: u32 }`
  - `pub fn plan_reconcile(base: &ProjectSnapshot, external_lp: &str) -> Result<ReconcileReport, EngineError>`
  - `ProofreadSession::reconcile_external_lp(lp_text: String) -> Result<ReconcileReport, EngineError>`、`apply_reconcile(report: ReconcileReport) -> Result<u32, EngineError>`

- [ ] **Step 1: 写失败测试**

```rust
#[cfg(test)]
mod tests {
    use super::*;

    const BASE_LP: &str = "1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一句\n\n----------------[2]----------------[0.6000,0.7000,0]\n第二句\n\n";

    #[test]
    fn single_text_change_is_auto_accepted() {
        let base = crate::session::DocumentSession::from_lp_text(BASE_LP.into()).unwrap().snapshot();
        let edited = BASE_LP.replace("第一句", "第一句改了");
        let report = plan_reconcile(&base, &edited).unwrap();
        assert!(report.auto_accept);
        assert_eq!(report.changed_count, 1);
        assert!(report.entries.iter().any(|e| e.kind == ReconcileKind::TextModified));
    }

    #[test]
    fn added_label_requires_review() {
        let base = crate::session::DocumentSession::from_lp_text(BASE_LP.into()).unwrap().snapshot();
        let edited = BASE_LP.replace("\n\n", "\n\n----------------[3]----------------[0.9000,0.1000,0]\n新增\n\n").replacen("\n\n", "\n\n", 1);
        let report = plan_reconcile(&base, &edited).unwrap();
        assert!(!report.auto_accept);
        assert!(report.entries.iter().any(|e| e.kind == ReconcileKind::Added));
    }
}
```

第二个测试构造外部 LP 的方式较脆：实现时直接用 `crate::session::DocumentSession::from_lp_text` 构造 base，再用 `export_lp_text` 追加一行标签字符串拼出外部 LP，断言 `Added` 出现即可。

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml reconcile
```

Expected: 编译失败。

- [ ] **Step 3: 实现分类**

```rust
let external = crate::session::DocumentSession::from_lp_text(external_lp.to_string())?.snapshot();
let diff = crate::diff::diff_projects(base, &external);
```

映射规则：`Unchanged` → `Unchanged`；`Modified` 按 `text_changed` / `position_changed` 组合成 `TextModified` / `Moved` / `TextAndMoved`；`Added` → `Added`；`Deleted` → `Deleted`。低置信匹配（文本相似度低且坐标距离大）归为 `Ambiguous`——实现时若 `diff.rs` 没有暴露匹配代价，用「文本完全不同且位置变化超过 0.1」近似。

```rust
let visible = base.pages.iter().map(|p| p.labels.len()).sum::<usize>();
let has_structural = entries.iter().any(|e| matches!(e.kind, ReconcileKind::Added | ReconcileKind::Deleted));
let has_ambiguous = entries.iter().any(|e| e.kind == ReconcileKind::Ambiguous);
let changed = entries.iter().filter(|e| e.kind != ReconcileKind::Unchanged).count() as u32;
let threshold = std::cmp::max(3, visible / 10);
let auto_accept = !has_structural && !has_ambiguous && (changed as usize) <= threshold;
```

- [ ] **Step 4: 实现应用**

`apply_reconcile` 在同一把锁内一次性应用：文本/坐标直接写校对层；`Added` 追加新标签（`origin = None`）；`Deleted` 走软删。整批压成**一条**命令 `ProofreadCommand::ReplaceState { page, before, after }`（保存整页前后状态），description = `"Sync External Changes"`，以便一次 `⌘Z` 撤销。

- [ ] **Step 5: 运行确认通过**

```bash
cargo test --manifest-path engine/Cargo.toml reconcile
cargo test --manifest-path engine/Cargo.toml
```

Expected: 新增用例通过，全量绿。

- [ ] **Step 6: 提交**

```bash
git add engine/src/reconcile.rs engine/src/proofread_session.rs engine/src/lib.rs
git commit -m "feat(engine): reconcile externally edited proofread LP"
```

---

### Task 8: UniFFI 导出与绑定冒烟

**Files:**
- Modify: `engine/src/lib.rs`（re-export）
- Modify: `engine/src/reconcile.rs`（`#[derive(uniffi::Record)]` / `#[derive(uniffi::Enum)]`)
- Modify: `engine/src/diff.rs`（`diff_proofread_snapshot` 加 `#[uniffi::export]`）

**Interfaces:**
- Produces（Swift 侧可用）：`ProofreadSession` 全部公开方法、`LabelLayer`、`ReconcileReport`/`ReconcileEntry`/`ReconcileKind`、`diffProofreadSnapshot`

- [ ] **Step 1: 补导出与 re-export**

```rust
pub use proofread_session::ProofreadSession;
pub use reconcile::{ReconcileEntry, ReconcileKind, ReconcileReport, plan_reconcile};
```

给 `ReconcileKind` 加 `#[derive(uniffi::Enum)]`（继承 `Debug, Clone, Copy, PartialEq, Eq`），`ReconcileEntry` / `ReconcileReport` 加 `#[derive(uniffi::Record)]`（字段全部可 FFI 化，注意 `Option<u32>`/`Option<f64>`/`Option<u64>` 合法）。

- [ ] **Step 2: 生成绑定并编译**

```bash
./scripts/build-macos-engine.sh --debug --host-only
```

Expected: 脚本成功，`macos/Packages/LabelPlusEngine/Sources/LabelPlusEngine/Generated/` 出现 `ProofreadSession` 声明。

- [ ] **Step 3: Swift 编译冒烟**

```bash
cd macos && swift build
```

Expected: 编译通过。若既有 Swift 代码对 `LabelSnapshot` 做 memberwise 初始化会报错——那是测试/预览代码，改为读取属性，不要在生产代码里构造该 record。

- [ ] **Step 4: 全量测试**

```bash
cargo test --manifest-path engine/Cargo.toml
cd macos && swift test
```

Expected: Rust 全绿；Swift 既有 44 个用例全绿。

- [ ] **Step 5: 提交**

```bash
git add engine macos/Packages/LabelPlusEngine/Sources/LabelPlusEngine/Generated
git commit -m "feat(engine): expose proofread session over UniFFI"
```

---

## Self-Review 记录

- **Spec 覆盖**：§2 文件模型 → Task 1/6；§2.1 不变量 → Task 2（层锁）、Task 6（JSON 先写 + BOM 契约）；§2.2 回流 → Task 7；§3.2 进入校对 → Task 3（`create_from_lp_text`）；§4.3 快照 → Task 3；§4.4 Diff → Task 5；§4.5 撤销 → Task 4；§4.1 各文件均有任务。**未覆盖**：§3.3 入口、§5 UI、§2.1 第 5 条备份 —— 属 P1，已在 Out of Scope 声明。
- **占位符检查**：Task 7 依赖「`diff.rs` 现有匹配器的真实签名」与「字级 Diff 函数名」，两处都要求实现者先读代码再接线；这是计划里唯一需要现场核对的地方，已在步骤中写明。
- **类型一致性**：`LabelSnapshot` 新字段在 Task 3 定义、Task 5/7 使用；`ProofreadCommand` 在 Task 4 定义，Task 7 新增 `ReplaceState` 变体（实现时补上，勿改名）。

## 执行交接

计划完成后有两种执行方式：

1. **Subagent 驱动（推荐）**：每个 Task 派一个全新 subagent，任务间由我做两阶段 review。
2. **本会话内联执行**：用 executing-plans 批量推进，在检查点停下来复核。
