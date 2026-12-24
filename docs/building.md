# 构建与本地资料

在仓库根目录用项目脚本构建。Windows 开发前先配置[工具链](development.md)。

## Windows x64

```powershell
node scripts/workspace.mjs get
node scripts/workspace.mjs build windows
```

默认构建 Release，可传 `--debug` 或 `--profile`。常规独立检出的 Release 目录为 `build/windows/x64/runner/Release/`。应用运行需要该目录中的 EXE、DLL 和 `data/`，移动构建结果时保留整个目录。该命令生成本机开发产物。可交付运行包的原生库和许可条件见[第三方材料说明](../THIRD_PARTY_NOTICES.md)。

## 其他宿主

- Android 需要 Android SDK 和 JDK。`node scripts/workspace.mjs build android --config-only` 生成 Gradle 配置和 wrapper，Gradle 发行版本由[仓库配置](../android/gradle/wrapper/gradle-wrapper.properties)指定。独立检出中的 wrapper 脚本和 JAR 由 Flutter SDK 补齐。`node scripts/workspace.mjs build android-device` 是 arm64 发布 APK 的构建入口。
- Android 发布构建必须提供受保护的正式签名配置：在 `android/key.properties`（已被 Git 忽略，不要提交）或通过环境变量 `BILIMUSIC_ANDROID_KEY_PROPERTIES` 指向的仓库外文件中提供 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`。`storeFile` 的相对路径按属性文件所在目录解析。缺少属性文件、字段或密钥库时，Release 构建会明确失败，不会回退到调试签名；密钥和密码不会写入日志、仓库或制品。`verification` 变体使用独立的 `.verification` 包名并保留调试签名，仅用于隔离设备验收，不属于发布制品。
- macOS、Linux、iOS 和 iPadOS 保留原生宿主。对应构建需要该平台工具链。当前版本的构建与设备验证范围见[首页的平台矩阵](../README.md#平台验证)。

## iOS / iPadOS

- 构建、签名和导出需要 macOS 与 Xcode；真机安装和签名分发还需要 Apple 开发者团队、签名证书、描述文件，包含 CarPlay 时描述文件需具备 `com.apple.developer.carplay-audio` 权限（需 Apple 审批）。
- 在仓库根目录运行 `node scripts/workspace.mjs build ios-ipa --unsigned` 生成未签名验证包，仅用于本地构建验证，不作为发布制品。按选定渠道使用 `--signed`（默认导出）或 `--ad-hoc`；通过仓库外受保护的 xcconfig 环境变量 `XCODE_XCCONFIG_FILE` 提供签名设置（如 `DEVELOPMENT_TEAM`、`CODE_SIGN_STYLE`、`PROVISIONING_PROFILE_SPECIFIER`），不要把密钥、描述文件或私有配置提交到仓库。缺少签名配置时，签名导出会在调用 Flutter 前明确失败，不回退未签名包。
- 当前 Bundle ID 为 `app.bilimusic.bilimusic`，版本号与构建号取自 `pubspec.yaml` 的 `FLUTTER_BUILD_NAME`/`FLUTTER_BUILD_NUMBER`，最低 iOS 15.0，设备族为 iPhone 与 iPad（`TARGETED_DEVICE_FAMILY = 1,2`）。`Runner.entitlements` 包含 CarPlay 音频 entitlement，`--no-carplay` 切换为 `Runner-NoCarPlay.entitlements`。默认产物位于 `artifacts/ios-ipa/`，文件名包含版本、架构、配置、是否 unsigned/nocarplay 与时间戳。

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
