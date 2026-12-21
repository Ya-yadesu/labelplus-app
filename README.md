# LabelPlus App（跨平台新架构）

`labelplus-app` 是 LabelPlus 新版本仓库，包含跨平台 Rust 编辑引擎（`labelplus-engine`）以及各平台原生客户端（当前从 macOS SwiftUI + AppKit 起步，后续可扩展 Windows / Linux 原生前端）。

## 整体架构

```text
macos/（SwiftUI 外壳 + AppKit NSTextView / 标注画布）   [未来扩展：windows/、linux/]
        ↓  动态框架（通过 UniFFI 生成 labelplus_engineFFI.xcframework）
engine/（Rust crate：labelplus-engine）
  ├── DocumentSession（线程安全文档会话、基于保存点的精确脏标记）
  ├── Command + Undo / Redo 历史栈（支持拖动/编辑合并）
  ├── SessionEventListener 变更事件推送
  ├── 分组颜色管理（兼容旧版默认调色板与 Hex 校验）
  └── 格式适配层（带 UTF-8 BOM 的 LP 文本、严格校验的 SDK JSON、Meo JSON 兼容读写）
        ↓  Cargo rlib 依赖（零侵入上游 SDK）
../labelplus-sdk（上游 syriku/labelplus-sdk）
```

## 目录说明

- `engine/`：跨平台 Rust 编辑引擎（`labelplus-engine`），以 `cdylib` / `rlib` 构建，内置 `uniffi-bindgen` 自动生成跨语言绑定。
- `macos/`：macOS 原生客户端与本地 Swift Package（`Packages/LabelPlusEngine/`），通过动态框架接入 Rust 引擎。
- `scripts/`：开发、版本同步与打包构建脚本（`sync-version.sh`、`build-macos-engine.sh`、`build-macos-app.sh`）。
- `VERSION`：项目唯一版本真源（详见 [`docs/VERSIONING.md`](docs/VERSIONING.md)）。

## 快速开始（macOS）

1. 编译 Rust 动态库，并自动生成 UniFFI Swift 绑定与动态 XCFramework：
   ```bash
   ./scripts/build-macos-engine.sh                        # 开发期推荐：本机架构（arm64）debug 增量构建
   ./scripts/build-macos-engine.sh --release --universal  # 发布构建：arm64 + x86_64 通用动态框架
   ```

2. 运行 Rust 引擎单元测试：
   ```bash
   cargo test --manifest-path engine/Cargo.toml
   ```

3. 运行 macOS Swift 集成测试（验证动态框架加载、事件回调、格式读写与撤销/重做）：
   ```bash
   swift test --package-path macos
   ```

4. 启动 macOS 应用：
   - 终端直接运行：
     ```bash
     swift run --package-path macos LabelPlusApp
     ```
   - 或用 Xcode 打开并运行（选择 `LabelPlusApp` scheme 后按 `Cmd + R`）：
     ```bash
     open macos/Package.swift
     ```

## 日常开发说明

- 仅修改 `macos/` 下的 Swift 代码时，直接在 Xcode 或通过 `swift run` 运行即可。
- 修改 `engine/` 下的 Rust 代码后，先执行一次 `./scripts/build-macos-engine.sh` 更新动态框架与 Swift 绑定，再重新运行 App（若 Xcode 缓存未刷新，可执行 `Product → Clean Build Folder`）。
