# 文档

日常用法在 [../README.md](../README.md)。那篇按事情排：Mac 主窗口、设置和控制中心，Android 应用，然后是共享剪贴板、会话提醒、闪光灯、远程命令与安装、文件、屏幕，最后是准备和连接。无线调试保持写在 Android 应用里。这里是命令表面看不出来的做法：当时怎么验证的、机型上的差异、失败时实际碰到的情况。机型差异写在各篇里，不另开「某台手机」的目录。

界面开发先看 [DESIGN.md 开发约束](../DESIGN.md#开发约束)，页面分工、控制与状态语义以此为准；按 [界面改动验收](validation.md#界面改动验收) 核对受影响情形。配色、字体和共用组件也在 DESIGN.md，原生元数据在 [.impeccable/design.json](../.impeccable/design.json)。产品定位与已定决定在 [PRODUCT.md](../PRODUCT.md)，产品与界面的重构方案在 [redesign.md](redesign.md)。

| 文档 | 对应 | 这篇里有什么 |
| --- | --- | --- |
| [architecture.md](architecture.md) | 三端系统与源码 | 组件关系、能力矩阵、身份边界及源码唯一归属 |
| [phone-system-execution.md](phone-system-execution.md) | 全软件重构执行入口 | 下游 AI 先读「交接入口」，从 Task 01「冻结基线与跨端金样」开始，按任务依赖逐项验收 |
| [phone-system-audit.md](phone-system-audit.md) | 全软件审计依据 | 架构、实现、交互与发布的审计发现、源码证据和改造优先级 |
| [phone-gallery-refactor-spec.md](phone-gallery-refactor-spec.md) | 图库重构专项（方案 B） | 重写图库核心，分阶段迁移接口。专项 Task 01–14 对应全软件执行规范中的 G01–G14 |
| [redesign.md](redesign.md) | 产品与界面重构 | 双向工作台方案：决定与边界、两档模式、局域网直连、Mac 主窗口与菜单栏、Android 三页、新能力设计、收费与开源边界、U0–U7 阶段与验收 |
| [security.md](security.md) | 远程权限与攻击边界 | 手机端默认拒绝、分项授权、撤销、请求收紧与中继信任范围 |
| [troubleshooting.md](troubleshooting.md) | 状态与任务恢复 | 认证、通道、Shizuku、结果未知、安装恢复和中继存储的排障入口 |
| [releases.md](releases.md) | 三端发布与部署 | 版本、提交、产物摘要、独立完成层次、升级顺序与安全回滚 |
| [history/](history/README.md) | 历史证据 | 日期与版本限定的测试、界面、安装和部署记录 |
| [validation.md](validation.md) | `scripts/check.sh`、CI | 统一本机回归、依赖、Android 打包与真机验证的区别，以及三端联合检查与剩余实机边界 |
| [ui-acceptance.md](ui-acceptance.md) | 逐页界面验收 | 页面订阅清单上的表面、第 5 节场景、自动色对与文案检查，以及窗口、读屏和真机未测项 |
| [phone-android-visual-redesign-execution.md](phone-android-visual-redesign-execution.md) | Android 留白版执行规范 | 版本 85 的任务顺序、契约和验收。视觉以留白版为准 |
| [phone-android-visual-redesign-review.md](phone-android-visual-redesign-review.md) | Android 留白版设计评审 | 留白版与单卡版的取舍，以及这次采纳的交互 |
| [phone-android-visual-redesign-verification.md](phone-android-visual-redesign-verification.md) | Android 留白版验证边界 | 自动检查能证明什么，真机、TalkBack 和 Mac 联调仍要另测 |
| [mac-app.md](mac-app.md) | `scripts/build-mac-app.sh` | Mac 应用的构建、脚本打包、主窗口、设置窗口和菜单栏控制中心，以及录屏、跟随声音的结束方式。图标不在菜单栏上时，看 Hidden Bar 记下的位置，以及系统控制中心是否把它算进已禁用的 App |
| [mcp.md](mcp.md) | `scripts/mcp.sh` | 当前入口：网关 `18765`、本地 `/v2/link`、令牌与 Shizuku 边界。2026-10-18 前的完整服务说明在 [history/mcp-service.md](history/mcp-service.md) |
| [mcp-clients.md](mcp-clients.md) | `mcp.sh clients` | 独立令牌、文件读写与 shell 权限、撤销和隔离边界 |
| [relay-contract.md](history/relay-contract.md) | 历史，中继 5 | 2026-10-18 转入。当时的会话编号、持久回执和联合检查；当前协议见 [link-v2.md](link-v2.md) |
| [remote-ops.md](remote-ops.md) | `scripts/shell.sh`、`scripts/terminal.sh`、`scripts/install-apk.sh`、`scripts/android.sh` | 无需 adb 连接的 Shizuku 单次命令与交互终端、APK 上传校验、单包与 split 安装、手机工位自身更新及断线后查询 |
| [remote-control.md](history/remote-control.md) | 历史，Android 69 / Mac 32 / 中继 5 | 2026-10-18 转入。当时的控制长连接、通知与剪贴板订阅、心跳租约 |
| [remote-screen.md](history/remote-screen.md) | 历史，Mac 远程实时投屏与录屏 | 2026-10-18 转入。当时的独立 WSS、H.264/AAC、原生播放与输入 |
| [remote-controls.md](remote-controls.md) | Mac 首页远程截屏、亮屏和手电筒 | 三项控件的权限与机型判断、截图下载校验及清理、Shizuku 持续持灯、断线后只核实状态 |
| [clipboard.md](clipboard.md) | 两端「共享剪贴板」页与 `station_clipboard_*` | Shizuku 后台读取、双向交换、回传和冲突处理、重连基线、敏感内容及文字范围 |
| [notify.md](notify.md) | 两端通知设置与 `scripts/notify.sh` | 手机所选应用的新通知同步到 Mac：系统通知使用权、白名单、短期接收队列与断线基线。电脑提醒发到手机：下拉通知与铃声、媒体音量、`--agent` 图标、`--shell` PCM 及全局 hook |
| [torch.md](torch.md) | `scripts/torch.sh` | 为什么不能写灯节点。闪光灯要留在手机上的进程里；跟随声音采的是系统混音 |
| [microphone.md](microphone.md) | Mac 系统音频输入 | Shell 录音权限、共享开关、原样收音与抑制外放、无线 adb 选路、停采与重连、常见状态和验收 |
| [screenshot-cleanup.md](screenshot-cleanup.md) | 图库截图 | 哪些截图可以删。界面类和重复张的像素阈值。张数是 2026-09-29 这台 PGT-AN20 上的 |
| [android.md](android.md) | `lib/android/`、`scripts/android.sh` | 手机上的「手机工位」。为什么无线调试会自己关，以及何时写回去。界面上的已连接合并 adb 心跳和远程通道；adb 断开后靠写成 0 或 15 秒过期复位，远程在线时仍显示已连接。权限页列出读得到的授权，其中 Shizuku 要服务在跑才能授权；自启动读不到。Shizuku 启动后活到重启，重启后要无线调试开着才能再拉起。开机自启还要在荣耀的应用启动管理里允许 |
| [android-cli.md](android-cli.md) | `android` | 建工程、查文档、装 APK、看布局。不参与 `scripts/` 里的手机操作，安装命令写在这里 |
| [roadmap.md](roadmap.md) | 实施中 | 架构改造路线。公网进程已是中继 6。手机包和 Mac 包里的 `phone-app.apk` 都是 `b0c76783…`。18765 上的网关是已安装应用包里的这次构建，主令牌 `tools/list` 为 18 个名称。设置窗口的浅色、深色和大字号已点过。版本名仍是 0.1.0 (37)，临时签名。Claude Code 未登录，P5 双机矩阵和 Developer ID 还没做 |
| [link-v2.md](link-v2.md) | 实施中；公网进程已是中继 6 | 统一链路与设备身份。手机已 join。两个方向的文件各传过一次。必须加密没打开。真机拍照解码还没做 |

功能选择、系统权限和远程访问的关系见 [功能开关](features.md)。
