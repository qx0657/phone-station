---
name: phone-mcp
description: 通过手机工位 MCP 操作 Android 普通文件、剪贴板和远程控件，执行 Shizuku 命令、安装 APK，或诊断与配置连接。图库截图整理用 screenshot-cleanup。
---

# 手机工位 MCP

交付用户指定的手机结果和可核实的证据。按本次身份的工具目录、参数和设备状态选路径。版本、工具数量和在线情况以当次为准。没有操作要求时只读取任务所需信息。

## 连接与权限

优先用已连接的 MCP。机型未知时，本地读 `scripts/status.sh`，远程读 `device_status` 或 `station_controls_status` 的 model。仅荣耀 PGT-AN20 / Android 15 已验证。型号不同或未确认时暂停依赖机型的操作，不为核实强连 adb。缺权限时说明具体缺项，继续独立部分，不换主令牌绕过[客户端权限](../../../docs/mcp-clients.md)。

电脑访问 `127.0.0.1:18765/mcp`，手机走 `/v2/link`。在仓库根目录用 `./scripts/mcp.sh status --safe` 只读检查已有网关。仅任务需要启动时用 `./scripts/mcp.sh >/dev/null`。普通 status 会刷新转发和令牌。默认启动、普通 status、snapshot、watch、credentials 的原始输出可能含凭据，不展示或记录。令牌走 stdin 或隐藏字段，不放进命令行。

没有已接入工具且适用本机主身份时，`./scripts/mcp.sh call` 从 stdin 读单个 JSON-RPC 请求，在进程内鉴权。示例先核实协商版本，再按返回目录调用 `tools/call`。

```bash
./scripts/mcp.sh call <<'JSON'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"phone","version":"1"}}}
JSON
./scripts/mcp.sh call <<'JSON'
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
JSON
```

[配对与服务](../../../docs/mcp.md)仅按要求修改。pair/unpair 通过 adb 改两端，desktop/forget-desktop 只改 Mac。停止手机服务需 adb 在线且手机确认，仅远程时在手机上关闭。配置后按请求核对实际连通性。

## 文件和数据

- 在 `device_status` 或 `station_file_access_policy` 核对范围。用 `files_*` 或对应 `station_file_*` 处理手机路径，不用电脑路径，不用 shell 越过 Android/data、Android/obb 和应用私有目录限制。
- 修改已有文件前从本次 stat 或读取获取并传入 `targetVersion`。版本冲突时重新核对差异，不覆盖他人变更。新建不带旧版本。回读内容、大小或摘要验证，`mediaScan` 只说明已提交扫描。
- 可恢复删除用 `trash_put`，保留回执 id。用 `trash_list` 核对，`trash_restore` 遇同名冲突不覆盖。仅明确要求永久删除才用 `files_manage` 的 delete、`station_file_delete` 或带 `confirm: true` 的 `trash_purge`。
- [剪贴板](../../../docs/clipboard.md)状态用 `station_clipboard_state`，仅按要求读取正文或写入。锁屏和敏感内容限制保持不变。`station_clipboard_exchange` 可能写手机。[手机通知](../../../docs/notify.md)状态用 `station_notification_status`，`station_notification_poll` 会接收正文并发送心跳。交换和正文接收都不能用于探测或自动重放。通知白名单和系统授权由用户选择。

## 命令和安装

有编号的操作在提交前预存编号，服务分配的编号收到即保留。断线、超时或回执不明时，用原编号查询 `task_status`、`station_operation_status` 或对应脚本，必要时只读核实实际状态。`missing`、`result_unknown` 不能证明未执行。没有回执的变更也不自动重试。

- [Shell](../../../docs/mcp.md#shizuku-shell) 优先使用运行中的内置特权服务，其次使用已运行且授权的 Shizuku 13+，不代启动 Shizuku、代授权限或回退到应用 UID。可用 `./scripts/shell.sh '<手机命令>'`，查询用 `--job-status <编号>`。直接发后台任务时预存 32 位小写十六进制 jobId。v2 若直接返回退出码和输出就按该结果验收。核对执行身份、退出码、超时、输出完整性及预期效果。
- 仅需要[交互终端](../../../docs/remote-ops.md#远程交互终端)时用 `scripts/terminal.sh`。预存 sessionId，创建一次，每次输入前记录连续序号。应答丢失只读原会话的 nextInputSequence，不重发输入或重建失效会话。按关闭要求或授权验证范围清理。
- [APK 安装](../../../docs/remote-ops.md)保留应用数据，签名冲突不自动卸载。手机已有 APK 用 `app_install`。更新本仓应用时已有 adb 连接走 `scripts/android.sh --adb`，无本地连接用 `scripts/android.sh --remote`，首次安装需本地途径。其他电脑 APK 远程安装用 `scripts/install-apk.sh`，支持单包或完整 base + split。远程脚本缺网关或钥匙串助手时用 `scripts/build-mac-app.sh` 构建，远程操作不主动 connect。
- 远程上传或提交后不改走 adb 重装。用 `scripts/install-apk.sh --status <编号>` 跟进。`verified` 仅证明 APK 一致，`completed: true` 才表示流程完成。自更新分别核对后台、按要求打开的主页和远程恢复。手动打开不能证明自动恢复成功。

## 控件与媒体

只执行明确要求的动作。用状态工具核实可用性和实际结果，断线后不自动重放。完整 adb 和灯光跟随声音限本机，[远程投录屏](../../../docs/history/remote-screen.md)走独立 WSS。

- [远程控件](../../../docs/remote-controls.md)中亮屏需要写系统设置权限，截屏和开灯需内置特权服务或 Shizuku。用控件管理手电筒，远程 shell 无法持灯。安全画面可能黑屏，不绕过 FLAG_SECURE。
- 远程截屏前保存 UUID requestId，后台 jobId 去掉连字符。按原任务的路径、版本和大小读取 PNG，核对大小、SHA-256 和可解码性，保存到 Mac 后仅释放本次临时文件。应答丢失查原任务或 `station_screen_capture_status`，恢复原图，不重拍。
- `camera_sources` 只读。拍照 `camera_snapshot` 需要手机端确认，核对回执和 `Pictures/手机工位` 中目标文件。
- [响铃找手机](../../../docs/notify.md#响铃找手机)用 `device_control` 的 `find_phone` 和 `on`，核实 findPhone 的 available、ringing 和 until。超时只查状态，不改勿扰或改发会话提醒。
