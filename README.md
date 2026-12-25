# BiLiMusic

BiLiMusic 是一款基于 Flutter 的独立音乐客户端。你可以搜索 B 站的音乐视频，选择具体分 P，把同一首歌的录音室版、现场版等版本整理进自己的歌库。

![BiLiMusic Windows 榜单、歌库侧栏和播放栏，使用隔离演示数据](docs/screenshots/windows-charts.png)

## 主要功能

- 搜索 B 站歌曲、视频和创作者，按分 P 点播，为歌曲或歌单条目指定播放版本。
- 从榜单与关注投稿发现音乐，保存收藏和歌单。大歌单可按当前筛选和排序连续播放，支持从指定位置开始。
- 查看逐行或逐字歌词，导入与校准 LRC，Windows 上可使用桌面悬浮歌词。
- 歌库保存在本机，可用备份文件迁移收藏、歌单、歌词和可移植设置。B 站账号功能按需登录。

## 下载与运行

当前源码版本为 `0.2.0-rc.2+7`。在 [GitHub Releases](https://github.com/xiaoxiaosu25/BiLiMusic/releases) 查看已发布版本和下载文件。

- Windows x64 下载 `Setup.exe`，双击安装。
- Android arm64 下载 APK 并打开安装。从旧版 Debug 签名包迁移时，先备份歌库，再卸载旧版并安装。
- iPhone 和 iPad 下载 `unsigned.ipa`，安装前需自行签名。这个构建的发布范围为普通 iPhone 和 iPad。

Windows 也可从源码构建。按[开发环境](docs/development.md)准备 Node.js、Flutter 和 Windows 工具链后，在仓库根目录执行以下命令。

```powershell
node scripts/workspace.mjs get
node scripts/workspace.mjs build windows
```

Windows x64 Release 位于 `build/windows/x64/runner/Release/`，启动其中的 `bilimusic.exe`。开发调试可运行 `node scripts/workspace.mjs launch windows` 或双击 [start.cmd](start.cmd)。构建选项、输出路径和资料目录见[构建说明](docs/building.md)。

## 平台验证

| 平台 | 当前证据 |
| --- | --- |
| Windows x64 | 独立目录完成 Release 构建、静态分析和自动测试。首页截图来自隔离的原生客户端。 |
| Android | 已构建 arm64 APK。使用同一签名的 x64 构建在模拟器验证安装、启动、播放、后台控制和重开。 |
| macOS | 保留原生宿主，当前版本构建和实机流程待验证。 |
| Linux | 保留原生宿主，当前版本构建和实机流程待验证。 |
| iOS / iPadOS | 公共构建入口生成供自行签名的 arm64 IPA。设备验证范围见对应 Release。 |

## 使用边界

- 在线播放依赖来源当时允许访问的内容。Windows 历史验收中，匿名直接首播曾返回 HTTP 412，搜索和点播也可能受来源服务限制。
- 作者投稿与关注动态依赖 B 站网页接口。网页请求受限时，该作者的投稿可能无法在应用内刷新，作者页提供 B 站主页入口。
- 普通播放队列最多 500 项。长歌单使用「连续播放整单」，Windows 已用 5,000 首隔离资料验证续接及重开。
- 设备之间通过文件备份迁移歌库。备份不包含 B 站登录凭据和临时播放地址。

更多说明见[排查指南](docs/troubleshooting.md)、[架构说明](docs/architecture.md)、[贡献说明](CONTRIBUTING.md)和[版本记录](CHANGELOG.md)。

## 许可

BiLiMusic 自有代码采用 [MIT 许可证](LICENSE)。依赖、字体、素材与原生运行库的来源和条款见[第三方材料说明](THIRD_PARTY_NOTICES.md)。
