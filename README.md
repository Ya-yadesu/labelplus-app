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
- `docs/`：用户使用指南（[`docs/USER_GUIDE.md`](docs/USER_GUIDE.md)）、版本规范（[`docs/VERSIONING.md`](docs/VERSIONING.md)）与历史完成归档（[`docs/DONE.md`](docs/DONE.md)）。
- `scripts/`：开发、版本同步与打包构建脚本（`sync-version.sh`、`build-macos-engine.sh`、`build-macos-app.sh`）。
- `VERSION`：项目唯一版本真源（详见 [`docs/VERSIONING.md`](docs/VERSIONING.md)）。
- `LICENSE` / `THIRD_PARTY_LICENSES.md`：MPL-2.0 开源许可协议与第三方开源组件完整声明。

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

## 版本管理与打包发布（macOS）

项目采用仓库根目录 `VERSION` 作为唯一版本真源，完整规范见 [`docs/VERSIONING.md`](docs/VERSIONING.md)。

### 常规打包与一键 DMG

```bash
./scripts/build-macos-app.sh --release --dmg
```

- 打包脚本会自动读取根目录 `VERSION` 与当前 `git rev-list --count HEAD` 作为构建号，自动校验版本一致性与 **防忘升版 Tag 门禁**，将 `CFBundleShortVersionString` 与 `CFBundleVersion` 动态写入 `dist/LabelPlus.app` 与 `labelplus_engineFFI.framework`，并生成经 `hdiutil verify` 校验的 `dist/LabelPlus-<VERSION>-arm64.dmg`。
- 该过程仅写入打包产物，不会修改仓库中受 Git 跟踪的源码文件。

### 升版与打包注意事项

1. **一键递增版本号**：需要发布新版本时，直接运行：
   ```bash
   ./scripts/sync-version.sh --bump patch   # 2.0.0 -> 2.0.1（亦支持 minor / major / release 或显式版本号）
   ```
   脚本会自动同步 `VERSION`、`engine/Cargo.toml`、`engine/Cargo.lock`、`macos/Sources/LabelPlusApp/Info.plist` 和 `UpdateCheckerService.swift`。
2. **打包前自动一致性校验**：`build-macos-app.sh` 与 `build-macos-engine.sh` 会在构建前自动执行 `./scripts/sync-version.sh --check`；若仅手动修改了某处版本号而未同步，脚本会提前拦截并提示先同步，避免打出客户端与 Rust 引擎版本不一致的包。
3. **升版后首次打包勿加 `--skip-engine`**：`engineVersion()` 在编译期写入 Rust 动态库，升版后的首次打包应保持默认行为（重编引擎），不要传 `--skip-engine`。

### 按需使用的选项与发版细节

- **手动指定构建号**：在 CI 或脱离 `.git` 目录打包时，可通过环境变量覆盖自动递增的 commit 计数：
  ```bash
  LABELPLUS_BUILD_NUMBER=200 ./scripts/build-macos-app.sh --release
  ```
- **GitHub Releases 预发布通道**：发布带 `-beta.x` / `-rc.x` 后缀的测试版（如 `v2.0.0-beta.1`）时，在 GitHub Releases 页面勾选 **"Set as a pre-release"**。应用内更新检测会自动分流：测试版客户端可收到后续测试版及最终正式版更新，正式版客户端仅接收正式版更新。

## 开源协议与致谢

- 本项目基于 **Mozilla Public License Version 2.0 (MPL-2.0)** 开源，详见根目录 [`LICENSE`](LICENSE)。
- 完整的第三方开源依赖清单、版权声明与许可文本详见 [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md)（在 macOS 应用内亦可通过 **LabelPlus → 关于 LabelPlus** 或 **帮助 → 开源许可与致谢** 随时查阅）。
- 本项目的功能设计与工作流致敬 [LabelPlus](https://noodlefighter.com/label_plus/)、[LabelPlusFX](https://github.com/Meodinger/LabelPlusFX) 与 [LabelPlusFX_New](https://github.com/Lost-Swords/LabelPlusFX_New)，并基于 [labelplus-sdk](https://github.com/syriku/labelplus-sdk)（BSD-2-Clause）与 [UniFFI](https://github.com/mozilla/uniffi-rs)（MPL-2.0）构建。
