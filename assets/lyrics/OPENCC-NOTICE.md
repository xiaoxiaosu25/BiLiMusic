# OpenCC 词表来源及修改说明

`s2t.tsv.gz` 和 `t2s.tsv.gz` 来源于 Open Chinese Convert 的 OpenCC 1.4.2，固定提交为 `025f371dc76b598d77384fbdab90c937471844d8`。上游文本字典标注 Apache-2.0。随项目保留[上游许可全文](../../LICENSES/OpenCC-1.4.2.txt)及[作者署名](../../LICENSES/OpenCC-1.4.2-AUTHORS.txt)。[OpenCC 发布记录](https://github.com/BYVoid/OpenCC/releases/tag/ver.1.4.2) · [固定版本的字典目录](https://github.com/BYVoid/OpenCC/tree/025f371dc76b598d77384fbdab90c937471844d8/data/dictionary)

| 应用资源 | 上游输入 |
| --- | --- |
| `s2t.tsv.gz` | `STCharacters.txt` 和 `STPhrases.txt` |
| `t2s.tsv.gz` | `TSCharacters.txt` 和 `TSPhrases.txt` |

BiLiMusic 选择每行的首个候选，重合键采用词组条目。简转繁保留项目既有的「吃」「麵」「裡」歌词字形。词表按键排序，以 UTF-8 TSV 和 gzip 保存。运行范围为上述四份主词表，由项目的 Dart 最长匹配转换器处理。

可从上游[固定版本源码](https://github.com/BYVoid/OpenCC/tree/025f371dc76b598d77384fbdab90c937471844d8)重新生成。准备该源码中的 `LICENSE`、`AUTHORS` 和四个字典文件，将 `$openccSource` 指向源码根目录。脚本输出到一个新目录。

```powershell
python scripts/tools/generate-opencc-tables.py $openccSource ./opencc-output
```
