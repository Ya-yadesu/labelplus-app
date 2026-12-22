# LabelPlus App 备份策略重构与 MeoJson 清理实施计划

> 日期：2026-12-22  
> 状态：已确认方案，待分阶段实施

## 1. 背景与目标

当前 `labelplus-app` 的备份链路已将核心读写收口至 Rust 引擎（`engine/src/backup.rs`），但仍存在以下结构性问题：

1. **格式冗余**：普通翻译备份底层依赖已无人使用的 `DocumentFormat::MeoJson`，导致引擎与设置项持续维护无实际用户的格式分支。
2. **重复刷盘与配额挤压**：`WorkspaceViewModel` 每 180 秒仅凭 `isDirty` 无条件写入 `.bak`，挂机 1 小时即可用同一份内容刷满 20 份配额，挤掉早期有效历史恢复点。
3. **校对备份双文件冗余**：校对模式每次备份同时写出 `.proofread.json.bak` 与 `.txt.bak`，不仅文件数翻倍、存在孤立 `.txt.bak` 清理盲区，也让用户在目录中面对成对文件难以判断该选哪一份。
4. **恢复交互暴露底层实现**：现有“从备份恢复”直接弹出系统 Finder 文件选择框，将 `.bak`、`.proofread.json.bak`、`.txt.bak` 等底层后缀暴露给用户。

本次重构的目标是将文档与备份格式收敛为纯 LP `.txt` 与 `.proofread.json` 两类，建立“崩溃恢复槽 + 历史恢复点”两层备份机制，并用应用内时间线恢复面板替代原始文件选择框。

## 2. 已确认的核心架构决策

1. **彻底移除 `MeoJson`（读写全删）**
   - 不保留旧版 `.bak` 的 `MeoJson` 兼容解析分支。
   - 普通翻译文档与普通翻译备份统一为纯 **LP `.txt`** 格式；校对工程与校对备份统一为 **`.proofread.json`** 格式。
2. **备份目录维持在工程目录内**
   - 保持 `<源文件目录>/backup/<源文件名>/` 布局，避免系统目录（如 `Application Support`）持续累积文件，方便用户按工程自行管理或删除。
   - 未保存的新建文档（`currentFileURL == nil`）：若已关联图片目录（`imagesDirectoryURL != nil`），崩溃恢复槽暂存于 `<图片目录>/backup/_unsaved/_autosave.bak`，首次 `⌘S` 保存或主动关闭放弃时立即清理 `_unsaved` 目录；未选图片目录的纯空白内存草稿不落盘。
3. **单文件备份与内容自动识别**
   - 翻译模式：仅写 LP 文本派生的 `.bak` 文件。
   - 校对模式：仅写校对工程 JSON 派生的 `.proofread.json.bak` 文件，移除冗余的配套 `.txt.bak`（恢复后由 `⌘S` 自动重建压平 `.txt`）。
   - 恢复加载时按文件内容判断（`is_proofread_json`）：校对 JSON 自动切入校对模式并恢复配套 `.txt` 绑定，LP 文本自动进入翻译模式。
4. **两层备份 + 混合触发与保留策略**
   - **第一层：崩溃恢复槽（`_autosave.bak` / `_autosave.proofread.json.bak`）**
     - 每个桶最多 1 份，原子覆盖写入，不计入历史配额。
     - 触发条件（前提：`isDirty == true` 且 `revision != lastAutosaveRevision`）：停手防抖 5 秒，或连续编辑累计 5 次独立引擎命令。
     - 正常 `⌘S` 保存成功后立即删除当前文档的 `_autosave`；下次打开文档若检测到比主文件新且内容指纹不同的 `_autosave`，优先弹出崩溃恢复提示。
   - **第二层：历史恢复点（`<yy-MM-dd#HH-mm-ss>.bak` / `<yy-MM-dd#HH-mm-ss>.proofread.json.bak`）**
     - 前置门控：按 `revision` 与内容语义指纹去重（完全一致直接跳过）；常规自动触发受 60 秒最小冷却约束。
     - 四类触发源：
       1. 累计 15~20 次独立编辑命令（受 60 秒冷却约束）；
       2. 距上次历史点满 5 分钟且期间有过新改动（受 60 秒冷却约束）；
       3. 高危批量操作前强制快照（全项目批量替换、应用外部 LP 对账，不受 60 秒冷却限制）；
       4. 手动 `⌘S` 保存前快照（距上次历史点满 60 秒且有实质变更）。
     - 保留规则：每桶按修改时间保留最近 `maxRetainedBackups` 份（默认 20，可配置），`_autosave` 不计入配额。
5. **应用内历史备份恢复面板**
   - “从备份恢复”改为弹出应用内 Sheet，按当前打开文档过滤并展示人类可读的时间线（备份时间、类型、是否崩溃草稿、页数/标号数、校对已确认进度），底部保留“手动选择备份文件…”与“在 Finder 中显示”次要入口。

## 3. 分阶段实施路线

### 阶段 1：彻底移除 `MeoJson`（分支：`refactor/remove-meo-json`）

- **Rust 引擎 (`engine/`)**：
  - 从 `model.rs` 移除 `DocumentFormat::MeoJson`（或评估是否简化单格式字段并保留向后兼容的 UniFFI API 形态）。
  - 从 `format.rs`、`session.rs`、`lib.rs` 移除 `load_meo_json`、`export_meo_json`、`from_meo_json` 及对应单元测试。
  - 将 `DocumentSession::write_backup_file` 改为直接写出 LP `.txt` 格式。
  - 清理 `backup.rs` 中针对 `MeoJson` 的格式推断与 `include_category_colors` 分支。
- **macOS 客户端 (`macos/`)**：
  - 移除 `DefaultSaveFormat.meoJson`、设置页中的默认保存格式选择（仅保留 LP 文本）、菜单栏“另存为 MEO JSON”与对应本地化文案。
  - 清理 `WorkspaceViewModel` 及测试中对 `.meoJson` 的引用。
- **验证**：`cargo test --manifest-path engine/Cargo.toml` 与 `swift test --package-path macos` 全绿。

### 阶段 2：引擎与客户端备份策略 v2（分支：`feat/backup-strategy-v2`）

- **Rust 引擎 (`engine/src/backup.rs` & `engine/src/session.rs`)**：
  - 校对备份单文件化：移除 `create_proofread_backup_pair` 中的 `.txt.bak` 写入，收敛为单一 `.proofread.json.bak` 接口；裁剪逻辑兼容顺手清理旧版遗留的孤立 `.txt.bak`（可选或随同时间戳清理）。
  - 新增崩溃恢复槽读写与清理接口：`write_autosave_backup`、`clear_autosave_backup`、`find_newer_different_backup_for_session`（直接接收 `Arc<DocumentSession>`，消除整份 `ProjectSnapshot` 经 FFI 回传的拷贝开销）。
  - 新增内容语义指纹去重接口：写入历史恢复点前与桶内最新历史备份比对指纹，内容相同则跳过写入并返回未变更状态。
  - 新增统一只读列举接口 `list_backups_for_document(file_path)`，返回结构化元数据列表（路径、时间戳、是否崩溃草稿、文档类型、文件大小、页数、标号数、校对已确认数与总数）。
  - 新增基于内容的备份类型检测，供手动恢复任意 `.bak` 文件时自动路由至翻译模式或校对模式。
- **macOS 客户端 (`macos/`)**：
  - 新增 `BackupCoordinator`（或独立服务）承接混合触发状态机：跟踪独立命令计数、5 秒防抖计时器、5 分钟脏时间兜底、60 秒冷却与 `lastAutosaveRevision` / `lastHistoryRevision`。
  - 在 `WorkspaceViewModel` 接入：编辑命令通知、高危批量操作（`replaceAll`、`applyReconcile`）前快照、`⌘S` 保存前快照与保存后清理 `_autosave`、以及 `_unsaved` 草稿生命周期管理。
  - 拆分设置项：将单一 `autoCheckBackup` 拆分为 `autoBackupEnabled`、`maxRetainedBackups`（默认 20）与 `autoCheckBackupOnOpen`（保留旧 UserDefaults 键迁移兼容）。
- **验证**：补充引擎单元测试（去重、孤立文件清理、单文件校对备份、内容自动识别、元数据列举）与 macOS `BackupCoordinator` 状态机单元测试。

### 阶段 3：应用内历史备份恢复面板（分支：`feat/macos-backup-recovery-sheet`）

- 新增 `BackupRecoverySheet` 视图，调用 `list_backups_for_document` 渲染当前文档的备份时间线：
  - 置顶高亮“崩溃恢复草稿”（若存在），其余按时间倒序排列；
  - 每条记录展示相对时间/绝对时间、类型标签（翻译 / 校对）、页数与标号数、校对进度（如 `48/120 已确认`）与文件大小；
  - 支持一键恢复（按内容自动切换翻译/校对模式）、删除单条备份，底部提供“在 Finder 中打开备份目录”与“手动选择其他备份文件…”次要操作。
- 替换 `WorkspaceViewModel+FileIO.swift` 中 `recoverFromBackupPanel()` 的默认入口。
- **验证**：`swift test --package-path macos` 全绿，并手动实测翻译模式、校对模式、跨模式手动挑选 `.bak` 以及异常退出后重启恢复流程。
