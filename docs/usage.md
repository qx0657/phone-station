# 手机工位使用手册

[首次连接](../README.md#快速开始) · [文档索引](README.md) · [故障排查](troubleshooting.md) · [在线仓库](https://github.com/qx0657/phone-station)

| 场景 | 操作 |
| --- | --- |
| 连接设备 | [安装与更新](#安装与更新) · [无线配对](#无线配对) · [无线调试保持](#无线调试保持) · [暂停使用](#暂停使用) |
| 操作手机 | [屏幕](#屏幕) · [文件与安装包](#文件与安装包) · [图库里的截图](#图库里的截图) · [响铃找手机](#响铃找手机) · [闪光灯](#闪光灯) |
| 双向接力 | [共享剪贴板](#共享剪贴板) · [手机通知同步](#手机通知同步) · [会话提醒](#会话提醒) |
| 会议录音 | [手机麦克风](#手机麦克风) · [手机摄像头](#手机摄像头) |
| 远程操作 | [远程接入](#远程接入) · [命令与终端](#命令与终端) · [活动记录](#活动记录) · [接入 AI 客户端](#接入-ai-客户端) |

下文的命令都从仓库根目录运行。日常操作也可以直接用 Mac 应用。左键点菜单栏的手机图标打开控制中心，右键可以切换设备。按 `⌘,` 打开设置。

## 安装与更新

### Mac 应用

按[快速开始](../README.md#安装完整应用)准备构建环境。运行时需要 `adb` 和 Python 3，本地投屏、录屏和摄像头还需要 `scrcpy`。把 Android SDK Platform Tools 中的 `adb` 加入 `PATH`，或安装到 `~/Library/Android/sdk/platform-tools/adb`。使用 Homebrew 时可用 `brew install scrcpy` 安装投屏工具。在 Mac 应用的设置中可以检查依赖。

| 目的 | 在仓库根目录运行 |
| --- | --- |
| 只构建，在 `build/.phone-station/` 查看应用 | `./scripts/build-mac-app.sh` |
| 构建、归档旧版、安装到「应用程序」并启动 | `./scripts/install-mac-app.sh` |
| 安装现有构建，暂不启动 | `./scripts/install-mac-app.sh --skip-build --no-launch` |

安装脚本会退出旧应用与随包网关。可用 `--target` 指定目标路径，`--archive-dir` 指定备份目录。默认备份在 `~/Library/Application Support/Phone Station/Backups/`。恢复时用 `ditto -x -k "压缩包路径" "空目录路径"` 解压，核对版本后再替换。单独运行 `archive-mac-app.sh` 会在归档核对成功后移除原应用目录。

把应用装到「应用程序」后，可在「设置 → 通用」开启登录时启动或让它一直显示在 Dock。两端的语言和外观分别设置，互不影响。

### Android 应用

**换电脑前请备份签名。** 把原电脑 `~/.phonestation/` 里的 `phone-station.keystore` 和 `phone-station.password` 一起安全迁移到新电脑，在第一次构建前完成。签名不一致时先找回原密钥，卸载重装会丢失应用数据。

首次安装请连接本地 adb。在 Mac「设置 → 通用」点「安装或更新手机应用」，使用随包 APK。开发时也可单独运行以下命令。

| 命令 | 行为 |
| --- | --- |
| `./lib/android/build.sh` | 在电脑生成 `build/phone-app.apk`，不安装 |
| `./scripts/android.sh --adb` | 本地安装、打开应用，授予写系统设置、发送通知和所有文件访问权限 |
| `./scripts/android.sh --remote` | 通过已配置的中继更新，沿用授权和配对 |
| `./scripts/android.sh status` | 通过 adb 查看手机应用状态 |
| `./scripts/android.sh --remove` | 通过 adb 卸载手机应用，会清除应用数据 |

直接运行 `./scripts/android.sh` 时优先用已在线的 adb。没有本地连接时先检查远程更新条件。上传开始后若断线，先查[原任务](#活动记录)。

构建脚本从 `JAVA_HOME` 找 JDK，依次检查 `ANDROID_SDK_ROOT`、`ANDROID_HOME` 和 `~/Library/Android/sdk`。详见 [Android 构建与签名](android.md#构建)。

## 无线配对

1. 让 Mac 和手机接入同一 Wi-Fi。在手机「开发者选项」打开无线调试，确认信任当前网络。
2. 在 Mac「设置 → 连接」点「连接本地手机」。首次配对出现二维码时，在手机「无线调试 → 使用二维码配对设备」扫码。也可以展开「配对与连接说明」，改用六位配对码。
3. 在 Mac 概览核对手机型号和连接方式。已有 USB 连接时，可以先用 USB。要确认无线连接可用，拔线后再看连接状态。

从终端配对时，运行 `./scripts/pair-qr.sh` 显示二维码。脚本需要 Node.js 和 npm，首次运行会将二维码依赖装到 `lib/node_modules`。用配对码时，保持手机的配对码页面打开，运行 `./scripts/pair-code.sh 424380`，把示例数字换成本次配对码。

| 连接操作 | 命令 |
| --- | --- |
| 查看当前设备和局域网广播 | `./scripts/status.sh` |
| 自动发现并连接已配对的手机 | `./scripts/connect.sh` |
| 指定当前的 Wi-Fi 地址和连接端口 | `./scripts/connect.sh 192.168.0.103:37135` |
| 只断开指定无线连接，省略地址则断开全部无线连接 | `./scripts/disconnect.sh 192.168.0.103:37135` |

配对端口和连接端口不同，而且会变。以当次 mDNS 发现的地址为准。手机显示 VPN 地址时，检查 Mac 到手机的路由是否走 Wi-Fi，避开 `utun`。多台手机在线时，先在菜单栏选定设备。

### 无线调试保持

荣耀 PGT-AN20 离开 Wi-Fi 后可能自动关闭无线调试。在手机「连接设置」开启「自动保持无线调试」，保留 USB 调试和写系统设置权限。重新连上可信 Wi-Fi 后，手机工位会尝试恢复无线调试。重启后要自动运行，还需在荣耀的应用启动管理中允许自启动和后台活动。

### 暂停使用

在手机首页点「暂停」，或手动添加系统快捷开关「手机工位」。暂停会中断服务和无线调试，保留配对和功能选择。恢复使用后，在首页检查实际连接状态。缺少权限时，按「设置 → 功能管理」中的提示处理。[开关与权限](features.md)

## 屏幕

在 Mac「屏幕」里投屏，可以把画面弹出到独立窗口。最近的截图和录像可以直接拖进聊天窗口或文档。要把操作录成视频，在投屏时开始录制，结束后点停止，再打开文件检查结尾。

本地连接也可以直接用脚本。

- **投屏**　`./scripts/mirror.sh` 打开手机画面，关闭窗口即结束。
- **录屏**　`./scripts/record.sh` 默认写入 `~/Movies/scrcpy/`。关闭窗口或按 `Ctrl+C` 完成保存。
- **截图**　`./scripts/screenshot.sh` 默认把 PNG 存入 `~/Pictures/scrcpy/` 并用「预览」打开。
- **持续亮屏**　`./scripts/stay-awake.sh on` 需要手机应用和写系统设置权限。用 `off` 恢复，保留中途手动改过的值。

录屏可以指定 `.mp4` 或 `.mkv` 路径，截图可以指定 `.png` 路径。投屏和录屏支持追加 scrcpy 参数，窗口打开期间会让正在充电的手机保持亮屏。受 Android 安全标记保护的页面可能显示黑屏。

只有远程连接时，从 Mac 应用的屏幕页和菜单栏控制中心发起投屏、截图和录屏。内置特权服务或已运行并授权的 Shizuku 13+ 可以点击、拖动、滚轮、返回、Home 和输入文字。没有可用的 Shell 时，手机弹出这一次的系统投屏确认，允许后只看画面，也能截一张图、录一段视频。远程投屏需要手机上的「投屏与操控」。截图落成文件还需要所有文件访问和远程文件读取。机型须是已验证的荣耀 PGT-AN20 / Android 15。没有在 PGT-AN20 上点过这些确认。[远程控件](remote-controls.md)

## 文件与安装包

| 拖放位置 | 会发生什么 |
| --- | --- |
| 访达或 Mac 收件夹 → 手机存储 | 复制到当前目录或目标文件夹。同名时拒绝覆盖。拖入 APK 会发起安装 |
| 手机存储 → Mac 收件夹 | 默认复制，原件保留在手机上 |
| 文件 → 菜单栏控制中心 | 经本地连接排队传到手机 `Download/手机工位`，APK 也只传送 |

按住 `⌘` 跨设备拖放普通文件会改为移动。从 Mac 移出时，上传并核对大小成功后才删除原件。从手机移出时，原件进「最近删除」。需要安装手机上已有的 APK 时，右键选择「安装到手机」。

**误删后**到「文件 → 最近删除」恢复。原位置已有同名文件时，先移开同名项。超过 30 天的项目会在下次移入、恢复或彻底删除时清理。文件页面向共享存储，应用私有目录、`Android/data` 和 `Android/obb` 不在范围内。[文件传送](features.md#文件传送)

### 图库里的截图

手机相册中的截图在 `Pictures/Screenshots`，同目录的 MP4 是录屏。在仓库根目录运行下面的命令，依次统计截图、列出游戏截图和查找重复项。三条命令都保留原文件。[筛选标准](screenshot-cleanup.md)

```bash
skill=.agents/skills/screenshot-cleanup
scan="$skill/scripts/cleanup.py"
python3 "$scan"
python3 "$scan" list 游戏
python3 "$scan" dupes
```

## 响铃找手机

在概览或菜单栏点「找手机」。**即使手机静音，也会临时用最大闹钟音量响铃**，最长 30 秒。可在 Mac、手机页面或手机通知里停止。结束后恢复原音量，保留中途手动调整。是否受勿扰模式限制取决于系统的闹钟设置。

手机需要通知权限。要在其他应用上方显示停止按钮，打开手机「设置 → 找手机浮窗」。远程使用还要允许「手机控件与提醒」。

## 闪光灯

`./scripts/torch.sh` 打开最高档，`./scripts/torch.sh 2` 指定亮度。脚本退出后灯仍会亮，使用 `./scripts/torch.sh off` 关闭。也可以用 `status` 查状态、`toggle` 切换。

运行 `./scripts/torch.sh beat 1.5` 让闪光灯跟随 Mac 正在播放的声音，按 `Ctrl+C` 停止并关灯。数字是增益，范围 0.2–8，默认 2。需要本地 adb、macOS 14.2 及以上和系统录音权限。[工作原理](torch.md)

## 共享剪贴板

1. 保持 Mac 应用运行并连接手机 MCP 服务。在手机「连接设置 → 特权服务」完成一次本机无线调试配对并启动内置特权服务（可开启「自动保持特权服务」以便重启后在已信任 Wi-Fi 下自动恢复），或使用已启动并授权的 Shizuku 13+。
2. 打开 Mac「接力」和手机首页的「共享剪贴板」，检查是否在自动同步。如有「恢复自动同步」提示，按提示恢复。
3. 等两端就绪后，复制一段新文字，到另一端粘贴。首次连接和长时间断线后会先核对两端已有内容。

文字和链接双向同步，上限为 100,000 个 UTF-16 代码单元。锁屏时暂停，标记为敏感的内容会跳过。

另行开启「同步 Mac 图片到相册」后，新复制的 PNG 或 TIFF 图片会以 PNG 保存到手机 `Pictures/手机工位`，不占用手机剪贴板。每张最多 4 MB、3,200 万像素。访达里复制的文件会跳过。[同步与隐私](clipboard.md)

## 手机通知同步

**手机上选应用。** 打开「首页 → 通知 → 手机通知 → Mac」，按提示授予通知使用权，在「选择应用」里勾选来源。此功能默认关闭，新安装的应用需要单独勾选。

**Mac 上选接收方式。** 在「接力 → 手机通知」中允许 Mac 显示通知，打开「在这台 Mac 接收」。发送一条新通知检查效果。自定义横幅独立于系统专注模式，开会前可以暂停接收或切回系统横幅。

只同步已选应用的新通知和更新，无需 Shizuku。断线后不补发，清除操作也不会同步到另一台设备。经中继接收时，通知内容和图标会经过中继。[通知设置](notify.md)

## 会话提醒

想让手机在 AI 完成任务或等待你确认时响一声，先在手机「通知 → 电脑提醒 → 手机」允许提醒并选好铃声。用下面的命令试发一条。

```bash
./scripts/notify.sh --title "构建完成" \
  --text "可以查看测试结果了"
```

**为所有项目启用**时，运行 `./scripts/install-agent-notify.sh`，然后重开已有的 Codex、Claude 和 Grok 会话。Codex 如提示信任，在 `/hooks` 核对 `agent-notify-hook.sh` 的路径。各客户端支持的事件见[全局提醒](notify.md#全局-hook)。

- 仓库搬家后重新安装。要卸下全局提醒，运行 `./scripts/install-agent-notify.sh --remove`。
- 手机上可以选择只显示最新一条或保留每条提醒。铃声走媒体音量。手动提醒可用 `--sound` 指定手机上的音频文件，`--agent Codex` 指定图标。旧版 `--shell` 路径需要 ffmpeg。
- 只要振动时运行 `./scripts/vibrate.sh`。例如 `./scripts/vibrate.sh 400 200 1000 5` 表示每次 400 毫秒、力度 200、间隔 1 秒，共 5 次。指定间隔却省略次数会持续重复，用 `./scripts/vibrate.sh stop` 停止。

## 手机麦克风

1. 在 Mac「外设」点击「安装音频组件」，按系统提示用管理员身份确认。安装后仍看不到输入设备时，重启 Mac。
2. 连接本地无线 adb。在手机「设置 → 功能管理 → 本地无线调试」开启「允许电脑使用麦克风」。
3. 保持 Mac 应用运行，在会议软件或「系统设置 → 声音 → 输入」选择「手机工位麦克风」（Phone Station Microphone）。说句话，确认电平变化。
4. 手机播放的声音也被录进去时，在「收音内容」切换到「抑制外放」。需要保留现场全部声音时用「原样收音」。

只有远程连接、这台 Mac 没有本地 adb 时，外设页写「远程时不可用」，不提供收音内容。本地和远程都没有时，仍提示需要本地连接，但不摆不能用的单选。

会议静音后，软件可能仍在占用输入。以手机上的收音提示为准，点「停止共享」可结束采集。

音频组件可用 `./scripts/build-microphone-driver.sh` 单独构建。卸载时运行 `sudo ./scripts/uninstall-microphone-driver.sh`，随后重启 Mac。已安装版的卸载脚本也在 `/Applications/手机工位.app/Contents/Resources/phone-station/scripts/`。[收音与排查](microphone.md)

## 手机摄像头

Mac 需要本地 adb、scrcpy 和 [OBS Studio](https://obsproject.com/download)。按系统提示启用 OBS 的摄像头扩展并允许屏幕录制。

在「外设 → 摄像头」选前摄或后摄，点「启动摄像头」。会议软件的视频输入选 **OBS Virtual Camera**，麦克风单独选择。结束后在「外设」或控制中心停止。只有远程连接时，这一页写「远程时不可用」，不提供镜头和启动；接上本地手机后这些控件回来。

如果 OBS 正在使用另一组场景，先保存工作并退出 OBS，或切换到「手机工位摄像头（自动）」后重试。

## 远程接入

仅通过 USB 或无线 adb 连接时，可以跳过这一节。跨网络使用需要自己部署或信任的[手机工位中继](../server/relay/README.md)。仓库没有预设公网地址，`./scripts/build-relay.sh` 只生成部署包。

1. 准备中继的 HTTPS 地址、SPKI SHA-256 指纹和两枚不同的角色令牌。
2. 在手机「连接设置 → 远程连接 → 远程接入」填写地址、指纹和手机令牌。
3. 在 Mac「设置 → 连接 → 远程接入」填写相同的地址和指纹，使用电脑令牌，点「保存 Mac 配置」。已有 adb 连接时也可勾选「同时配置手机」。
4. 在手机「设置 → 远程访问范围」逐项授权。远程安装 APK 需要「Shell 与安装」、文件读取和文件修改，另需内置特权服务或已授权的 Shizuku。通知、剪贴板和投屏分别控制。
5. 在两端确认通道已连接。没有本地连接时，在 Mac 概览查看设备状态，再试用已开启的功能。

只保存配置还不能证明两端已连通。更换中继资料后重新核对远程权限。远程点击和输入依赖内置特权服务或已运行并授权的 Shizuku。没有 Shell 时，标准模式的系统确认投屏、截图和录屏只看画面；源码已接上，没有在 PGT-AN20 上点过。[远程授权与信任边界](security.md)

### 从终端管理中继

下表命令接在 `./scripts/mcp.sh` 后面。把地址与指纹换成部署值，令牌通过隐藏提示输入。

| 参数 | 影响 |
| --- | --- |
| `profile` | 查看保存的地址和指纹 |
| `desktop https://relay.example.com 指纹` | 只配置这台 Mac |
| `pair https://relay.example.com 指纹` | 通过 adb 配置两端 |
| `forget-desktop` | 只清除此 Mac 的远程配置 |
| `unpair` | 通过 adb 清除两端远程配置 |
| `stop` | 需 adb 在线并在手机确认，关闭手机本地接入和远程通道。仅远程时请在手机上关闭 |

## 命令与终端

Mac「命令与终端」可以保存常用命令。点命令行会直接执行，修改请点铅笔。需要连续输入时，打开交互终端。本地连接使用 adb，下面的脚本走远程中继，需要手机端内置特权服务或已授权的 Shizuku 13+ 运行中。

| 任务 | 命令 |
| --- | --- |
| 检查远程 Shell | `./scripts/shell.sh --status` |
| 运行一条手机命令 | `./scripts/shell.sh 'pm list packages'` |
| 打开终端，用 `Ctrl+]` 或 `exit` 退出 | `./scripts/terminal.sh` |
| 断线后恢复原终端 | `./scripts/terminal.sh --resume 会话编号` |
| 只检查安装条件 | `./scripts/install-apk.sh --check` |
| 安装或保留数据升级 | `./scripts/install-apk.sh "/本机路径/app.apk"` |

单条命令默认限时 10 秒，最长 60 秒。分包应用要一次传齐 base 和所有 split APK。更新手机工位自身可用 `./scripts/android.sh --remote`。签名冲突时先核对 APK 来源和原签名。[更多命令和参数](remote-ops.md)

## 活动记录

如果按下「安装」后连接中断，先打开 Mac「活动记录」或手机的活动页，按动作、来源和时间找到原操作。界面显示结果，脚本可用原编号继续查。

| 已有编号 | 查询命令 |
| --- | --- |
| Shell 后台任务 | `./scripts/shell.sh --job-status 任务编号` |
| 安装任务 | `./scripts/install-apk.sh --status 任务编号` |

查询不会再次执行。若结果为 `missing`、`unknown` 或 `result_unknown`，操作仍有可能已经生效。先核对手机上的文件、应用版本或命令的实际效果，避免重复提交。[恢复步骤](troubleshooting.md)

## 接入 AI 客户端

在 Mac「AI 接入」里选择手机工位。本机网关地址为 `http://127.0.0.1:18765/mcp`。只需列文件的客户端，可以单独生成只读令牌。

```bash
./scripts/mcp.sh clients create \
  '资料读取' status,files.read
```

令牌只显示一次。把它存入客户端私密配置中的 `Authorization: Bearer <token>`，避免把输出贴入聊天、日志或仓库。只读权限覆盖手机工位开放的全部普通文件。用 `./scripts/mcp.sh clients list` 查看编号，`./scripts/mcp.sh clients revoke 编号` 撤销。[客户端权限](mcp-clients.md)

- **查看网关状态**用 `./scripts/mcp.sh status --safe`。普通 `status` 会刷新 adb 转发和令牌，输出可能含授权头。
- **启动网关**用 `./scripts/mcp.sh >/dev/null`。自动化调用可从标准输入向 `./scripts/mcp.sh call` 提交带编号的 JSON-RPC 请求，由进程读取凭据。
- **修改普通文件**前先读取当前的 `targetVersion`。可恢复删除用 `trash_put`。`station_file_delete` 和 `files_manage` 的 `delete` 会永久删除。[MCP 工具说明](mcp.md)
