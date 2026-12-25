# 发布包的原生播放器源码

适用于 BiLiMusic `0.2.0-rc.2+7`。安装包使用 mpv 与 FFmpeg 播放音频。播放器组件的许可见 [LGPL v3](../LICENSES/LGPLv3.txt)、[GPL v3 全文](../LICENSES/GPLv3.txt)和下列上游声明。BiLiMusic 自有源码采用 [MIT](../LICENSE)。

## Windows x64

- GitHub 的 Windows 安装包使用独立编译的 `libmpv-2.dll`。[Windows 音频运行库工作流](../.github/workflows/build-windows-libmpv.yml)使用 [构建脚本](../scripts/build/windows-libmpv.sh)，基于 [mpv 0.36.0](https://github.com/mpv-player/mpv/tree/v0.36.0)、[FFmpeg 6.1.4](https://ffmpeg.org/releases/ffmpeg-6.1.4.tar.xz)、[libass 0.17.4](https://github.com/libass/libass/tree/0.17.4)、[FreeType 2.13.3](https://github.com/freetype/freetype/tree/VER-2-13-3)、[FriBidi 1.0.16](https://github.com/fribidi/fribidi/tree/v1.0.16)和 [HarfBuzz 10.4.0](https://github.com/harfbuzz/harfbuzz/tree/10.4.0)。
- 安装目录中的 `LICENSES/libmpv/` 随附相应源码归档、构建脚本、交叉编译配置和许可。程序退出后，可以替换应用目录中 ABI 兼容的 `libmpv-2.dll`。SMTC 的 Rust 依赖许可见安装目录中的 `LICENSES/SMTC-Rust-Notices.txt`。

## Android arm64

- APK 中的 `lib/arm64-v8a/libmpv.so` 来自 [media-kit Android 音频构建 v1.1.8](https://github.com/media-kit/libmpv-android-audio-build/releases/tag/v1.1.8)的 `default-arm64-v8a.jar`。
- [该版本的完整构建脚本与补丁](https://github.com/media-kit/libmpv-android-audio-build/tree/87744be8b337c50ed54961249b7a97c5e8cc37c9/buildscripts)与[版本清单](https://github.com/media-kit/libmpv-android-audio-build/blob/v1.1.8/buildscripts/include/depinfo.sh)固定了 [mpv 0.35.1](https://github.com/mpv-player/mpv/tree/v0.35.1)、[FFmpeg 6.0](https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz)、[Mbed TLS 3.6.1](https://github.com/Mbed-TLS/mbedtls/tree/v3.6.1)和 [libxml2 2.10.3](https://gitlab.gnome.org/GNOME/libxml2/-/tree/v2.10.3)。

## iPhone 和 iPad arm64

- IPA 中的 `Mpv.framework`、FFmpeg 及 Mbed TLS 框架来自 [media-kit Darwin 音频构建 v0.6.0](https://github.com/media-kit/libmpv-darwin-build/releases/tag/v0.6.0)的 `ios-universal-audio-default` 归档。
- [该版本的构建脚本与补丁](https://github.com/media-kit/libmpv-darwin-build/tree/4286f5557bdccc0747030e3c376ce5cd160a96a0)和[下载清单](https://github.com/media-kit/libmpv-darwin-build/blob/v0.6.0/downloads.lock)提供 [mpv 0.36.0](https://github.com/mpv-player/mpv/tree/v0.36.0)、[FFmpeg 6.0](https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz)、[Mbed TLS 3.4.1](https://github.com/Mbed-TLS/mbedtls/tree/v3.4.1)及其他构建输入的固定源码。选择 `audio`、`default` 构建变体。
