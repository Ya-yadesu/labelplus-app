# LabelPlus App TODO

> 仅保留活跃待办；已完成的历史功能与重构归档已独立移至 [docs/DONE.md](docs/DONE.md)。

---

## 下一阶段｜备份策略重构与格式收口

> 完整设计方案见 [docs/plans/2026-12-22-backup-strategy-plan.md](docs/plans/2026-12-22-backup-strategy-plan.md)。

- [ ] **阶段 1：彻底移除 `MeoJson` 格式支持（`refactor/remove-meo-json`）**：删除引擎与 macOS 端的 `MeoJson` 读写、默认保存格式选项及菜单入口，普通翻译文档与普通备份统一收敛为纯 LP `.txt`。
- [ ] **阶段 2：两层备份与混合触发机制（`feat/backup-strategy-v2`）**：维持工程目录 `backup/<源文件名>/` 布局；校对备份精简为单文件 `.proofread.json.bak`（移除冗余 `.txt.bak`）；落地崩溃恢复槽（`_autosave`，5 秒防抖 / 5 次命令原子覆写，`⌘S` 后清理）与历史恢复点（`revision` + 语义指纹去重、60 秒冷却、15~20 次命令 / 5 分钟脏时间 / 高危操作前 / `⌘S` 前触发）；补齐 `DocumentSession` 直连备份检查接口（免整份 `ProjectSnapshot` 回传）与基于内容的恢复模式自动识别。
- [ ] **阶段 3：应用内历史备份恢复面板（`feat/macos-backup-recovery-sheet`）**：新增引擎只读列举接口与 macOS 历史备份时间线 Sheet（展示时间、类型、页数/标号数、校对进度），替代原始 Finder 选择弹窗，底部保留手动挑选与打开备份目录入口。

---

## 暂缓方向｜Windows 版本迁移

- [ ] **跨平台小边界收口（Windows 迁移前置）**：将 `safeImageURL` 中的纯路径规整与越界校验规则抽入 Engine，确保 macOS / Windows 行为一致。
- [ ] **Windows 原生客户端架构选型与工程搭建（`windows/`）**：确定技术栈（如 WinUI 3 / WPF / C# 绑定或原生前端）、UniFFI Windows 绑定生成脚本与 DLL 打包流水线，复用根目录单源 `VERSION` 与 `engine/` 跨平台核心。
- [ ] **核心工作流移植（翻译与 v2 校对）**：对齐 macOS 2.0.0 能力（主工作区布局、自由画布、标号列表与双栏校对表、沉浸校对模式、全项目查找替换、多译文合并、外部 LP 对账、新版备份策略与三语本地化）。
- [ ] **Windows 打包与发布流水线**：补齐 Windows 版本同步校验、签名/便携版与安装包（MSIX / Inno Setup / NSIS）构建脚本及自动更新通道对接。

---

## 远期专题与架构优化（按需 / 实测驱动）

- [ ] **性能与体积**：Release 实测大图、长条图、多话工程、密集标号、长时间内存与文件增长；按采样结果决定优化对象。
- [ ] **校对增强（按需）**：跨层分组与删页同步、更新译稿重新挂基、SDK 工程显示名、分组颜色持久化。先收集真实阻塞案例再排期。
- [ ] **编辑/拖拽热路径单页增量快照 patch**：将 `DocumentSession::page_snapshot(page_index)` 扩展支持 `Proofread` 后端并附带轻量元状态，使 `WorkspaceViewModel.perform()` 在打字/60fps 拖拽时仅局部 patch 当前页，将 FFI 流量从 O(全工程) 降至 O(单页)（待 Release 大工程实测采样后按数据落地）。
- [ ] **拆分 `engine/src/session.rs` 标准后端**：将 `StandardBackend` 抽离至独立 `engine/src/standard_state.rs`（与 `proofread_state.rs` 对称），让 `session.rs` 收敛为纯锁控、双后端路由与 UniFFI 门面。
- [ ] **macOS 热点文件拆分**：将 `WorkspaceViewModel+FileIO.swift`（944 行）按普通文档与校对工程拆分。
