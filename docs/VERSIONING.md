# LabelPlus 版本号设计与发布规范

本文档定义 `labelplus-app` 仓库（包含 Rust 引擎 `labelplus-engine` 与 macOS / 未来跨平台客户端）的统一版本号规范、单一真源管理机制与发版流程。

## 1. 版本号规范（SemVer 2.0.0 + Build Number）

### 1.1 对外版本号（`VERSION` / `CFBundleShortVersionString` / Git Tag）

采用标准 [Semantic Versioning 2.0.0](https://semver.org/)：`MAJOR.MINOR.PATCH[-prerelease]`（Git Tag 加 `v` 前缀，例如 `v2.0.0-beta.1`、`v2.0.0`）：

- **历史基线**：将此前阶段性版本视作 `1.0.0` 基线。
- **当前阶段（`2.0.0-beta.1` 起）**：面向 `2.0.0` 的公开测试序列：
  - 测试版递增：`2.0.0-beta.1` → `2.0.0-beta.2` → … → `2.0.0-rc.1`
  - 正式发布：`2.0.0`
- **正式版演进规则**：
  - `MAJOR`：大版本架构换代或工程格式/交互范式的重大演进
  - `MINOR`：向后兼容的新功能里程碑（如沉浸校对模式、跨平台客户端等）
  - `PATCH`：缺陷修复、性能优化与体验打磨

### 1.2 内部构建号（`CFBundleVersion`）

- 采用**单调递增正整数**，默认自动取自 `git rev-list --count HEAD`（每次提交自动递增）。
- 支持通过环境变量 `LABELPLUS_BUILD_NUMBER=<整数>` 或 `--build-number <整数>` 在 CI/特定发版场景下显式覆盖。
- `scripts/build-macos-engine.sh` 与 `scripts/build-macos-app.sh` 会在打包时自动将最新构建号写入 `.framework` 与 `.app` 的 `Info.plist`，不会弄脏工作区。

### 1.3 组件与数据格式解耦

- **App 与 Rust Engine 同版本演进**：单仓内客户端与 `labelplus-engine` 共享同一版本号，便于问题定位与日志对照。
- **数据格式版本独立演进**：`.proofread.json` 的 `schema_version` 与 LP 文件头格式独立管理，不随 App 版本号强绑定，避免日常升级破坏文档兼容性。
- **上游 SDK 解耦**：同级目录的 `labelplus-sdk` 保持自身独立版本。

## 2. 单一真源（Single Source of Truth）

仓库根目录的 [`VERSION`](../VERSION) 为唯一版本真源，通过 [`scripts/sync-version.sh`](../scripts/sync-version.sh) 自动同步到以下位置：

| 目标文件 | 同步字段 |
| --- | --- |
| `VERSION` | 根版本号（例如 `2.0.1`） |
| `engine/Cargo.toml` | `[package].version`（运行时通过 `engineVersion()` 暴露） |
| `engine/Cargo.lock` | `labelplus-engine` 包版本 |
| `macos/Sources/LabelPlusApp/Info.plist` | `CFBundleShortVersionString` 与 `CFBundleVersion` |
| `macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift` | `currentAppVersionString` |
| `labelplus_engineFFI.framework` / `LabelPlus.app` 打包产物 | 构建脚本动态写入 `CFBundleShortVersionString` 与 `CFBundleVersion` |

## 3. 更新检测与预发布通道策略

[`UpdateCheckerService`](../macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift) 完整支持 SemVer 2.0.0 预发布比较（例如 `2.0.0-beta.1 < 2.0.0-beta.2 < 2.0.0-beta.10 < 2.0.0-rc.1 < 2.0.0`）：

- **正式版客户端**（无 `-prerelease` 后缀）：查询 GitHub `/releases/latest`，仅接收正式版更新，不被测试版打扰。
- **测试版客户端**（含 `-beta.x` / `-rc.x` 等后缀）：查询 GitHub `/releases?per_page=100`，自动忽略草稿（`draft: true`），按 SemVer 选出最高版本，可平滑升级到下一个 `beta`/`rc` 以及最终的 `2.0.0` 正式版。

## 4. 日常升版与发版命令

```bash
# 1. 一键递增版本号并同步到全部 5 个受控文件（支持 patch / minor / major / release，或显式指定版本号）
./scripts/sync-version.sh --bump patch

# 2. 校验仓库内所有版本号是否一致，并检查当前 VERSION 对应的 Git Tag 是否已被占用
./scripts/sync-version.sh --check
./scripts/sync-version.sh --check-release-tag

# 3. 打包 Release 版 macOS .app 与 .dmg（自动重编引擎、执行防忘升版门禁、签名并输出 SHA-256）
./scripts/build-macos-app.sh --release --dmg

# 4. 提交并打标签（测试版发布到 GitHub Releases 时勾选 "Set as a pre-release"）
git tag -a v2.0.1 -m "Release v2.0.1"
```

> **防忘升版门禁**：`build-macos-app.sh --release` 会自动执行 `--check-release-tag`。若 `v<VERSION>` 标签已存在且 `HEAD` 已产生新提交，脚本会直接中止并提示运行 `./scripts/sync-version.sh --bump patch`（如确需重打同一版本，可显式传入 `--allow-same-version`）。
