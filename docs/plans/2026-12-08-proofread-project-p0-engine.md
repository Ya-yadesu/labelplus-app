# 校对工程（P0 引擎）实施计划

> **已弃用（2026-12-09）**：本计划假设校对模式是双文件 + 同 stem 自动探测 + 结构性操作，已被 `docs/plans/2026-12-09-proofread-v2-p0-engine.md` 取代。仅作历史参考，不要按本计划实施。

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Goal:** 在 labelplus-engine 内实现「LP 主干 + `.proofread.json` 工程」的双层校对闭环（打开、编辑、软删、恢复、确认、撤销、压平保存、外部改动回流），对外仍是**一个** `DocumentSession`。

**Architecture:** `DocumentSession` 内部改为 `Backend::Standard | Backend::Proofread` 分发；既有翻译逻辑原样搬进 `StandardState`（行为不变），校对逻辑放 `ProofreadState`。校对文档只经 labelplus-sdk 的现有 COM ABI（`ILpProofreadProject` / `ILpProofreadPage` / 标签接口）读写：初始化、软删/恢复、层锁、级联、分组重映射都由 SDK 实现，engine 不复制语义（spec §4.2）。漂移判定比规范化 LP 文本，回流复用 `diff.rs` 的匹配器（暴露匹配代价）。

**Tech Stack:** Rust edition 2024、labelplus-sdk（path 依赖，分支 feature/proofread-enhance）、windows-core 0.100（直接声明，版本与 SDK 一致；只用于 `HRESULT` 与接口调用）、uniffi 0.29、serde_json。

**Spec:** labelplus-app/docs/specs/2026-12-08-proofread-project-design.md（rev.3）

## Global Constraints

- **Task 3 是纯重构**：行为零变化，只做结构迁移；重构提交与功能提交必须分开，重构后既有测试必须全绿才能继续。
- 不改 SDK 源码。需要 SDK 改动时停下报告，不要就地打补丁。
- **校对文档只能经 COM 接口读写**：禁止使用 `labelplus_sdk::proofread::model::*` 或 `proofread::format::*` 的裸数据 API（其中关键方法本来就是 `pub(super)`）。
- **`unsafe` 只允许出现在 `engine/src/proofread_com.rs`**，且 `proofread_com` 以 `(&ProjectHandle, page, label)` 索引为参数暴露安全函数，不把接口类型带出模块；其他模块只调用这些函数。HRESULT 失败统一转 `EngineError`（`E_BOUNDS` → `OutOfBounds`；`E_INVALIDARG` / 两个 `LP_E_PROOFREAD_MODE_*` → `InvalidArgument`；其余 → `InvalidFormat`），禁止 `unwrap()`。
- COM 接口指针不是 `Send`/`Sync`；`proofread_com::ProjectHandle` 在模块内 `unsafe impl Send`，前提是句柄只在 `DocumentSession` 的互斥锁内使用，不得克隆到锁外长期持有。
- LP 契约：内存字符串无 BOM；落盘 `.txt` 前置单个 `UTF8_BOM`。
- 坐标校验：有限值且 `[0.0, 1.0]`。翻译文档加载期越界按现有策略 clamp；**校对工程两层越界一律拒绝**（`InvalidFormat`）——`proofread_mode = true` 下翻译层只读，SDK 会拒绝回写，clamp 不可实现。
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
| `engine/Cargo.toml` | 增加 `windows-core` 直接依赖（0.100，与 SDK 一致） | 修改 |
| `engine/src/proofread_com.rs` | COM 安全包装：`ProjectHandle`、页面/标签读取、文本与坐标读写、`origin_index`、HRESULT 映射；**唯一**出现 `unsafe` 与接口类型的文件 | 新建 |
| `engine/src/format.rs` | v2 经 COM 载入/导出、压平、`load_auto` 分流、`LoadedDocument` | 修改 |
| `engine/src/model.rs` | `LabelSnapshot` 扩展、`LabelLayer` | 修改 |
| `engine/src/error.rs` | `AlreadyExists`、`From<HRESULT>` | 修改 |
| `engine/src/session.rs` | 门面：`SessionInner { backend, listeners }` + 两个后端的公开方法分发 | 重构 |
| `engine/src/proofread_state.rs` | `ProofreadState` / `ProofreadDoc`：持有 COM 工程、运行时标签身份、命令栈、保存、回流应用 | 新建 |
| `engine/src/proofread_command.rs` | 校对层命令与撤销 | 新建 |
| `engine/src/reconcile.rs` | 文本级漂移判定、分组/页面对齐、分类、结构性拒绝 | 新建 |
| `engine/src/diff.rs` | 暴露 `match_labels`（带 cost）；`diff_proofread_snapshot` | 修改 |
| `engine/src/lib.rs` | 模块与 re-export | 修改 |

---

### Task 1: format 层——v2 工程经 COM 载入、导出与自动分流

**Files:**
- Modify: `engine/Cargo.toml`（增加 `windows-core = "0.100"`）
- Modify: `engine/src/error.rs`（`From<HRESULT>`）
- Create: `engine/src/proofread_com.rs`
- Modify: `engine/src/format.rs`
- Modify: `engine/src/lib.rs`（注册模块）

**Interfaces:**
- Produces:
  - `pub(crate) enum LoadedDocument { Translation(LoadedProject), Proofread(LoadedProofreadProject) }`
  - `pub(crate) struct LoadedProofreadProject { pub project: ProjectHandle, pub category_colors: Vec<String> }`
  - `load_proofread_json/file`、`export_proofread_json`、`flatten_proofread_lp`、`default_colors_for_project`
  - `load_auto` 改返回 `Result<LoadedDocument, EngineError>`
  - `proofread_com` 首批：`ProjectHandle`、`check`、`is_proofread_mode`、`category_count`、`page_count`、`export_json`、`export_lp_text`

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
        let LoadedDocument::Proofread(loaded) = load_auto(V2).unwrap() else { panic!() };
        assert!(crate::proofread_com::is_proofread_mode(&loaded.project));
        assert_eq!(crate::proofread_com::page_count(&loaded.project), 1);
        assert_eq!(loaded.category_colors.len(), 2);
        assert!(matches!(load_auto("1,0\n-\n框内\n-\n\n\n").unwrap(), LoadedDocument::Translation(_)));
    }

    #[test]
    fn v2_roundtrip_keeps_origin_and_confirmation() {
        let LoadedDocument::Proofread(loaded) = load_auto(V2).unwrap() else { panic!() };
        let exported = export_proofread_json(&loaded.project).unwrap();
        assert!(exported.contains("\"schema_version\": 2"));
        assert!(exported.contains("\"origin_translation_index\": 0"));
        assert!(exported.contains("\"proofread_confirmed\": true"));
        let reloaded = load_proofread_json(&exported).unwrap();
        assert_eq!(
            flatten_proofread_lp(&loaded.project).unwrap(),
            flatten_proofread_lp(&reloaded.project).unwrap()
        );
    }

    #[test]
    fn flattening_uses_proofread_layer_with_four_decimals() {
        let LoadedDocument::Proofread(loaded) = load_auto(V2).unwrap() else { panic!() };
        let lp = flatten_proofread_lp(&loaded.project).unwrap();
        assert!(lp.contains("0.2500,0.5000"));
        assert!(lp.contains("校对后一"));   // 校对层是导出源
        assert!(!lp.contains("原文一"));    // 翻译层不得泄漏
    }
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cargo test --manifest-path engine/Cargo.toml proofread_format_tests
```

Expected: 编译失败（`LoadedDocument`、`ProjectHandle`、`proofread_com` 未定义；`load_auto` 返回类型不匹配）。

- [ ] **Step 3: 实现**

`error.rs`：

```rust
impl From<windows_core::HRESULT> for EngineError {
    fn from(hr: windows_core::HRESULT) -> Self {
        use labelplus_sdk::{E_BOUNDS, E_INVALIDARG, LP_E_PROOFREAD_MODE_ACTIVE, LP_E_PROOFREAD_MODE_INACTIVE};
        if hr == E_BOUNDS {
            Self::OutOfBounds { message: "sdk index out of bounds".into() }
        } else if hr == E_INVALIDARG || hr == LP_E_PROOFREAD_MODE_ACTIVE || hr == LP_E_PROOFREAD_MODE_INACTIVE {
            Self::InvalidArgument { message: format!("sdk rejected the operation (HRESULT 0x{:08X})", hr.0) }
        } else {
            Self::InvalidFormat { message: format!("sdk call failed (HRESULT 0x{:08X})", hr.0) }
        }
    }
}
```

`proofread_com.rs`（本任务只放通用部分）：

```rust
use labelplus_sdk::interfaces::ILpProjectBase;
use labelplus_sdk::proofread::ILpProofreadProject;
use windows_core::HRESULT;

use crate::error::EngineError;

/// SDK 的接口指针内部是 `NonNull`，不满足 `Send`/`Sync`。
/// 这些对象是纯 Rust 的 `#[implement]` 类型：引用计数原子、数据在 `RwLock` 后；
/// 只要句柄只在 `DocumentSession` 的互斥锁内使用，跨线程持有成立。
pub(crate) struct ProjectHandle(ILpProofreadProject);
unsafe impl Send for ProjectHandle {}

impl ProjectHandle {
    pub(crate) fn from_sdk(project: ILpProofreadProject) -> Self { Self(project) }
    fn as_sdk(&self) -> &ILpProofreadProject { &self.0 }
}

pub(crate) fn check(hr: HRESULT) -> Result<(), EngineError> {
    if hr.is_ok() { Ok(()) } else { Err(EngineError::from(hr)) }
}

pub(crate) fn is_proofread_mode(project: &ProjectHandle) -> bool {
    unsafe { project.as_sdk().is_proofread_mode() }
}
pub(crate) fn category_count(project: &ProjectHandle) -> u32 {
    unsafe { project.as_sdk().category_count() }
}
pub(crate) fn page_count(project: &ProjectHandle) -> u32 {
    unsafe { project.as_sdk().page_count() }
}
pub(crate) fn export_json(project: &ProjectHandle) -> Result<String, EngineError> {
    let mut out = None;
    check(unsafe { project.as_sdk().export_json(&mut out) })?;
    Ok(out.map(|s| s.to_rust_string()).unwrap_or_default())
}
pub(crate) fn export_lp_text(project: &ProjectHandle) -> Result<String, EngineError> {
    let mut out = None;
    check(unsafe { project.as_sdk().export_lp_text(&mut out) })?;
    Ok(out.map(|s| s.to_rust_string()).unwrap_or_default())
}
```

`format.rs`：

```rust
use crate::proofread_com::{self, ProjectHandle};

pub(crate) enum LoadedDocument {
    Translation(LoadedProject),
    Proofread(LoadedProofreadProject),
}

pub(crate) struct LoadedProofreadProject {
    pub project: ProjectHandle,
    pub category_colors: Vec<String>,
}

pub(crate) fn load_proofread_json(input: &str) -> Result<LoadedProofreadProject, EngineError> {
    let project = ProjectHandle::from_sdk(labelplus_sdk::proofread::load_json(input)?);
    Ok(LoadedProofreadProject {
        category_colors: default_colors_for_project(&project),
        project,
    })
}

pub(crate) fn load_proofread_file(path: &Path) -> Result<LoadedProofreadProject, EngineError> {
    load_proofread_json(&fs::read_to_string(path)?)
}

pub(crate) fn export_proofread_json(p: &ProjectHandle) -> Result<String, EngineError> {
    proofread_com::export_json(p)
}

pub(crate) fn flatten_proofread_lp(p: &ProjectHandle) -> Result<String, EngineError> {
    proofread_com::export_lp_text(p) // SDK 导出不含 BOM；落盘时由 engine 统一加
}

pub(crate) fn default_colors_for_project(p: &ProjectHandle) -> Vec<String> {
    default_colors_for_count(proofread_com::category_count(p) as usize)
}
```

`load_auto` 改为：JSON 且 `schema_version == 2` → `LoadedDocument::Proofread(load_proofread_json(..)?)`；其它 `schema_version`（v1 已从引擎移除）→ `InvalidFormat`；Meo 分支不变；LP 分支包成 `Translation`。

调用点修正：`format::load_file` 改为返回 `LoadedDocument`；`session.rs` 的 `from_file` 暂时只接受 `LoadedDocument::Translation`，遇到 `Proofread` 返回 `EngineError::InvalidFormat { message: "proofread project must be opened as a proofread session" }`（Task 4 再接后端）。

- [ ] **Step 4: 运行测试并回归**

```bash
cargo test --manifest-path engine/Cargo.toml
```

Expected: 新测试 3 个通过，既有 18 个全绿。

- [ ] **Step 5: 提交**

```bash
git add engine/Cargo.toml engine/src/error.rs engine/src/proofread_com.rs engine/src/format.rs engine/src/lib.rs engine/src/session.rs
git commit -m "feat(engine): load and export proofread project JSON over the sdk com abi"
```

---

### Task 2: ProofreadDoc——COM 工程包装与运行时身份

**Files:**
- Create: `engine/src/proofread_state.rs`（本任务只放 `ProofreadDoc` + 测试）
- Modify: `engine/src/proofread_com.rs`（补页面/标签包装）
- Modify: `engine/src/lib.rs`

**Interfaces:**
- Produces: `pub(crate) struct ProofreadDoc { project: ProjectHandle, category_colors: Vec<String>, label_ids: Vec<Vec<u64>>, next_label_id: u64 }`
- 方法：`new`、`ensure_initialized`、`page_count`、`page_name`、`proofread_label_count`、`runtime_id`、`is_added`、`is_deleted`、`add_added_label`、`soft_delete -> Result<bool>`、`restore`
- **不实现**：翻译标签的删除与级联、层锁判定——它们已在 SDK 内；校对后端根本拿不到翻译层的写入口。

- [ ] **Step 1: 写失败测试**（4 个：初始化派生 + origin、派生标签软删/恢复、新增标签物理删除且不可恢复、编辑必须在校对模式下）

```rust
    const LP_SOURCE: &str = "1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一句\n\n----------------[2]----------------[0.6000,0.7000,0]\n第二句\n\n";

    fn doc_from_lp() -> ProofreadDoc {
        let project = labelplus_sdk::proofread::import_lp_text(LP_SOURCE).unwrap();
        ProofreadDoc::new(LoadedProofreadProject {
            project: crate::proofread_com::ProjectHandle::from_sdk(project),
            category_colors: vec!["FF0000".into(), "0000FF".into()],
        })
    }
```

（断言：`ensure_initialized` 后校对层 2 条且 `is_added(0,0) == false`；`soft_delete(0,0)` 返回 `true`、`is_deleted` 为真、数量仍 2；`restore` 复位；`add_added_label` 后 `soft_delete` 返回 `false` 且数量回到 2，`restore` 对新增返回 `InvalidArgument`；初始化前 `soft_delete(0,0)` 返回 `InvalidArgument`——SDK 的层锁检查先于越界检查。）

- [ ] **Step 2: 运行确认失败** → `cargo test proofread_state::tests` 编译失败。
- [ ] **Step 3: 实现**

```rust
impl ProofreadDoc {
    pub(crate) fn ensure_initialized(&mut self) -> Result<(), EngineError> {
        // SDK 内幂等：逐页派生翻译层后置 proofread_mode；mode 下新页的 initialized 由 SDK 的 insert_page 负责
        proofread_com::enable_proofread_mode(&self.project)?;
        self.ensure_label_ids();
        Ok(())
    }

    pub(crate) fn soft_delete(&mut self, page: u32, label: u32) -> Result<bool, EngineError> {
        let derived = !proofread_com::is_added(&self.project, page, label)?;
        proofread_com::remove_proofread_label(&self.project, page, label)?;
        if !derived {
            // 物理移除后 label_ids 必须同步收缩，否则 UI 身份错位
            if let Some(ids) = self.label_ids.get_mut(page as usize) {
                if (label as usize) < ids.len() {
                    ids.remove(label as usize);
                }
            }
        }
        Ok(derived)
    }

    pub(crate) fn restore(&mut self, page: u32, label: u32) -> Result<(), EngineError> {
        if proofread_com::is_added(&self.project, page, label)? {
            return Err(EngineError::InvalidArgument {
                message: "restore is only valid for derived proofread labels".into(),
            });
        }
        proofread_com::restore_proofread_label(&self.project, page, label)
    }
}
```

`proofread_com` 追加（全部以 `(&ProjectHandle, page, label)` 索引为参数，不把接口类型带出模块）：`page_name`、`proofread_label_count`、`translation_label_count`、`translation_text`、`proofread_text`、`set_proofread_text`、`set_proofread_position`、`set_proofread_category`、`is_added`、`is_deleted`、`is_confirmed`、`set_confirmed`、`add_proofread_label`、`remove_proofread_label`、`restore_proofread_label`、`enable_proofread_mode`、`origin_index`。越界统一 `OutOfBounds`；被 SDK 拒绝的操作走 `check()`（层锁等 → `InvalidArgument`）。

- [ ] **Step 4: 运行确认通过** → 4 passed。
- [ ] **Step 5: 提交**

```bash
git add engine/src/proofread_state.rs engine/src/proofread_com.rs engine/src/lib.rs
git commit -m "feat(engine): proofread doc wrapping the sdk com project"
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

Expected: 全绿，记下用例数（18 + Task 1/2 新增 7 = 25）。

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
- Modify: `engine/src/proofread_com.rs`（快照与命令所需的读写包装）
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

`proofread_command.rs`：`ProofreadCommand`（SetText/SetPosition/SetCategory/AddLabel/RemoveDerived/RemoveAdded/RestoreDerived/SetConfirmed/BatchConfirmed），每条保存重建所需的旧值，`apply`/`invert` 对称。改校对层文本时同时把 `proofread_confirmed` 置回 `false`（沿用既有引擎约定，SDK 不做），旧值一并入命令。

`ProofreadState`：持 `ProofreadDoc`、`undo_stack`、`redo_stack`、`saved_depth`、`revision`；方法签名与 `StandardState` 对齐（返回 `DocumentEvent`）。

`model.rs`：`LabelLayer` 与 6 个新字段；校对后端的 `LabelSnapshot` 不再复用 `label_to_snapshot`，改由 `proofread_com::label_snapshot(...)` 直接按 §4.3 填充。

`session.rs`：
- `from_any_file` 用 `format::load_auto` 分流两种 `LoadedDocument`。
- `from_proofread_file` 只接受校对 JSON：`load_proofread_file` → 校验（Task 6）→ `ProofreadState`。
- `create_proofread_from_lp_text`：非空 `json_path` 且文件已存在且 `!overwrite` → `AlreadyExists`；随后 `labelplus_sdk::proofread::import_lp_text` → `ProjectHandle` → `enable_proofread_mode`（SDK 一步完成「逐页派生 + 置位」，不要再手动置 mode）→ 若给了路径则落盘。
- 快照：`origin_index` 用 `get_origin_translation_label` 取回 origin，再与该页翻译标签逐一比较（SDK 的接口类型实现 `PartialEq`，比的是底层指针）。
- `remove_category`：先统计两层 + 软删标签的引用（`CategoryInUse`），再调 SDK 的 `remove_category`——两层重映射由 SDK 完成。
- `remove_page`：SDK 没有「带内容插回页面」的接口（`insert_page` 只建空页，且 mode 下翻译层只读），因此删除走整工程快照命令 `ReplaceProject { before_json, after_json, page_index, label_ids }`：删除前后各 `export_json`，撤销 = `load_json(before)` 换掉 `ProofreadDoc.project` 并恢复该页 `label_ids`。`add_page` 用 `insert_page` 即可，撤销 = 再删除。

- [ ] **Step 4: 运行确认通过 + 全量回归** → 25 + 3 = 28 passed。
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
  - `fn validate_proofread_project(&ProjectHandle) -> Result<Vec<String>, EngineError>`（加载期补校验）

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

- `save_to_files`：锁内 `export_proofread_json` 与 `flatten_proofread_lp`（两者都是 COM 导出）→ 先 `write_atomic(json)` → 再 `write_atomic(BOM + lp)` → `mark_saved()`。
- `disk_lp_matches`：读文件 → 去 BOM → `\r\n` 归一化 → 与 `flatten_proofread_lp` 做**字符串比较**（禁止 f64 比较）。
- `validate_proofread_project`：`is_proofread_mode() == true`、分组非空唯一、页名非空唯一、两层 `category_index < categories.len()`、两层坐标有限且 `[0.0, 1.0]`（越界拒绝，见 Global Constraints）。
- `from_proofread_file` / `from_proofread_json` 走该校验；失败返回 `InvalidFormat`。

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

`apply_reconcile`：同一把锁内按 `page_index`/`label_index` 逐条生成 `ProofreadCommand`（`SetText`/`SetPosition`/`AddLabel`/`RemoveDerived`），按顺序应用；整批用 `ProofreadCommand::Batch(Vec<ProofreadCommand>)` 包成**一条**，description = `"Sync External Changes"`，中途失败按逆序 invert 回滚。**不写盘**。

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

- **Spec 覆盖（rev.3）**：§2 文件模型 → Task 1/6；§2.1 不变量 → Task 2（层锁契约测试，实施方是 SDK）、Task 4（分组两层校验）、Task 6（JSON 先写 + BOM）；§2.2 判定与回流 → Task 6（文本比较）/ Task 7（对齐与结构性）；§3.1 判定 → Task 1（load_auto 分流）/ Task 4（from_any_file）；§3.2 覆盖保护 → Task 4（AlreadyExists）；§4.1 门面 → Task 3/4；§4.3 快照 → Task 4；§4.4 Diff+cost → Task 5；§4.5 撤销 → Task 4；§4.6 校验 → Task 6。P1 UI 属 Out of Scope。
- **占位符检查**：Task 7 Step 3 的匹配归类伪代码只给出了对齐骨架，落地时必须按 `diff.rs` 的 `MatchPair` 字段接线；`AMBIGUOUS_COST_THRESHOLD = 0.70` 需在实现时定为常量并加注释说明待校准。
- **类型一致性**：`SessionKind` 在 Task 3 定义、Task 4/8 使用；`MatchPair` 在 Task 5 定义、Task 7 使用；`ProofreadCommand::Batch` 在 Task 7 引入（Task 4 的枚举先不写该变体）；`ProofreadCommand::ReplaceProject` 随 `remove_page` 一起实现（Task 4），因为 SDK 的 `insert_page` 无法在 mode 下重建翻译层。
- **执行修订（2026-12-08）**：校对文档改为经现有 COM ABI 读写（spec §4.2 D1），不再使用 `proofread::format` / `ProofreadProjectData`；Task 1/2/4/6/7 已按此调整。

## 执行交接

1. **Subagent 驱动（推荐）**：每任务一个全新 subagent，任务间两阶段 review；Task 3 必须单独 review（纯重构）。
2. **本会话内联执行**：按 executing-plans 批量推进，检查点设在 Task 3（重构后）、Task 6（保存链路）、Task 8（绑定）。
