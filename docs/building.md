# 构建与本地资料

在仓库根目录用项目脚本构建。Windows 开发前先配置[工具链](development.md)。

## Windows x64

```powershell
node scripts/workspace.mjs get
node scripts/workspace.mjs build windows
```

默认构建 Release，可传 `--debug` 或 `--profile`。常规独立检出的 Release 目录为 `build/windows/x64/runner/Release/`。应用运行需要该目录中的 EXE、DLL 和 `data/`，移动构建结果时保留整个目录。该命令生成本机开发产物。可交付运行包的原生库和许可条件见[第三方材料说明](../THIRD_PARTY_NOTICES.md)。

## 其他宿主

- Android 需要 Android SDK 和 JDK。`node scripts/workspace.mjs build android --config-only` 生成 Gradle 配置和 wrapper，Gradle 发行版本由[仓库配置](../android/gradle/wrapper/gradle-wrapper.properties)指定。独立检出中的 wrapper 脚本和 JAR 由 Flutter SDK 补齐。`node scripts/workspace.mjs build android-device` 是 arm64 开发 APK 的构建入口，当前 Release 配置使用调试签名。
- macOS、Linux、iOS 和 iPadOS 保留原生宿主。对应构建需要该平台工具链。当前版本的构建与设备验证范围见[首页的平台矩阵](../README.md#平台验证)。

## 目录与备份

运行 `node scripts/workspace.mjs paths` 查看有效路径。普通独立检出的默认位置如下。

| 用途 | 目录 |
| --- | --- |
| Flutter 构建 | `build/` |
| 制品及验收证据 | `artifacts/` |
| 测试运行资料 | `runtime/tests/` |
| 依赖缓存 | `.cache/bilimusic/` |
| 通过开发脚本启动时的日常资料 | `data/` |

可用本机 `workspace.paths.local.json` 覆盖 `build`、`artifacts`、`testRuntime`、`cache` 或 `instance`。相对路径从仓库根目录解析。构建和日常资料目录必须彼此独立，并分别与测试、制品和缓存目录分开。脚本按链接的实际位置检查目录重叠。切换 `build` 时，已有目录或链接若指向别处，脚本会报告冲突并保留原内容。

直接运行 `bilimusic.exe` 时，资料默认放在系统应用数据目录。可为另一个实例传 `--data-dir=<目录>`。在应用的「设置 → 本地资料」中导出备份。使用替换导入前先查看预览并确认目标歌库。
