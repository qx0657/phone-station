# 三端发布、部署与回滚

一份源码提交不代表三端都已运行它。每次发布记录源码提交、组件版本、产物 SHA-256、检查结果、安装结果及服务恢复结果。真实部署回执保存在私有运维记录中，不提交凭据或个人配置。

## 2026-12-20 Android 87 与 Android 88 内置特权服务实装

在 `main` 工作区（未提交、未推送）新增 Android 内置特权服务（Android 12+ 回环无线调试配对 + `STLS` 自宿主 UID 2000 守护进程 + 独立「自动保持特权服务」开关，保留 Shizuku 13+ 回退），并修复 `FileMcpService.closeLink()` 主线程关套接字崩溃及 `StationNotifications.enter()` 前台状态重申。Mac 应用与中继 6 未改。

- **Android 87（已于同日安装并完成重启自启验收）**：荣耀 `PGT-AN20`（Android 15）通过本地无线 adb 增量安装 Android 87，手机 `base.apk` 与当时 `build/phone-app.apk` 的 SHA-256 均为 `2c22bf3232e3a226fc5ff1d7e973bdd5b6c174be155cf48cec5e1ee8af6d69c5`。安装前 `./scripts/check.sh --changed` 通过（28.0 秒）。在 Shizuku 完全停止状态下完成一次 6 位本机配对、86→87 自动交接及完整重启自启验收（重启后 `KeeperService` / `FileMcpService` 均为 `isForeground=true`，`dev.phonestation:station_helper` 以 `uid=2000(shell)`、`PPID=1` 自动恢复，`./scripts/shell.sh --status`、`shell.sh --json` 与 `install-apk.sh --check` 均通过）。
- **Android 88（已增量安装至手机并完成暂停／恢复与重启首次直启验收）**：针对 87 版开机高负载下前两次拉起超时的问题，88 版在启动命令前加入 `trap '' HUP;` 防 PTY 关闭 `SIGHUP` 竞态、启动后立即关闭临时 TLS 连接，并将冷启动注册等待由 5 秒放宽至 10 秒。安装前 `./scripts/check.sh --changed` 通过（27.9 秒，含 `LocalAdbProtocolTest` 与 `BuiltInHelperPolicyTest`）。经已有无线 adb `192.168.0.100:42333` 执行 `./scripts/android.sh --adb` 增量安装成功，保留应用数据（`firstInstallTime=2026-12-12 15:26:39`，`lastUpdateTime=2026-12-20 10:31:25`）。手机 `base.apk` 与本机 `build/phone-app.apk` 字节一致：大小 `5,945,171` 字节，SHA-256 `abb0a0b101860cc9e84d70b21fbfbb62547fff5a177b7686c0876d5fbb656171`。`WRITE_SECURE_SETTINGS`、`CHANGE_WIFI_MULTICAST_STATE` 与 `MANAGE_EXTERNAL_STORAGE` 均保持已授权。安装后 `dev.phonestation` 切至进程 `22528`，`KeeperService` 与 `FileMcpService` 均为 `isForeground=true`；内置守护进程在无 Shizuku 状态下自动完成 87→88 交接（PID `16591` → `22688`，`PPID=1`、`uid=2000(shell)`、`v=88`）。随后真机复测总开关暂停／恢复联动（主进程 `22528` 无崩溃，守护进程先停后一次拉起为新 PID `23717`，TLS 仅 42 ms，两项前台服务与本地/远程链路均恢复）以及完整重启自启（`load average: 22.54` 下 `dev.phonestation` PID `15186` 自启，`10:36:58.922` 首次 TLS 连接 24 ms 断开，`10:36:59.562` 守护进程 PID `15292` 完成注册，**1 次直启、0.64 秒、零重试**，本地 184 ms 与已验证远程 206 ms 均在线，`./scripts/shell.sh --status`、`shell.sh --json` 与 `install-apk.sh --check` 均通过，Shizuku 进程数为 0）。尚未真机验收：先无 Wi-Fi 开机后再接入可信 Wi-Fi 的恢复。详见 [验证记录](history/validation.md#2026-12-20-android-87-内置特权服务与重启自启)。

## 2026-12-14 重构批次没有发布

这一批只停在测试构建。没有正式签名，没有设备资料，三端安装包和逐批开关走查记为待验。没有发布，没有切流，没有替换正在使用的 Mac 应用。

Mac 安装协调不再读取 `managedInstallEnabled`，缺省就是启用。设计名 `fileBackedDownloadEnabled` 没有对应的运行时开关；原件下载走 OriginalFile，旧的字节适配器在分配前拒绝超过 8 MiB。照片、应用和清理已从产品去掉。未发布的那一批曾写过：Mac 清理不再读取 `cleanBatchEnabled`；Android `StorageClean.writesEnabled` 默认 true，也就是 `cleanBatchWritesEnabled`；测试把 `writesEnabled` 写成 false 时新的 execute 不执行。图库生产曾写成 `SHARED`，`LEGACY_ONLY` 只留给测试显式指定，Mac 照片页曾默认 `preferV2`。这些路径不在现行源码里。这次没有安装。

清单核对版本、架构和摘要。摘要、架构或版本对不上，或者清单把自己标成已发布，验证就失败，打包脚本停止，不继续分发。Swift 独立测试的文件和依赖只从 `lib/check.py` 的 `MAC_TESTS` 读出。`ConnectionStatusTest` 仍用除应用入口外的全量源码。Android 打包前对照自动发现的测试、`lib/android/build.sh` 的编译和运行名单，以及平台 APK 源码。唯一的例外是 `MicrophoneAgentCoreTest.java`：它在 `lib/android/microphone`，单独编译，不进平台 APK。

## 2026-12-13 Mac 86 文件页拖放

在 `qx0657/mac-drag`（基线 `71bd05a`）执行 `scripts/install-mac-app.sh`，退出码为 0。`CFBundleVersion` 仍是 86。安装前 `scripts/check.sh --scope mac` 通过，耗时 22.4 秒。没有改 Android，没有动中继。麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。没有重装音频组件。钥匙串辅助程序按未变化复用。源码此时还未提交。[验证记录](history/validation.md#2026-12-13-文件页拖放)

Mac 0.1.0 (86) 安装包大小 43,709,846 字节，整包摘要 `32a2d72174e19b0f314955ebcd1e861fe654ec2740529794c39a4313de66bbd8`。旧包归档为 `~/Library/Application Support/Phone Station/Backups/手机工位-20261213-092227-1b7c6ff3.zip`。新进程 97672 于 2026-12-13 09:22:28 从 `/Applications/手机工位.app` 启动。替换后有一瞬间设备列表为空，随后仍是 `192.168.0.100:40099` 的 PGT-AN20。没有执行 `connect.sh`，没有改 `adb_wifi_enabled`。文件页拖放用临时文件在这版上拖过：访达复制保留了 Mac 原文件，Command 移动删掉了 Mac 原文件，收件夹里完成了一次移动和一次 Option 复制。临时文件测完已删除。

## 2026-12-12 Mac 81 运行中切换镜头

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）把 `CFBundleVersion` 从 80 改为 81，执行 `scripts/install-mac-app.sh`，退出码为 0。打包包含 `CameraSessionTest` 与 Mac 应用编译。完整 `scripts/check.sh` 这次没有跑完。没有改 Android，没有动中继。麦克风包生成时仍有签名写入被拒绝，安装包仍然写出。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-外设页运行中切换镜头)

Mac 0.1.0 (81) 安装包大小 42,006,644 字节，整包摘要 `6f4fe79bdb576e7da348fdba558fa14259a076806b6096b91961970d9820274c`。旧包归档为 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-142544-a18e0e76.zip`。新进程来自 `/Applications/手机工位.app`。替换后无线 adb 仍是 `192.168.0.100:43495` 的 PGT-AN20。外设页在共享中从后摄切到前摄，OBS 虚拟摄像头没有退出；停止后镜头客户端为空。

## 2026-12-12 Mac 80 与 Android 83 无线恢复

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）把 Android 构建号与版本名从 82 改为 83，通过已有无线 adb `192.168.0.100:43495` 执行 `./scripts/android.sh --adb`。随后把 `CFBundleVersion` 从 79 改为 80，执行 `scripts/install-mac-app.sh`，退出码为 0。安装前 `scripts/check.sh --scope docs` 通过。完整 `scripts/check.sh` 这次没有跑。打包包含 Swift 测试、网关测试、Android 测试和 Mac 全量编译，`ReconnectPolicyTest`、`ConnectionStatusTest` 与 `WirelessBeaconTest` 通过。没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`，没有连接广播里的 `(2)` 端口。中继 6 未改。音频组件没有重装。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-80-与-android-83-无线恢复)

Mac 0.1.0 (80) 安装包大小 41,771,387 字节，整包摘要 `0e303a34112c348f08bf788e3658e1740e4bae81e8e617463c8dc3ab131872a3`。安装脚本核对了深层严格签名，安装后再核对一次仍通过。旧 Mac 79 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-132159-d1aefa08.zip`，压缩包大小 22,161,749 字节，SHA-256 `7eb46d7c86c0bc7c09faaee6c22ec749beb3d0e932925b67f052048e7168191f`。归档内的版本号是 0.1.0 (79)。新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。替换后 `adb devices -l` 仍是 `192.168.0.100:43495` 的 PGT-AN20。网关 ready，模式 remote，本地在线，往返约 196 毫秒；远程在线且已验证，往返约 186 毫秒。局域网在听 `192.168.0.102:49211` 与 `192.168.0.103:49211`，直连还没有在线。麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。钥匙串辅助程序按未变化复用。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-80/`。

Android 83 增量安装成功，保留数据。首次安装时间仍是 2026-12-12 15:26:39，设备记录的更新时间是 2026-12-13 02:20:45。手机 `base.apk` 大小 5,784,166 字节，SHA-256 `a92e11cfd536abb1112019878cf2805ec6eb51b0773c72b5519f12bfcebca15a`，与当时的 `build/phone-app.apk` 字节相同。Mac 打包随后写出的 APK 与包内副本都是 SHA-256 `98d3b9965ff051dbdc797586a02c1b726d9006beb6210662569f347ec8bdc99b`，同样 5,784,166 字节。59 个条目的内容和手机包一致，整包摘要不同只来自 zip 时间戳，没有再装一次。`KeeperService` 与 `FileMcpService` 均在前台，进程 14056。助手进程以 shell 身份在跑，进程 14282。`MANAGE_EXTERNAL_STORAGE` 为 allow。`CHANGE_WIFI_MULTICAST_STATE` 与 `WRITE_SECURE_SETTINGS` 已授予。横幅通知已经是高重要程度，安装脚本没有打开系统设置。回执位于 `build/.phone-station/deployments/android-83/`。

## 2026-12-12 Mac 79 默认终端

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (79)。`CFBundleVersion` 已从 78 改为 79，再执行 `scripts/install-mac-app.sh`，退出码为 0。安装前 `scripts/check.sh --scope docs` 通过。完整 `scripts/check.sh` 这次没有跑。打包包含 Swift 测试、网关测试、Android 测试和 Mac 全量编译，`CommandSessionTest` 通过。安装包大小 41,768,220 字节，整包摘要 `0fcaeb0cdcaae863ddaeacb22d09ea29d01431f118f28556cee45edf07c8c742`。安装脚本核对了深层严格签名。旧 Mac 78 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-124928-91ca6b84.zip`，压缩包大小 22,150,701 字节，SHA-256 `4591148f6c8c22edbf0ede622d5ec4531d30516d56c2d8e8cadc2e069a87525a`。归档内的版本号是 0.1.0 (78)。

新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。替换后设备列表是空的，菜单栏自动连接失败了三次；当时局域网广播是 `192.168.0.100:38217`。随后用已安装的 `connect.sh` 连上 `192.168.0.100:43495` 的 PGT-AN20。没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`，也没有再连广播里的那条。网关一度本地在线，随后本地掉线，接着又回到本地在线。核对结束时本地仍在线，往返约 290 毫秒，本地重连 2 次。远程仍在确认，还没有验证。局域网直连在听，还没有在线。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。钥匙串辅助程序按未变化复用。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。Android 82 与中继 6 没有重装、没有改。包内 APK 摘要 `307f75216348f03fefd9336bbc36310a9cef0b0c56517b95a32880232f9936e2`，大小 5,784,166 字节，与 `build/phone-app.apk` 相同；这次没有和手机上的安装包对照。

Shell 按 Launch Services 里 `public.unix-executable` 的 Shell 角色打开。这台 Mac 上该角色是 iTerm。打开后的面板读到投屏、截图、录屏、找手机、亮屏、Shell 和快捷命令。Shell 的悬停是：在「iTerm」里打开，序列号已经绑上。没有点按 Shell，没有打开右键菜单。VoiceOver 和硬件 Esc 没有验收。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-79/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-79-默认终端)

## 2026-12-12 Mac 78 控制中心 Shell

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (78)。`CFBundleVersion` 已从 77 改为 78，再执行 `scripts/install-mac-app.sh`，退出码为 0。安装前 `scripts/check.sh --scope docs` 通过。完整 `scripts/check.sh` 这次没有跑。打包包含 Swift 测试、网关测试、Android 测试和 Mac 全量编译，`CommandSessionTest` 通过。安装包大小 41,656,517 字节，整包摘要 `79e2d0226a871e4942279ef67ea214a7c1576eac03dde503c7a174112cc14397`。安装脚本核对了深层严格签名。旧 Mac 77 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-123424-f4892ba7.zip`，压缩包大小 22,134,507 字节，SHA-256 `47b565dabfd4a74a137c75ff7d9847b9701bf97803d2e8f65d1e71970fcad95b`。归档内的版本号是 0.1.0 (77)。

新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。网关 ready，模式 local，本地在线，往返约 130 毫秒；远程在线且已验证，往返约 195 毫秒。局域网直连已在线。替换后设备列表曾短暂为空，随后仍是 `192.168.0.100:43495` 的 PGT-AN20。没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。钥匙串辅助程序按未变化复用。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。Android 82 与中继 6 没有重装、没有改。包内 APK 摘要 `425ac0b0e91cf32bc8b5645d18b5b3b0676449ce30449b86464c567b1b8b85fe`，大小 5,784,166 字节，与 `build/phone-app.apk` 相同；这次没有和手机上的安装包对照。

控制中心第六格是 Shell，面板不再单列「在终端中打开 shell」。打开后的面板读到投屏、截图、录屏、找手机、亮屏、Shell 和快捷命令。没有点按 Shell，没有打开右键菜单。VoiceOver 和硬件 Esc 没有验收。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-78/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-78-控制中心-shell)

## 2026-12-12 Mac 77 目录列表

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (77)。`CFBundleVersion` 已从 76 改为 77，再执行 `scripts/install-mac-app.sh`。第一次打包读到正在变化的 `McpSession.swift`，在替换应用之前停止，当时安装目录仍是 Mac 76。重跑后退出码为 0。安装包大小 41,647,959 字节，整包摘要 `7d60e73b1dde5304542e1275c80c6802596e9b3cf709969440d4edc788da8f97` 与安装后的目录树摘要一致，严格深层签名验证通过。旧 Mac 76 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-122332-6d15b50c.zip`，压缩包大小 22,128,826 字节，SHA-256 `08cfb4287bf87f281f9ec9afcbf93e6f6b5934996259edc52e5a3f887101f293`。归档内的版本号是 0.1.0 (76)。

重跑的打包包含 Swift 测试、网关测试、Android 测试和 Mac 全量编译，`DirectoryListingTest`、`FileOpsTest`、`MediaLibraryTest` 与 `AdbDeviceStreamTest` 通过。这次没有跑完整 `scripts/check.sh`。新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。手机再次安装之后，网关 ready，模式 local，本地在线，往返约 147 毫秒；远程在线且已验证，往返约 299 毫秒。局域网监听开着，直连已在线。只读 `device_status` 返回型号 PGT-AN20、`appVersion` 82、`verified` 为 true。

替换后 `adb devices -l` 仍列出 `192.168.0.100:43495` 的 PGT-AN20，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。钥匙串辅助程序按未变化复用。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。同一轮已把 Android 82 装到手机，见下一节。Mac 包内 APK 摘要 `e949d4fd6273818d60308f862d2bdf9c406dcf1acd98592cde351b98386460b5`，大小 5,784,166 字节。它和最终装到手机上的 `base.apk` 条目内容一致，有 14 个 zip 条目时间戳不同，整包摘要因此不同。中继 6 未改。文件页没有在安装后打开，也没有在这版上重新计时列目录。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-77/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-77-与-android-82-目录列表)

## 2026-12-12 Android 82 目录列表

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）将 Android 构建号与版本名从 81 改为 82，通过已有无线 adb `192.168.0.100:43495` 执行 `./scripts/android.sh --adb`。没有新建第二条连接，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。完整 Android 构建和打包内测试通过，包含 `DirectoryListingTest`、`FileOpsTest` 与 `MediaLibraryTest`。增量安装成功。首次安装时间仍是 2026-12-12 15:26:39，设备当时记录的更新时间是 2026-12-13 01:21:08。那一份 `base.apk` 大小 5,784,166 字节，SHA-256 `387494793c611b7cd8d6449cf8c09c06b0d91d459433abb89869b5b2817188cc`。`KeeperService` 与 `FileMcpService` 当时都在前台，进程 25949。

Mac 打包随后写出的 APK 在 `assets/ui-en.json` 上与这份手机包不同：手机包仍是旧的局域网英文，Mac 包与当前 `app/i18n/en.json` 一致。因此用同一条无线 adb 又执行了一次 `./scripts/android.sh --adb`。第二次增量安装成功，设备记录的更新时间是 2026-12-13 01:27:32，首次安装时间不变。手机上的 `versionCode` 与版本名仍是 82。最终 `base.apk` 与当时的 `build/phone-app.apk` 字节相同，SHA-256 `0c6e129b27ff6af898afb0ece12e701640aa0cdfe73f49cb607746237e0cbbf3`，大小 5,784,166 字节。`KeeperService` 与 `FileMcpService` 均在前台，进程 27898。助手进程以 shell 身份在跑，进程 28152。`MANAGE_EXTERNAL_STORAGE` 为 allow。横幅通知已经是高重要程度，安装脚本没有打开系统设置。

`files_list` 在 Shizuku 13+ 已经以 shell 或 root 运行并完成授权时，由助手进程列出一层目录，不执行 sh，也不执行 ls。这次没有调用 LIST，也没有计时。本机 adb 在线时，已安装的 Mac 77 文件页仍走 sync。局域网直连在线，本地与已验证的远程通道都在线。只读 `device_status` 确认为 PGT-AN20、`appVersion` 82、`verified` 为 true。这次没有打开文件页。源码未提交或推送。回执位于 `build/.phone-station/deployments/android-82/`。[验证记录](history/validation.md#2026-12-12-mac-77-与-android-82-目录列表)

## 2026-12-12 Mac 76 目录列表

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (76)。`CFBundleVersion` 已从 75 改为 76，再执行 `scripts/install-mac-app.sh`。安装包大小 41,622,765 字节，整包摘要 `f7859510dcc499843dab0ad496ca3951051b2ccfda9267dc9ece7cde26fb4ef3` 与构建清单一致，严格深层签名验证通过。旧 Mac 75 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-112050-2fc98c29.zip`，压缩包大小 22,112,899 字节，SHA-256 `4a69ad3b7136bc00f81ad3d2fe28ffbf25144d4e577a461ec5291ebc08ff8a88`。归档内的版本号是 0.1.0 (75)。

安装脚本退出码为 0。打包包含 Swift 测试、网关测试、Android 测试和 Mac 全量编译，`FileOpsTest` 与 `MediaLibraryTest` 通过。这次没有跑完整 `scripts/check.sh`。新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。网关 ready，模式 remote，本地在线，往返约 475 毫秒；远程在线且已验证，往返约 853 毫秒。局域网监听开着，直连已在线。只读 `device_status` 返回型号 PGT-AN20、`appVersion` 81、`verified` 为 true。

替换后 `adb devices -l` 仍列出 `192.168.0.100:43495` 的 PGT-AN20，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。同一轮已把 Android 81 装到手机，见下一节。Mac 打包随后又写出一份 APK，摘要 `3e7e7790640029f8b5401e461ce1dcf998c210576ce0b45b4fd7ce1df7b0d093`，大小仍是 5,780,070 字节，放进安装包和 `build/phone-app.apk`。它和手机上的 `base.apk` 条目内容一致，有 14 个 zip 条目时间戳不同，整包摘要因此不同，没有再次安装。中继 6 未改。文件页没有在安装后打开。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-76/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-76-与-android-81-目录列表)

## 2026-12-12 Android 81 目录列表

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）将 Android 构建号与版本名从 80 改为 81，通过已有无线 adb `192.168.0.100:43495` 执行 `./scripts/android.sh --adb`。没有新建第二条连接，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。完整 Android 构建和打包内测试通过，包含 `FileOpsTest` 与 `MediaLibraryTest`。增量安装成功。首次安装时间仍是 2026-12-12 15:26:39，设备记录的更新时间是 2026-12-13 00:18:44。手机上的 `versionCode` 与版本名均为 81。已安装 `base.apk` 大小 5,780,070 字节，SHA-256 `ae60c03d7290e0bea33e5d3395ee5a30942068d78f021cabd46b5740b93455b7`。`KeeperService` 与 `FileMcpService` 均在前台，进程 12462。`MANAGE_EXTERNAL_STORAGE` 为 allow。

手机只 stat 请求的那一页。Mac 浏览器请求 400 条；省略 limit 的调用仍是 48 条。局域网直连在线时，已安装的 Mac 76 网关把 `file.list` 送到直连，调用前不再 ping adb 转发。这次没有打开文件页，也没有计时列目录。源码未提交或推送。回执位于 `build/.phone-station/deployments/android-81/`。[验证记录](history/validation.md#2026-12-12-mac-76-与-android-81-目录列表)

## 2026-12-12 Android 80 找手机停铃卡片

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）将 Android 构建号与版本名从 79 改为 80，通过已有无线 adb 执行 `./scripts/android.sh --adb`。完整 Android 构建、打包内测试和 APK 签名校验通过，包含 `FindPhoneSessionTest`、`FindPhoneVolumeTest` 与 `StationTextTest`。覆盖安装成功，首次安装时间保持一致。手机上的 `versionCode` 与版本名均为 80，已安装的 APK 与本机摘要一致。包大小 5,780,070 字节，SHA-256 `1c2ab4e87b0a436d37b6463ef97eeb39f380a85752b4f786eabf69374d2961f0`。本机构建清单为 `build/.phone-station/android-manifest.json`。

安装后 `KeeperService` 与 `FileMcpService` 均在前台。网关 ready，本地和已验证的远程通道在线，局域网直连恢复。只读 `device_status` 确认为 PGT-AN20、`appVersion` 80、`verified` 为 true，`findPhone.available` 为 true，`ringing` 为 false。跨应用浮窗权限仍由用户在手机设置中选择，本次是系统默认状态。真机响铃与浮窗交互待验收。源码未提交或推送。[模拟器验证](history/validation.md#2026-12-12-android-找手机停铃卡片)

## 2026-12-12 Mac 75 菜单栏命令

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (75)。当时 `/Applications` 里的 Mac 74 已是另一份构建，所以先把 `CFBundleVersion` 从 74 改为 75，再执行 `scripts/install-mac-app.sh`。安装包大小 41,598,764 字节，整包摘要 `232600da2a9dcbd48962e5be9be09126a0ed38432ed84ec84f657c6be5853fef` 与构建清单一致，严格深层签名验证通过。旧 Mac 74 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-074540-d0d533b0.zip`，压缩包大小 22,086,672 字节，SHA-256 `4f6f51e576c9694b2634df139ffd84fdbab249b6331a73a96be4ad9e3ec57662`。归档内的版本号是 0.1.0 (74)。

安装前 `scripts/check.sh --scope mac,docs` 已通过。构建号变更后的安装脚本退出码为 0，其中的打包包含 Swift 测试和 Mac 全量编译，`CommandSessionTest` 通过。这次没有跑完整 `scripts/check.sh`。新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。07:47 的只读状态是网关 ready，模式 local，本地在线，往返约 154 毫秒；远程仍在确认，尚未在线、也未验证。局域网监听开着，直连已在线。只读 `station_controls_status` 返回型号 PGT-AN20、`appVersion` 79、`verified` 为 true。`findPhone.available` 为 true，`ringing` 为 false，`reason` 为空。没有发起响铃。

替换后 `adb devices -l` 仍列出 `192.168.0.100:43495` 的 PGT-AN20，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。构建清单里的 Android 包摘要是 `7280a4e007971084f0cf2a46fc08c49f3e1f5018a1ab72ad1e9cf797b6cac63f`，大小 5,771,802 字节，`deployed` 为 false，没有装到手机。中继 6 未改。控制中心命令行、右键菜单和命令页没有在安装后点击。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-75/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-75-菜单栏命令)

## 2026-12-12 Mac 74 活动记录页

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (74)。当时 `/Applications` 里的 Mac 73 已是另一份构建，所以先把 `CFBundleVersion` 从 73 改为 74，再执行 `scripts/install-mac-app.sh`。安装包大小 41,538,655 字节，整包摘要 `9fd5c47251fc439921c4f73ee3aba489dacc1b54ef6351b4362e8d535cc8d2bd` 与构建清单一致，严格深层签名验证通过。旧 Mac 73 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-051058-c07f6875.zip`，压缩包大小 22,087,709 字节，SHA-256 `4dfcde9c6b2d0768a1ad72cc88f66eb6aca79b0de922c26eca6d2c390ea4e70e`。归档内的版本号是 0.1.0 (73)。

安装前 `scripts/check.sh --scope mac,docs` 已通过。构建号变更后的安装脚本退出码为 0，其中的打包包含 Swift 测试和 Mac 全量编译。这次没有跑完整 `scripts/check.sh`。新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。网关 ready，模式 remote，本地不在线，远程在线且已验证；局域网监听开着，直连未在线。只读 `device_status` 返回型号 PGT-AN20、`appVersion` 79、`verified` 为 true。`findPhone.available` 为 true，`ringing` 为 false。没有发起响铃。

替换后 `adb devices -l` 为空。已安装的 `connect.sh` 没有发现无线调试，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。构建清单里的 Android 包摘要是 `d95344e641b4f58b497f3e3db5fee897b5bc4e07904956e5f7e25a73e4c5570a`，大小 5,771,802 字节，`deployed` 为 false，没有装到手机。中继 6 未改。侧栏「活动记录」、概览和 AI 接入没有在安装后点击。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-74/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-74-活动记录页)

## 2026-12-12 Mac 73 快捷命令

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (73)。当时 `/Applications` 里的 Mac 72 已是另一份构建，所以先把 `CFBundleVersion` 从 72 改为 73，再执行 `scripts/install-mac-app.sh`。安装包大小 41,562,207 字节，整包摘要 `56c6be2e6ae5870aaeefd713c9ddc92c319c567937ade1a83813a2df6d352779` 与构建清单一致，严格深层签名验证通过。旧 Mac 72 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-045741-486255c4.zip`，压缩包大小 22,023,016 字节，SHA-256 `b0691852afd5f1172d4c965e8f504a6aa0f775db15d28b53475f5c13c673822b`。归档内的版本号是 0.1.0 (72)。

安装脚本里的 Swift 测试、Mac 全量编译和这次打包带上的检查退出码为 0，其中 `CommandSessionTest` 与 `ConnectionStatusTest` 通过。这次没有跑完整 `scripts/check.sh`。新 App 与两个随包网关进程都从 `/Applications/手机工位.app` 运行。网关 ready，模式 remote，本地不在线，远程在线且已验证。只读 `device_status` 返回型号 PGT-AN20、`appVersion` 79、`verified` 为 true；`findPhone.available` 为 true，`ringing` 为 false。没有发起响铃。

替换后原先的 adb 服务仍在，但设备列表为空。已安装的 `connect.sh` 没有发现无线调试。直接浏览时曾出现一次 `adb-ARMR023216000024-FinwQC`，随后只剩浏览开始行。`192.168.0.100` 没有 ping 通。因为列表为空，执行了一次 `adb kill-server`，再用已安装的 `connect.sh` 重试，仍然没有发现无线调试。新的 adb 服务已启动，设备列表仍为空，没有改 `adb_wifi_enabled`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。原 Core Audio 驱动进程仍是 2026-12-09 08:56 启动的。构建清单里的 Android 包摘要是 `c0c6bce329f2966ac911e1146477dab3b63d9d9e72d227f7538f8807ca9c9402`，大小 5,771,802 字节，`deployed` 为 false，没有装到手机。中继 6 未改。命令页、控制中心快捷命令和右键菜单没有在安装后点击。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-73/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-73-快捷命令)

## 2026-12-12 Android 79 找手机

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并保留数据安装 Android 79。安装前这台 PGT-AN20 的找手机不可用，原因是「电脑提醒 → 手机」处于关闭；「手机通知 → Mac」同样关闭。`./scripts/android.sh --adb` 使用已有无线连接 `192.168.0.100:38217`，没有新建第二条连接，没有执行 `adb kill-server`，没有改 `adb_wifi_enabled`。

安装包大小 5,771,802 字节，SHA-256 `fb7045f84126194441feeb94d2026b2d9b3545900fea11794073bd23dea3c3fb`。设备 `versionCode` 与版本名都是 79。`lib/android/build.sh` 在安装前和安装脚本里各通过一次，含 `FeaturePolicyTest` 与 `FindPhoneVolumeTest`。这次没有跑完整 `scripts/check.sh`。

安装后 `FileMcpService` 与 `KeeperService` 都在前台，进程 19119。网关 ready，模式 local，本地与远程都在线。只读 `device_status` 返回型号 PGT-AN20、`verified` 为 true、`appVersion` 79。`findPhone.available` 为 true，`ringing` 为 false，`reason` 为空。`alerts` 与 `notifications` 仍是 false，原因都是「已关闭」。没有发起响铃。Mac 仍是已安装的 0.1.0 (72)，没有重打包。中继 6 未改。概览和控制中心里的找手机按钮没有点击。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-android-79-找手机)

## 2026-12-12 Mac 72 亮屏

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (72)。当时 `/Applications` 里的 Mac 71 仍是旧的 `station shell`，所以先把 `CFBundleVersion` 从 71 改为 72，再执行 `scripts/install-mac-app.sh`。安装包大小 41,222,215 字节，整包摘要 `6e16a7ca707484b932ae1ad88b22192022684d7f08c7dd54c977822215997f3c` 与构建清单一致，严格深层签名验证通过。旧 Mac 71 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-041320-ce2d6581.zip`，压缩包大小 22,004,816 字节，SHA-256 `728744573aa2b6192d6f3140da290cf67792ac094b8b742568109df2de12a6ee`。

`lib/stationd` 的 `go test -race` 通过。安装脚本里的 Swift 测试、Mac 全量编译和这次打包带上的检查退出码为 0。这次没有跑完整 `scripts/check.sh`。新 App 与随包网关进程都从 `/Applications/手机工位.app` 运行。替换后无线 adb 仍列出 `192.168.0.100:38217` 的 PGT-AN20，没有执行 `adb kill-server`。音频组件没有重装；麦克风包生成时有四次签名写入被拒绝，安装包仍然写出。构建清单里的 Android 包摘要是 `b91ad392693cb41ca99e900454856dff42065a743a306a214fb1576b45f931e8`，大小 5,771,802 字节，`deployed` 为 false，没有装到手机。中继 6 未改。屏幕页按钮没有在安装后点击。构建清单保持 `deployed: false`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-72-亮屏)

## 2026-12-12 Mac 71 页面结果保留

从 `main` 工作区（基线 `f8fa2fc`，含未提交修改）构建并安装 Mac 0.1.0 (71)。当时 `/Applications` 里的 Mac 70 已是另一份构建，所以先把 `CFBundleVersion` 从 70 改为 71，再执行 `scripts/install-mac-app.sh`。安装包大小 40,811,377 字节，整包摘要 `45afe25e9f18e6a3564bf80f2f9baf729c02f33bab649dd8bbf423d59186578d` 与构建清单一致，严格深层签名验证通过。旧 Mac 70 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261212-004158-3ad4fae6.zip`。归档还原后的整包摘要是 `2aae4284447af9d7fdb5d746b3ec5f1d7c0583321c71893ac7672c075e81b38f`，大小 40,648,319 字节。

页面缓存写完后，`scripts/check.sh --scope docs,mac` 与随后的 `--scope mac` 已通过。构建号变更后的完整打包含在这次安装里，退出码为 0。这次没有跑完整 `scripts/check.sh`。新 App 与两个随包网关都从 `/Applications/手机工位.app` 运行。网关为 ready，模式 local，本地在线，远程已验证。替换后无线 adb 仍列出 PGT-AN20，没有执行 `adb kill-server`。音频组件没有重装，原 Core Audio 驱动进程仍是 2026-12-09 启动的。构建清单里的 Android 78 安装包摘要是 `6446d45fb636e5dccb868cacd122ec407b3ef07d65f40199cec88e316186a858`，大小 5,767,704 字节，`deployed` 为 false，没有装到手机。中继 6 未改。文件、照片、应用和清理页没有在这次安装中点击验收。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-71/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-12-mac-71-页面结果保留)

## 2026-12-11 Mac 68 屏幕页

从 `main` 工作区（基线 `427145e`，含未提交修改）构建并安装 Mac 0.1.0 (68)。当时 `/Applications` 里的 Mac 67 已是另一份构建，所以先把 `CFBundleVersion` 从 67 改为 68，再执行 `scripts/build-mac-app.sh`。安装包大小 36,924,297 字节，整包摘要 `e7cd18b9ccfceffe622f5e5f5d57c06c467baf275201f77af4348a78a54c74fa` 与构建清单一致，严格深层签名验证通过。旧 Mac 67 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-124611-03d8cdef.zip`，归档前整包摘要与 Mac 67 的发布记录一致。

屏幕页改动完成后 `scripts/check.sh` 已通过。构建号变更后又完整打包一次，退出码为 0。新 App 与随包网关都从 `/Applications/手机工位.app` 运行。网关为 ready，本地在线，远程已验证。替换后无线 adb 仍列出原来的设备，没有执行 `adb kill-server`。音频组件没有重装。Android 77 与中继 6 未安装、未改。屏幕页的页内画面、弹出、收回和真机操作没有在这次安装中点击验收。构建清单保持 `deployed: false`，本机安装记于 `build/.phone-station/deployments/mac-68/`。源码未提交、未推送。[验证记录](history/validation.md#2026-12-11-mac-68-屏幕页)

## 2026-12-11 Mac 67 活动记录

从 `main` 工作区（基线 `bf5658a`）构建并安装 Mac 0.1.0 (67)。安装包大小 36,502,646 字节，整包摘要 `cf2622f0c09aa91bd749a623589e2c350801570b2346ef01e280430fffb29be2` 与构建清单一致，严格深层签名验证通过。旧 Mac 66 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-113803-927dc712.zip`。

`scripts/check.sh` 和 `scripts/build-mac-app.sh` 均通过。Mac 活动页已实装核对，本机网关从安装包启动，本地与远程均在线。Android 查询过滤已通过测试和构建，设备未升级。中继版本为 6，本次在本机更新。源码未提交或推送。[验证记录](history/validation.md#2026-12-11-mac-67-活动记录)

## 2026-12-11 Mac 66 侧栏工作区

从 `main` 工作区（基线 `bf5658a`）构建 Mac 0.1.0 (66)。产物为 `build/.phone-station/手机工位.app`，整包摘要 `04c0036ede8a0901e7b67fb6fc0cabf4e77dfc9ec4bd800cce7fb638fdd36c74`，大小 36,498,101 字节。`scripts/check.sh` 通过，Mac 严格深层签名验证通过。最终打包的一次尝试在已有的 `MicrophoneSessionTest` 等待 `stdout-first.sh` 事件时超时，单独重跑完整打包成功，保留原测试。

Mac 66 已替换安装到 `/Applications/手机工位.app`，安装包摘要与构建清单一致，严格深层签名验证通过。Mac 65 归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-112002-cfcb7212.zip`。新 App 与监听网关均从安装包运行，网关确认本地与远程在线。侧栏概览已在前台核对。构建清单记录 `deployed: false`，本机安装另记于 `build/.phone-station/deployments/mac-66/deployment.json`。Android 77 和中继 6 为源码版本，此次仅安装 Mac App。[验证边界](history/validation.md#2026-12-11-mac-66-侧栏工作区)

## 2026-12-11 Mac 63 目的地与开行

Mac 0.1.0 (63) 已替换安装。旧 Mac 62 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-082327-87307596.zip`。安装目录整包摘要 `aee883eb8291148cb420ab5a4cc0a052ce70cd9a301c00fdb02c44d7387e0e1f` 与构建清单一致，深层严格签名通过。构建清单保持 `deployed: false`。App 与两个随包网关都从 `/Applications/手机工位.app` 运行。音频驱动进程仍在，没有重装。再次打开后，窗口标题是「手机工位」。抓到的画面里，上方是「荣耀 PGT-AN20」，其下「本地」「远程」为连接绿，右侧是电量 46% 和「设置」。目的地从「概览」排到「命令与终端」，每一项前面有符号，「概览」落在一块同一墨色的浅底上。没有左侧栏。下面是四行开着的操作：打开投屏、截取画面、开始录屏、传文件，行间是细线，没有灰卡片。再下面是「需要处理」的两项和「活动记录」；活动记录里写着「请更新手机工位后重试」。这些目的地和操作都没有点过。替换后 `adb devices -l` 仍列出通过无线连接的 PGT-AN20。手机没有重装，公网中继未改。第一次 `scripts/build-mac-app.sh` 在 `MicrophoneSessionTest` 的 stdout-first 超时上退出 133，没有改这个测试；重跑退出码为 0。完整 `scripts/check.sh` 这次没有跑。菜单栏点击、页面点击、VoiceOver 与硬件 Esc 尚未验收。源码未提交、未推送。回执位于 `build/.phone-station/deployments/mac-63/`。边界见 [Mac 63 记录](history/validation.md#2026-12-11-mac-63-目的地与开行)。

## 2026-12-11 Mac 62 顶部任务词

Mac 0.1.0 (62) 已替换安装。旧 Mac 61 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-081100-188c10cb.zip`。安装目录整包摘要 `b05e23ee233a116807e3efc5efa2a7e9e2529b84289404fb5c0bc71fc42da608` 与构建清单一致，深层严格签名通过。构建清单保持 `deployed: false`。App 与网关都从 `/Applications/手机工位.app` 运行。再次打开后，窗口标题是「手机工位」。抓到的画面里，上方是「荣耀 PGT-AN20」，其下「本地」「远程」为连接绿，右侧是电量和「设置」；任务词从「概览」排到「命令与终端」，「概览」有下划线。没有左侧栏。这些词没有点过。替换后 adb 列表为空，`adb kill-server` 后由已安装的 `connect.sh` 恢复无线 PGT-AN20。手机没有重装，音频组件没有重装，公网中继未改。`scripts/build-mac-app.sh` 退出码为 0。完整 `scripts/check.sh` 这次没有跑。菜单栏点击、页面点击、VoiceOver 与硬件 Esc 尚未验收。源码未提交、未推送。回执位于 `build/.phone-station/deployments/mac-62/`。边界见 [Mac 62 记录](history/validation.md#2026-12-11-mac-62-顶部任务词)。

## 2026-12-11 Mac 61 缺项 MCP 打开连接

Mac 0.1.0 (61) 已替换安装，进程来自 `/Applications/手机工位.app`。概览缺项里「MCP 服务未运行」打开设置「连接」，不再打开「AI 接入」。已登记 Swift 测试 29 个和 Mac 全量源码编译通过，`scripts/build-mac-app.sh` 退出码为 0。菜单栏点击、页面点击、硬件 Esc、VoiceOver 和菜单栏图标名称仍未验收。没有连接手机，没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 61 记录](history/validation.md#2026-12-11-mac-61-缺项-mcp-打开连接)。

## 2026-12-11 Mac 60 菜单栏摄像头打开外设

Mac 0.1.0 (60) 已替换安装，进程来自 `/Applications/手机工位.app`。菜单栏摄像头按钮打开外设页的摄像头区域，不在菜单栏里拍摄。没有在真机验证。已登记 Swift 测试 29 个和 Mac 全量源码编译通过，`scripts/build-mac-app.sh` 退出码为 0。菜单栏点击、页面点击、硬件 Esc、VoiceOver 和菜单栏图标名称仍未验收。没有连接手机，没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 60 记录](history/validation.md#2026-12-11-mac-60-菜单栏摄像头打开外设)。

## 2026-12-11 Mac 59 控制中心正在进行

Mac 0.1.0 (59) 已替换安装，进程来自 `/Applications/手机工位.app`。控制中心「正在进行」只在录屏、收音或排队/传送中出现，并且可以停止；找手机不再算正在进行。摄像头菜单栏按钮仍是停用的。已登记 Swift 测试 29 个和 Mac 全量源码编译通过，`scripts/build-mac-app.sh` 退出码为 0。菜单栏点击、页面点击、硬件 Esc、VoiceOver 和菜单栏图标名称仍未验收。没有连接手机，没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 59 记录](history/validation.md#2026-12-11-mac-59-控制中心正在进行)。

## 2026-12-11 Mac 58 AI 接入不再展示通道状态

Mac 0.1.0 (58) 已替换安装，进程来自 `/Applications/手机工位.app`。主窗口「AI 接入」不再展示「运行中 · 本地 / 远程 / 局域网」通道状态，这段只留在设置「连接」。已登记 Swift 测试和 Mac 全量源码编译通过，`scripts/build-mac-app.sh` 退出码为 0。菜单栏点击、页面点击、硬件 Esc、VoiceOver 和菜单栏图标名称仍未验收。没有连接手机，没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 58 记录](history/validation.md#2026-12-11-mac-58-ai-接入不再展示通道状态)。

## 2026-12-11 Mac 56 主窗口再次置前

Mac 0.1.0 (56) 已从 main 未提交工作区构建并替换安装。旧 Mac 55 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-053838-96cca60d.zip`。安装目录整包摘要 `da5e2a76325ba41d610aeefefefcf61f385d18e51bb918fee79e3d936f142594` 与构建清单一致，大小 35866202 字节，深层严格签名通过。构建清单保持 `deployed: false`，源码版本记为 Android 77、Mac 0.1.0 (56)、中继 6。App 与随包网关进程都从 `/Applications/手机工位.app` 运行。`scripts/check.sh` 与 `scripts/build-mac-app.sh` 退出码都为 0，Swift 测试 29 个，Mac 全量源码编译通过。

原先主窗口已经可见时，「打开手机工位」和再次激活不会 `makeKeyAndOrderFront`。现在这两处都会把已有主窗口调到本应用最前并成为 key window。装上之后再次激活，进程没有留在最前，主窗口仍排在 Grok Build 后面。没有占用整台显示器。菜单栏点击、页面点击、硬件 Esc、VoiceOver 和菜单栏图标辅助功能名称仍未验收。没有改系统设置，没有开辅助功能权限。随后只读 `scripts/status.sh` 仍没有 adb 设备，没有连接，没有安装手机。U2、U3、U4、U5 不能写成已完成。源码未提交、未推送。

## 2026-12-11 Mac 55 活动记录与摄像头

Mac 0.1.0 (55) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 54 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-050345-462533c0.zip`。安装目录整包摘要 `bcab41c245f5f93150c5bbca04ecf41a4439c69cbff8f915d81d97f3fb63e8ce` 与构建清单一致，大小 35866079 字节，深层严格签名通过。构建清单保持 `deployed: false`，源码版本记为 Android 77、Mac 0.1.0 (55)、中继 6。App 与随包网关进程都从 `/Applications/手机工位.app` 运行。`scripts/check.sh`、`lib/android/build.sh` 与 `scripts/build-mac-app.sh` 退出码都为 0。主令牌 `tools/list` 是 34 个名称，含 `activity_list`、`camera_sources`、`camera_snapshot`。

启动后有几秒远程仍在确认，随后只读状态变为 ready，模式 remote，远程已验证，往返约 377 毫秒。`lanEnabled`、`directOnline`、`directListening`、`localOnline` 都是 false。`scripts/status.sh` 没有列出 adb 设备。没有新建 adb 连接，没有安装手机，没有改公网中继。Homebrew 的 adb 服务没有结束。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做。活动记录、摄像头、照片、应用、存储扫描和回收站没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 55 记录](history/validation.md#2026-12-11-mac-55-活动记录与摄像头)。

## 2026-12-11 Mac 54 照片与应用

Mac 0.1.0 (54) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 53 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-044326-35e3dc65.zip`。安装目录整包摘要 `cf533b25f847d7c1be1769dceabcd40769abf6827cc133e5376f295d4d6564ea` 与构建清单一致，大小 35755871 字节，深层严格签名通过。构建清单保持 `deployed: false`。App 与两个网关进程都从 `/Applications/手机工位.app` 运行。`scripts/check.sh`、`lib/android/build.sh` 与 `scripts/build-mac-app.sh` 退出码都为 0。主令牌 `tools/list` 是 31 个名称，含 `media_albums`、`media_items`、`media_thumbnail`、`media_delete`、`apps_list`、`apps_uninstall`、`apps_set_enabled`。

只读状态是 ready，模式 remote，远程已验证，往返约 320 毫秒。`lanEnabled`、`directOnline`、`directListening`、`localOnline` 都是 false。没有新建 adb 连接，没有安装手机，没有改公网中继。Homebrew 的 adb 服务没有结束。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做。照片、应用、存储扫描和回收站没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 54 记录](history/validation.md#2026-12-11-mac-54-照片与应用)。

## 2026-12-11 Mac 53 存储扫描

Mac 0.1.0 (53) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 52 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-042424-261daa64.zip`。安装目录整包摘要 `d3ff219a6175b06a2afac88140d90aa83c545b956555d83149dd7ac9fc2fee5f` 与构建清单一致，大小 35379191 字节，深层严格签名通过。构建清单保持 `deployed: false`。App 与两个网关进程都从 `/Applications/手机工位.app` 运行。`scripts/check.sh`、`lib/android/build.sh` 与 `scripts/build-mac-app.sh` 退出码都为 0。主令牌 `tools/list` 是 24 个名称，含 `storage_scan` 和 `storage_clean`。

启动后有几秒远程仍在确认，随后只读状态变为 ready，模式 remote，远程已验证，往返约 684 毫秒。`lanEnabled`、`directOnline`、`directListening` 都是 false，本地 adb 不在线。没有新建 adb 连接，没有安装手机，没有改公网中继。Homebrew 的 adb 服务没有结束。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做。包内手机包没有装到手机。存储扫描、缓存清理、回收站和双栏没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 53 记录](history/validation.md#2026-12-11-mac-53-存储扫描)。

## 2026-12-11 Mac 52 回收站与双栏

Mac 0.1.0 (52) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 51 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-040412-0a532039.zip`。安装目录整包摘要 `64753781d5981d2867ca592519c7f733ef97c74c0c5b0836f6fc86331a73e946` 与构建清单一致，大小 35252797 字节，深层严格签名通过。构建清单保持 `deployed: false`。App 与两个网关进程都从 `/Applications/手机工位.app` 运行。`scripts/check.sh` 与 `scripts/build-mac-app.sh` 退出码都为 0。主令牌 `tools/list` 是 22 个名称，含 `trash_list`、`trash_put`、`trash_restore`、`trash_purge`。

退出旧进程后，只读状态先是 offline 且远程仍在确认，随后变为 ready，模式 remote，远程已验证，往返约 1458 毫秒。`lanEnabled`、`directOnline`、`directListening` 都是 false，本地 adb 不在线。没有新建 adb 连接，没有安装手机，没有改公网中继。Homebrew 的 adb 服务没有结束。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做。包内手机包没有装到手机。回收站和双栏没有在 PGT-AN20 上验证。源码未提交、未推送。边界见 [Mac 52 记录](history/validation.md#2026-12-11-mac-52-回收站与双栏)。

## 2026-12-11 Mac 51 窗口传送

Mac 0.1.0 (51) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 50 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-033643-a48bf8a9.zip`。安装目录整包摘要 `422310640b64a52c5096fa6f8d4ba22b42a8147247a355cacdbeb894a9987839` 与构建清单一致，大小 34937200 字节，深层严格签名通过。构建清单保持 `deployed: false`，源码版本记为 Android 77、Mac 0.1.0 (51)、中继 6。App 与两个网关进程都从 `/Applications/手机工位.app` 运行。`scripts/check.sh` 与 `scripts/build-mac-app.sh` 退出码都为 0。

退出旧进程后，只读状态先有一瞬间是 offline，随后变为 ready，模式 remote，远程已验证。第一次报出的往返约 160 毫秒，随后几次采样升到数百毫秒。`lanEnabled`、`directOnline`、`directListening` 都是 false，本地 adb 不在线。没有新建 adb 连接，没有安装手机，没有改公网中继。Homebrew 的 adb 服务没有结束。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做。包内手机包没有装到手机。源码未提交、未推送。边界见 [Mac 51 记录](history/validation.md#2026-12-11-mac-51-窗口传送)。

## 2026-12-11 Mac 50 局域网开关

Mac 0.1.0 (50) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 49 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-025513-1633c354.zip`。安装目录整包摘要 `d3310d98dd5f27f7804411138b9d3795e59a31291d18243f751c5120ea279ef9` 与构建清单一致，大小 34781299 字节，深层严格签名通过。构建清单保持 `deployed: false`。App 与网关都从 `/Applications/手机工位.app` 运行。`scripts/build-mac-app.sh` 退出码为 0。

替换前没有结束 Homebrew 的 adb 服务，它的可执行文件不在旧包里。新网关的只读状态为 ready，模式 remote，远程已验证，往返约 138 毫秒；`lanEnabled`、`directOnline`、`directListening` 都是 false，本地 adb 不在线。没有新建 adb 连接，没有安装手机，没有改公网中继。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做。源码未提交、未推送。这个包还没有随后写进源码的投屏超时文案和标准模式麦克风接收。边界见 [Mac 50 记录](history/validation.md#2026-12-11-mac-50-局域网开关)。

## 2026-12-11 Mac 49 导航修正

Mac 0.1.0 (49) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 48 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-022638-329e7858.zip`。安装目录整包摘要 `4460704e7fe580d0745fd823d856c0619d847f56cf64e6adf96c162cf9910485` 与构建清单一致，大小 34659923 字节，深层严格签名通过。构建清单保持 `deployed: false`。App 与网关都从 `/Applications/手机工位.app` 运行。替换前 `scripts/status.sh` 没有列出 adb 设备。退出旧进程后，新网关的只读状态恢复为 ready，模式 remote，远程已验证，本地 adb 仍不在线。没有新建 adb 连接，没有安装手机，没有改公网中继。包内新 APK 没有装到手机。

`scripts/build-mac-app.sh` 退出码为 0。完整 `scripts/check.sh` 这次没有跑。Core Graphics 看到标题为「手机工位」的窗口。菜单栏点击、页面点击、VoiceOver 和硬件 Esc 没有做成：Mac 屏幕处于锁定，背景驱动不能操作菜单栏图标，也不能截取这个窗口。源码未提交、未推送。边界见 [Mac 49 记录](history/validation.md#2026-12-11-mac-49-导航修正)。

## 2026-12-11 Mac 48 工作台外壳

Mac 0.1.0 (48) 已从 main 未提交工作区构建并替换安装，最低系统版本是 14.0。旧 Mac 47 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261211-020810-8a17f2fd.zip`。安装目录整包摘要 `06568f6aefb70e5793d658fb0c049efb7c3f67df2cb115a37e6910cdf336e9c4` 与构建清单一致，深层严格签名通过。构建清单保持 `deployed: false`，部署回执单独记录。App 与网关都从 `/Applications/手机工位.app` 运行。第一次启动没有窗口；再次打开后，系统事件看到一个标题为「手机工位」的窗口。

替换后原无线 adb 会话呈 offline。执行 `adb kill-server`，再运行已安装包的 `connect.sh`，无线连接恢复为 PGT-AN20。网关只读状态为 ready，本地与远程都在线，远程已验证。只读 `device_status` 返回型号 PGT-AN20、应用 76。手机 `base.apk` 摘要仍是 `32806741a2cd91e35fde39be4cfffb5040a80c3c176ba2a9f3a76b626d9a41d0`。这次构建放进 Mac 包和 `build/phone-app.apk` 的 APK 摘要是 `006d1ecc4f9e3dec9e15d3876288fffe1241aee01dad29fb66c3a4d72c5ae4a7`，没有安装到手机。音频组件没有重装，原 Core Audio 驱动进程仍在。公网中继未改。源码提交 `bf5658a2b775e3e21612e4098c9d351ac79199b2`，工作区仍有未提交修改，未推送。这次没有跑完整 `scripts/check.sh`；`scripts/build-mac-app.sh` 退出码为 0。菜单栏鼠标点击、页面点击、VoiceOver 与硬件 Esc 尚未验收。回执位于 `build/.phone-station/deployments/mac-48/`。边界见 [Mac 48 安装](history/validation.md#2026-12-11-mac-48-工作台外壳)。

## 2026-12-08 手机麦克风完善（Mac 47 / Android 76 / 组件 2）

Mac 47 与 Android 76 已从 main 未提交工作区构建并替换安装。旧 Mac 46 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261208-011808-da5b0990.zip`。Mac 47 安装目录整包摘要 `d0d69c48c6beb38bc84503d5303f9a42875c3460a2c63ee0005f4d677295db4b` 与构建清单一致，深层严格签名通过。Android 76 经本地无线 adb 保留数据升级，设备实际 `base.apk`、构建产物与 Mac 随包 APK 的 SHA-256 均为 `32806741a2cd91e35fde39be4cfffb5040a80c3c176ba2a9f3a76b626d9a41d0`，`FileMcpService` 与 `KeeperService` 均恢复为前台服务。替换 Mac 后旧 adb 连接呈 offline，经 `adb kill-server` 与已安装包的 `connect.sh` 恢复无线连接；App 与网关均从 `/Applications/手机工位.app` 运行，本地与远程 MCP 均在线，实际只读 `station_controls_status` 返回 PGT-AN20、Android 76，手机侧 `MicrophoneProvider` 状态为 `ready`。音频组件 2 安装包（SHA-256 `c67e4b16bea2e1cfd620ac62979202d28a6fb223f4990418fa65f7ca03f9bcf9`）已通过系统安装器打开，待用户完成管理员确认并重新加载 Core Audio 后生效；真机实测项（驱动 2 加载、USB/无线并存、模式切换停声与抑制外放对照、系统隐私静音、多应用共用、30 分钟延迟）待组件 2 就绪后验证。源码未提交或推送。回执位于 `build/.phone-station/deployments/microphone-47-76/`。

## 2026-12-08 收音内容

Mac 46 已替换安装。旧 Mac 45 已校验归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261208-001839-2f748b7d.zip`。安装目录整包摘要 `8358deb1a0a598acf1a32424c360723a0b3fe3927ca8d04496223d9e8b0a8da1` 与构建清单一致，深层严格签名通过。App 与网关都从 `/Applications/手机工位.app` 运行。替换后旧 adb 服务没有列出设备，已重启 adb 并用 mDNS 恢复无线连接。随后本地与远程 MCP 都在线，无线 adb 为 PGT-AN20。Android 仍是 75，音频组件未重装，系统仍列出「手机工位麦克风」。源码未提交或推送。抑制外放的实际效果尚未做对照实测。回执位于 `build/.phone-station/deployments/mac-46/`。

## 2026-12-07 手机麦克风

Mac 45、Android 75 和 Mac 麦克风组件 1 已在本机部署。旧 Mac 44 包已校验归档。已核对两端安装产物的摘要与签名，本地无线 adb 与远程 MCP 均实际返回 PGT-AN20、Android 应用 75。重新加载 Core Audio 后，系统列出了 48 kHz 单声道输入「手机工位麦克风」。

该荣耀手机的无线调试 TLS 端口属性为空。Mac 45 已补充同一 IP 和端口的 mDNS 广播核验，完整 `scripts/check.sh` 通过。部署后用户反馈真机使用正常。锁屏收音、断线续用、多应用共用和延迟仍待分项验收。本地回执位于 `build/.phone-station/deployments/microphone-45-75/`。[实机验证记录](history/validation.md#2026-12-07-手机麦克风)

## 2026-10-25 远程终端输入回执修复

Mac 43 已从 main 未提交工作区构建并替换安装。终端创建保留原 sessionId 作为链路操作编号，输入、读取、缩放和关闭使用各自操作编号，避免与创建回执冲突；Python 客户端兼容旧后台任务与 v2 直接返回的会话。丢失输入应答仍仅查询原序号，不重发。完整 `scripts/check.sh`（53 个 Java 测试、26 个 Swift 测试及 Mac 全量源码编译）、网关 Go race、Python 终端回归和 Mac 完整包构建通过。

安装整包摘要 `2e053825d7f618e5a4c8d6182d6459d4f2f4be323b5b4f0784f157c4539d2812` 与构建清单一致，深层严格签名通过，钥匙串助手字节保持一致。Mac 42 已校验归档；App 与网关已从安装目录运行，远程服务恢复在线。PGT-AN20 经纯远程独立测试会话完成创建、缩放、连续两次输入及输出确认和关闭。截图中的旧会话只读查询为 lost，没有重建或重发旧输入。Android 未安装、公网中继未改、源码未提交或推送。本次未在真机注入断网；应答丢失与恢复不重放由回归覆盖。回执位于忽略目录 `build/.phone-station/deployments/mac-terminal-43/`。

## 2026-10-25 Mac 子页导航与视觉更新

Mac 42 已从 main 未提交工作区构建并安装到 `/Applications/手机工位.app`。子页使用独立返回入口与静态标题，返回首页重新显示菜单栏面板，关闭按钮与 ⌘W 只关闭详情窗口；轻量返回入口显示实际来源，标题与正文对齐。完整 `scripts/check.sh`（26 个 Swift 测试及 Mac 全量源码编译）、Mac 完整包构建、原生窗口导航夹具及中英／浅深色／大字号渲染检查通过。

安装整包摘要 `e3a9166959a80d8ce10f96af84752de5cee7109798ac1356a4d41d76fa7b2947` 与构建清单一致，深层严格签名通过，钥匙串助手字节保持一致。旧 Mac 41 已校验归档；Mac 应用与网关已从安装目录运行，本地和远程通道均恢复在线，实际只读设备调用返回 PGT-AN20、应用 73。Android 未安装、公网中继未改、源码未提交或推送。回执位于忽略目录 `build/.phone-station/deployments/mac-navigation-42/deployment.json`。真实菜单栏鼠标点击、VoiceOver 与硬件 Esc 尚未验收，原生夹具不替代这些检查。

## 2026-10-25 本地 MCP 告警跳动修复

Mac 41 已构建并替换安装，旧 Mac 40 已校验归档。修复本地链路沿用 1 秒探测期限、排队和建连消耗期限后关闭共享会话的问题：忙碌时跳过探测，就绪后 ping 独立限时 3 秒；真正失败仍保留告警与远程切换。新增锁竞争、慢应答、真实超时与取消排队请求回归通过，网关 Go race、完整 `scripts/check.sh`（26 个 Swift 测试和 Mac 全量编译）、Mac 包构建、深层严格签名与安装目录摘要均通过。包摘要 `11ab0a35b048ba93a1e46dcb56fbfead0ad6e1c6eb5cfce6e6b89c4f20f7edf9`。恢复后约两分钟的 60 次采样中双通道均在线、0 次跳变。手机仍为 73，公网中继未改；源码未提交、未推送。服务采样与验收边界见 [本地 MCP 告警记录](history/validation.md#2026-10-25-本地-mcp-告警跳动)。

## 2026-10-25 手机停止后的快速刷新

用户确认手机停止后电脑需要十几秒才恢复按钮，与原查询冷却一致。Mac 40 已构建并安装，响铃期间改为每秒只读核对，空闲约 10 秒；其他电脑操作忙碌时也继续核对响铃，不额外发送开关命令。新增手机端停止/到期、忙碌、空闲冷却和停监控回归，独立 ConnectionStatusTest 及完整 Mac 包构建通过；文档链接、严格深层签名与安装目录摘要通过。包摘要 `7360a1ec1db05222c2f39b5c54f92b22d65c5627ccb0d6eb8c6cff61fdaa0843`。Mac 39 已校验归档；手机仍为 73、公网中继未改，源码未提交或推送。没有再次触发真机响铃；回归与真机边界见 [快速刷新记录](history/validation.md#2026-10-25-手机停止响铃后的电脑状态)。

## 2026-10-25 找手机按钮刷新修复

Mac 39 已构建并替换安装，手机仍为 73，公网中继未改，源码未提交或推送。修正 Station 在 @Published 的变更前回调中读取旧可见性/旧页面的问题，改用 didSet 重绑实际页面订阅，让开始响铃后的按钮文字随状态变化。新增首次打开、关闭、页面切换和双窗口收尾的发布转发回归；独立 ConnectionStatusTest 与完整 Mac 包构建通过，签名及安装目录摘要通过。Mac 包摘要 `7d9f7dab1c3a9466e0391355a2630108da8279cb70f9014a6b95bbf409f00e41`。旧 Mac 38 已校验归档。没有为本次 UI 刷新验证再次触发手机响铃，实际窗口点击由后续使用核对；回归范围见 [按钮刷新记录](history/validation.md#2026-10-25-找手机按钮状态刷新)。

## 2026-10-25 响铃找手机

Android 73 / Mac 0.1.0 (38) 已从 main 未提交工作区构建并安装，公网中继 6 未改，未提交或推送。Mac 包清单摘要 `e2fa328d75f7fa72c191ffa1dd29385849676547a0e9a3174fd06bec49f49751`，实际手机 APK 摘要 `25037a61f2a96e087c29ca19147459928cd03bad170fe315a901b1d7cae265c8`；Mac 随包 APK 摘要 `e145e25b261fb9b7bba3fcc1625cac50cf70d81c9519bb74922a146daf19a66e`。手机安装入口重新打包导致 APK 容器摘要不同，已逐项核对非 META-INF 的 ZIP 条目内容一致，实际安装 APK 与本次 Android 构建摘要一致。Mac 严格深层签名与安装目录摘要通过；旧包已用归档入口校验备份。

- 源码与检查：`scripts/check.sh` 完整通过，含新增 Java 音量恢复/权限/协议回归、MCP 开关调用、Go 路由及 Swift 不重放/断线/旧版本回归；26 个 Swift 测试及全量 Mac 源码编译通过。Android 和 Mac 完整构建通过；新控件中英 × 浅深色原生离屏渲染已查看，不等同于整个真实窗口点击验收。
- 真机：获用户明确授权后，把 PGT-AN20 从振动临时切为静音，调用找手机响约 5 秒，用户确认听到声音。响铃时 ringer mode 仍为 0、闹钟音量 15/15；停止后恢复原振动模式（1）、闹钟音量 14/15、原非静音位。最终 findPhone.ringing 为 false，通知播放器已停止。
- 恢复：手机保留数据安装成功，FileMcpService 与 KeeperService 均为前台服务；最终网关本地与远程均在线，实际只读状态返回 Android 73 和找手机可用。Mac 38 进程已从安装目录启动。
- 边界：本次真机验收为本地 MCP 短响；远程单独响铃、通知停止按钮、30 秒到期、进程强杀后的音量恢复、闹钟原音量为零、蓝牙耳机场景与勿扰禁止闹钟尚未真机验收。未自动改变勿扰策略。机制见 [找手机](notify.md#响铃找手机)。

## 2026-10-25 本地手电筒补充修复

修正本地 Torch 的 Settings provider 包名与 shell UID 不匹配，重新生成 dex 和 Mac 37 安装包；源码保持 main 工作区修改，未提交或推送。`lib/torch/build.sh`、`scripts/build-mac-app.sh` 及文档链接检查通过，Mac 包摘要为 `3cabae0a7f3adb914a3a9856131cf2e9ff802c0ace348b2edf5bacc76cac2cfe`。旧 Mac 包已校验归档，新包已安装到 `/Applications/手机工位.app`，严格深层签名与安装目录摘要均通过。手机仍是 72，未重装；公网中继未改。仓库脚本真机开灯后独立状态查询为亮度 4，关灯后独立查询为关闭。见 [现场验证](history/validation.md#2026-10-25-本地手电筒功能校验修复)。

新 App 启动后远程服务恢复并通过实际只读 `device_status` 调用；无线 adb 曾无在线设备、连接 mDNS 地址返回 `No route to host`，重启空闲 adb 后仍短暂失败，随后菜单栏自动重连成功。最终本地与远程均在线。已安装 App 的随包 `torch.sh on/status/off/status` 复验通过，独立相机状态分别为亮度 4 和关闭；灯已恢复关闭。系统设置截图显示手机工位与 ChatGPT 的本地网络权限均开启，没有改权限；这次瞬断的底层原因未定位。菜单按钮本身未自动点击验收。

## 2026-10-25 本机更新

Android 72 与 Mac 0.1.0 (37) 从 main 未提交工作区重新构建并已保留数据更新，公网中继 6 不变。Mac 整包摘要 `b113cdea224d4ce75c89f42b428fecbef56d6853d0f954b87ff9ea038dcc534d`；手机与随包 APK 摘要均为 `93a1399f13eca6403db4ff8b22703d9b1505974b9c037ff5393452b4f3af13ed`。完整检查、构建、Mac 安装签名和目录摘要、手机 APK 一致性、前台服务及双通道在线都已核对。修复网关启动、无线重试和远程调用误记本地心跳；旧 adb 重启后无线恢复，用户恢复 VPN 后仍在线。验证边界与备份见 [连接恢复记录](history/validation.md#2026-10-25-启动连接恢复与本地心跳)。没有提交、推送或改公网服务。

## 2026-10-18 版本与状态

| 组件 | 当前源码目标 | 状态与证据 |
|---|---|---|
| Android | 72 | 2026-10-18 保留数据装上的仍是摘要 `b0c76783650ce7efd850c26a4439cd5ce02f77c924c4b6315c72b0bc094fc93c`，5632392 字节。版本名仍是 72。Mac 包里的 `phone-app.apk` 仍是这一份。后来的电脑构建改写了 `build/phone-app.apk`，没有安装。见[健康事件与本机验收](history/validation.md#2026-10-18-健康事件设置入口与本机验收) |
| Mac / 本机网关 | 0.1.0 (37) | 2026-10-17 已换成这次构建，版本名仍是 0.1.0 (37)，临时签名。18765 上的进程是应用包里的 `phone-relay-gateway`，摘要 `a0d75d57fd3322d4f484c536206ac08b23a44ee7af9c54e6d060639e310cc495`。2026-10-18 再次备份并替换后，包里的 `phone-app.apk` 摘要是 `b0c76783650ce7efd850c26a4439cd5ce02f77c924c4b6315c72b0bc094fc93c`，与手机一致。此前包内摘要是 `80cfb9b92905d5799f72dd4e148d03c474060a23a5114846772284b7b945656c`。这台 Mac 已在中继 6 注册。见[对齐手机包](history/validation.md#2026-10-18-菜单栏包与手机包对齐) |
| 公网中继 | 6 | 2026-10-17 已切换。新状态目录只有注册表，旧目录已归档且没有删除。程序 SHA-256 `5d2685e00fd710aae5da6c6d74b5cff0ba6284462967f947e13823a3689b8849`。源码仍在 `ee4efaa` 之上，没有提交 |

上一轮部署记录为 Android 68、Mac 30、中继 4，本轮切换前实测已安装 Mac 31，并保留其完整备份。Android 安装与自动恢复结果见 [68 版记录](history/android.md#68-版常驻通知分层)，新版通知视觉与点击仍待验收；Mac 当时已核对签名、安装目录摘要与运行进程，两条连接保留；中继 4 当时已核对运行摘要、持久目录、TLS 和请求隔离。

上一轮功能开关、界面与安全改动在 main 集中维护；实际安装来自当时的工作区构建，保留原回执中的 dirtyWorkingTree 事实。总开关与功能选择的规则见 [功能开关](features.md)，实际部署与验证边界见 [功能开关验收](history/features.md)；已有安全边界的验收见 [安全验证记录](history/security.md)。上一轮中继 4 构建与当时现网字节相同。最新 Android 首页与 MCP 页面整理、安装摘要和自动恢复结果见 [界面验收](history/design.md)。本轮三端更新与随包 APK 核对见下方部署验收；早期版本记录不代替本轮验证。

本轮协议、兼容与验证边界见 [远程控制与事件](history/remote-control.md)。

## Android 70 / Mac 35 P1 部署（2026-10-16）

P1 降耗与第二批审阅的三处修复：僵死探测后能复原、本地等待不空转、StrongBox 失败仍生成设备密钥。Android 70 与 Mac 34 来自提交 `0e028ec`。中继程序保持 5。

- 签名：这台 Mac mini 在 2026-10-15 新克隆仓库，首次构建时本机没有旧密钥，生成了新的签名密钥（证书 SHA-256 `7a4345d1…`）。手机上的 69 是旧电脑签的。远程安装任务 `20c8370ac9a24230a4ec2aa451cc658b` 返回 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`，结果 `failed`，手机仍是 69。用户决定不恢复旧密钥，单次授权卸载重装。之后的构建以新密钥为准。
- 手机：卸载前记下功能开关、远程授权项、通知白名单等，没有在途的远程操作、终端或投屏。经 adb 卸载后，用同一份 APK（SHA-256 `bf9f78e3…`）走首次安装路径装上 70。重装后本地 MCP 重新配对，Shizuku、通知使用权、功能开关和远程授权由用户在手机上重新设置。手机角色令牌经用户授权在服务器上轮换，细节在个人运维记录。本地与远程 MCP 都返回 70。
- Mac：先换上 Mac 34，钥匙串助手字节与 Mac 33 相同，整包清单和严格签名核对通过，旧包备份在 `~/Library/Application Support/Phone Station/Backups/`。Wi-Fi 短断验收发现 Mac 34 会把失效的旧端口当成尚未配对、停掉自动重连，随即换上 Mac 35。Mac 35 的源码改动部署时还在工作区，构建清单为 `dirtyWorkingTree: true`。
- 验收结果见[部署前后复测](history/validation.md#2026-10-16-p1-部署前后复测)。Wi-Fi 短断通过；USB 调试关闭再打开后本地 MCP 不自动恢复、复制延迟没有数字，这两项未通过。P1 不写成完成。

以上没有推送，也没有运行云端 CI。中继程序与持久回执未改动。

## Android 71 / Mac 36 P1 复测（2026-10-16）

把已在源码里的本地转发退避和复制延迟计数装到正在使用的两端。Android 71 与 Mac 36 来自 `79c55bd` 之后的未提交工作区，构建清单为 `dirtyWorkingTree: true`。中继程序保持 5，没有改公网。

- 手机：PGT-AN20 / Android 15，已有一条无线 adb。远程安装任务 `baea8f759ffb45688fe0d0e49ea41819` 保留数据升级，APK SHA-256 `ed3ad18f35bf151f849113a8d6ed181b193eb717ef8e9eab389e382fe3933fa5`，`verified: true`、`completed: true`，远程版本 71。没有卸载，没有把 `adb_wifi_enabled` 写成 0。
- Mac：退出 Mac 35 和它的网关后归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261016-153558-ddc6f01e.zip`，再换上 Mac 36。深层严格签名通过。构建复用了未变化的钥匙串助手。网关和 App 都从 `/Applications/手机工位.app` 运行。安装后本地与远程都曾在线。
- 随后为复测关掉 USB 调试。手机读到 `adbEnabled: false`，`adbWifiEnabled` 仍为 true，但 adbd 已停，Shizuku 连接中断，写不回 `adb_enabled`。远程 MCP 仍在，本地 adb 没有恢复。
- 验收见[三项复测](history/validation.md#2026-10-16-p1-三项复测)。复制延迟有两笔样本。USB 调试关闭后序列号离开列表，退避没有跑到；重新打开后菜单栏自己连上。工具调用没有收到 HTTP 401；手机令牌无效时约 5 秒后由本地离线退避刷新转发。P1 不写成完成。

这次没有提交，也没有推送。

## Android 71 同版本再装（2026-10-17）

文档提交 `362e30d` 没有改手机或 Mac 程序。按要求用这份源码重新构建并远程安装，版本仍是 71。中继保持 5，Mac 仍是 0.1.0 (36)，没有重新打包。

- 构建：`android.sh --remote` 先跑 `lib/android/build.sh`，Java 测试通过。APK SHA-256 `ec57b2dce09bf40e2c96a960c40d7ca1655c63f3f3b1eefe18249911a760d01e`。
- 安装任务 `1a703c401a8449cb8655c6183fae8304`，保留数据，`verified: true`、`completed: true`。先前主进程 365，装完后 12374，前台服务和主页都起来了，远程版本 71。
- 装完后仍是 `192.168.0.108:39347` 这一条 `device`。本地与远程都在线。Shizuku 13 仍是 granted。没有卸载，没有把 `adb_wifi_enabled` 写成 0，公网中继没有改。

## Mac 37 重新打开本地 MCP（2026-10-17）

把「本机 MCP 从关到开且本地仍不在线时刷新转发」装进正在使用的 Mac。Android 仍是 71，中继仍是 5。源码在 `b2c674a` 之上的未提交工作区，构建清单 `dirtyWorkingTree: true`。构建前 `scripts/check.sh` 通过，含 22 个 Swift 测试和 Mac 全量源码编译。然后才把 `CFBundleVersion` 从 36 改为 37，`CFBundleShortVersionString` 仍是 0.1.0。

- 构建：`scripts/build-mac-app.sh`。整包清单 SHA-256 `dc41eac9ddebce8de66373d19c4441df9904355f96a353641a4869e7071d3ce0`。深层严格签名通过。钥匙串助手字节与 Mac 36 相同（SHA-256 `b4992b25…`）。网关程序随包重新编译。这个脚本会在电脑上编进随包 APK，没有安装到手机。
- 安装：先退出 Mac 36 和它的网关，归档到 `~/Library/Application Support/Phone Station/Backups/手机工位-20261017-021745-53150ae7.zip`，再换上 Mac 37。安装目录清单与构建一致，深层严格签名通过。App 与网关都从 `/Applications/手机工位.app` 运行。换上之后、拨开关之前，本地与远程都已在线，转发是 `tcp:18766 tcp:8765`。
- 验收：同一条无线 adb `192.168.0.108:39347`。只关掉再打开「本地 MCP 接入」。关掉后本地离线、远程仍在，菜单栏是「运行中 · 远程」，没有写成暂停。打开后约 5.7 秒菜单栏自己跑了 `mcp.sh status`，本地恢复。见[重新打开后的刷新](history/validation.md#2026-10-17-重新打开本地-mcp-后菜单栏自己刷新转发)。
- 手机主进程仍是 12374，`:helper` 仍是 12872。没有重装手机，没有关远程，没有关 USB 调试，没有把 `adb_wifi_enabled` 写成 0，公网中继没有改。

当时工具调用的 HTTP 401 和只丢包而 TCP 仍挂着仍未覆盖，24 小时 `procstats` 也未到期。随后这两项记为这台机器上的限制，运行时长不再挡住后续，见[不再等待运行时长](history/validation.md#2026-10-17-不再等待运行时长)。这次没有提交，也没有推送。

## Android 72 共用助手（2026-10-17）

把剪贴板、shell、手电、终端和投屏共用的助手装到正在使用的手机。Mac 仍是 0.1.0 (37)，中继仍是 5。源码在 `b2c674a` 之上的未提交工作区，构建清单 `dirtyWorkingTree: true`。安装前 `scripts/check.sh` 通过，含 43 个 Java 测试、22 个 Swift 测试和 Mac 全量源码编译。然后才把 `versionCode` 和 `versionName` 从 71 改为 72。`UserServiceArgs.version` 源码里仍是 71；正在运行的上一份是 70，所以装上 72 时 Shizuku 会换进程。没有改 Mac 版本，没有重打包 Mac。

- 构建：`android.sh --remote` 先跑 `lib/android/build.sh`，Java 测试通过。APK SHA-256 `55cb81109a1537864f2599054c8f42edc9781230fecbc6c3e5d4ead0f96a7fac`，5296426 字节。
- 安装任务 `4affab5329a346b294df1581ca880c43`，保留数据，`verified: true`、`completed: true`。先前主进程 12374、`:helper` 30882；装完后主进程 21407、`:helper` 21685。前台服务和主页都起来了，远程版本 72。`firstInstallTime` 仍是 2026-10-17 00:24:17。
- 装完后仍是 `192.168.0.108:43333` 这一条 `device`。本地与远程都在线，远程已确认。没有卸载，没有把 `adb_wifi_enabled` 写成 0，公网中继没有改。
- 验收：短开终端和投屏再关掉。没有单独的 `:terminal` 或 `:screen`，PTY 和采集都是 21685 的子进程。剪贴板共享开着，关掉后助手留下。手电保持关闭。见[共用助手](history/validation.md#2026-10-17-android-72-共用助手)。荣耀相机 `ACTION_IMAGE_CAPTURE` 这次没有做。L4 没有开始。投屏关掉前还是 `starting`，`videoFrames` 是 0，没有等画面送到 Mac。

安装当时没有提交，也没有推送。源码和这段记录后来在 `ee4efaa` 提交并推送。装上的 APK 仍是提交前的工作区构建，上面的 SHA-256 不变。

## Mac 33 进程生命周期与备份整理（2026-10-06）

用户要求处理多份应用与后台残留，并明确以职责、生命周期和恢复能力为设计标准。`/Applications` 中 7 份旧版手机工位已压缩、解压核对整包后移出应用目录；当前 Mac 32 也另行保留可恢复压缩包。归档使用新增的 `scripts/archive-mac-app.sh`，不再把隐藏 `.app` 当作长期备份。清理了本次核实的 19 个无主 `adb track-devices -l`，保留共享 adb server 与运行中的正式 App。

Mac 33 的设备状态订阅由 App 内的 adb smart socket 持有；网关状态客户端用 stdin 管道绑定 App 生命周期，EOF 取消空闲 HTTP 读取。独立 MCP 网关仍服务其他客户端，App 退出不终止它。源码与使用约束见 [Mac App](mac-app.md)。

统一本机检查通过，包括归档校验与拒绝运行中应用、四个 Go 模块 race、真实中继 TLS 联合合约、34 个 Java 测试、18 个 Swift 测试及 Mac 全量源码编译。新增回归覆盖 adb 分片、失败应答、握手超时、断线重连、停止和重启，以及 App 管道关闭时取消 HTTP 等待；完整 Mac 构建通过。安装发生在源码提交之前，构建清单保留 `dirtyWorkingTree: true` 的事实。

已安装 Mac 0.1.0 (33)，完整目录清单 SHA-256 为 `576de9bbfc138846da064bcfff03a8456dc6322010ac187993c8447311433c39`，与最终构建一致，深层严格签名通过；原钥匙串助手字节和配对身份保留。本机实测正常退出、SIGTERM、SIGKILL 后专属状态监听均消失，三次重开后均只有一个 App 和一个状态客户端，无 adb tracker 残留；共享 adb server 与独立 MCP 网关 PID 保持不变。App 自己持有到 adb server 的已建立连接，最终本地、远程均在线且远程已验证。

本次未安装手机 APK、未更改手机权限或公网中继。退出与重启验证在没有活动录屏、投屏的情况下进行，不代替媒体会话被强制结束时的验收。归档、安装与进程回执保存在忽略的 `build/.phone-station/process-cleanup-20261006/`；构建清单和实际部署回执分别保留。

## 应用弹窗更新与安装（2026-10-06）

两端应用自己的选择和确认弹窗使用统一的圆角面板、功能图标、勾选与语义按钮，保留立即选择和确认后执行的原有行为。Android 包括语言、主题、通知显示方式、缺权限提示与清除配置；Mac 包括语言、主题与清除 Mac 配置。继续使用 Android 69 与 Mac 0.1.0 (32)，以实际摘要区分同版本产物。

| 已安装产物 | SHA-256 |
|---|---|
| Android APK | `53b1e67283f17831a08526aa58c6004202843f4d9009e1e7baa448b1cae56ae7` |
| Mac 完整目录清单 | `203a83ed2f1c9612e98e567fc173c260c7dfe2074853090cf35f41e37e3b27ae` |

Android 经已有远程通道保留数据升级，任务 `1cc1ade3e9534668b3bbab0de628c2d8` 返回 `verified: true`、`completed: true`；安装摘要一致，主页与前台 MCP 服务启动、进程更换、同任务启动证明和实际远程恢复均确认。没有回退 adb 安装、卸载或重做配对；功能总开关、选择与远程权限前后核对一致。

Mac 退出旧 App 与网关后保留旧整包，替换并核对完整目录、深层严格签名、随包 APK 与钥匙串助手字节。安装后的 App 与监听网关最终都从 `/Applications/手机工位.app/` 运行，本地、远程同时在线；核对期间自动启动的仓库网关已停止，并恢复正式安装目录的监听进程。回执、构建日志、原生渲染与旧 Mac 包保存在忽略的 `build/.phone-station/dialog-install-20261006/`，构建清单的 `deployed: false` 与独立部署回执分别保留。

完整构建与随附回归、Mac 三类弹窗的中英 × 浅深色原生离屏渲染通过。实际点击、键盘、Android 真机外观与大字号等未验收边界见 [本轮验证记录](history/validation.md#2026-10-06-应用弹窗样式)。安装时源码为 main 未提交工作区；随后用户明确要求提交和推送，不改变上述已安装产物的构建事实。公网中继未改动或重启。

## 中英语言与深浅主题安装（2026-10-06）

用户要求安装两端语言与外观更新。此次继续使用 Android 69 与 Mac 0.1.0 (32)，以以下实际产物摘要区分先前同版本包。源码保留在 main 未提交工作区，未提交或推送；公网中继 5 没有更新或重启。

| 已安装产物 | SHA-256 |
|---|---|
| Android 修正版 APK | `72db6c45abb4c5a58378499f7e180f11bf6fb4cbec7e07e8cbd3ca0562f32411` |
| Mac 完整目录清单 | `ead3a19d098f283a5a11201856fe3dbb184e0d00b8e6e0d3d9e038dfb6f51c7e` |

首次远程安装任务 `ead02b0817d54d6fab2bddb1d53f7dec` 的包管理器提交成功，设备 APK 摘要与当次包一致，但新应用在创建 Application 时崩溃，安装助手记录自动启动失败。原因是 Android 的 ICU 正则引擎要求转义右花括号，而本机 JDK 接受了未转义写法。已修正模板检测与替换所用的三个正则，重新完成 Android 和 Mac 完整构建，并在 PGT-AN20 / Android 15 的 ART 中运行实际显示词典及 `StationTextTest`，包括连接／权限组合文案和参数原值保留，回归通过。原远程任务保持失败事实，不把后续修复描述为原任务自动恢复成功。

远程应用因崩溃无法提供修复通道，经用户明确允许后，通过已有 adb 执行修正版的 `install -r`，保留应用数据；没有卸载、重新配对或补授权限。修正版 APK 摘要一致，主页启动成功，应用 PID 后续核对稳定，MCP 已进入前台服务，实际远程初始化返回 69 且连接在线。原功能总开关、功能选择与远程权限核对保留。

Mac 先核对新包、签名和钥匙串助手身份，退出旧 App 与网关，保留旧完整目录，再替换并启动新应用。安装目录清单、严格深层签名、随包修正版 APK 均核对一致；实际 App 与监听网关从 `/Applications/手机工位.app/` 运行，两条通道已确认在线。钥匙串助手字节未变。独立安装回执及旧 Mac 整包保存在忽略的 `build/.phone-station/i18n-appearance-install-20261006/`，构建清单仍保留构建时的 `deployed: false`。

两端真实语言／主题菜单点击、选择持久化的设备验收、大字号／窄屏与系统明暗切换尚未实测；安装、运行时回归和服务恢复不能替代这些界面验收。前期原生渲染与本机回归见 [验证记录](history/validation.md#2026-10-06-中英语言与深浅主题本机构建)。

## Android 69 / Mac 32 / 中继 5 控制与事件候选（2026-10-06）

手机控制通道改为 WSS；剪贴板和通知采用系统变化回调、订阅租约、事件触发读取与低频校准，未订阅或旧版连接继续轮询。事件只携带变化主题，不携带正文。持久操作编号、结果回执和断线后不重放的约束保留；连接与订阅恢复规则见 [远程控制与事件](history/remote-control.md)。

统一本机检查通过：42 份 Markdown 文档链接、67 个 Python 用例、33 个 Java 测试程序、四个 Go 模块 race、真实中继 TLS 联合合约、Android 交叉编译、16 个 Swift 回归及 Mac 全量源码编译。另通过真实 Java WebSocket 客户端与 Go 中继的 TLS 联合验证，覆盖 SPKI 拒绝、操作执行与原结果确认。最终补充的通知正文独立过期和 Mac 有界串行发送分别通过 Java 租约回归、Swift 事件回归，并进入最后一次 Android / Mac 完整构建。

Android 69、Mac 0.1.0 (32) 和 Linux/amd64 中继 5 构建通过；APK 签名、Mac 深层严格签名与三份清单摘要核对通过，Mac 随包 APK 与独立 APK 完全一致。WebSocket 依赖的许可证及 SLF4J NOP 服务声明已核对进入 APK。

| 本机候选产物 | SHA-256 | 本地构建回执 |
|---|---|---|
| Android 69 APK | `f129fbc6cb6d450bbf94586b5c52e69e44046e25120084bbe3432133363c52d8` | `build/.phone-station/android-manifest.json` |
| Mac 0.1.0 (32) 整包清单 | `86279c43d5b246a6b7f03d46f4f01471b5ad3093a50d2b8431c311f793c8822f` | `build/.phone-station/mac-manifest.json` |
| 中继 5 Linux/amd64 | `3b5311c0f44b07779a97f59bdf80d2c46842453156ca2db63fe531ca69de7d8a` | `build/.phone-station/relay/linux-amd64/manifest.json` |

候选验证阶段源码保留在 main 未提交工作区，三份构建回执均为 `dirtyWorkingTree: true`、`deployed: false`；当时未提交、推送、运行云端 CI、安装手机或 Mac，也未停启公网服务。该阶段尚未验证真机剪贴板回调兼容性、Wi-Fi / 蜂窝 / VPN 切换、后台连接保持、实际延迟与耗电，以及生产代理 Upgrade 和升级后的服务恢复。随后经用户授权完成的部署另记下节。

## 控制与事件三端部署验收（2026-10-06）

上述候选构建后，用户明确要求「部署安装」，使用同一份 Android 69、Mac 32 与中继 5 产物完成三端更新，摘要与候选表一致。部署时源码为 main 未提交工作区，当时未推送或运行云端 CI；构建清单保留 `dirtyWorkingTree: true`、`deployed: false`，独立部署回执另记实际安装结果。后续源码提交不改变这份产物的构建事实。

中继更新前核对原版本 4、空间及路由，保留旧程序与 unit，停止后备份完整持久目录的 321 个文件，再替换并启动版本 5。停启约 0.248 秒；实际运行程序摘要、enabled / active / running、零自动故障重启和状态权限核实，配置、证书、私钥与 unit 摘要未变。旧 Android 68 经新中继仍可调用；未删除或恢复旧回执快照。回滚目标为保留当前完整状态的兼容持久版本 4。

Android 仅提交一次保留数据安装，任务 `30951fda337b4da082e135fa6a05401c` 原编号查询返回 `installed`、`verified: true`、`completed: true`。设备端 APK 摘要匹配，安装助手确认新进程、MCP 前台服务与本任务恢复标记，实际远程版本 69 且连接在线。使用 `--no-open`，只恢复后台、未打开手机主页；原远程权限选择保留。

Mac 更新前保存并核对 Mac 31 整包，退出旧 App 和网关后替换 Mac 32。安装目录完整摘要与深层严格签名通过，钥匙串助手字节一致，远程配对与网关身份保留。实际 App 与网关均从 `/Applications/手机工位.app/` 运行，随包 APK 与已安装 Android 69 相同，本地与远程初始化均返回 69，两通道同时在线。

真实中继确认 `control-v1` 已连接，25 秒采样中保持同一控制会话且刷新存活状态。经正式 Mac 网关到生产中继、再到手机的 `events-v1` 握手、订阅回复和 20 秒心跳通过；未建立过内容会话的 clientId 被手机拒绝，未授权请求 401、浏览器 Origin 403，手机与电脑角色隔离通过。探测未读取剪贴板或通知正文，未修改同步开关、未制造测试通知或复制内容。

独立回执与 Mac 31 完整备份位于本机忽略目录 `build/.phone-station/control-events-deployment-20261006/`，真实主机备份和回执留在个人运维记录。生产使用直连 TLS，无反向代理规则改动。尚未验证真机剪贴板变化回调和通知到达延迟、Wi-Fi / 蜂窝 / VPN 切换、长期后台连接与实际耗电；本次通道验证不代替这些实测。

## 发布入口

```sh
./scripts/check.sh
./scripts/build-relay.sh
lib/android/build.sh
./scripts/build-mac-app.sh
```

中继发布包在 `build/.phone-station/relay/linux-amd64/`，包含程序与 `manifest.json`。完整 Mac 构建也自动生成 `build/.phone-station/android-manifest.json` 和 `mac-manifest.json`。回执标明源码提交、工作区是否有未提交改动、三端源码版本、产物大小和摘要，默认 `deployed: false`。按用户授权部署未提交工作区时，清单如实保留 `dirtyWorkingTree: true`，Git 提交与推送需另有明确要求。只构建 Android 或需要重新核对本地产物时也可用下面的内部工具生成回执，不会连接设备：

```sh
python3 lib/release_manifest.py android build/phone-app.apk build/.phone-station/android-manifest.json
python3 lib/release_manifest.py mac 'build/.phone-station/手机工位.app' build/.phone-station/mac-manifest.json
```

APK 和中继回执使用文件 SHA-256；Mac 回执列出整个 App 内每个文件的相对路径、权限、大小和摘要，bundle-tree 的 SHA-256 来自这份清单的规范 JSON，覆盖主程序、网关、APK 与签名。手机最终记录安装任务编号、已安装 APK 摘要、实际 MCP 版本和服务恢复；Mac 核对整包清单、签名和实际网关路径；服务器核对程序摘要、systemd 状态、持久目录和经过 TLS 的角色鉴权。分别记录本机回归、APK/App 打包、Git 推送、设备部署、生产服务恢复，不能互相替代。

## 兼容顺序与回滚

当前控制与事件升级使用以下顺序；三端沿用已有配对，分别核实运行版本和通道恢复，不能只检查安装命令的退出码。

| 顺序 | 更新与验收 | 兼容行为 |
| --- | --- | --- |
| 1 | 中继 5：先备份旧程序，停机后备份完整持久目录；核对新进程摘要、TLS、权限和旧手机只读调用 | 兼容旧 HTTP poll/result/call；代理须支持新增两个 WSS 路径 |
| 2 | Android 69：保留数据安装；按原 jobId 核对 APK、completed、后台自动恢复和实际远程版本 | 旧中继能力接口明确 404 时回退轮询；其他连接错误不降级 |
| 3 | Mac 32：备份整包并退出旧 App 与网关，替换后核对签名、摘要和正式路径进程 | 未建立或被拒绝的主题继续原轮询；优先本地时不建立远程订阅 |

降级中继前仍须保留当前完整持久状态，并使用兼容 durable-epochs-v1 的版本。不能把安装前快照覆盖回去而遗失新回执。长连接握手通过不代表剪贴板系统回调、真实通知延迟或切网验收通过，分别记录证据与未完成项。

首次从旧内存版迁入持久协议时，先安装 Mac 20 并确认它可与旧中继通信，再更新公网中继 2；Android 继续透传操作编号，无需为会话协议再次配对。新中继拒绝旧的无会话编号，旧 Mac 不能在服务器升级后继续调用。更新保留原证书与两枚角色令牌；地址、端口和对外范围不变。

公网切换前，准备新二进制、验证摘要和 systemd 模板，确认磁盘空间与状态目录权限；保留旧程序和旧 unit，配置与私钥按部署侧私密备份策略处理。停机窗口需要具体授权；停旧服务后才取得一致的状态副本，替换并启动新服务，再验收。通用步骤见 [中继 README](../server/relay/README.md)，实际主机操作由私有运维记录承载。

持久状态使用版本 1：`state.json` 保存配对身份摘要和当前会话代号；每个回执独立落盘，结果正文单独保存。配对凭据、状态目录和二进制版本必须一起考虑恢复。单实例文件锁防止两份服务写同一目录；损坏或不兼容时启动失败，不能静默生成新会话来掩盖损坏。

新服务一旦接收过操作，回滚仅能使用能够读取该状态格式、保留旧编号拒绝语义的版本。原内存版不属于安全回滚目标。首次启用失败且尚未接收任何新操作时，核实后可以恢复旧服务；接收过操作后优先修复或恢复兼容的持久版，不能丢弃回执。备份通过停服务后的完整目录副本保持一致，不单独复制正在更新的某个文件。

## 验收记录

2026-10-03：统一本机检查通过，包含文档镜像与 36 份 Markdown 链接、51 个 Python 用例、28 个纯 Java 测试、两个 Go 模块 race、真实中继 TLS 联合合约、12 个 Swift 测试及 Mac 全量源码编译。新增覆盖关闭/存储失效的等待轮询和结果正文/完成回执落盘失败。之前云端配对测试依赖未安装的 rg，已改用系统 grep；完整 Mac 编译使用 macOS 26 API，补充 SDK 前置核对并让 CI 选择已安装的新 Xcode。连接帧解码器显式声明初始化入口，兼容云端 Swift 对私有存储属性的访问控制；原分片解码回归保留。发布源码提交的 [Mac 全量与 Linux CI](https://github.com/qx0657/phone-station/actions/runs/37130545576) 均通过。

源码迁移保留原相关提交，并逐文件核对迁移前的未提交修改。最终发布包从干净提交 `551714e6ff67e6f812b3c50673cb4750f05fa30f` 构建，三份清单的 `dirtyWorkingTree` 与 `deployed` 均为 false；重新计算产物摘要一致，Mac 整包签名核对通过。结果缓存的读取窗口与空闲时物理清理边界见 [中继合约](history/relay-contract.md#会话编号与兼容)。

| 产物 | SHA-256 | 本地回执 |
|---|---|---|
| Linux/amd64 中继 2 | `018c2ab442a759d7bc6de3084d8c2f186d4468e7d91d5e8409b44de016625632` | `build/.phone-station/relay/linux-amd64/manifest.json` |
| Android 60 APK | `f5ad85e97096733e4efc21b9e9032478d121b5a7040df7619428d60bbe5afa70` | `build/.phone-station/android-manifest.json` |
| Mac 0.1.0 (20) 整包清单 | `0642738a1f5fe050a919d83365a82403110c79d6d718ae667810d541af7a63bf` | `build/.phone-station/mac-manifest.json` |

切换前，中继候选程序已在目标 Linux 上核对同一摘要、版本输出及 systemd unit 语法；旧 Mac 整包、旧中继程序和 unit 的恢复副本已准备。候选包核对与生产部署分别记录。

## 生产切换验收

2026-10-03 用户明确授权生产切换后，先安装 Mac 0.1.0 (20)，核对整包清单与签名，并验证它通过原中继完成初始化、工具列表及只读状态调用。新版钥匙串助手读取已有凭据时需要用户完成系统授权；处理见 [故障排查](troubleshooting.md)。原配对、证书指纹、凭据配置标识与本机网关身份均保留。

随后更新公网中继 2 的程序与 systemd unit，服务停启约 1 秒，恢复为 enabled / active / running。生产程序摘要与上述发布清单一致，持久目录 0700、文件 0600；已观察到完成回执与短期结果缓存。配置、证书和私钥摘要核对未变，端口与配对沿用。

公网 TLS、IP 主机名与原 SPKI 固定验证通过；无令牌、错误令牌、手机角色访问电脑接口、电脑角色提交手机结果均返回 401，正确电脑角色握手返回 200 并提供持久会话代号。Mac 经中继完成初始化、列出 43 个工具、读取设备及控件状态；统一入口的本地调用也通过，两通道均在线。

中继切换阶段手机保留 59，已验证可透传新编号；随后按用户要求远程升级到上述同一提交的 APK 60，安装任务回执为 `installed`、`verified: true`、`completed: true`。已安装 APK 的 SHA-256 与发布清单一致，助手记录服务与主页自动启动、进程更换及本次任务标记通过；本地与远程 MCP 均实际返回 60，原配对与 Shizuku 可用状态保留。

手机升级后曾观察到一条已派发请求仍为 running，远程队列阻塞。停止同一持久中继、备份完整状态后原版本恢复启动，旧请求转为 unknown 且回执保留；仅查询原安装任务，未重新安装或手动重放启动。手机服务与主页的自动拉起检查通过，远程通道则在此次中继恢复后通过验收；不能将本次情况描述为全程无需部署侧介入。处理见 [故障排查](troubleshooting.md)。

构建清单继续记录构建时的 `deployed: false`，独立部署回执记录 `deployed: true` 与三端验收结果，保存在私有运维记录及忽略的本地构建目录。持久服务已接收操作，后续恢复必须保留状态目录并使用兼容持久版本，不能回退原内存程序。

## Mac 21 远程命令

2026-10-04：命令页保存的 `shell …` 在只有远程连接时通过 Shizuku 后台任务执行，按机型与 Shizuku 状态逐条启用并说明不可用原因。本地仍优先使用 adb；交互式终端没有扩展到远程。提交前持久保存手机任务编号，应答丢失或 App 重启后只查询原编号，不重新提交，也不回退 adb。结果未知时暂停新远程命令，可查询原任务或结束本机跟进。

统一本机检查通过：51 项 Python 测试、28 个 Java 测试程序、两个 Go 模块 race、真实中继 TLS 联合合约、13 个 Swift 测试及 Mac 全量源码编译。完整 Mac 21 与随包 Android 60 APK 打包通过；本次只修改 Mac，手机与公网中继无需更新。

使用本次 `CommandSession` 源码注入固定的 `remote-call` 传输，保留现有本地连接，确认实际中继上的 PGT-AN20 与 Shizuku shell 身份。两个只读任务完成：前台应用管道查询、引号与机型查询；通过原任务状态查询取得结果。模拟回归另覆盖丢失提交应答、App 重启、未知/缺失回执、编号不匹配、连接变化和拒绝/超时结果。

Mac 安装包从干净提交 `387e8f3502719f1e6dc3a409c69cf920d598a167` 构建，整包 SHA-256 为 `0341853cd6decdda031fd7ed49a0290c9f1f161b38404f6c162dab414cfb8e8c`。已退出旧 App 与本机网关、保留 Mac 20 完整备份，再替换并启动 Mac 21；安装目录整包摘要与构建清单相同，签名核对通过。实际网关进程使用 `/Applications/手机工位.app/Contents/Resources/phone-station/lib/phone-relay-gateway`，本地与远程均已确认在线。安装后通过该网关再次完成上述两个远程只读命令。原配对与凭据沿用，没有更新手机 Android 60 或公网中继 2。构建清单仍为 `deployed: false`，独立安装回执 `build/.phone-station/mac-21-deployment.json` 为 `deployed: true` 并记录连接验收。

首次云端检查在已有的 `McpHttpTest` 慢请求用例触发 Broken pipe：服务器按绝对期限关闭连接后，客户端仍可能继续写入。后续提交 `187ce1978d8d2969395253ae76be47ba925000de` 只修正该回归测试，允许写端断开并继续严格验证实际 HTTP 408 与 1500 毫秒上限，未改变 Android 运行逻辑。该用例连续运行 12 次、统一本机检查及 Android 打包通过；[修正后的 Mac 与 Linux CI](https://github.com/qx0657/phone-station/actions/runs/37136601098) 均通过。


## Mac 22 远程交互终端

2026-10-04：Mac 22 和 Android 61 增加经现有 MCP 中继使用的 Shizuku PTY。只有远程连接时，Mac「adb 命令」页可在系统终端中打开远程 shell；本地 adb 在线时继续优先本地终端。远程会话保留目录和环境，支持 Ctrl-C、持续输出、UTF-8、方向键编辑和窗口尺寸同步。短暂断线或 Mac 客户端退出后按原 sessionId 恢复；输入应答丢失时只查询原输入序号，不重发。会话 60 秒无人读取或达到 1 小时时清理前台和后台进程，手机应用或 Shizuku 重启后不重建原 shell。

统一本机检查通过：59 项 Python 测试、29 个 Java 测试程序、三个 Go 模块 race、Android/arm64 交叉编译、真实中继 TLS 联合合约、13 个 Swift 测试及 Mac 全量源码编译。完整 APK 与 App 打包通过，[最终代码的 Mac 与 Linux CI](https://github.com/qx0657/phone-station/actions/runs/37140717519) 均通过；Linux 另执行真实 PTY 的目录、Ctrl-C 和尺寸回归。云端曾发现服务关闭会覆盖尚留在活跃列表中的已过期回执；已修正为只将 queued/running 标记未知，确定性回归能捕获原实现，修正后该测试连续运行 30 次通过。

两端最终产物均来自干净提交 `8b6f407c8ccccb003530f9421cbeb8be520fbe3b`，构建清单 `dirtyWorkingTree: false`。手机安装任务 `62fec1a81a31495aa301c2409653af38` 保留原数据，只恢复后台服务，未打开手机主页。首次电脑等待未确认；安装助手已有成功退出码，随后按原编号经远程查询得到 `installed`、`verified: true`、`completed: true`，没有重新安装该任务。服务记录确认进程更换、MCP 前台服务及相同 PID 的本次任务标记；最终 Mac 网关替换并启动后，本地与远程 MCP 均实际返回 61，两通道均在线。公网中继 2 保留原程序与持久回执，本轮没有停启公网服务。

| 实际安装产物 | SHA-256 | 独立部署回执 |
|---|---|---|
| Android 61 APK（与最终 Mac 随包 APK 相同） | `b95a4fa6f222ebcb49c71c3c41736081cbfcdfbd229296945f298bbc48e4b02f` | `build/.phone-station/android-61-deployment.json` |
| Mac 0.1.0 (22) 整包清单 | `0572e8967ed83b59021c6fa9ad787a4d8c60ad2970f77613d196d5cb2ff1e289` | `build/.phone-station/mac-22-deployment.json` |

Mac 安装保留旧 App 的完整备份，核对安装目录整包摘要、深层严格签名，以及实际 App 和网关均从 `/Applications/手机工位.app/` 运行。构建过程同时修正钥匙串助手的程序身份：旧输出名含 PID，源码未改也会改变模块名和临时签名。现在按源码、目标架构和二进制摘要复用未变化的已授权助手，新编译使用固定模块名与文件名；真实编译回归验证两个不同目录的产物摘要一致。最终包保留原已授权助手的相同字节和签名，沿用配对与凭据，两通道恢复已核实。

PGT-AN20 / Android 15 的实际远程验收确认 PTY、目录与环境保留、Ctrl-C 中断后 shell 继续运行、尺寸 110×37、中文输出、方向键编辑、持续输出及原会话读取。注入输入应答丢失后只查询原序号，命令仅执行一次。断读 64 秒后原会话为 expired，shell 与已记录的后台 sleep 子进程均已不存在。已安装 Mac 的随包终端客户端被强杀后，以同一编号恢复并核对原目录和环境；Ctrl-] 关闭成功，正常关闭后本机 TTY 模式恢复。原生 Android 提示符来自系统 mksh 配置，真机验收按实际提示符判断，不依赖自定义 PS1。

## 远程实时屏幕初始候选记录

以下保留首次候选阶段的计划与当时状态，正式部署结果见最终验收记录。

Android 62、Mac 0.1.0 (23)、公网中继 3 增加仅远程连接时的实时投屏、手机音频、鼠标/键盘输入和 Mac MP4 保存，详见 [远程屏幕](history/remote-screen.md)。视频连接与 MCP 队列分开；公网服务保留 durable-epochs-v1 状态格式、原回执与配对。中继 2 能继续提供原 MCP 功能，但不能承载新屏幕连接。

候选产物先由 `scripts/check.sh`、`lib/android/build.sh`、`scripts/build-mac-app.sh` 和 `scripts/build-relay.sh` 验证。公网切换需要覆盖中继 3 停启的具体授权，再保留原程序与完整持久目录并升级，随后通过远程安装 Android 62、替换 Mac 23，验收仅远程投屏、声音、控制、录屏和关闭后的进程清理。切换失败时恢复能读取同一状态格式的中继 2；不删除回执、不回到内存版。尚未完成部署和真机屏幕验收，不能将候选源码与产物描述为已上线。

## Android 63 / Mac 24 真机修复候选

2026-10-04：仅远程真机部署时发现 Android 62 的采集 UserService 引用了桌面 JDK 的 `ProcessBuilder.Redirect.DISCARD`，Android 15 没有该字段，服务退出后返回 DeadObjectException。改为独立线程排空错误流，资产读取使用有界循环，并区分 Binder 身份错误与连接中断。修复后的临时 APK 已在完全断开 adb 时完成实时 H.264/AAC 收流、18.3 秒 MP4 保存与会话结束；音频当时为静音，实际声音与控制验收继续进行。正式修复版本为 Android 63、Mac 24；视频默认 2 Mbps，为远程控制与 MCP 留出带宽，打开投屏时沿用 scrcpy 的唤醒行为。正式产物安装与三端恢复另记验收回执。

## Mac 25 录屏音轨修复

2026-10-04：真机录屏发现连接建立较慢时，音频元数据的等待期限在收到画面前已耗尽，MP4 可能只保存视频。Mac 25 从第一帧画面开始计算等待期限，增加延迟 AAC 元数据的原生回归。在仅蜂窝、adb 离线的 PGT-AN20 上，修复代码完成 81.5 秒 H.264/AAC 录制，48 kHz 双声道解码后具有非零声音；原生窗口点击、Home 与返回键生效，关闭窗口保存成功，采集进程退出，Wi-Fi 已恢复。最终整包部署见下方验收回执。

## 远程实时屏幕最终部署验收（2026-10-04）

用户明确要求真机部署后，Android 63 与中继 3 使用干净提交 `880a07312a447a98cce4b1272d2067c0b0192c49`，Mac 25 使用干净提交 `a37d9d8b6f196e579798b7dd8cdbb169b6e69c69`。完整本机检查通过：59 个 Python、29 个 Java、4 个 Go 模块 race、真实 TLS 中继联合合约、15 个 Swift 回归与 Mac 全量编译；三端正式构建通过。Android 安装任务 `565599af376d45cb83f62fe1ea14d3d0` 原编号查询确认 `verified: true`、`completed: true`，保留数据、后台服务自动恢复，实际远程 MCP 返回 63。

| 实际部署产物 | SHA-256 |
|---|---|
| Android 63 APK | `9c60f4c715f634c7a5bcb08d63f6cb58d3613e990901c1857d2bf5b7cb20d21b` |
| Mac 0.1.0 (25) 整包清单 | `f62296354b84845c09933a7480a6e11f22b03b70f4e678765e546e93c04101a4` |
| 中继 3 Linux/amd64 | `9a9f77acbe0db43f77023de221eede03d199f0e3c78f9d1e6512f7505e355214` |

Mac 完整安装目录的整包清单与深层严格签名匹配，已授权钥匙串助手保留相同字节，随包 APK 与实际安装的 Android 63 相同，并在清单单独登记其源码提交。App 和网关均从正式安装目录运行，本地与远程通道同时在线。公网中继最终 stop/start 为 0.091 秒，实际执行文件摘要、active/running 与零自动重启核实；原配置、证书、私钥、unit 和 durable-epochs-v1 回执全部保留并完成持久目录备份。初次候选的进程就绪竞态及 Android 临时修复恢复单独保留记录，没有重放安装或删除回执。

PGT-AN20 / Android 15 的仅蜂窝、adb 离线验收确认原生实时画面、鼠标点击、Home/返回键与 81.5 秒 MP4；H.264 736×1600、AAC 48 kHz 双声道，音频峰值 -24.6 dB，两个流时间戳严格递增且解码通过。最终干净 Mac 代码再次完成 15.3 秒仅远程 MP4 保存与解码。停止录屏保留投屏、关闭窗口保存已有录像，结束后采集进程退出。普通 Wi-Fi 已恢复，无线调试保持开启，临时手机测试文件已清理。

独立三端回执在本机忽略目录 `build/.phone-station/remote-screen-deployment/final-deployment.json`，实际主机记录留在个人运维仓库，手机画面与录像只留本机。未验证其他机型、手机重启后的 Shizuku 自动恢复或一小时持续会话。

两份实际代码提交的 CI 均通过：[Android / 中继构建提交](https://github.com/qx0657/phone-station/actions/runs/37207629488)、[Mac 25 修复提交](https://github.com/qx0657/phone-station/actions/runs/37209193835)。后续部署回执只更新文档，不改变上述实际安装产物。
