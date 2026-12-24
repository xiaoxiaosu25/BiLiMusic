# 常见问题

| 现象 | 排查方法 |
| --- | --- |
| 找不到 Flutter 或 `pwsh` | 用 `.flutter-version` 指定的 SDK，检查 `FLUTTER_SDK` 或 PATH。Windows 同时需要 PATH 中的 PowerShell 7。运行 `node scripts/workspace.mjs doctor` 检查工具链。 |
| Windows 构建缺少 CMake、SDK 或运行库 | 在 Visual Studio Installer 核对「使用 C++ 的桌面开发」工作负载、Windows SDK 和 Visual C++ Redistributable 组件。Rust 媒体会话插件还需要 Cargo。 |
| 脚本提示 `build/` 指向别处 | 运行 `node scripts/workspace.mjs paths` 查看配置目标，核对现有 `build/` 是目录还是链接。先确认并保存需要保留的输出，再处理冲突或恢复原配置。 |
| 歌库为空或打开了不同资料 | 检查启动方式与资料目录。开发脚本使用 `paths` 输出的 `instance`，直接运行 EXE 默认使用系统应用数据目录。 |
| B 站匿名首播失败或返回 HTTP 412 | 记录发生在搜索、视频信息、取源还是解码。来源服务可能临时限制请求。提交问题时保留步骤、平台和错误码，去除账号信息、Cookie 与临时音频地址。 |
| 播放专项验收提示缺少 FFmpeg | 把 `ffmpeg.exe` 加入 PATH，或用 `BILIMUSIC_VERIFICATION_FFMPEG` 指定可执行文件。基础构建和自动测试无需 FFmpeg。 |

默认 Windows 原生验收包含界面和来源检查。只需复验隔离设置或歌库流程时，可在建好 Release 后选定命令。

```powershell
node scripts/workspace.mjs settings-check windows --verification-audio-output=null
node scripts/workspace.mjs library-check windows --verification-audio-output=null
```

`null` 输出用于隔离解码检查。实际扬声器、耳机和硬件媒体键需在设备上另验。输出位置见[构建说明](building.md#目录与备份)。
