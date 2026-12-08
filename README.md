# 手机工位

手机工位让这台 Mac 操作一台 Android 手机，本地和远程是两条通道。本地通道经 [adb](https://developer.android.com/tools/adb)：无线调试配对过一次并且开着，或者 USB 已经插上，本机网关再转发到手机应用自己的 MCP。远程通道要自行配置中继，手机和 Mac 各自填写地址、证书指纹和自己的令牌，手机主动连出；网关在本地 adb 不可用时改走这条中继，调用手机上已开启、并列入远程访问范围的同一批工具。本地投屏、录屏和灯光跟随声音仍要求本机 adb 在线；只有远程连接时，实时投屏和录屏走单独的屏幕连接。脚本在 `scripts/`，按自己的位置找 `lib/`，克隆到哪个目录都能跑。目前只在荣耀 PGT-AN20（Android 15）上验证过。

章节按事情排。还没有 `adb`，或还没配对，先看 [准备](#准备) 和 [连接](#连接)。

| 章节 | 内容 |
| --- | --- |
| [Mac 菜单栏](#mac-菜单栏-app) | 构建菜单栏 App：连接、投屏、截屏、录屏、闪光灯、MCP、共享剪贴板 |
| [Android 应用](#android-应用) | 手机上的「手机工位」：连接、服务、通知、权限 |
| [无线调试保持](#无线调试保持) | 系统关掉无线调试之后写回去。在 Android 应用里 |
| [共享剪贴板](#共享剪贴板) | Mac 与手机自动双向同步文字和链接；两种 MCP 通道均可用 |
| [手机通知同步](#手机通知同步) | 只把手机上勾选应用的新通知同步到 Mac |
| [会话提醒](#会话提醒) | 一轮做完或要确认时，手机响一声 |
| [闪光灯](#闪光灯) | 开关，或跟着电脑正在播放的声音 |
| [手机麦克风](#手机麦克风) | 让 Mac 应用把手机选作音频输入，需要本地无线 adb |
| [远程命令与安装](#远程命令与安装) | 经 Shizuku 执行 shell、上传 APK 并安装升级，不依赖 adb 连接 |
| [文件](#文件) | 读改手机上的普通文件。[图库里的截图](#图库里的截图) 也在这一节 |
| [屏幕](#屏幕) | 投屏、录屏、截取当前画面、保持亮屏 |
| [准备](#准备) | 这台电脑要先有的命令 |
| [连接](#连接) | 配对、接上、断开 |
| [给 AI 的步骤](#给-ai-的步骤) | 这个仓库里给 AI 的步骤 |

这篇是用法。完整组件与源码归属见 [系统架构](docs/architecture.md)，异常处理见 [故障排查](docs/troubleshooting.md)，三端版本、部署与回滚见 [发布记录](docs/releases.md)。命令里看不出来的做法在 [docs/](docs/README.md)。改这个仓库的 AI 读 `AGENTS.md`（与 `CLAUDE.md` 同步）。许可是 [MIT](LICENSE)。

```bash
git clone https://github.com/qx0657/phone-station.git
cd phone-station
```

## Mac 菜单栏 App

在 Mac 上构建一个常驻菜单栏的「手机工位.app」。菜单栏图标会跟着连接变：连上这台已验证的手机时是一只手机，没连上时手机上有一道斜线。目前只对已验证的 PGT-AN20 开放设备操作。

### 构建

本机构建需要带 macOS 26 或更新 SDK 的 Xcode / Command Line Tools、Go 1.23 或更新版、Python 3、OpenJDK 17 或更新版，以及 Android SDK 的 `platforms/android-35` 和 build-tools。App 运行目标仍为 macOS 13，新系统外观由运行时可用性判断。Android 的 SDK 与签名准备见 [docs/adb-keep.md](docs/adb-keep.md#构建)。构建会运行两端测试并生成随包 APK，不安装到手机。

```bash
./scripts/build-mac-app.sh
ditto "build/.phone-station/手机工位.app" "/Applications/手机工位.app"
open "/Applications/手机工位.app"
```

构建副本放在 `build/` 下的隐藏目录，避免被系统搜索当成第二个已安装 App。安装版自带这些操作需要的脚本和手机安装包，不依赖仓库检出路径；电脑仍需有 `adb`、`scrcpy` 和 `python3`。依赖状态在「设置」。构建、打包和任务结束的做法见 [docs/mac-app.md](docs/mac-app.md)。

更新已安装版本时，先退出旧版 App 并保留备份，再复制并打开新版本；本机网关的替换步骤见 [docs/mac-app.md](docs/mac-app.md)。

旧包不要改名成隐藏 `.app` 留在「应用程序」里：清理软件仍会把它列为已安装应用。退出旧 App 与随包网关后，可运行 `./scripts/archive-mac-app.sh "/Applications/手机工位.app"`，它先压缩、解压核对整包，再移除旧目录。默认压缩包在 `~/Library/Application Support/Phone Station/Backups/`，之后再复制新包。已有旧副本可逐一传给同一脚本；恢复时用 `ditto -x -k <压缩包> <恢复目录>`。

### 主页

首页上方是手机连接概览和电量，点击概览进入连接设置；右上角齿轮「设置」集中放置配置与高级工具。投屏、截图、录屏保留为直接操作。亮屏、手电筒、灯光跟随声音和手机麦克风位于可展开的「手机控制」，正在使用时显示当前状态。仅远程连接时的实时投屏与录屏见 [远程屏幕](docs/history/remote-screen.md)。

「MCP 服务」「共享剪贴板」「手机通知」「最近文件」保留首页入口。MCP 服务可查看文件、命令与安装、屏幕与手机控制的选择和权限，并进入命令与终端、应用安装。最近文件仍支持缩略图、悬停预览、复制与在 Finder 中显示。设置集中管理手机功能、权限、应用更新和 Mac 偏好。MCP 地址与 Authorization 在「MCP 服务 → MCP 接入信息与服务操作」中展开后复制。录屏或灯光跟随声音时，收起面板不会结束任务。

### 连接与配对

本地连接与远程接入在「连接设置」分别管理；无线断开和 6 位配对码位于本地连接，配对说明默认收起。没有设备在线时会自己查找并接上；在那里断开成功之后，要再点连接，这次打开期间才会继续自动接。若已经发现无线调试、但这台电脑还没配对，连接会失败，连接设置随即显示二维码，并请手机打开「无线调试 → 使用二维码配对设备」来扫描。扫到后自动配对并连接。6 位配对码仍可作为备用。终端里的二维码脚本见 [连接](#连接)。

### 更多

开机自启，以及安装或更新手机上的「手机工位」，在「设置」。把 App 放进「应用程序」后，开机自启才会被系统记住。版本号在「关于」。

## Android 应用

手机上的应用叫「手机工位」。电脑不在线时还要做的事放在这里：Wi-Fi 连着时把被系统关掉的无线调试重新打开，MCP 服务，以及会话提醒的下拉通知。桌面图标和通知上的名字都是「手机工位」。包名 `dev.phonestation.adbkeep` 是无线调试保持先做出来时留下的。源码在 `lib/android/`，没有 Gradle。

### 安装

```bash
./scripts/android.sh
./scripts/android.sh --remote
./scripts/android.sh --adb
./scripts/android.sh status
./scripts/android.sh --remove
```

不带参数时，adb 已经连着手机就走本地安装。没有这条连接时，才检查远程中继与 Shizuku；可用就编译并远程更新，沿用现有权限和配对。上传前检查远程不可用时才转到 adb。本地安装会授予写系统设置、通知和所有文件访问，打开应用并配置提醒横幅。`--remote` 强制远程，`--adb` 强制本地并补权限；已提交的远程安装不会因断线再次走 adb 安装。`status` 与 `--remove` 仍要求 adb 在线，远程安装结果用 `install-apk.sh --status <任务编号>` 查询。

菜单栏「设置」里的「安装或更新手机应用」跑的是同一个脚本。adb 已经连着手机时走本地安装；没有本地连接时才远程更新。从菜单栏装时，用的是构建 App 时放进包里的安装包。

### 首页

首页展示连接概览，以及「MCP 服务」「共享剪贴板」「通知」三个核心入口，右上角齿轮进入设置页。连接概览内的「暂停／恢复使用」统一控制手机工位，保留功能选择、配对与连接资料；暂停不会关闭系统无线调试。恢复后按原选择运行，缺少权限时仍提供处理方法。

连接概览显示电脑是否实际连通，下面列出本地、远程等连接方式；未连接时给出连接提示。本地已连接表示 6 秒内有一次走本地链路的已认证请求，不再按系统设置区分 USB 和无线。远程通道上的调用不记入这次心跳。Wi-Fi 断开不会立刻去掉这次连接；USB 调试关掉会马上算作本地未连接。远程状态由实际连接核实，配置已保存或开关打开不算已连接。本地与远程都在线时同时列出。

「连接设置」按本地连接、远程连接分组。本地组管理无线调试和自动保持，并显示 USB 调试状态；底部「连接检查」默认收起，可查看网络、电脑连接与服务状态。「无线调试」显示系统实际值；手动关闭会先停用自动保持，手动打开不会改变自动保持的选择。自动保持关闭后，仍开启的无线调试不会随之关闭。

「连接设置 → 远程连接 → 远程接入」内填写服务器地址、证书指纹和手机令牌并保存，无需 adb；已有配置默认收起，点「中继配置」再展开。令牌不回填，原地址与指纹不变时可留空保留。首页「MCP 服务」按文件访问、命令与安装、屏幕与手机控制展示能力，点击可管理对应功能与权限。本地接入开关与远程入口放在同页的「接入方式」，地址和长说明默认折叠在「接入信息与说明」。服务状态同时核对本地与远程，只开启远程也可显示运行中；运行中不代表电脑已接入或所有功能已获授权。工具名和参数见 [docs/mcp.md](docs/mcp.md)。

首页「共享剪贴板」和「通知」显示实际同步状态，点击进入详细设置。通知仍分手机通知同步到 Mac、电脑提醒发到手机两个方向。设置页包含「功能管理」「权限与检查」「远程访问范围」「连接设置」和「关于」；功能管理只在需要处理时展开具体状态和权限入口，正常开关不再重复显示开启／关闭说明。缺权限时首页仍保留直接处理入口。

手机和 Mac 的「设置 → 语言与外观」各自提供「跟随系统 / 中文 / English」及「跟随系统 / 浅色 / 深色」。选择立即生效并保留到下次启动，默认跟随系统；系统语言为中文时使用中文，其他语言使用英文。切换只改变本端显示，不修改连接、功能选择或授权；通知正文、文件名、命令内容和手机目录保持原文。

重启后要自己起来，到荣耀的应用启动管理里允许自启动和后台活动。在系统里强行停止之后，需要再打开一次。

### 下拉通知

下拉栏有一条常驻通知，不响，点「清除」清不掉。标题显示「电脑已连接」「等待电脑连接」或「电脑未连接」。展开后标题右侧显示无线、USB、远程等实际连接类型，底部的「无线」「MCP」「保持」三组图标与文字显示各自开关状态；自动保持遇到问题时单独说明原因。「自动保持无线调试」和「MCP 服务」都关着时，没有这条通知。划掉之后过一小会儿会自己再出现。界面、权限、通知和构建见 [docs/adb-keep.md](docs/adb-keep.md)。

### 无线调试保持

PGT-AN20 上，Wi-Fi 断开之后无线调试的开关会自己关掉。电脑当时如果没有 USB，就连不回去，也没法再把开关打开。

开关叫「自动保持无线调试」，默认开着。Wi-Fi 连着、USB 调试还开着、这个开关也开着时，它把无线调试写回打开。USB 调试关着时不写。应用里关掉这个开关，就暂停这项功能。

当前网络不被系统信任时，系统会把刚写上的值拨回去，并弹出允许对话框。应用会拉开重试间隔，避免一直弹。细节见 [docs/adb-keep.md](docs/adb-keep.md)。

## 共享剪贴板

Mac 菜单栏和手机首页都有「共享剪贴板」。新安装默认开启；开启共享就会自动双向同步，在任意应用复制文字或链接，再到另一端粘贴。界面只显示同步状态，不显示两端正文，也不需要手动复制按钮。升级保留已经关闭的共享设置；旧版单独暂停过自动同步的，页面提供「恢复自动同步」。Mac 页面显示本次运行中最近一次实际同步的方向与时间。

Mac 需运行手机工位并连接 MCP 服务；手机需启动并授权 Shizuku 13+，重启手机后要重新启动 Shizuku。本地无线 adb 和远程中继使用相同的功能，不要求打开投屏。首次连接、长时间断线或服务重启只核对当前内容，随后新的复制动作才会同步。短暂切换会先核对两端版本，再继续同步符合条件的新复制；首页会显示剪贴板正在核对或恢复，完成交换后才显示自动双向同步。

支持文字和链接，长度上限为 100000（按 UTF-16 计数，emoji 可能占多个）。两端共享页另有「同步 Mac 图片到相册」，默认关闭；关闭时复制图片会安静跳过，仍显示正常同步。开启后新复制的 Mac 图片保存到手机的 `Pictures/手机工位`，通过系统媒体库刷新相册，并在手机通知栏显示「Mac 图片已保存到相册」，点击查看图片。提示默认无声、无震动，连续复制只保留最新一条；手机关闭通知权限或该通知类别时仍正常保存图片。每张最多 4 MB / 3200 万像素，不覆盖手机剪贴板。Mac 的 PNG 与 TIFF 图片统一存为 PNG，Finder 中复制文件仍跳过。开启开关或重新连接不会补存已有图片。

文件、标记为敏感的内容会跳过，手机锁屏时暂停；清空剪贴板不会清空另一端。文字只保留当前内容，不记录历史，不写入磁盘；开启图片同步后保存的图片由手机相册管理，关闭开关不会删除。关闭共享清除内存状态；退出 Mac 应用停止交换。远程中继会转发剪贴板文字及开启后的图片，请使用自己部署或信任的中继。实现与验证见 [docs/clipboard.md](docs/clipboard.md)。

## 手机通知同步

手机工位的「首页 → 通知 → 手机通知 → Mac」默认关闭，应用默认一个也不选。打开该标题右侧的开关，按缺项提示授予「通知使用权」，并在「选择应用」中勾选需要同步的应用，可按名称或包名搜索。开启会打开 MCP 服务。正常权限与完整规则在「使用说明与权限」中，缺项会直接显示处理入口。

Mac 菜单栏主页进入「手机通知」，点击「允许 Mac 显示通知」完成 macOS 授权，连接 MCP 服务并保持手机工位运行。「在这台 Mac 接收」可以单独暂停这台电脑。应用白名单只在手机上选择；新安装的应用不会自动加入。手机通知使用权与电脑提醒的通知权限是两个不同授权。

只同步已选应用的新通知及内容更新。跳过手机工位自己的提醒、常驻通知、分组汇总和没有标题正文的通知；同一条通知的更新替换 Mac 上的同一个条目。本地 adb 和已配置的远程中继都可用，不依赖 Shizuku。首次连接、断线、重启和更改选择后不补发旧通知。此版本不转发通知操作按钮，也不联动两端清除通知。

Mac 默认显示带手机应用图标的自定义横幅，6 秒后收起；鼠标停留时保持，最多同时显示 3 条，同一条更新会替换。点击横幅进入「手机通知」页，关闭按钮只收起横幅；系统通知中心继续安静地保存记录，来源图标仍是手机工位。「显示应用图标横幅」可以关闭并恢复系统横幅，「预览横幅」使用已选应用图标和明确标注的示例文字。

自定义横幅独立于系统专注模式，想暂停可关闭「在这台 Mac 接收」或改回系统横幅；系统通知设置关闭声音或将预览设为「永不」时，自定义横幅也会静音或隐藏正文。Android 15 可能隐藏验证码等敏感内容，以系统提供的内容为准。应用没有通知历史文件；在线短期队列、图标缓存和正在显示的横幅保留在内存中，通知中心记录由系统管理。远程中继会承载通知文字和应用图标，请使用自己部署或信任的中继。实现与验证见 [docs/notify.md](docs/notify.md#手机通知同步到-mac)。

## 会话提醒

一条命令装到这台电脑的 Codex、Claude、Grok 用户配置。手机在线时，这台电脑上各个项目里，一轮做完、需要确认权限，或中途停下来询问，都会让手机响一声，并在屏幕上弹出同一条通知。手机上「手机工位」打开「通知」，可以改铃声，或关掉「提醒弹出」。铃声默认跟随系统通知铃声，选静音则不响、通知还在。关掉「提醒弹出」之后，这条仍会响，但只进下拉栏。

下拉栏标题是这件事，内容是目录名加这件事，例如 `phone：这一轮的结果`。认得出 Grok、Claude、Codex 时，通知左侧是这个 Agent 的图标。Codex 不在会话空闲退出时再次响。已经打开的会话要重开一次。换一台电脑时，在这个仓库里再运行一次。各工具的事件差异、Codex 要信任的条目，见 [docs/notify.md](docs/notify.md)。

### 装上

```bash
./scripts/install-agent-notify.sh
```

卸下：

```bash
./scripts/install-agent-notify.sh --remove
```

### 响一声

要现在就响一声，直接跑 `notify.sh`。

```bash
./scripts/notify.sh
./scripts/notify.sh --title 标题 --text 内容
./scripts/notify.sh --sound /system/media/audio/notifications/Bell.ogg
./scripts/notify.sh --agent Grok --title 标题 --text 内容
./scripts/notify.sh --shell --stack --title 标题 --text 内容
./scripts/notify.sh --shell
```

不带参数时，播放手机工位「通知」里选的铃声；没选过就跟随系统，选了静音则只发通知。通知显示方式在手机 App 的「首页 → 通知 → 电脑提醒 → 手机 → 显示方式」里选择：默认「只显示最新一条」，新提醒覆盖旧提醒；「每条都显示」则逐条保留。从下一条提醒开始生效，升级和重启后保留选择。电脑脚本和全局 hook 都遵循手机设置，旧的 `--stack` 参数不再覆盖它。

默认先用已在线的 MCP 网关，只有远程连接也能送达；提交通知前网关不可用才回退 adb。铃声由手机工位用媒体音量播放。不写标题时是「手机工位」，不写内容时是「有一条提醒」。`--sound` 改用手机上的另一个音频文件。`--agent` 可以是 `Grok`、`Claude`、`Codex`，通知左侧换成这个 Agent 的图标；不写则左边仍是手机工位。`--shell` 改回原来的方式，由 shell 发通知，应用名写成「手机工位」，左侧没有 Agent 图标，铃声转成 PCM；只有这条旧路径仍用 `--stack` 逐条显示。手机在震动或静音时，系统会把通知音量关掉，所以铃声走媒体音量，运行时听得到。下拉栏里的通知本身不响。`--shell` 转好的音频和播放程序会留在手机上，铃声文件和播放程序没变就直接播。做法见 [docs/notify.md](docs/notify.md)。

### 震一下

不带参数时震 400 毫秒。四个数依次是时长、力度、间隔、次数。

| 参数 | 范围 | 不写时 |
| --- | --- | --- |
| 时长 | 1–10000 毫秒 | 400 |
| 力度 | 1–255 | 200 |
| 间隔 | 最长 60 秒 | 不重复 |
| 次数 | 最多 50 | 写出间隔后一直重复 |

不写间隔就震一次。写了间隔但不写次数，会一直重复，用 `stop` 停下。免打扰也会震。

```bash
./scripts/vibrate.sh
./scripts/vibrate.sh 1500 255
./scripts/vibrate.sh 400 200 1000
./scripts/vibrate.sh 400 200 1000 5
./scripts/vibrate.sh stop
```

## 响铃找手机

Mac 首页展开「手机控制」，点「响铃找手机」；响铃中可点「停止响铃」。手机下拉通知里的「停止响铃」也能结束，划掉该通知同样停止，最多响 30 秒。使用本地或远程 MCP，不需要 Shizuku。

静音和振动模式下仍使用闹钟通道，从手机扬声器播放，临时使用最大闹钟音量。结束后恢复原音量；响铃期间手动改过的音量保留。勿扰模式是否允许闹钟由系统设置决定，不自动关闭勿扰。需开启手机的「电脑提醒 → 手机」功能与通知权限，远程还需允许「手机控件与提醒」。不会使用会话提醒所选的铃声或静音偏好。机制与恢复边界见 [通知与找手机](docs/notify.md#响铃找手机)。

## 闪光灯

开关闪光灯，或让它跟着电脑正在播放的声音闪。菜单栏主页上有同样的两项。

不带参数时打开，亮度用手机自己的最高档。PGT-AN20 后置是 4 档。开着的时候手机会留一个进程，脚本自己会结束；灯一直亮到 `off`。超过手机上限时收到最高档。

```bash
./scripts/torch.sh
./scripts/torch.sh off
./scripts/torch.sh 2
./scripts/torch.sh status
./scripts/torch.sh toggle
```

`beat` 跟着电脑正在播放的声音闪，不听麦克风。按 `Ctrl+C` 停下，灯会关掉。增益默认 2，范围 0.2 到 8，越大越容易亮到高档。

```bash
./scripts/torch.sh beat
./scripts/torch.sh beat 1.5
```

第一次如果系统问权限，到「系统设置 → 隐私与安全性 → 系统录音」允许。菜单栏里这次要允许的是「手机工位」。它只拿音量，不录屏幕。允许之后如果灯还是不跟，关掉再打开一次。灯为什么不能用系统设置项点亮，见 [docs/torch.md](docs/torch.md)。

## 手机麦克风

Mac 45 和 Android 75 支持把荣耀 PGT-AN20 / Android 15 的麦克风接成 Mac 的音频输入设备。Mac 46 起可以选择收音内容。收音需要已配对并在线的本地无线 adb。

1. 打开 Mac 菜单栏的「手机工位 → 手机控制」，在「手机工位麦克风」行点击「安装音频组件」。安装需要管理员确认。安装后若系统还没列出设备，重启 Mac。
2. 通过「连接设置」建立本地无线 adb。在手机工位 Android 应用的「设置 → 功能管理 → 本地无线调试」开启「允许电脑使用麦克风」。首次使用时，共享默认关闭。
3. 保持菜单栏 App 运行，在会议、浏览器或录音应用里选「手机工位麦克风」（英文系统显示 `Phone Station Microphone`）。应用只使用系统默认输入时，可以在「系统设置 → 声音 → 输入」选它。

第一个应用打开输入时开始收音，最后一个应用释放后停止。会议软件静音或系统显示输入电平时，应用可能仍在读取。正在收音时，手机首页和下拉状态通知都会提示「麦克风正在使用」并提供「停止共享」。无线连接中断时输入设备继续可选，期间送静音，同一台手机重新连上且输入仍在使用时续用。关闭手机上的共享开关或暂停手机工位可停止收音。

「手机控制」里的「收音内容」默认是「原样收音」，保留麦克风听到的声音，包括手机外放。「抑制外放」改用通话回声消除，降低扬声器漏收；歌曲和视频不一定完全消失。选择保存在这台 Mac 上。正在收音时切换会短暂停声，然后按新的内容继续。

Android 侧由已配对 adb 的系统 Shell 采集，手机工位使用上面的共享开关征得同意。Mac 侧选用这支输入的应用沿用自己的麦克风权限。[权限说明](docs/microphone.md#收音与授权)

可以单独构建安装包 `./scripts/build-microphone-driver.sh`。卸载可运行仓库里的 `sudo ./scripts/uninstall-microphone-driver.sh`（或已安装应用内的 `sudo "/Applications/手机工位.app/Contents/Resources/phone-station/scripts/uninstall-microphone-driver.sh"`），随后重启 Mac。[常见状态与排查](docs/microphone.md#状态与排查)

## 远程命令与安装

手机工位已连上远程中继、Shizuku 已启动并授权后，AI 可以直接执行手机 shell 和安装 APK，不需要 USB 或无线 adb 连接：

```bash
./scripts/shell.sh 'pm list packages'
./scripts/terminal.sh                    # 远程交互式 shell，Ctrl-] 关闭
./scripts/terminal.sh --resume <会话编号>  # 只恢复原会话
./scripts/install-apk.sh /电脑上的路径/app.apk
./scripts/android.sh --remote
```

`install-apk.sh` 支持新装、保留数据升级及 base + split APK；先上传和校验，再提交安装，最后核对已安装 APK 的 SHA-256。更新手机工位自身会自动拉起后台服务、打开主页并核对远程连接恢复；仅需后台时用 `./scripts/install-apk.sh --no-open <APK>`。`verified` 表示 APK 一致，`completed` 才表示整个安装与恢复流程完成。签名不同或版本回退时返回错误，不自动卸载。adb 已经连着手机时，默认 `android.sh` 走本地安装；没有本地连接时才远程更新。`--adb` 指定本地安装，`--remote` 只走远程。完整用法与结果查询见 [remote-ops.md](docs/remote-ops.md)。

## 文件

读改内部存储里的普通文件，走手机上「手机工位」的 MCP。菜单栏的「MCP服务」，或 `./scripts/mcp.sh`，打开固定的本机网关地址并给出 `Authorization` 头。网关优先走 adb，无线断开时切到已配置的中继；完整 adb 与本地投屏、录屏脚本仍需本地 adb，Mac 的远程实时投屏与录屏见 [远程屏幕](docs/history/remote-screen.md)，远程 shell 和安装升级见 [远程命令与安装](#远程命令与安装)。远程通道转发手机工位已有的 MCP 工具。Android 69 / Mac 32 / 中继 5 增加控制长连接及通知、剪贴板变化订阅，旧版兼容与部署状态见 [远程控制与事件](docs/history/remote-control.md)。手机与 Mac 可各自配置；通过 adb 同时配置或清除两端资料时才需要 adb 在线。

Mac 19 起，`./scripts/mcp.sh clients create '资料读取' status,files.read` 可生成独立客户端令牌，按需授予状态、文件读写或 shell 权限；`clients list` 查看，`clients revoke <编号>` 撤销。创建时只显示一次令牌，详细范围见 [客户端权限](docs/mcp-clients.md)。

需要通过本地或远程通道执行 shell 命令时，在手机上启动 Shizuku 13 或更新版，并在「手机工位 → 权限 → Shizuku」允许使用。`station_shell_status` 检查是否可用，新客户端用 `station_shell_start` 提交有编号的后台任务，再用 `station_operation_status` 查询结果；`station_shell_exec` 保留给旧客户端。这类单次命令默认执行 10 秒，最长 60 秒，标准输入关闭。交互终端使用独立的 `terminal.sh`，保留目录与环境；断线 60 秒或会话运行 1 小时后清理进程。提交应答丢失后只查询原编号，不重新执行。非 root 手机重启后需要重新启动 Shizuku，之前的应用授权仍保留。参数和权限边界见 [MCP 文档](docs/mcp.md#shizuku-shell)。

远程通道默认未配置，没有内置服务器地址。手机「连接设置 → 远程连接 → 远程接入」填写 HTTPS 地址、SPKI SHA-256 证书指纹和手机令牌；Mac「连接设置 → 远程接入」填写相同地址、指纹和另一枚电脑令牌，点「保存 Mac 配置」。两端均可独立配置，无需 adb。Mac 勾选「同时配置手机」后，可通过已连接的 adb 一次保存两端资料。地址支持域名或 IP、可选端口和路径，例如 `https://relay.example.com/station`。中继需要实现手机工位的转发协议，见 [docs/mcp.md](docs/mcp.md)；任意 MCP 服务器不能直接代替它。已有配对在更新后保留。

Android 64 起，远程连接默认只允许查看状态。当前授权入口在手机「权限与检查 → 远程访问范围」（65 版称「远程权限」），远程通道页保留摘要与入口；分别开启文件、剪贴板与通知、手机控件与提醒、投屏与操控、Shell 与安装。Mac 27 各功能会说明缺少的权限，并提供处理入口。Mac 不能代替手机授权；首次配置、旧版升级和更换中继资料后，高权限能力默认关闭。APK 安装还需要文件读写，截屏下载还需要文件读取。关闭权限会阻止旧排队任务启动并结束远程投屏、终端，已执行的操作无法撤回。中继仍须可信，详见 [远程安全与授权](docs/security.md)。

```bash
./scripts/mcp.sh
./scripts/mcp.sh status
./scripts/mcp.sh status --safe
./scripts/mcp.sh profile
./scripts/mcp.sh stop
./scripts/mcp.sh desktop https://relay.example.com '<SPKI-SHA256>'
./scripts/mcp.sh forget-desktop
./scripts/mcp.sh pair https://relay.example.com '<SPKI-SHA256>'
./scripts/mcp.sh unpair
```

自动化调用可用 `./scripts/mcp.sh call` 从标准输入提交 JSON-RPC，凭据在进程内部读取，不进入命令参数或输出。`status --safe` 查看已有网关状态且不输出令牌、不刷新 adb。AI 需要启动服务时用 `./scripts/mcp.sh >/dev/null`，再调用这两个入口，示例见 [MCP 步骤](.agents/skills/phone-mcp/SKILL.md)。

示例域名需换成自己的中继地址，指纹需换成服务器公钥的实际 SHA-256。`profile` 只读地址与证书指纹，不输出令牌。`desktop` 隐藏提示输入一枚电脑令牌，只配置此 Mac；`forget-desktop` 只清除此 Mac。`pair` 会隐藏提示输入手机端和电脑端两枚令牌，并通过 adb 同时配置两端。手机端令牌加密存入 Android Keystore，电脑端令牌存入 macOS 钥匙串。`stop` 同时关 MCP 和远程通道但保留配对；`unpair` 清除两端配对凭据。

手机「首页 → MCP 服务 → 本地 MCP 接入」控制本地接入；远程连接独立开关，启用或保存远程配置不会改变本地接入的选择；首页「暂停」停用整个手机工位并保留设置。Mac「停止手机 MCP 服务」与 `mcp.sh stop` 会同时关闭本地接入和远程通道；手机本机地址在 MCP 页的「接入信息与说明」中展开查看。下拉栏那条常驻通知里能看到 MCP 开没开，不另起一条。电脑上的统一网关地址在菜单栏显示，授权头通过「复制 Authorization」获取，或以脚本当次输出为准。删掉的文件不进回收站。改已经存在的文件要带上一次读到的 `targetVersion`。

写入、删除、移动和复制之后会请系统再扫这些路径，相册和文件列表跟着更新。`station_file_access_policy` 里有截图、相机、下载、文档、电影、录音，以及交接用的 `Download/手机工位/inbox` 和 `outbox`。这两个目录不会自动创建。`station_storage_summary` 看剩余空间和这几个目录的体积。`station_device_status` 只读连接类型、电量、响铃、Wi-Fi 是否连着、调试开关和息屏。`station_stay_awake` 只做开或关，数值和 `stay-awake.sh` 相同。`station_notify` 走和 `notify.sh` 一样的提醒。`station_clipboard_get` 读取手机文字，`station_clipboard_set` 写入文字；共享设置和自动同步见 [共享剪贴板](#共享剪贴板)。`station_file_open` 用系统查看器打开一个已有文件。做法、工具和这台手机上的验证记录在 [docs/mcp.md](docs/mcp.md)。

### 图库里的截图

手机相册里的截图在内部存储的 `Pictures/Screenshots`。同目录的 mp4 是录屏。

判断哪些可以删，不在 `scripts/` 里。标准在 [docs/screenshot-cleanup.md](docs/screenshot-cleanup.md)。在仓库根目录运行：

```bash
python3 .agents/skills/screenshot-cleanup/scripts/cleanup.py
python3 .agents/skills/screenshot-cleanup/scripts/cleanup.py list 游戏
python3 .agents/skills/screenshot-cleanup/scripts/cleanup.py dupes
```

这三条只统计和列名单，不删除。点名类别或名单之后，用手机上「手机工位」的文件工具删，见 `.agents/skills/screenshot-cleanup/SKILL.md`。

这是手机相册里已经存着的截图。电脑这一次抓下来的画面，见 [截取当前画面](#截取当前画面)。

## 屏幕

本地投屏和录屏用 [scrcpy](https://github.com/Genymobile/scrcpy)，截屏脚本用 adb 的 `screencap`。菜单栏主页上有同样的入口。这三个脚本都会先走 `connect.sh`；投屏与录屏的额外参数原样传给 scrcpy。Mac App 在只有远程连接时，也可实时投屏并录屏（Mac 25、手机 63、中继 3），见 [远程屏幕](docs/history/remote-screen.md)；截屏、保持亮屏和手电筒见 [远程控件](docs/remote-controls.md)。

窗口开着时，scrcpy 的 `--stay-awake` 会让充电中的手机暂时不熄屏。关掉窗口之后，息屏仍按系统设置。要一直亮着，用 [保持亮屏](#保持亮屏)。

系统提示「不允许截屏」的界面，截屏、投屏和录屏都是黑的。那是应用给窗口加了安全标记。在这台 Android 15 上，换采集命令也读不到那一层。

### 投屏

```bash
./scripts/mirror.sh
```

关掉窗口就停止。

### 录屏

```bash
./scripts/record.sh
./scripts/record.sh ~/Movies/scrcpy/demo.mp4
```

一边投屏一边录。默认文件在 `~/Movies/scrcpy/日期时间.mp4`，扩展名也可以是 `.mkv`。结束时关闭窗口，或在运行它的终端按 `Ctrl+C`，文件才会收好。

### 截取当前画面

```bash
./scripts/screenshot.sh
./scripts/screenshot.sh ~/Pictures/scrcpy/demo.png
```

保存 PNG，并用预览打开。默认目录是 `~/Pictures/scrcpy/`。Mac App 的「截取画面」在无 adb 时使用远程 MCP：手机需要运行并授权 Shizuku、允许所有文件访问；传回的 PNG 会校验后保存到同一 Mac 目录，并出现在「最近文件」。

这是电脑这一次抓下来的画面。手机相册里已经存着的截图，见 [图库里的截图](#图库里的截图)。

### 保持亮屏

```bash
./scripts/stay-awake.sh
./scripts/stay-awake.sh off
```

`on` 把息屏时间设为 `2147483647` 毫秒（约 24.8 天），充电（交流电、USB、无线充）时不熄屏。Android 60 起，开启前由手机应用持久保存原设置，`off` 恢复原值；重复开启不覆盖备份，中途手动改过的值会保留。旧版本遗留的常亮没有原值记录，首次关闭仍回退到 60 秒/充电掩码 0。这是系统设置，不是投屏窗口附带的那一次常亮。脚本与 MCP 共用这份记录，需要 Android 60 或更新版及已授予的写系统设置权限。Mac App 的同名开关也支持远程连接，不要求 Shizuku。失败恢复与升级边界见 [远程控件](docs/remote-controls.md#亮屏原设置恢复)。

## 准备

| 命令 | 用在 | 没有时 |
| --- | --- | --- |
| `adb` | 本地连接、配对、屏幕、闪光灯、手机麦克风及首次安装 | `~/Library/Android/sdk/platform-tools/adb`，或加入 `PATH` |
| `scrcpy` | 投屏、录屏；本地截屏使用 adb | `brew install scrcpy`。脚本不会自己装 |
| `ffmpeg` | `notify.sh --shell` | `brew install ffmpeg`。默认铃声由手机上的应用播放，用不到它 |
| `python3` | 发现设备、配对、MCP 通知、远程 shell/安装、闪光灯跟随声音 | 系统自带 |
| `node`、`npm` | `pair-qr.sh` | 先准备 Node.js 与 npm；首次运行自动安装的是二维码依赖，放在 `lib/node_modules`，这个目录不入库 |
| `swiftc` | Mac App 构建、`torch.sh beat` | 由 Command Line Tools 提供；跟随声音没有程序或源码较新时会自己编译 |
| `go` | Mac App、MCP 网关与 Android PTY 构建 | Go 1.23 或更新版；已打包 App 运行时不用它 |
| `javac`、Android SDK | Android APK 构建，包括 Mac App 的随包 APK | OpenJDK 17 或更新版、Android 35 平台与 build-tools，见 [构建说明](docs/adb-keep.md#构建) |

`android` 不参与上面这些脚本。装它和它能做的事见 [docs/android-cli.md](docs/android-cli.md)。

每个脚本都支持 `-h`。`lib/` 是这些脚本的内部实现，不用直接跑。接上手机见 [连接](#连接)。

## 连接

这一节是本地 adb 的连接与配对。闪光灯、屏幕和首次安装需要一台 adb 在线设备；文件、剪贴板、默认会话提醒和远程 shell/安装也可经已配置的远程中继访问。走 adb 时，`adb devices` 里要有一行状态是 `device`。多台不同手机在线时，脚本使用菜单栏记住的那一台；没有选择就停下来。无线调试的配对和连接是两步。配对端口和连接端口不是同一个；重启无线调试后，连接端口会变。系统说明见 [adb：通过 WLAN 连接](https://developer.android.com/tools/adb#wireless)。

### 查看状态

```bash
./scripts/status.sh
```

USB 在线时，序列号不带端口。无线在线时，`status.sh` 会印出当前的局域网地址和端口，以它为准。`scripts/diagnose.sh <空目录>` 只写本机说明和网关日志尾部的脱敏副本，不连接手机，也不把内容打到终端。

### 接上

作者这台电脑和 PGT-AN20 已经配对过。USB 已经在线时，不用再配，也不用再连无线。换一台电脑，或手机把这台电脑删掉之后，用下面的「第一次配对」。

```bash
./scripts/connect.sh
./scripts/connect.sh 192.168.0.103:37135
```

不带参数时：已经有在线设备（USB 或无线），就只去掉重复连接；一台都没有，就用 mDNS 找局域网地址。第二行是自己指定地址，`192.168.0.103:37135` 只是示例。

PGT-AN20 上也验证过：手机开着 VPN、页面显示 `172.19.0.1` 时，仍能通过 mDNS 找到真实 Wi-Fi 地址并连接。如果 `status.sh` 能发现局域网地址、`route -n get <IP>` 显示走 Wi-Fi 接口、`nc -vz -G 3 <IP> <端口>` 成功，但 adb 报 `No route to host`，先运行 `adb kill-server`、`adb start-server`，再运行 `./scripts/connect.sh`。本次这种情况重启电脑上的 adb 后恢复，无需重新配对；重启会中断这台电脑的其他 adb 会话。

已经有一台在线设备时，再手动 `adb connect` 一次，会另开一条 TLS 并挤掉原来的无线会话，手机反复弹出「无线调试已连接」，列表里也会变成两台，后面的脚本会拒绝继续。这台 PGT-AN20 还会同时广播一个带空格和 `(2)` 的实例名；adb 37 解析它时会把整个 adb 服务打退，菜单栏重连后又弹一次。脚本和菜单栏启动 adb 时会关掉 adb 自带的 mDNS，发现仍由本仓库的 dns-sd 完成。

### 断开

```bash
./scripts/disconnect.sh
./scripts/disconnect.sh 192.168.0.103:37135
```

只断无线，USB 不动。不带参数断开全部无线连接。带上地址只断一条。

### 第一次配对

菜单栏在「发现了无线调试、但连接失败」时会自己出示二维码。还没配对，或手机把这台电脑删掉之后，也可以用下面两个脚本。页面上的 IP 和端口每次打开都会变，不用抄。

二维码：手机打开「开发者选项 → 无线调试 → 使用二维码配对设备」，然后：

```bash
./scripts/pair-qr.sh
```

扫完停几秒。

配对码：先打开「使用配对码配对」，停在那个页面，再把 6 位数字传进来。`424380` 只是示例：

```bash
./scripts/pair-code.sh 424380
```

### 地址

无线调试页面上的 `172.19.0.1` 不要拿来 `adb pair` 或 `adb connect`。那是 VPN 地址。这台 Mac 上的 Clash 会把 `172.19.0.0/16` 送进隧道，握手报 `protocol fault`。用局域网地址，例如 `192.168.0.103`，并且路由不能走 `utun`。

## 公网中继源码与发布

公网中继现在与两端客户端一起维护，源码在 [server/relay](server/relay/README.md)，本机网关仍在 `lib/remote-gateway/`。通用配置与 systemd 模板随源码发布，真实主机资料、凭据和私钥留在部署侧。

```sh
./scripts/build-relay.sh
```

该入口运行服务端回归并生成 Linux/amd64 程序和发布回执，不部署。Mac 20 支持中继 2 的持久会话编号；先升级 Mac，再升级中继，保留原配对。协议、隔离验收与回滚限制见 [中继合约](docs/history/relay-contract.md) 和 [发布记录](docs/releases.md)。

## 本机检查

开发时运行 `./scripts/check.sh`，统一检查文档镜像、项目 Skill 入口、脚本语法、Python/Java/Go race/Swift 测试、真实中继 TLS 联合合约和 Mac 全量源码编译。依赖 Python 3.10+、zsh、Go 1.23+、JDK 17+ 和 macOS Command Line Tools；无 Android SDK 也可运行。其他平台用 `./scripts/check.sh --core`，明确排除 Swift。

检查只使用临时产物与测试数据，不连接手机、不启动真实网关、不读发布签名。Android 资源和 APK 打包仍用 `lib/android/build.sh`；可安装 Mac 包用 `scripts/build-mac-app.sh`。CI 使用同一检查入口，范围及尚未覆盖的设计边界见 [验证说明](docs/validation.md)。

## 给 AI 的步骤

人看的用法是上面各节。下面是这个仓库里给 AI 的步骤。

| 做什么 | 步骤 |
| --- | --- |
| 安装或卸下全局会话提醒 | `.agents/skills/agent-notify/SKILL.md` |
| 手机文件、剪贴板、Shizuku shell 与远程 APK 安装更新 | `.agents/skills/phone-mcp/SKILL.md` |
| 判断图库截图能不能删 | `.agents/skills/screenshot-cleanup/SKILL.md` |

功能选择、系统权限和远程访问的关系见 [功能开关](docs/features.md)。
