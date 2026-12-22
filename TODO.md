# LabelPlus App TODO

> 仅保留活跃待办；已完成的历史功能与重构归档已独立移至 [docs/DONE.md](docs/DONE.md)。

---

## 下一阶段｜Windows 版本迁移

- [ ] **跨平台小边界收口（Windows 迁移前置）**：为 `DocumentSession` 补齐 `find_newer_different*Backup` 免整份 `ProjectSnapshot` 回传接口；将 `safeImageURL` 中的纯路径规整与越界校验规则抽入 Engine，确保 macOS / Windows 行为一致。
- [ ] **Windows 原生客户端架构选型与工程搭建（`windows/`）**：确定技术栈（如 WinUI 3 / WPF / C# 绑定或原生前端）、UniFFI Windows 绑定生成脚本与 DLL 打包流水线，复用根目录单源 `VERSION` 与 `engine/` 跨平台核心。
- [ ] **核心工作流移植（翻译与 v2 校对）**：对齐 macOS 2.0.0 能力——主工作区布局、自由画布（平移/缩放/长条图渲染/自定义定位锚点）、标号列表与双栏校对表、沉浸校对模式、全项目查找替换、多译文合并、外部 LP 对账、成对自动备份与三语本地化。
- [ ] **Windows 打包与发布流水线**：补齐 Windows 版本同步校验、签名/便携版与安装包（MSIX / Inno Setup / NSIS）构建脚本及自动更新通道对接。

---

## 远期专题与架构优化（按需 / 实测驱动）

- [ ] **性能与体积**：Release 实测大图、长条图、多话工程、密集标号、长时间内存与文件增长；按采样结果决定优化对象。
- [ ] **备份策略**：评估 `.bak` 格式、跨工程总占用、重复快照和保留周期。现有实现要求文件路径与脏状态，按源目录保留最近 20 份普通备份或校对备份组；先核实实际清理与孤立文件，再评估替代方案。工程当前状态不能替代历史恢复点。
- [ ] **校对增强（按需）**：跨层分组与删页同步、更新译稿重新挂基、SDK 工程显示名、分组颜色持久化。先收集真实阻塞案例再排期。
- [ ] **编辑/拖拽热路径单页增量快照 patch**：将 `DocumentSession::page_snapshot(page_index)` 扩展支持 `Proofread` 后端并附带轻量元状态，使 `WorkspaceViewModel.perform()` 在打字/60fps 拖拽时仅局部 patch 当前页，将 FFI 流量从 O(全工程) 降至 O(单页)（待 Release 大工程实测采样后按数据落地）。
- [ ] **拆分 `engine/src/session.rs` 标准后端**：将 `StandardBackend` 抽离至独立 `engine/src/standard_state.rs`（与 `proofread_state.rs` 对称），让 `session.rs` 收敛为纯锁控、双后端路由与 UniFFI 门面。
- [ ] **macOS 热点文件拆分**：将 `WorkspaceViewModel+FileIO.swift`（944 行）按普通文档与校对工程拆分。
