# LabelPlus App（跨平台新架构）

`labelplus-app` 是 LabelPlus 新一代跨平台仓库，由跨平台 Rust 核心引擎（`labelplus-engine`）与各平台原生客户端组成。目前 **macOS 原生版（v2.0+）** 已正式就绪，下一阶段将推进 **Windows 原生版迁移**（详见 [`TODO.md`](TODO.md)）。

## 核心特性（macOS 2.0+）

- **自由画布与高性能渲染**：原生 AppKit 360° 无轴锁平移、光标锚点缩放、超长条漫 `CATiledLayer` 自动瓦片渲染、`±3` 页滑动窗口异步预加载、自由舞台留白（Overscroll）与经典/沉浸双套自定义标号定位锚点。
- **v2 双层校对工程（`.proofread.json`）与沉浸校对模式**：冻结原翻译基准层 + 可编辑校对层，支持 Unicode 字素簇逐字 Diff、软删虚影无损恢复、外部 LP 对账回流（Reconcile）、自由拖动/镜像翻转悬浮校对卡与长按 `⌥` 预览原图；兼容旧双 `.txt` 一键升级迁移。
- **全链路效率工具**：全项目正则查找替换、格式检查与一键修复、本地 ICU / 繁化姬 / 百度翻译简繁转换、多译文合并向导、成对自动备份与跨文件系统原子写入（全部批量改写均支持单步 `⌘Z` 撤销）。
- **原生 macOS 体验**：简/繁/英三语即时切换、三套画布舞台样式与深色模式护眼压暗、原生全屏自动隐藏标题栏与悬浮工具胶囊、交互式快捷键说明书，以及内置原生 **帮助使用指南（`⌘?`）** 与 **关于 / 开源致谢** 窗口。

> 完整操作说明请见 [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md)（在应用内亦可通过 **帮助 → LabelPlus 使用指南** 离线搜索查阅）。

## 整体架构

```text
macos/（SwiftUI 外壳 + AppKit NSTextView / 标注画布）   [下一阶段：windows/，未来可扩展 linux/]
        ↓  动态框架（通过 UniFFI 生成 labelplus_engineFFI.xcframework）
engine/（Rust crate：labelplus-engine）
  ├── DocumentSession（双后端线程安全文档会话：普通翻译 & v2 校对工程、精确脏标记）
  ├── Command + Undo / Redo 历史栈（拖动/编辑合并、批量改写单步撤销）
  ├── v2 校对 Diff 引擎（Unicode 字素簇逐字对比、单页增量 Diff）
  ├── 核心业务服务（正则查找替换、格式检查、多译文合并、图片自然排序与重映射、备份管理、连字/导出模板）
  └── 格式适配层（单份 UTF-8 BOM LP `.txt`、MEO `.json`、v2 `.proofread.json` 原子读写）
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

### 标准发版流程（防忘升版 + 一键出包）

```bash
# 1. 一键递增版本号并同步到全部 5 个受控文件（支持 patch / minor / major / release 或显式版本号）
./scripts/sync-version.sh --bump patch

# 2. 提交版本变更后，一键重编引擎、构建 Release .app、签名校验并生成 .dmg + SHA-256
./scripts/build-macos-app.sh --release --dmg

# 3. 为本次发布打上对应 Git Tag（后续发版若忘记升版，打包脚本将自动拦截）
git tag -a "v$(./scripts/sync-version.sh --print-version)" -m "Release v$(./scripts/sync-version.sh --print-version)"
```

- 打包脚本会自动读取根目录 `VERSION` 与当前 `git rev-list --count HEAD` 作为构建号，自动校验版本一致性与 **防忘升版 Tag 门禁**，将 `CFBundleShortVersionString` 与 `CFBundleVersion` 动态写入 `dist/LabelPlus.app` 与 `labelplus_engineFFI.framework`，并生成经 `codesign --verify --deep --strict` 与 `hdiutil verify` 双重校验的 `dist/LabelPlus-<VERSION>-arm64.dmg`。
- 打包过程仅写入 `dist/` 产物，不会弄脏仓库中受 Git 跟踪的源码文件。

### 升版与打包注意事项

1. **防忘升版门禁（`--check-release-tag`）**：`build-macos-app.sh --release` 默认自动检查 Git Tag。如果 `v<VERSION>` 已存在且 `HEAD` 产生了新提交，脚本会直接中止并提示先执行 `./scripts/sync-version.sh --bump patch`；若尚未打 Tag 但已有旧版 `dist/LabelPlus.app` 同版本号且 build 更老，也会输出醒目警告。确需重打同一已打标版本时，可显式传入 `--allow-same-version`。
2. **打包前自动一致性校验**：`build-macos-app.sh` 与 `build-macos-engine.sh` 会在构建前自动执行 `./scripts/sync-version.sh --check`，校验 `VERSION`、`engine/Cargo.toml`、`engine/Cargo.lock`、`macos/Sources/LabelPlusApp/Info.plist` 和 `UpdateCheckerService.swift` 完全一致，避免打出客户端与 Rust 引擎版本不匹配的包。
3. **升版后首次打包勿加 `--skip-engine`**：`engineVersion()` 在编译期写入 Rust 动态库，升版后的首次打包应保持默认行为（重编引擎）；若传入 `--skip-engine`，脚本也会校验既有 `labelplus_engineFFI.framework` 的版本与 `VERSION` 一致，不匹配则直接拦截。

### 按需使用的选项与发版细节

- **仅构建 `.app`（不打 DMG）**：去掉 `--dmg` 即可，即 `./scripts/build-macos-app.sh --release`。
- **手动指定构建号**：在 CI 或脱离 `.git` 目录打包时，可通过环境变量覆盖自动递增的 commit 计数：
  ```bash
  LABELPLUS_BUILD_NUMBER=200 ./scripts/build-macos-app.sh --release --dmg
  ```
- **GitHub Releases 预发布通道**：发布带 `-beta.x` / `-rc.x` 后缀的测试版（如 `v2.1.0-beta.1`）时，在 GitHub Releases 页面勾选 **"Set as a pre-release"**。应用内更新检测会自动分流：测试版客户端可收到后续测试版及最终正式版更新，正式版客户端仅接收正式版更新。

## 开源协议与致谢

- 本项目基于 **Mozilla Public License Version 2.0 (MPL-2.0)** 开源，详见根目录 [`LICENSE`](LICENSE)。
- 完整的第三方开源依赖清单、版权声明与许可文本详见 [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md)（在 macOS 应用内亦可通过 **LabelPlus → 关于 LabelPlus** 或 **帮助 → 开源许可与致谢** 随时查阅）。
- 本项目的功能设计与工作流致敬 [LabelPlus](https://noodlefighter.com/label_plus/)、[LabelPlusFX](https://github.com/Meodinger/LabelPlusFX) 与 [LabelPlusFX_New](https://github.com/Lost-Swords/LabelPlusFX_New)，并基于 [labelplus-sdk](https://github.com/syriku/labelplus-sdk)（BSD-2-Clause）与 [UniFFI](https://github.com/mozilla/uniffi-rs)（MPL-2.0）构建。
