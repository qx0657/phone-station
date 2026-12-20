![Phone Station · macOS + Android，两块屏幕连成一片海湾](docs/assets/phone-station.svg)

# 手机工位

在 Mac 上操作 Android 手机、传文件、同步剪贴板。开会时，还能用手机的麦克风和摄像头。

调试时，录下手机上的操作，把录像直接拖进聊天窗口。把测试交给 Codex 后，也可以带着手机离开工位。开启[会话提醒](docs/usage.md#会话提醒)，任务结束或需要确认时就能收到通知。

[快速开始](#快速开始) · [使用手册](docs/usage.md) · [接入 AI](#接入-ai) · [故障排查](docs/troubleshooting.md)

> **兼容性**　macOS 14+。真机仅验证荣耀 PGT-AN20（Android 15），部分功能会检查机型。[能力与限制](docs/architecture.md)

## 快速开始

本地使用无需服务器。下载源码后，可以[先试试投屏](#先试试投屏)，也可以直接[安装完整应用](#安装完整应用)。

```bash
git clone https://github.com/qx0657/phone-station.git
cd phone-station
```

### 先试试投屏

准备好 `adb`、[scrcpy](https://github.com/Genymobile/scrcpy) 和 Python 3。打开手机「开发者选项 → USB 调试」，用数据线连接 Mac，解锁手机并允许调试。也可以[用 Wi-Fi 配对](docs/usage.md#无线配对)。

```bash
./scripts/status.sh
./scripts/mirror.sh
```

看到手机画面后，就能用鼠标操作。关闭窗口即可结束。若没有画面，先检查「当前设备」里的状态是否为 `device`。

### 安装完整应用

Mac 应用自带 Android 安装包。运行时用到 adb、Python 3 和 scrcpy，构建时还需要以下工具。

| 构建环境 | 要求 |
| --- | --- |
| Mac | Xcode 或 Command Line Tools，包含 macOS 26 或更新的 SDK |
| 工具链 | Go 1.24+、Python 3.10+、JDK 17+ |
| Android | SDK Platform 35、Build Tools 和 Platform Tools，见[环境与签名](docs/android.md#构建) |

换电脑构建前，先[迁移原签名密钥和密码文件](docs/usage.md#android-应用)，以便保留手机上的数据直接升级。

```bash
./scripts/build-mac-app.sh
open "build/.phone-station/手机工位.app"
```

1. **连接手机。** 在 Mac「设置 → 连接」确认 USB 或无线调试已连接。
2. **安装手机端。** 在「设置 → 通用」点「安装或更新手机应用」。本地安装会授予写系统设置、发送通知和所有文件访问权限。
3. **开启文件传送。** 在手机「MCP 服务」开启「本地 MCP 接入」，在「设置 → 功能管理」打开「文件读取」和「文件修改」。
4. **试传一份文件。** 在 Mac「文件 → 手机存储」打开下载目录，拖入一份 PDF，再用手机的文件管理器打开它。

要把刚构建的版本装到「应用程序」，运行 `./scripts/install-mac-app.sh --skip-build`。它会归档并替换旧版，然后启动新版。[安装与恢复](docs/usage.md#安装与更新)

## 日常使用

点菜单栏的手机图标，可以投屏、截图、录屏或[响铃找手机](docs/usage.md#响铃找手机)。需要更多操作时，打开主窗口。

| 入口 | 常用操作 |
| --- | --- |
| [屏幕](docs/usage.md#屏幕) | 边操作边录制，拖出截图和录像发给同事 |
| [文件](docs/usage.md#文件与安装包) | 在手机和 Mac 之间拖放文件，从「最近删除」恢复误删的文件 |
| [接力](docs/usage.md#共享剪贴板) | 在手机上复制链接，到 Mac 粘贴，或接收[指定应用的通知](docs/usage.md#手机通知同步) |
| [外设](docs/usage.md#手机麦克风) | 用手机麦克风收音，通过 OBS 把[手机摄像头接入会议](docs/usage.md#手机摄像头) |
| [命令与终端](docs/usage.md#命令与终端) | 保存常用命令，打开交互终端 |
| [活动记录](docs/usage.md#活动记录) | 查看操作来源、时间和结果，断线后按原编号查回执 |

**拖放 APK 时请留意目标。** 拖进「文件 → 手机存储」会发起安装。只想传文件时，请在本地连接下拖到菜单栏控制中心。

## 接入 AI

**让 AI 查找手机上的文件。** 在 Mac「AI 接入」中查看手机工位的 MCP 配置。第一次接入，建议给客户端[单独创建只读令牌](docs/usage.md#接入-ai-客户端)。接入后可以用刚传的 PDF 试一下。

> 列出手机下载目录里的 PDF，按修改时间从新到旧排列，显示文件名和大小。

**让手机提醒你回来。** 在手机「通知」里开启「电脑提醒 → 手机」，再运行下面的命令。它会为这台 Mac 上所有项目的 Codex、Claude 和 Grok 安装会话提醒。

```bash
./scripts/install-agent-notify.sh
```

重开已有会话后，任务完成或需要你确认时，手机会收到提醒。[各客户端支持的事件](docs/notify.md#全局-hook) · [设置铃声或卸下提醒](docs/usage.md#会话提醒)

## 手机不在身边时

两端可以通过[自建中继](server/relay/README.md)连接。手机主动连接中继，Mac 通过本机网关访问手机。远程默认只开放状态查询等有限操作，文件、通知、投屏和命令等权限由你在手机上分别开启。

远程点击和输入、执行 Shell 命令和安装 APK 支持**内置特权服务**（Android 12+，在手机「连接设置 → 特权服务」完成一次本机无线调试配对即可启用，无需安装 Shizuku，并可按需开启「自动保持特权服务」），也兼容已授权的 Shizuku 13+。没有 Shell 时，屏幕页和菜单栏仍可投屏、截图和录屏，但只看画面，要在手机上允许这一次的系统确认。会议摄像头、手机麦克风和灯光跟随声音仍需本地连接。只有远程连接时，外设页说明这两项不可用，不提供收音模式和镜头。配置前请阅读[中继信任边界](docs/security.md)和[远程接入步骤](docs/usage.md#远程接入)。

## 参与开发

运行 `./scripts/check.sh` 做本机回归。检查使用临时数据，需要上面的 Mac SDK 和工具链，无需 Android SDK 或真机。非 Mac 环境用 `./scripts/check.sh --core`，跳过 Swift 和音频驱动检查。

[文档索引](docs/README.md) · [系统架构](docs/architecture.md) · [验证范围](docs/validation.md) · [发布记录](docs/releases.md) · [开发指引](AGENTS.md) · [MIT 许可](LICENSE)
