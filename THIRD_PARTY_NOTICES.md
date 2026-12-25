# 第三方材料说明

适用基线为 BiLiMusic `0.2.0-rc.2+7`、Flutter `3.50.0` 和当前 `pubspec.lock`。下表区分源码中的固定材料、由构建工具解析的依赖，以及随平台运行包装入的原生文件。

## 固定材料与资源

| 材料 | 来源与条款 | 分发处理 |
| --- | --- | --- |
| `studio_music_sources` `0.4.11`、`studio_lyrics` `0.1.3`、`studio_player` `0.1.4` | Studio 自维护的 Dart 包。固定版本、来源及局部导出记录见 [vendor/manifest.json](vendor/manifest.json)。 | 经权利人授权，可随 BiLiMusic 的公开源码及 Windows、Android、iOS/iPadOS 构建产物分发。 |
| `assets/lyrics/{s2t,t2s}.tsv.gz` | 由 OpenCC 1.4.2 的四份 Apache-2.0 文本字典重新导出。数据选择、字形修改和生成命令见 [OpenCC 词表说明](assets/lyrics/OPENCC-NOTICE.md)。[上游版本与许可](https://github.com/BYVoid/OpenCC/blob/ver.1.4.2/LICENSE) | 源码和运行包均保留来源、修改说明、[许可全文](LICENSES/OpenCC-1.4.2.txt)及[作者署名](LICENSES/OpenCC-1.4.2-AUTHORS.txt)。 |
| `BiLiMusicLatin-VF.ttf` | 从 Noto Sans CJK SC `2.004` 提取拉丁字母、数字和标点，保留可变字重并改名为 `BiLiMusic Latin`。字体内部记录 OFL 1.1 和 Adobe 原版权。[上游版本](https://github.com/notofonts/noto-cjk/releases/tag/Sans2.004) | 保留 [OFL 全文及原版权声明](assets/fonts/OFL-NotoSansCJK.txt) 和改名信息。源码与包含该字体的运行包都需带上声明。 |
| Phosphor、Cupertino、Material 图标 | `phosphoricons_flutter 1.1.1` 及其 Phosphor 字体为 MIT。`cupertino_icons 1.0.9` 为 MIT。Flutter 自带 Material 图标使用 Apache-2.0。[Phosphor 许可](https://github.com/phosphor-icons/core/blob/main/LICENSE) · [Cupertino 许可](https://pub.dev/packages/cupertino_icons/versions/1.0.9/license) · [Material 许可](https://github.com/google/material-design-icons/blob/master/LICENSE) | 源码保留依赖版本。运行包保留 Flutter 构建的 `NOTICES.Z` 和相应版权、许可文字。 |
| BiLiMusic 应用图标 | 项目几何素材，有 [SVG 源](assets/app_icon.svg)、[来源记录](assets/app_icon.png.json) 和 Windows 生成脚本 [create-icon.ps1](scripts/tools/create-icon.ps1)。 | 项目图标按项目自身的权利范围交付。宿主最终图标按对应平台产物复核。 |
| `assets/vinyl-black-red.webp`、`assets/welcome-listening-desk.png` | BiLiMusic 项目几何素材，由绘制脚本从颜色、纹理与形状参数生成。生成方式见[内置图源说明](assets/ARTWORK-SOURCES.md)。 | 两份替换图按项目自有素材的权利范围交付。 |
| Android Gradle wrapper | 独立目录实测由 Flutter `3.50.0` 的 SDK 缓存补齐 `gradlew`、`gradlew.bat` 和 wrapper JAR。JAR 自报的引导器版本为 `2.10`，属性文件指定的 Gradle 发行版本为 `9.5.0`。[Gradle Wrapper 说明](https://docs.gradle.org/current/userguide/gradle_wrapper.html) · [9.5.0 发行许可](https://github.com/gradle/gradle/blob/v9.5.0/LICENSE) | 源码保留属性配置，构建时由所用 Flutter SDK 生成其余文件。Gradle 构建工具由开发环境提供。 |

## 取源配置

固定来源包自 `0.4.10` 起（当前固定 `0.4.11`）移除了作者投稿的 App 备用请求及其内置应用凭据。作者投稿与关注动态继续使用原网页接口，受限时显示来源错误。账号 Cookie 由应用的登录流程和系统凭据存储管理。官方开放能力的适用范围见[哔哩哔哩开放平台](https://openhome.bilibili.com/)。

## Dart 依赖和 Windows x64 原生文件

`pubspec.lock` 固定直接及间接依赖。源码交付保留锁文件，由开发工具从上游解析托管依赖。运行包应保留最终 Flutter 构建生成的 `data/flutter_assets/NOTICES.Z`，并额外附随包原生文件尚未在其中覆盖的许可、版权和对应材料。

| 组件 | 实际来源及版本 | 二进制处理 |
| --- | --- | --- |
| Flutter 引擎与字体渲染依赖 | Flutter SDK `3.50.0` 的 `flutter_windows.dll`、`icudtl.dat` 及 SDK 构建的应用资源。Flutter 主许可为 BSD-3-Clause，现有 `NOTICES.Z` 有 ICU、Skia、FreeType 标记。[Flutter 许可](https://github.com/flutter/flutter/blob/master/LICENSE) | 保留最终 SDK 及构建对应的 `NOTICES.Z`，核对引擎和第三方组件条目。 |
| `media_kit` 播放桥 | `media_kit 1.2.6`、`media_kit_libs_audio 1.0.7`、`media_kit_libs_windows_audio 1.0.9`，含 `media_kit_libs_windows_audio_plugin.dll`。包装代码为 MIT。[media_kit 许可](https://github.com/media-kit/media-kit/blob/main/LICENSE) | 保留实际 Dart 包的 MIT 声明与 `NOTICES.Z`。另按下列原生播放器材料核对 `libmpv-2.dll`。 |
| Windows 安装包的 `libmpv-2.dll` 与 FFmpeg | GitHub 安装包的 Windows 播放库使用 mpv 0.36.0 和 FFmpeg 6.1.4 的 LGPL 音频构建。来源、构建和安装目录位置见[发布包的原生播放器源码](docs/native-runtime-sources.md)。 | 安装包附对应源码、补丁、构建配置及许可。普通 Flutter 开发构建由锁定的插件拉取旧版 media-kit 音频库，GitHub 安装包以独立构建的播放库替换。 |
| `sqlite3.dll` | `sqlite3 3.9.1` 的 Dart hook 引入。现有 DLL 通过版本接口报告 SQLite `3.54.1`。Dart 包为 MIT，SQLite 上游核心为公有领域。[Dart 包许可](https://pub.dev/packages/sqlite3/versions/3.9.1/license) · [SQLite 权利声明](https://sqlite.org/copyright.html) | 保留 Dart 包声明和 SQLite 来源说明。最终包核对 hook 所选构建的附带组件。 |
| `dartjni.dll`、安全存储和链接插件 | `jni 1.1.2` 构建 `dartjni.dll`。`flutter_secure_storage_windows 4.2.2` 和 `url_launcher_windows 3.1.6` 拥有各自原生 DLL。锁定的包根均为 BSD-3-Clause 类声明，现有 `NOTICES.Z` 含对应包名。 | 保留最终 `NOTICES.Z` 中的实际包声明及适用原生依赖声明。 |
| `smtc_windows.dll` | `smtc_windows 1.1.0` 的 Cargokit 构建，Rust crate `0.1.3`，桥 `flutter_rust_bridge 2.11.1`。Dart 包及桥各附 MIT。 | Windows 安装目录的 `LICENSES/SMTC-Rust-Notices.txt` 记录锁定的 Windows x64 依赖及相应许可。 |
| 应用本地 Visual C++ 运行库 | Visual Studio 2022 的 `14.44.35211.0` `concrt140`、`msvcp140` 系列和 `vcruntime140` 系列，共八个 DLL。 [Microsoft 分发说明](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files?view=msvc-170) · [VS 2022 REDIST](https://learn.microsoft.com/en-us/visualstudio/releases/2022/redistribution) | 应用本地部署。八个文件与 Visual Studio 2022 Build Tools 的 x64 `Microsoft.VC143.CRT` 分发目录原样一致。 |

## 其他平台的原生依赖

Android 和 iOS/iPadOS 发布包的原生播放器版本、构建脚本、补丁及许可见[发布包的原生播放器源码](docs/native-runtime-sources.md)。macOS 的音频包装包同样锁定 `1.1.4`，引用 [Darwin 音频框架 v0.6.0](https://github.com/media-kit/libmpv-darwin-build/releases/tag/v0.6.0)。Linux 的 `media_kit_libs_linux 1.2.1` 还涉及 [mimalloc v2.1.2](https://github.com/microsoft/mimalloc/blob/v2.1.2/LICENSE) 的安装方式。
