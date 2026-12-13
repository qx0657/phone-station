---
name: phone-mcp
description: 通过手机工位 MCP 操作 Android 普通文件、剪贴板、远程截屏与控件，执行 Shizuku shell，安装 APK 或更新手机工位，以及配置本地/远程连接。用于这些手机侧操作；图库截图归类去重用 screenshot-cleanup，本机 adb 截屏用 scripts/screenshot.sh。
---

# 手机工位 MCP

组件与源码归属见 `docs/architecture.md`，故障恢复见 `docs/troubleshooting.md`，版本与部署状态见 `docs/releases.md`。中继源码统一在 `server/relay/`；Mac 20 先握手取得持久会话编号，远程未知结果仍不重放。

工具名和参数以当次 `tools/list` 为准。正在服务的网关是 `/Applications/手机工位.app` 里的 `phone-relay-gateway`，与这次构建的 `build/.phone-station/phone-relay-gateway` 是同一份。主令牌看到 18 个没有 `station_` 前缀的名称，`resultType` 为 complete，`ttlMs` 为 300000，`cacheScope` 为 private。带 `station_` 的调用仍由网关转发，已安装的菜单栏继续用这些名字。独立客户端令牌只看到自己权限里的名称。手机版本名是 73。路径和范围看 `device_status`。当前机制见 `docs/mcp.md`，限定日期与版本的连通验证见 `docs/history/mcp.md`。

## 连接

在仓库根目录操作。已运行时用 `./scripts/mcp.sh status --safe` 查看状态，它不输出令牌、不刷新 adb。当前任务需要启动 MCP 时运行 `./scripts/mcp.sh >/dev/null`，避免默认输出的授权头进入聊天记录。adb 不在线时，已配对且在线的远程通道仍可用。手机界面上的 `http://127.0.0.1:8765/mcp` 只在手机上监听。

有已连接的 MCP 工具时直接使用。否则用 `./scripts/mcp.sh call` 从标准输入提交一个带 `id` 的 JSON-RPC 请求；它在进程内部读取令牌、添加请求头，走已有统一网关，不启动服务，也不自动重做请求。先 `initialize`，核对返回的协议版本，再 `tools/list`、`tools/call`。

```bash
./scripts/mcp.sh call <<'JSON'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"phone","version":"1"}}}
JSON
./scripts/mcp.sh call <<'JSON'
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
JSON
```

Mac 19 起，可为独立 MCP 客户端签发 `status`、`files.read`、`files.write`、`shell` 权限令牌，管理入口为 `mcp.sh clients`，范围见 `docs/mcp-clients.md`。只有用户要求管理接入时才创建或撤销令牌；权限不足时说明缺少的权限，不自动改用主令牌。`mcp.sh call` 是本机主身份入口，不能用它验证受限客户端权限。

旧网关没有 `call` 时先按下文构建网关。`status`、`snapshot`、`watch`、`credentials` 的原始输出可能含令牌，不直接展示；也不要将令牌展开进 `curl -H` 等命令参数。传输、鉴权与手动接入说明见 `docs/mcp.md`。

`./scripts/mcp.sh stop` 需要 adb 在线，关闭手机 MCP 与远程通道、移除转发并保留配对。没有这次使用或验证 MCP 的要求时，不要为了看看环境而启动它。

## 调用

当前网关先看 `device_status` 里的文件权限。没有明确要求时，只用读取类工具。打开文件、保持亮屏、发提醒、写剪贴板和改文件都要有明确要求。当次 `tools/list` 把某个工具标成破坏性时，以那个为准。

`places` 是截图、相机、下载、文档、电影、录音。`handoff` 的 inbox 和 outbox 在 `Download/手机工位/` 下，不会自动创建。要交接文件时用这两个目录，隔一会儿列一次。

已有文件的写入要带上一次读到的 `targetVersion`。新建文件不带。`files_manage` 的 delete 仍是永久删除，不进回收站。可恢复的删除用 `trash_put`，它把文件或目录移到共享存储根下的 `.phonestation-trash`，结果里的 `id` 是回收项回执。`trash_list` 只读列出，超过 30 天的项标 `expired` 但不删除。`trash_restore` 在目标路径已存在时拒绝。`trash_purge` 必须带 `confirm: true`。这四项不需要 Shizuku，标准模式和增强模式都能用共享存储。回收目录计入存储，文件列表里不出现浏览入口。没有批量删除。写入、删除、移动、复制和移入回收站的结果里 `mediaScan` 为 true 时，媒体库扫描已经提交。`storage_scan` 只读给出存储分布和建议，不浏览 `Android/data` 或 `Android/obb` 里的文件。`storage_clean` 只清缓存：先 `preview` 看将要清理的应用，`execute` 要 `confirm: true` 且 `packages` 来自这次预览，回执用 `status` 按 `id` 查询。标准模式只清本应用缓存。增强模式才经 Shizuku 清其他应用缓存，不读内容。缓存清理不能撤销。没有一键全清。`media_albums`、`media_items`、`media_thumbnail` 只读，不进入 `Android` 目录和回收站；缩略图由手机生成，解不了时 `decoded` 为 false。`media_delete` 把一张照片或一个视频移入回收站并返回编号，不永久删除。文字识别不能当删除依据。`apps_list` 只读，用量拿不到就留空。`apps_open` 打开应用，不需要 Shizuku。`apps_uninstall`、`apps_set_enabled`、`apps_force_stop` 和 `apps_clear` 要 `confirm: true`。标准模式卸载只打开系统确认。冻结、强行停止和清除数据只在增强模式执行。系统应用不能整包卸载，有更新才可卸载更新。关键包直接拒绝。拖入 APK 仍用现有传送和 `app_install`。`activity_list` 只读列出回执，带来源，不返回剪贴板正文或通知正文；带 `id` 时只查询，不重新执行。`camera_sources` 只读。`camera_snapshot` 在手机确认前会拒绝；目标目录是 `Pictures/手机工位`。增强模式的 scrcpy 摄像头源未验证，不要把它当可用。没有系统虚拟摄像头。这三项也还没有在 PGT-AN20 上执行。

普通文件工具不开放 `Android/data`、`Android/obb` 和 `/data/user/0/<其他包>`。应用自己的外部目录返回「这条路径不开放」。别的应用的 `Android/data/<包名>` 可能返回「没有这个文件」，shell 仍能列出时，目录还在，只是这个应用看不到。

## 剪贴板

读取手机当前文字用 `station_clipboard_get`；后台读取需要已经运行并授权的 Shizuku。它不返回标记为敏感的文字，锁屏时返回 `kind: locked`。`station_clipboard_state` 只读设置与内存预览。写入仍用 `station_clipboard_set`，需要用户明确要求。

用户要两端自动同步时，Mac 菜单栏与手机首页都有「共享剪贴板」页。新安装默认开启，开启共享时自动双向同步；另有默认关闭的「同步 Mac 图片到相册」，仅将新复制的 Mac 图片保存到手机相册并更新媒体库，不覆盖手机剪贴板。图片被跳过不显示暂停；旧版暂停状态可用「恢复自动同步」。界面不显示正文。MCP 可显式配置 automatic，仅开启 shared 时默认同时启用 automatic；首次连接、长时间断线和服务重启只建立基线，后续复制才同步。短暂切换先用 `station_clipboard_state` 的 `refresh: true` 只读核对版本，再恢复符合条件的新复制；结果未知的旧交换不重放。`station_clipboard_configure` 改设置，`station_clipboard_exchange` 是客户端交换并可能写手机的工具，不把它当只读探测，也不自动重放。文字最多 100000 个 UTF-16 单元；敏感或非文字内容不作为自动覆盖的目标。长说明在 `docs/clipboard.md`。

## 手机通知

手机所选应用通知同步到 Mac，入口是手机「首页 → 通知 → 手机通知 → Mac」和 Mac 首页「手机通知」。`station_notification_status` 只读状态和已选数量，不返回内容；配置工具仅改同步开关，应用白名单只能在手机上选，系统通知使用权与 Mac 显示权限由用户手动授予。`station_notification_poll` 是 Mac 专用的正文接收与心跳，非只读，不作为探测、不自动重放。默认关闭、默认不选应用，不自动授权或替用户勾选。细节见 `docs/notify.md`。

## Shell

用户明确要求 shell 或需要系统权限的操作时，优先 `./scripts/shell.sh '<手机命令>'`。脚本核实 Shizuku 与机型，协商 `station_shell_start` 后台任务，旧版才回退 `station_shell_exec`。直接调用 MCP 时先查 `station_shell_status`，生成并记录 32 位小写十六进制 `jobId` 后提交 `station_shell_start`，用 `station_operation_status` 查询。状态不可用时按 `reason` 处理；应用已经获准时沿用，没有启动要求时不擅自启动 Shizuku。

`command` 是手机上的 `/system/bin/sh -c` 命令；工作目录是 `/`。`timeoutMs` 默认 10000、最多 60000，输出默认最多 32768 字节、上限 65536。后台任务回执不代表任意后台子进程能长期存活，也不提供交互终端。只有任务 `completed` 后才检查 `result` 中的 `exitCode`、`timedOut`、`outputTruncated`、`outputIncomplete` 和 `identity`；shell UID 为 2000，root UID 为 0。只执行用户要求的动作，不能用 shell 绕过普通文件工具的范围去主动探索私有数据。

提交应答丢失、超时或重连后，只用原 `jobId` 查询（`shell.sh --job-status <编号>` 或 `station_operation_status`），不重新提交。`missing`、`result_unknown` 都不表示肯定没有执行，先核实实际结果。普通文件仍使用 `station_file_*`；通过 adb 启动的 Shizuku 也没有其他应用 `/data/user/0` 的访问权。详细边界见 `docs/mcp.md` 的「Shizuku shell」。

## 远程交互终端

用户要求交互终端时使用 `scripts/terminal.sh` 或手机 61 起的 `station_terminal_*`，具体协议与期限见 `docs/remote-ops.md` 的「远程交互终端」。先读取机型与 Shizuku 状态；创建前保存唯一 sessionId，open 只提交一次，read 查询原会话。input 发送前记录连续序号，应答丢失后只读查询 nextInputSequence，不重发；手机应用或 Shizuku 重启后不重新创建原会话。普通文件仍走文件工具。close 只在用户要求关闭或已授权验证结束时清理原会话；不能为了只读检查创建终端。无需持续会话的单次命令继续使用有编号的 station_shell_start。

## 远程安装与 AI 更新

仓库内的远程入口需要先构建 Mac 网关与钥匙串助手；找不到网关时运行 `./scripts/build-mac-app.sh`，这一步不安装到手机。已安装 App 的随包入口不需要重新构建。

用户要求安装/升级 APK 或修改需求后更新手机应用时：adb 已经连着手机就用 `./scripts/android.sh` 或 `./scripts/android.sh --adb`，走原来的本地安装。没有本地连接时才用 `./scripts/install-apk.sh <电脑上的APK>`，更新本仓库的手机工位用 `./scripts/android.sh --remote`。远程路径先构建，再经已配对的中继上传、校验、安装和核对结果。远程上传或提交开始后失败，不改走 adb 再装一次。普通命令可用 `./scripts/shell.sh '<手机shell命令>'`，不带 `adb shell` 前缀。

安装入口支持一个 APK 或完整 base + split 集合，保留数据升级，不自动卸载解决签名冲突。记录输出的安装任务编号。更新手机工位自身会短暂断线，助手会启动后台服务并默认打开主页；只恢复后台用 `install-apk.sh --no-open <APK>`。`verified` 只代表 APK 内容一致，`completed: true` 才能报告整个升级与自动恢复完成。启动失败或未确认时，即使安装成功也要单独说明，不因后来手动打开就声称自动恢复通过。脚本仅通过原任务查询等待重连；结果未知时先 `./scripts/install-apk.sh --status <任务编号>`，不得重复安装。远程不可用时 `--remote` 会停止；没有既有远程入口的首次安装才使用原 adb 流程。长说明在 `docs/remote-ops.md`。

电脑上的路径不能当成手机路径。

## 远程控件

用户要求远程截屏、保持亮屏或手电筒时，先只读调用 `station_controls_status`，核实 PGT-AN20、各项可用状态及原因。保持亮屏复用 `station_stay_awake`；截图和手电筒需要已经启动并授权的 Shizuku，不自动申请权限或启动它。

- 截屏：生成并记录 UUID `requestId`，去掉连字符作为 `jobId`，用 `station_screen_capture_start` 提交、`station_operation_status` 查询。任务完成后按结果的 path、size、targetVersion 分块读取 PNG，核对完整大小与 SHA-256 后保存到 Mac，再用 `station_screen_capture_release` 幂等清理同一编号。单次最多 32 MiB。丢失应答时先查原任务；任务记录缺失或结果未知时，用 `station_screen_capture_status` 查原 `requestId` 的现有 PNG，不重拍、不复用编号。仅旧版没有后台接口时才用 `station_screen_capture`。安全界面仍可能是黑屏。
- 手电筒：`station_torch` 的 `on` 为 true 开灯、false 关灯。手机端独立的 Shizuku UserService 持续持灯；普通远程 shell 不保留后台进程，不能照搬 `torch.sh` 的后台命令。手机工位或 Shizuku 停止、升级后灯会灭，重连不自动重开。
- 操作超时或断线时只读核实 `station_controls_status`，不自动重放开关或截图。灯光跟随声音与本地脚本仍要求本机 adb；Mac 25、手机 63、中继 3 的远程实时投屏与录屏见 `docs/history/remote-screen.md`，不为只读检查启动视频会话。

### 响铃找手机

仅用户明确要求找手机或本次响铃时调用 `device_control`，`action: find_phone`、`on: true` 开始、false 停止；手机内部为 `station_find_phone`。先只读 `device_status` 核对机型及 findPhone 的 available/reason。Android 73 / Mac 38 起支持。Android 79 起不看「电脑提醒 → 手机」，那个开关只控制会话提醒。本地与远程 MCP 共用闹钟音频，静音／振动仍响，最多 30 秒，手机通知可停止；勿扰禁用闹钟时不保证可听。不自动改变勿扰或申请权限。超时后只读查 findPhone.ringing/until，不重发开始请求。此操作不属于会话完成提醒，不用 notify.sh 代替。机制与恢复边界见 `docs/notify.md` 的「响铃找手机」。

实现与验证见 `docs/remote-controls.md`。
