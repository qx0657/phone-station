# 手机工位全软件审计
**架构、实现、交互与发布**　｜　2026-12-14　｜　基线 `main@ff0368a87c94b37704bc12c199c75a6e453e116f`

## 先决定第一批交付

**图库按 B 重写。全软件优先修正操作结果与恢复方式。** 先让用户知道哪一项实际完成、哪一项结果未知、下一次点击会不会重复执行。优先处理缓存清理、安装结果判断，两者已有可重复的反例。图库索引可并行开发。等文件交付和控制请求在大文件、断连、换机下都有确定行为，再把新入口向所有用户开放。

现有进程分布有理由保留。手机掌握文件与权限，Mac 承载窗口与协调，网关处理协议和选路，中继独立部署。跨进程边界最需要重做的部分是**操作归属、结果合同、批次恢复、传输资源上限**。先把这些行为写成测试。把 1,400 行文件机械拆成许多小文件，无法阻止已经成功的一次清理被再次执行。

| 建议先后 | 用户可能遇到什么 | 依据强度 | 对应执行规范 |
|---|---|---|---|
| 1 | 第二个包清理失败，第一个已经执行，用户拿不到分项结果 | Java 合成复现 | Task 01–06 |
| 2 | 返回空结果或超时仍显示「已安装」，切页和连续拖包可能丢任务 | Swift 判断复现，生命周期风险来自源码 | Task 02、07–09 |
| 3 | 图库显示已到底，实际仍有相片，重进仍缺相册 | 真实查询和替身的顺序不同，源码推演 | G01–G14、Task 10 |
| 4 | 大文件下载占用与文件一起增长，操作已超时还在等锁 | 缓冲链源码确认，Go 阻塞复现 | Task 11–14 |
| 5 | 工具错误、传输完成和业务完成表达不一致，手机活动详情可能退回较早结果 | 多端源码交叉核对 | Task 02、03、15–16、21–22 |

**交付导航**　`phone-system-execution.md` 是给编程模型的五章执行规范。图库专项 `phone-gallery-refactor-spec.md` 已随照片库从仓库去掉。前缀 G 仍指那份专项当时的任务号。本文保留当时的审计，不把它当成现行产品。本文末尾给出复现实验。报告中的 Task 编号均指全软件规范，方案与门槛均待实施。

## 证据与边界

在 `/Users/glow/dev/phone` 对照 Git 跟踪清单和主要入口，按用户操作纵向追踪 UI → 请求 → 网关 → 手机 → 回执 → 反馈。**整仓覆盖到模块和关键路径，未逐行证明每个分支。** 用 `git ls-tree -r --name-only HEAD` 得到 821 条跟踪路径。统计只计所列后缀的常规源文件，跳过软链，以 Test、_test 后缀和 test_ 前缀及 test 目录识别测试。用临时归档隔离构建产物。基线以此提交为准，未把其他工作区或待合并修改算入。

| 分区 | 生产源码数 / 行数 | 测试源码数 | 审阅重点 |
|---|---:|---:|---|
| app/mac | 109 / 27,950 | 46 | SwiftUI、AppKit、会话、窗口、Core Audio 的 C 代码 |
| lib/android/src 和 test | 207 / 34,481 | 75 | Java 17、手写 View、平台能力、RPC、文件与持久状态 |
| lib/android/screen、terminal、microphone | 10 / 1,567 | 5 | Go 屏幕与 PTY，麦克风 Java 助手及构建入口 |
| lib/remote-gateway | 12 / 5,632 | 20 | 目录、路由、队列、传输 |
| lib/link | 20 / 5,621 | 15 | 双端链路、收发及流控 |
| lib/stationd | 15 / 2,022 | 8 | 本地服务、设备发现、屏幕 |
| server/relay | 13 / 3,723 | 8 | 当前 v6 启动、旧实现兼容联测 |
| scripts | 29 / 2,390 | 0 个同目录测试 | 脚本的回归测试主要在 lib 下 |
| lib 其余子树 | 49 / 6,794 | 22 | Python、辅助工具、打包、本地化及构建 |
| 其余目录 | 5 / 547 | 1 | 工程内技能、说明、CI 和配置另查 |

**基线实跑**　在上述提交的临时副本运行 `./scripts/check.sh -j 4`，退出 0，用时 57.9 秒。日志报告页面订阅表 20 页、Markdown 48 份、镜像与脚本检查、六个 Go 模块 race、Android 交叉编译及中继合约、Python 23、Java 76、Swift 45 和 Mac 全量源码编译通过。计数来自检查器的测试入口，不能换算为覆盖率。下面的反例在此后单独运行。

**验证缺口**　未安装或驱动手机，未打开用户工作中的网关，未做屏幕或音频采集，未构建签名发布包，未操作公网中继。UI 结论依据界面源代码、资源及交互状态，没有运行窗口、读屏器或帧时序证据。未做线上负载、隐私合规或攻防评估。`PRODUCT.md` 把已有设备验证范围限定在荣耀 PGT-AN20 / Android 15。本报告没有扩大该范围。

## 关键路径与架构判断

下文用 M 表示 `app/mac`，A 表示 `lib/android/src/dev/phonestation`，J 表示 `lib/android/test`，G 表示 `lib/remote-gateway`，L 表示 `lib/link`，R 表示 `server/relay`。代码行号相对上述提交。P0 表示足以立即停止有关发布的已证实损害，P1 为应在扩大使用前解决，P2 为随下一批修正，P3 为后续整理。本次未确认 P0。标记“复现”只指末尾给出的受控输入。

### 1　P1　清理对外表现为一批，实际按包逐一生效

- **证据**　`M/StorageWorkspace.swift:447–475` 用勾选集合传 mode、packages、confirm。`A/McpProtocol.java:427–430` 和 `A/FileOps.java:153` 转发。`A/StorageClean.java:45–114` 在执行时重新枚举可见目标，以列表保存选择，按顺序累加预览值和调用清理。全部返回之后才生成 ID，最后写入 `clean-receipts`。`A/FileMcpService.java:120` 设置该目录。`J/StorageScanTest.java:65–98` 已有单项路径。
- **复现**　替身的第一包成功，第二包抛出错误，专项目录中 0 张回执。另一轮给同一个 4 字节包两次，产生两次回调，返回 8。Mac 当前用集合，重复样本针对协议输入。返回值来自估计，不能据此宣称已释放相同磁盘空间。
- **后果**　界面在失败时也丢弃预览，用户无法凭这批的编号核对中间进度。链路另有操作记录，不能还原每一包的结果。即便所有调用成功，最终写盘失败也会留下确认缺口。
- **决策**　批次 ID 在提交之前确定。手机在第一次副作用前持久化清单，每一项先落“正在执行”，执行后落结局。中断保留未知，不自动重放。缩小首版范围，先做选择校验、逐项记账和按号只读恢复，暂缓历史报表美化。

### 2　P1　安装交给页面变化触发，成功判据过宽

- **证据**　`M/Station.swift:24–25,213,337–357` 只有一个 pendingAPK，传输完成回调走文件放置。`M/AppsPage.swift:122–123,193–195,298–315,868–901` 监听该项变为 done 才开始安装。pendingAPKRoute 在这份基线只有声明与赋值。`M/TransferQueue.swift:6–41,58–102,120–150` 队列持有共享连接信息，条目没有持久的设备归属。`M/LibraryWorkspace.swift:6–18` 确实保护了单次 RPC 的排队、发出与返回。
- **复现**　截取 `AppsPage.swift:885–891` 原判断，输入 `{}`、`{"exitCode":null,"timedOut":true}`、`{"exitCode":0,"timedOut":true}` 和布尔 false 均得到“已安装”。`G/catalog.go:343–344` 路由到 install.run，`A/StationBridge.java:169–172` 调用执行器，`A/ShellRunner.java:48–59` 明确有 timedOut 和可为空的 exitCode。单独实验未证明每种输入都能经真实链路到达。
- **推演**　若切页期间上传已完成，重新挂载的监听可能错过转换。后一个包可能覆盖待处理 ID，旧任务又可能清空新槽。仅凭 endpoint、可空 serial 和当前通道，无法证明排队至安装期间一直面对同一设备。未观察到真实误装。
- **决策**　先收紧成功判据。上传成功只进入“已传送”。每个任务按设备与本机 UUID 独立排队，安装由常驻协调器触发。已有 `M/SetupSession.swift:45,169` 和 `M/InstallTask.swift` 服务另一条安装与恢复路径，保留其语义和存量编号，禁止用它们冒充拖包安装的服务端查询能力。

### 3　P1　图库先截页后过滤，缓存与 UI 又能把缺口固化

`A/MediaThumbnailHost.java:149–188,298–311` 先取原始行再过滤，`J/MediaLibraryTest.java:300–312` 的替身顺序相反。若首 37 行只有 36 个有效项，后面还有有效图片，按有效数量判结束会漏后页。`A/MediaLibrary.java:205–262` 的共享时间戳可能被其他页续期。`M/PhotoLibrary.swift:155–158,311–320,385–386` 已有内容时会跳过失败计划，`M/LibraryCache.swift:34–52` 又复用模型。

**保留 B 的原因**　只改一处 hasMore 不能保证相册数、页顺序、缓存期限、重进补读四者一致。让 Android 索引独占“哪些行有效”，Mac 每相册独立提交，跨版本协商后才用游标。主线还有其他图库工作区的可能变更，落地前按符号和回归夹具核对差异，已修项跳过。原图的二进制传输独立列入全软件任务。

### 4　P1　大文件经过多次整包读，控制请求的截止时间又管不到等锁

**下载**　`L/share.go:55–56,287–317,489` 的上限为 2³¹−1 字节。实现先落临时文件，交付前用 `io.ReadAll` 读回。`L/route.go:30–59` 的 FetchOriginal 及 `G/link_proxy.go:111–129,148–225` 的 originalBytes 以 `[]byte` 交接。`M/FileTransfer.swift:16–37` 再用 `URLSession.data(for:)` 收到整块 Data。可以确定有随文件长度增长的分配，无法仅凭源码推算总峰值或断言某机型一定崩溃。原图、普通文件下载都要沿调用点改，不能只包一层流式 HTTP。

**移动**　`M/PhoneBrowser.swift:909–953,1127–1134` 先查长度和版本，防覆盖写入本机，再执行 trash_put。后半失败只保留失败名称，掩盖本地副本已落地的事实。`M/Station.swift:387–398` 也有收取入口。建议每个文件显示本地和源端两种结果。明确拒绝时显示「已复制，原件保留」，断连时显示「已复制，原件状态待核实」，只能检查状态。源端的版本校验与移入回收站若缺少同一操作内的保证，先仅开放复制。

**排队**　`G/link_proxy.go:241–321` 生产上传已走 PutReader。上传与普通 callLink 在各自的会话操作期间共用 linkMu，event.wait 和 event.states 走特例。`G/main.go:132–222` 的 remoteGate 是另一层。`M/ClipboardProtocol.swift:230–289,321–367` 的普通请求有 64 个等待位和公平策略，超时主要在出队后计，另有 callDetached。实验持有 linkMu，给控制调用 30 ms 预算，到期再等 80 ms 仍未返回，解锁后得到 DeadlineExceeded。连续三次一致。实验只证明等锁阶段无法按该截止时间退出，未测真实上传的排队分布。

**决策**　保留单连接互斥，给等待者可取消的排队入口，发出前再次检查预算。`L/local_call.go:34–80` 会设置连接级 deadline，直接去锁存在干扰同一连接其他调用的风险。大文件改为完整校验后交出文件句柄，Mac 先下载到临时文件再无覆盖提交。允许失败的只读路由从零重取，每次使用独立临时文件。写操作进入发送阶段后禁止自动换路重放。

### 5　P1　业务结果的解释分散在四层，发布验证无法证明它们一致

| 边界 | 已有证据 | 需要补的保证 |
|---|---|---|
| 工具声明与执行 | `A/McpCatalog.java:37,61,105,120`、`A/McpProtocol.java:427–430`、`A/LinkTools.java:12–67`、`G/catalog.go:118,313,343–344` 分别声明、改名或路由 | 用同一组字节夹具验证两条路径与 Mac 解码，先覆盖清理、安装、图库、移动。保留按能力过滤的差异 |
| 信封与业务 | `G/catalog.go:445–488,534–565,624–631` 有非 complete 归一到 -32001、空或无效 JSON 回退到 `{}` 的分支。`M/ClipboardProtocol.swift:379–406` 对 RPC data.code 已有读取，工具 isError 分支丢结构化错误 | 对要求结构化返回的工具校验结果，未知错误保留原码并作失败处理。Mac 还要求 MCP content，裸 `{}` 会被拒绝，不能据此把网关分支认定为安装误报的直接原因 |
| 操作与查询 | `G/link_proxy.go:751–794` 从 jobId、sessionId、id 等推导链路 op，PTY 另有规则。`A/OperationJobs.java:41–78` 已有进程中断后 unknown 语义 | 分开 RPC 关联号、单次传输号、业务批次号与存量后台任务号。只读查询不可继承写入的去重键，未知状态不等于可重发 |
| 手机活动 | `A/ActivityLog.java:129–162` 知道 `A/link/LinkReceipts.java` 的 v1 制表分隔存储。`A/StationDesk.java:258–290` 异步拉详情只检查 Activity 是否被销毁 | 文件格式只在一个只读适配器内解释。迟到请求还需匹配当前选择和请求次序。参照 `M/ActivityList.swift:273,290–303` 的 requestID |
| 真实部署入口 | `R/cmd/phone-relay/main.go:75–80` 启动 internal/v6。`R/relay.go:3–9` 的 Open 对应旧实现，`G/relay_integration_test.go:19–40` 对它做真实 TLS 与重启联测 | 保留旧回归。`R/internal/v6/client_link_test.go:231,277,417,480` 和 `J/RemoteLinkTest.java:206`、`J/CrossLinkTest.java:220` 已有 v6 测试。再让实际启动配置也跑重启、恢复和结果核对，避免把不同范围的通过混成一项 |

**取舍**　先共享可验证的输入输出样本，收拢每个语言内的解码和投影。首批不引入协议生成器、通用事件总线、全局状态框架或另一个服务。若跨语言重复维护经过两次版本迭代仍有漂移，再独立评估生成器。

## 全软件边界与审计覆盖

**当前运行关系**　Mac 原生窗口持有常驻状态，页面观察所需领域。Mac 本地服务处理设备与本地功能，网关把工具与连接细节分开。手机在自身权限范围内做最终操作，并可主动接入中继。直连、对等链路、中继有不同能力与故障模式。文件、麦克风、投屏、终端的数据流与控制消息需要各自的资源上限。`docs/architecture.md` 开篇仍以菜单栏和中继 2/3/5 为主线，不能单独用来推断当前可达路径。以入口、实际路由和联测共同校正。

| 模块及证据入口 | 审计判断 | 应留住或补上的验收 |
|---|---|---|
| 窗口、导航和共享状态　`M/PhoneStationApp.swift`、`M/WorkstationView.swift`、`M/Station.swift:220–295,455–473` | 页面已有订阅范围和失效通知。Station 同时接线、响应设备和文件事件。把长期安装生命周期放在页面会破坏这个边界 | 换页与开第二窗口不重复发起。只把安装与文件交付的状态移出 View，保留现有订阅回归 |
| 设备、配对、能力　`M/WorkstationConnection.swift:38–49`、`M/PhoneRoster.swift`、`M/ControlCenter.swift:206,284,412`、`A/FeatureReadiness.java:14–23` | 选择的能力与实际可用性已分开。单次连接的可达性不能证明是同一目标 | 权限撤销、切手机、重连分别注入，旧响应不得改变新设备状态。标准能力不能因增强能力离线而全部消失 |
| 本地服务、发现及辅助脚本　`lib/stationd/serve.go:40–133`、`lib/stationd/screen_local.go`、`lib/adb_mdns.py:499–534`、`lib/remote_ops.py:93–199,300` | devices、forward、shell、屏幕及辅助进程分别有生命周期。保留进程隔离，禁止 UI 再复制一套发现逻辑 | 用替身模拟没有设备、同名设备、转发失败、子进程提前退出，确保旧状态清空，能再次连接 |
| 文件、分享、挂载、最近项目　`M/PhoneBrowser.swift`、`M/FileShare.swift`、`M/PhoneVolumeMount.swift`、`M/RecentFilesSession.swift`、`A/FileOps.java:120,952–1000` | 需要区分复制、移动、回收站、永久删除、缓存清理。回收站产品约定 30 天，清缓存不可撤回 | 返回值分别表达本机落地和源端结果。重复文件名、目标盘满、源变化、无法访问文件夹分别测试。不得以永久删除替代回收站 |
| 图库与清理　`M/PhotoLibrary.swift`、`M/PhotoCleanup.swift`、`M/PhotoThumbCache.swift`、`A/MediaLibrary.java`、`A/MediaThumbnailHost.java` | 把有效行、分页与目录快照统一到手机，Mac 只控制显示与请求。清理和原图交付保持独立 | 重进补页、变更失效、无权限、超大相册和旧版组合按 G 文档验收。清理前复核目标 |
| 应用、安装和存储　`M/AppsPage.swift`、`M/SetupSession.swift`、`M/StorageWorkspace.swift`、`A/StorageClean.java` | 共享传输进度，分开普通应用安装与设备初始化。缓存估算值不可充当完成证明 | 上传完成、安装返回、超时、未知、再次核对有不同动作。清理每项均可追溯 |
| 剪贴板、通知、事件　`M/RemoteEventSession.swift:3,17`、`M/ClipboardSession.swift:106,162`、`M/NotificationSession.swift:195`、`G/link_events.go` | 已有代际、恢复和游标机制，分别保留。统一换机时丢弃旧回调的测试 | 乱序、重复事件、断流恢复、切机。不能让前一台手机的剪贴板、通知或计数出现在后一台 |
| 投屏与输入　`M/RemoteScreenSession.swift:67–78`、`M/ScreenRoute.swift`、`lib/android/screen` | 中断后有 4 MiB 相关读取与清理边界。独立媒体链路有其延迟要求，避免复用文件队列 | 首帧前断开、读到半帧、切换路径、停止后迟到帧。只能由当前会话更新画面或接受输入 |
| 麦克风与音频驱动　`M/MicrophoneSession.swift:102–104`、`A/MicrophoneLease.java:51`、`M/microphone/Driver.c`、`M/microphone/PCMBuffer.c` | 权限、租约、音频缓冲和停止是四个独立条件。现有 C 回调边界保留 | 用合成 PCM 验证空缓冲、结束、租约到期。音频回调内禁止引入文件访问或等待控制队列。硬件音质仍需实测 |
| 相机与手电　`A/CameraCatalog.java:35–80`、`M/CameraSession.swift:174–200`、`M/TorchSession.swift`、`lib/obs/camera.lua` | 标准相机请求的 saved=false 表示请求已交给手机。OBS 与 scrcpy 属于另一条路径 | 只显示「待手机确认」。取消、拒绝、工具缺失时给出可行下一步，不把请求受理显示为已保存 |
| 命令、终端、后台任务　`M/CommandSession.swift:162,274`、`A/TerminalJobs.java`、`A/OperationJobs.java`、`lib/android/terminal` | 交互会话、一次命令、可查任务的恢复语义各异。保持原编号与专用路由 | 进程中断、空输出、非零退出、超时和关闭窗口。未知结局不能触发自动重发 |
| AI 建议、MCP 与工程技能　`M/AISuggestions.swift:48–80`、`M/AIProvider.swift:284–344`、`M/McpSession.swift`、`.agents/skills` | 建议已有输入 ID 约束。保留人工确认和工具真实可用性。agent-notify、phone-mcp、screenshot-cleanup 说明要与目录兼容 | 非法 ID、重复建议、服务离线时仍允许人工操作。建议响应不能直接成为执行指令。用合成材料验收 |
| 网关、链路、中继　`G/main.go`、`G/catalog.go`、`L/share.go`、`R/cmd/phone-relay/main.go` | 传输与业务结局需解耦。保留在线路由与旧版联测，先修资源和取消语义 | 掉线、到期、切路、v6 重启。业务已发出时，重连只同步状态 |
| 设计、翻译、构建、交付　`DESIGN.md`、`app/i18n/en.json`、`lib/check.py:355–644`、`scripts/build-mac-app.sh:124–151,172–240,283–287`、`lib/android/build.sh:40,144`、`lib/release_manifest.py:14,22,49` | 多处显式列举测试及源文件。Mac 和 Android 均有测试绿、打包清单漏项的维护风险。现有 manifest 可用 | 同一个测试清单驱动检查与打包，验证最终制品。`.github/workflows/check.yml` 保留 macOS 15 / SDK ≥26 与 Linux 中继两路。最低运行系统与构建 SDK 分开标注 |

## UI 与产品设计审计

**用户要做完的事**　选中正确手机，确认能力是否可用，知道动作是否发生，并在失败后找到安全的下一步。界面设计优先解决这些判断。沿用现有原生导航和设计资源，在任务行展示目标、阶段、结果和允许的操作。一个状态只给一个主要操作。详细编号、时间和错误原因在展开后可复制。通栏提示只处理影响整台设备的故障。

### 原生实现的证据评分

每项 0–4。0 表示在所查路径未见支撑，1 表示主要靠手势或全量工作，2 表示已有部分实现且有明确缺口，3 表示关键机制齐备、尚缺实机证据，4 需要通过可重复的跨设备或辅助技术验证。分数只用于排先后，不宣称实测体验或合规等级。

| 维度 | Mac | Android | 依据、保留项及主要缺口 |
|---|---:|---:|---|
| 辅助功能 | 2 | 2 | `M/StationDialog.swift:63–103` 有取消、Esc 与焦点。收件箱多选语义不足。`A/StationChrome.java:364–378,441–469` 的页签主要改字色，需显式选中态、非颜色标记和读屏验证 |
| 性能 | 2 | 1 | `M/PhoneBrowser.swift:1246–1325,1387–1396` 在显示或目录变化时同步取资源、排序。`A/NotificationAppsActivity.java:53–137` 已后台取应用与图标、搜索防抖 120 ms，主线程仍会清空重建全部行 |
| 主题与可辨性 | 2 | 3 | Mac 有原生外观设置和共享控件。Android 有日夜两套颜色。浅色主按钮的静态对比度接近建议门槛，次要文本与选中态须对照实际背景 |
| 平台行为 | 3 | 3 | `M/WorkstationView.swift:31,40–67,100–160` 侧栏选择和窗口限制明确。`A/StationActivity.java:48–50`、`A/StationDrawer.java:186–191` 有返回路径。补键盘操作与旋转后恢复 |
| 尺寸与文字适配 | 2 | 2 | Mac 最小 900×560、侧栏 208–258。`A/StationChrome.java:80–115,205–265,549–561,826–847` 有系统边距、分行、最小 48 dp 等机制。中英长文、放大字和窄窗未实机验证 |

### 按操作路径整改

| 优先 | 具体情境与诊断 | 目标交互与验收 | 任务 |
|---|---|---|---|
| P1 | 安装页的一句成功提示可能覆盖真实超时。清理只显示总数。移动的后半步失败只给名称 | 展示设备和文件名。「已传送，等待安装」「安装结果待核实」「已清理 1 项，另 1 项待核实」「已复制，原件保留」分别有可验证依据。未知时只提供查询、查看位置或核对步骤 | 06、09、13 |
| P1 | `A/StationDesk.java:41,83–103,258–290` 的详情请求 A 可能迟于 B 回来。活动记录可能误导用户判断上一次操作 | 连点 A、B 再逆序返回，标题、内容、错误提示只属于 B。退出详情后旧请求不得重新打开页面。重建只恢复选择并查询 | 16 |
| P2 | `M/PhoneBrowser.swift:1246–1325,1387–1396` 的行主要依靠单击、多选、双击、拖放。所查监听有 ⌘R，未见完整等价键盘选择与打开路径 | 采用原生可选择列表，方向键、Shift 选择、⌘A、⌘O、⌘R、上下文菜单可完成同一工作。VoiceOver 能读文件名、选择状态、结果。刷新时保留有效选择 | 18 |
| P2 | `A/MainActivity.java:47,119–131` 与 StationDesk 的三页签默认 HOME。壳层已保存部分滚动与折叠状态，所查页签缺选中语义 | 保留三页签，使用系统选中语义加短线。旋转或重建恢复上次页签。已消失的活动显示「这条记录已不可用」并回到可操作列表 | 16、17 |
| P2 | 通知应用列表重建造成输入时主线程工作与项目数一起增长。Mac 收件箱可能随目录大小卡住 | Android 先展示首批行，复用图标和行，过期搜索丢弃。Mac 后台枚举，首次加载、空、不可访问、局部不可读、刷新失败分开显示 | 17、18 |
| P2 | `M/StationLocalization.swift:85–130`、`A/StationText.java:30–39` 与 `app/i18n/en.json` 的字符串映射可能漏掉新文案、计数、读屏标签 | 两端所有新增词条中英成对。用包含 0、1、复数、长应用名和长路径的夹具验收。读屏名称不靠图标推测 | 20 |
| P3 | 组件间的状态含义和色彩配对缺少可检查的样本 | 给 DESIGN 补每类状态的文本、可用操作和颜色配对。复用现有控件。仅在渲染确认后调色，避免无依据的整体换肤 | 20 |

**颜色复核**　从两份 colors.xml 读取静态 sRGB，按末尾脚本计算亮度比。浅色 / 深色分别为 on_held 对 held 4.572 / 7.570，held 对 card 4.572 / 6.680，muted 对 card 6.009 / 8.662。浅色 held 对 page 4.118，对 well 3.979。若把 held 用作后两种背景的小字，低于本规范建议的 4.5 门槛。`StationChrome.java:549–561` 主按钮使用 16 sp。未核实每一处的最终背景、透明叠层和系统覆盖，不能据此判定实际页签不合格。用明暗、选中、禁用和高对比模式截图复核，状态必须有文字或形状冗余。

**覆盖面**　全量检查器的 20 页是订阅检查。交互走查还应逐页覆盖连接、概览、应用、文件、图库、存储、剪贴板、通知、屏幕、相机、音频、命令、远程设置、功能和活动等入口。所有页面先看空、加载、失败、离线、恢复，再对涉及变更的页面检查确认、结果与关闭后重进。未观察到的布局遮挡、卡顿、读屏问题一律标待验。

## 路线与外部约束

| 路线 | 工作量与主要成本 | 波及范围与回退 | 长期收益与剩余欠账 |
|---|---|---|---|
| A　全部渐进修补 | 相对低。修分页扫描和过期点，改安装判据、清理回执及 UI | 单次小，能按模块回退。图库原有多处缓存和有效行规则仍需同步改 | 最快缓解单点故障，长期需持续证明多份状态一致 |
| **B　已选图库重写，其他部分分批替换** | 中至高。新索引、两版协议、Mac 状态机及兼容矩阵。全软件另按独立风险拆批 | 图库影响 Android、网关与 Mac，可按端降级。其余任务按操作分别发布，回执和原件保留 | 一份有效集合，失败可补页。全软件得到统一的完成语义、资源边界和可复现回归 |
| C　连控制面、端侧框架和界面整体重写 | 最高。要重新建立设备能力、音视频、挂载、翻译、打包和双端兼容证据 | 全部用户路径同时变化，旧版在途行为难接续，回退需要保留整套旧系统 | 有机会重新统一平台抽象。现有证据不能证明收益大于迁移风险，本轮不建议 |

**已确认的决定是图库 B。** 其余模块按 B 行的分批策略为工程建议。现阶段无法从代码推导准确人日或生产负载。以下四项是影响发布的外部问题，附建议默认值供执行与评审，起草和离线验证可以继续。

1. **旧版本需要共存多久？** 建议至少覆盖上一个已发版本和当前版本，保留旧工具与回执查询。没有版本分布证据时不删除旧入口。
2. **设备量与数据量以什么为准？** 默认单所有者、多设备可切换，单设备一次一个变更请求。压力样本使用 1,000 个应用、10,000 个收件文件，图库按专项，传输以当前上限为边界。这些是测试输入。
3. **允许在哪些设备上验证不可逆操作？** 默认只用临时目录、模拟主机和受控回环服务。获准后在专用测试设备与可丢弃样本上验收，禁止清理日用应用或覆盖用户文件。
4. **能否要求所有端同时升级？** 默认各端独立升级，保留标准与增强两档能力、最低 macOS 14 和手机主动连接。无法证明写能力或目标时只开放读取和核对。新能力以单台测试设备为首批，缺观测则不扩大。

## 附录　四个最小复现实验

从基线的临时归档根目录运行。把下文各完整代码块按所给文件名保存到相应位置，勿写进正式工作树。要求项目常规检查所需工具和依赖已就绪。所有输出只涉及合成数据。Java 和 Swift 复现用于说明旧行为，正式回归应断言修复后的行为。

### A　清理中断与重复目标

保存为 `../CleanProbe.java`。运行下列命令。首轮应见 `completed=[example.first] clean-receipts=0`，第二轮应见 `completed=[example.first, example.first] bytes=8`。

```sh
mkdir -p '../probe'
export PATH=/opt/homebrew/opt/openjdk/bin:$PATH; CP=$(PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=lib python3 -c 'from check import websocket_jars,zxing_jars; print(":".join(map(str,[*websocket_jars(), *zxing_jars()])))'); javac --release '17' -classpath "$CP" -sourcepath 'lib/android/src' -d '../probe' ../CleanProbe.java lib/android/src/dev/phonestation/FilePolicy.java && java -cp "../probe:$CP" dev.phonestation.CleanProbe
```

```java
package dev.phonestation;
import java.nio.file.*;
import java.util.*;
public final class CleanProbe {
    public static void main(String[] args) throws Exception {
        Path tmp = Files.createTempDirectory("clean-probe-");
        StorageClean.receiptDir = Files.createDirectory(tmp.resolve("receipts"));
        List<String> calls = new ArrayList<>();
        StorageClean.host = new StorageClean.Host() {
            public boolean shizukuReady() { return true; }
            public List<StorageClean.Extra> extras() {
                return List.of(new StorageClean.Extra("example.first", 4),
                               new StorageClean.Extra("example.second", 8));
            }
            public void clear(String name) {
                if (name.equals("example.second")) throw new FileFailure("fake-failure");
                calls.add(name);
            }
        };
        try {
            StorageClean.call("execute","enhanced",true,List.of("example.first","example.second"),null,null);
            throw new AssertionError("expected fake failure");
        } catch (FileFailure ex) {
            if (!"fake-failure".equals(ex.getMessage())) throw ex;
            try (var files=Files.list(StorageClean.receiptDir)) {
                System.out.println("partial: completed="+calls+" clean-receipts="+files.count());
            }
        }
        calls.clear();
        Json reply=StorageClean.call("execute","enhanced",true,List.of("example.first","example.first"),null,null);
        System.out.println("duplicate: completed="+calls+" bytes="+reply.get("bytes").longValue());
        try (var files = Files.list(StorageClean.receiptDir)) {
            for (Path p:files.toList()) Files.delete(p);
        }
        Files.delete(StorageClean.receiptDir);
        Files.delete(tmp);
    }
}
```

### B　安装结果

保存为 `../APKProbe.swift`，运行 `swift '../APKProbe.swift'`。判断主体取自 AppsPage，外层仅提供输入、错误类型和原样文案。旧判断除非零退出样本抛错，其余五项均显示成功。

```swift
import Foundation
enum ClipboardRPC { struct Failure: Error { let message: String } }
enum StationL10n { static func text(_ s: String) -> String { s } }
func check(_ result: [String: Any]) throws -> String {
    var notice = ""
                if let exit = result["exitCode"] as? NSNumber, exit.intValue != 0 {
                    let err = (result["stderr"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let out = (result["stdout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let reason = !err.isEmpty ? err : (!out.isEmpty ? out : "安装失败")
                    throw ClipboardRPC.Failure(message: String(reason.prefix(180)))
                }
                notice = StationL10n.text("已安装。")
    return notice
}
let cases = [#"{"exitCode":0,"timedOut":false}"#, #"{"exitCode":1}"#, #"{}"#, #"{"exitCode":null,"timedOut":true}"#, #"{"exitCode":0,"timedOut":true}"#, #"{"exitCode":false}"#]
for line in cases {
    let input = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
    print(line, (try? check(input)) ?? "threw")
}
```

### C　控制截止时间

仅在临时副本中保存为 `lib/remote-gateway/audit_lock_test.go`，运行 `go -C 'lib/remote-gateway' test -race -count=3 -run '^TestAuditExpiredControlInLock$' -v .`。当前用例复现阻塞，修复时另建相反断言。未在该实验中启动真实设备或外网服务。

```go
package main

import (
    "context"
    "testing"
    "time"
)

func TestAuditExpiredControlInLock(t *testing.T) {
    g := &gateway{}
    g.linkMu.Lock()
    ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
    defer cancel()
    done := make(chan error, 1)
    entered := make(chan struct{})
    go func() {
        close(entered)
        _, _, err := g.callLink(ctx, "audit", "meta.ping", []byte("{}"))
        done <- err
    }()
    <-entered
    <-ctx.Done()
    select {
    case err := <-done:
        g.linkMu.Unlock()
        t.Fatalf("returned before release: %v", err)
    case <-time.After(80 * time.Millisecond):
        t.Log("deadline passed; control still waiting")
    }
    g.linkMu.Unlock()
    select {
    case err := <-done:
        if err != context.DeadlineExceeded { t.Fatalf("error=%v", err) }
        t.Log("after unlock: deadline exceeded")
    case <-time.After(time.Second):
        t.Fatal("did not return")
    }
}
```

### D　静态颜色

在归档根目录保存为 `palette.py` 并执行 `python3 'palette.py'`。只用于不透明色对的设计筛查。

```python
from pathlib import Path
from xml.etree import ElementTree as ET
for folder in ("values","values-night"):
    c = {x.attrib["name"]:x.text[-6:] for x in ET.parse(Path("lib/android/res")/folder/"colors.xml").getroot()}
    def lum(k):
        srgb=[int(c[k][i:i+2],16)/255 for i in (0,2,4)]
        return sum(w*(v/12.92 if v<=0.04045 else ((v+0.055)/1.055)**2.4) for w,v in zip((.2126,.7152,.0722),srgb))
    for a,b in (("on_held","held"),("held","card"),("held","page"),("muted","card"),("waiting","card"),("error","card"),("held","well")):
        lo,hi=sorted((lum(a),lum(b)))
        print(folder,a,b,round((hi+.05)/(lo+.05),3))
```
