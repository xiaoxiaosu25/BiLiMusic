# 开发环境

日常命令从仓库根目录执行，入口为 `node scripts/workspace.mjs`。固定 Dart 包随源码放在 `vendor/`，使用 [pubspec.lock](../pubspec.lock) 固定的依赖版本。

## Windows 工具链

- Node.js 加入 PATH，已验证版本为 24.15.0。
- 使用 [.flutter-version](../.flutter-version) 声明的 Flutter SDK。把 SDK 的 `bin` 加入 PATH，或设置 `FLUTTER_SDK` 为 SDK 根目录。Dart 随 Flutter 提供。
- 安装 PowerShell 7 并把 `pwsh` 加入 PATH。
- 安装 Visual Studio 2022 或对应 Build Tools 的「使用 C++ 的桌面开发」工作负载，包括 MSVC、Windows SDK、CMake 和 Visual C++ Redistributable 组件。
- 将 Rust 工具链加入 PATH，Windows 媒体会话插件构建时使用 Cargo。

## 日常检查

```powershell
node scripts/workspace.mjs doctor
node scripts/workspace.mjs paths
node scripts/workspace.mjs get
node scripts/workspace.mjs analyze
node scripts/workspace.mjs test
```

`test` 先运行 Node 脚本测试，再运行 Flutter 测试。可用 `node scripts/workspace.mjs test test/local_startup_test.dart` 定向复验应用启动。

## 持续集成与专项验收

[CI 工作流](../.github/workflows/ci.yml)在 Windows x64 上按顺序运行 `get`、`analyze`、`test` 和 `build windows`。工作流为推送到 `main`、目标分支为 `main` 的拉取请求及手动触发配置，使用 Node.js 24.15.0 和 `.flutter-version` 声明的 SDK。

Windows 原生界面和在线来源在可交互的桌面单独复验。构建 Release 后可用 `node scripts/workspace.mjs verify windows smoke ui-check --verification-audio-output=null` 检查匿名来源和隔离解码，并按[排查指南](troubleshooting.md)选择设置或歌库专项。涉及账号的流程使用单独资料和测试账号。

Android 在准备好 SDK 和测试设备后用 `node scripts/workspace.mjs verify android stage1 stage2` 运行。默认选择模拟器，实体测试设备通过 `--device=<序列号>` 显式指定。实际扬声器和硬件媒体键在对应设备上确认。

## Windows 调试

```powershell
node scripts/workspace.mjs launch windows
```

[start.cmd](../start.cmd) 使用同一启动入口。保留启动终端时，保存 `lib/` 中的 Dart 文件会触发热重载。应用就绪后再次运行入口会重启由它管理的实例。也可用 `node scripts/workspace.mjs run windows` 使用 Flutter 的交互式调试流程。

见[构建说明](building.md)了解 Release、资料和输出位置。出现 SDK、工具链或构建路径提示时，按[排查指南](troubleshooting.md)检查。
