# 自动选歌回放

从仓库根目录执行 `node scripts/workspace.mjs test test/song_match_evaluation_test.dart`。默认离线读取 [固定候选页](song_match.jsonl)，不连接来源，不播放。需要逐题结果时，在 PowerShell 中指定本次证据文件。

```powershell
$art = (node scripts/workspace.mjs paths | ConvertFrom-Json).artifacts
$out = Join-Path $art ("optimization/06-" + (Get-Date -Format yyyyMMdd-HHmmss-fff))
New-Item -ItemType Directory -Path $out | Out-Null
$env:BILIMUSIC_MATCH_OUTPUT = Join-Path $out 'ranked.json'
try {
  node scripts/workspace.mjs test test/song_match_evaluation_test.dart
} finally {
  Remove-Item Env:BILIMUSIC_MATCH_OUTPUT
}
```

## 如何补标

每行一题。保留来源页的原始顺序和同一视频的不同分 P。现有 001–100 为规则构造，101–104 为待确认的模拟页。全部 BV、cid 和候选组合都是测试占位信息，不对应人工听过的录音。请为新样本分配新 ID，避免重写旧版的分母。不得录入账号资料、用户搜索历史、音频地址或原始响应。

| 字段 | 填写约定 |
|---|---|
| id、group | 唯一编号与场景。相同候选页上的不同目标各自编号 |
| label | constructed 表示规则构造，pending 表示待确认，human 仅用于人工独立核对过目标和候选的题 |
| title、artists、seconds | 目标歌名、歌手数组和可选的正整数秒数。明确版本写进歌名 |
| items | 候选数组，按原次序记录脱敏 bv、cid、title、board（新分区号）、可选 artists 和 seconds |
| accepted | 所有可接受的 `bv/cid` 数组。已核对无解时留空，待确认的空值不参与统计 |
| allowSkip | 是否允许放弃。无可靠版本通常填 true。有可靠答案时也可标记允许放弃，但仍计入放弃总数 |

人工核对时先确定目标作品、歌手与允许的版本，再逐项核对录音与分 P，完成后才看算法排名。仅看标题无法确认时保留 pending。补标前后应分别保存原始结果，同批前后对照必须使用相同题目、候选、标注和搜索配置。

## 读数

- 每种 label 分栏。只有 constructed 和 human 进入评分。visibleTop3 是手动页按默认筛选后、保留上游次序的前三命中数，top3 是严格自动排序前三命中数。两者分母均为 answerable。
- correct 与 wrong 以实际自动选择的首项是否属于 accepted 判定。误选率为 wrong 除以 correct 与 wrong 之和。skipped 除以 n 为放弃率，unwantedSkip 单列不允许放弃的空选。noneWrong 除以 n 减 answerable 为无解误选率。空分母不计算百分比。
- 改前程序使用 0.4.8 的 automaticMatchReasons 保序筛选并取首条，新程序调用产品的 AutomaticSelection。运行快照的断言见[测试](../song_match_evaluation_test.dart)。
- 仅测给定候选的筛选与排序。来源是否召回、用户等待、实际解码和真人听感需用各自的证据判断。
