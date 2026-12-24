# BiLiMusic 内置图源

`vinyl-black-red.webp` 和 `welcome-listening-desk.png` 由 [generate-listening-artwork.py](../scripts/tools/generate-listening-artwork.py) 绘制。唱片纹理、唱机轮廓、光影和色彩全部由脚本中的几何与调色参数生成。Pillow 用于生成阶段。两张图按 BiLiMusic 项目素材的权利范围交付。

保留原资源路径，以便继续使用已有的欢迎页配置和播放页布局。唱片为 960×960 的透明 WebP，欢迎页为 1600×900 的 PNG。生成命令使用 Python 3 和 Pillow 12.2.0，输出到一个新目录供检视。

```powershell
python scripts/tools/generate-listening-artwork.py ./artwork-output
```
