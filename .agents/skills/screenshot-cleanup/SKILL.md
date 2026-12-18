---
name: screenshot-cleanup
description: 按信息价值整理已连接 Android 手机上的图库截图，找出重复项，或按用户指定类别或名单删除。当前画面截屏用 screenshot.sh 或 phone-mcp。
---

# 图库截图清理

默认交付按类别统计的候选数量、体积和保留依据，按需给出路径或重复图对应关系。使用[判断标准](../../../docs/screenshot-cleanup.md)和本次扫描数据。先核实是已验证的目标手机。以下命令在仓库根目录执行，均不删除截图。

```bash
python3 .agents/skills/screenshot-cleanup/scripts/cleanup.py
python3 .agents/skills/screenshot-cleanup/scripts/cleanup.py list 游戏
python3 .agents/skills/screenshot-cleanup/scripts/cleanup.py dupes
```

分类用 `list <类别>`，去重用 `dupes`。脚本在手机计算指纹，只取候选原图到电脑临时目录复核并清理。每张重复图须直接匹配最终保留图，不沿相似链合并。没有界面名或解码失败的图片不进重复删除名单。新界面跨日期抽样并说明判断，用户确认后才调整 `CLASSES` 和文档。

## 用户点名删除时

删除不进回收站。用户明确要求删除指定类别或名单后，先报告本批数量和体积。在授权范围内只处理 `list` 输出或 `dupes` 标为可删的 .jpg、.jpeg，排除保留图、目录和录屏。禁用通配符、目录删除和 `adb shell rm`。

按 [phone-mcp](../phone-mcp/SKILL.md) 核对当前身份、文件权限和目标。逐项对照原名单，将手机绝对路径和本次 stat 返回的 `targetVersion` 一并提交。根据工具目录用 `station_file_access_policy`、`station_file_stat`、`station_file_delete`，或支持同等版本校验的 `device_status`、`files_stat`、`files_manage` 的 delete。无法核实、版本已变或不能传版本时跳过。应答不明时只读核查，不重删。复查目标路径及保留图，分别报告已删、跳过和未确认项。
