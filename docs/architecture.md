# 系统架构与源码归属

手机工位包含 Mac App、本机 MCP 网关、Android App 和公网中继。源码统一在本仓库；日常用法见 [README](../README.md)，协议见 [MCP](mcp.md) 与 [中继合约](history/relay-contract.md)。

```mermaid
flowchart LR
  App[Mac 菜单栏 App] --> Gateway[Mac 本机网关 :18765]
  CLI[CLI 与 MCP 客户端] --> Gateway
  Gateway --> Forward[本机 adb 转发 :18766]
  Forward --> Phone[Android MCP :8765]
  Gateway -->|HTTPS 与电脑角色令牌| Relay[公网中继]
  Phone <-->|WSS 控制长连接与手机角色令牌| Relay
  Gateway <-->|WSS 变化订阅| Relay
  Phone --> Files[普通文件与应用能力]
  Phone --> Shizuku[内置特权服务 / 已授权 Shizuku]
  App --> ADB[本机 adb / scrcpy]
  Phone -->|WSS 视频与音频| Relay
  Relay -->|独立屏幕连接| Gateway
  Gateway -->|WebSocket| App
```

四条路径分开看。本地服务是手机 MCP，只听 `127.0.0.1:8765/v2/link`，电脑经 adb 把 `18766` 转到这个地址。直接连接是手机和电脑之间的 `/v2/link`，以及已经建立的局域网 `/v2/share`，流量留在两端。Mac 网关监听 `127.0.0.1:18765`，做本机鉴权、权限过滤和通道选择，不能当公网中继部署。当前公网进程是中继 6：`cmd/phone-relay` 启动 v6，磁盘上的 registry 保留设备、吊销和邀请，并转发双方的帧。MCP 执行结果留在手机的 `LinkReceipts`，断线后按原编号查询，中继不自动重放。旧的 `relay.Open` 仍用角色令牌和短时结果目录，联测在 `lib/remote-gateway/`，覆盖的是那份合约。中继 3 的独立 WSS 屏幕连接仍由公网进程承载。中继不提供完整 adb。手机主动连接，公网服务器不反向连接手机。Android 69 / Mac 32 / 中继 5 的控制长连接、事件订阅和旧版兼容见 [远程控制与事件](history/remote-control.md)。这段路径说明没有在真机上复核。

| 组件 | 源码 | 职责与交付 |
|---|---|---|
| Mac App | `app/mac/` | 原生菜单栏界面与会话协调；打包脚本、网关、钥匙串助手及 APK |
| 手机麦克风 | `app/mac/microphone/`、`lib/android/screen/cmd/microphone/` | Core Audio 输入设备与 adb 采集程序。手机 App 管理共享授权，Mac App 按输入使用状态启动采集 |
| Mac 网关 | `lib/remote-gateway/` | 本机客户端鉴权、权限过滤、共享队列、通道选择；不能当公网中继部署 |
| Android App | `lib/android/` | MCP 分发、普通文件、通知、剪贴板、任务回执与权限界面 |
| 公网中继 | `server/relay/` | 中继 6 转发 v6 帧，registry 保留设备、吊销和邀请。执行结果在手机回执里按原编号查询，中继不重放。旧 `relay.Open` 另保留角色隔离和短期结果 |
| 用户脚本 | `scripts/` | 按自身位置寻找内部实现，支持 `-h`；本地和远程入口分开 |

| 功能 | 本地通道 | 远程通道 | 额外条件 |
|---|---|---|---|
| 文件、设备状态、应用通知 | Android MCP 经 adb 转发 | 同一 MCP 经中继 | 对应手机权限；手机通知白名单由用户选择 |
| shell 与 APK 更新 | adb 或 MCP | MCP 后台任务与安装助手 | 内置特权服务或已授权的 Shizuku 13+ 运行中；首次安装仍需要现有安装途径。任意 APK 从文件页安装：工具栏「安装 APK」、把本地 `.apk` 拖进手机存储，或对手机上的 `.apk` 选「安装到手机」。控制中心拖文件仍是普通传送。设置里更新手机工位自己的按钮保持原样。`app_install` 安装已经在手机上的包 |
| Mac 截屏、保持亮屏、手电筒 | 本地脚本 | MCP 控件 | 截屏/手电筒需要内置特权服务或 Shizuku；亮屏需要写设置权限 |
| 交互式 shell | adb 终端 | MCP PTY 会话 | 手机 61+，内置特权服务或 Shizuku 已就绪；Mac 22+ 提供菜单入口 |
| 投屏、录屏 | adb / scrcpy | 独立 WSS 与原生 Mac 播放/MP4 保存 | Android 63、Mac 25、中继 3；操控需内置特权服务或已授权 Shizuku，见 [远程屏幕](history/remote-screen.md) |
| 灯光跟随声音 | adb | 不提供 | 本机 adb 在线；声音采集另需 macOS 授权 |
| 手机麦克风 | 本机无线 adb | 不提供 | Mac 专用音频组件、手机授权，见 [手机麦克风](microphone.md) |
| 自动剪贴板 | MCP | 同一 MCP | 手机后台读取需要内置特权服务或 Shizuku；Mac App 持续运行 |
| 回收站 | 同一文件 MCP | 同一 MCP | 不需要 Shizuku。标准模式和增强模式都能用共享存储。`trash_list` 只读；`trash_put`、`trash_restore`、`trash_purge` 会改文件。移入和恢复、彻底删除返回回收项编号。彻底删除要 `confirm: true`。目录是内部存储根下的 `.phonestation-trash`，计入存储，保留 30 天。`files_manage` 的 delete 仍是永久删除。没有在 PGT-AN20 上验证 |
| 活动记录 | 同一 MCP | 同一 MCP | `activity_list` 只读已有回执，带来源字段。来源写在回执旁的 JSON，不改回执行。剪贴板正文和通知正文不入库。Mac 侧栏「活动记录」和手机活动页读同一份。没有在 PGT-AN20 上验证 |
| 摄像头 | MCP 查询与拍照请求；本地 adb + scrcpy + OBS 会议输出 | 同一 MCP | `camera_sources` 返回预设镜头说明。`camera_snapshot` 只生成请求回执，目标为 `Pictures/手机工位`，`saved` 为 false。Mac 外设页一键启动或停止 scrcpy 与 OBS 虚拟摄像头；标准模式取景待实现。[摄像头输出方案](redesign.md#117-摄像头系统虚拟摄像头) |

机型相关操作目前只在荣耀 PGT-AN20 / Android 15 验证。远程机型检查使用 `station_controls_status`，不为核实型号强行连接 adb。

## 身份与数据边界

Mac 主令牌和受限客户端令牌只用于本机网关；受限令牌的范围见 [客户端权限](mcp-clients.md)。手机本地令牌随进程重启更换，只经受 DUMP 权限保护的诊断读取。公网手机和电脑使用不同角色令牌，分别保存在 Android Keystore、macOS 钥匙串和服务器私密配置中；TLS 使用固定 SPKI。

Android 64 起，远程工具还受手机端分项权限限制，默认只开放状态与结束已有会话；Shell 与安装、投屏与操控分别在手机上授权。撤销与中继信任范围见 [安全与授权](security.md)。

中继能够看到转发的请求与结果，不是端到端加密边界。中继 2 将结果正文存入权限 0600 的状态目录，最多 8 份 / 32 MiB，可读取窗口 10 分钟；完全空闲时的过期文件会留到下次维护请求或启动才清理，详见 [中继合约](history/relay-contract.md)。不持久保存请求正文、访问日志或令牌。普通文件数据、剪贴板与通知内容因此可能出现在结果缓存中，部署到自己管理或信任的主机。

## 请求与恢复

三种编号不能混用：MCP 的 JSON-RPC `id` 用来匹配应答；中继 `operationId` 用来防止转发重放；手机 `jobId` / 安装任务编号用来查询执行结果。应答丢失后按原手机任务编号查询，不重新提交有副作用的操作。中继 2 的编号为持久会话代号加电脑随机值；旧会话未保留的编号返回 410。中继 6 不把进行中的调用写成可恢复结果。应答在发出前丢失时，重新连接后只查询原编号：手机仍有回执就返回该状态，证据不足就是未知，没有提交过的编号不会被补跑。旧 Open 的 `operationId` 和 10 分钟结果窗口只属于那份合约。

两端 App 更新、本机网关替换和公网中继更新分别验收。源码、构建、部署与恢复的记录格式见 [发布与回滚](releases.md)。个人服务器运维仓库维护实际主机和部署回执，本仓维护通用源码和协议；不保留第二份可修改的中继源码。

Swift 独立测试的文件和依赖以 `lib/check.py` 的 `MAC_TESTS` 为唯一清单，打包脚本只读取这份清单。`ConnectionStatusTest` 继续用除应用入口外的全量源码单独编译。Android 在打平台包之前对照测试发现、显式编译运行名单和 APK 源码；对不上就停止。发布清单核对实际产物的版本、架构和摘要，任一项失败都不继续分发。本批写入开关保持默认关闭，没有发布。
