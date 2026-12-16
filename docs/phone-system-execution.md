# 手机工位架构重构执行规范

**适用版本**　`/Users/glow/dev/phone` · `main@ff0368a87c94b37704bc12c199c75a6e453e116f` · 2026-12-14  
**执行对象**　接手改造的编程模型和审核人。已选图库 B 的专项 `phone-gallery-refactor-spec.md` 已随照片库从仓库去掉。本文件的 G01–G14 仍对应那份专项当时的 Task 01–14，留作当时的执行记录。全软件独立任务以 Task 标号。源码证据、实验和方案对比见 `phone-system-audit.md`。本文件及附件里的路径和命令均相对各自注明的工作目录。本文件描述目标，文中新增接口、开关、限额和放量条件均为设计建议，尚未在产品实施。

**交接入口**　先读取当前 AGENTS 约束和 Git 状态，用 `git rev-parse HEAD`、`git --no-optional-locks status --short --branch` 核对基线，发现差异时按符号复查，保留现有改动。先运行 Task 01，各分支按前置依赖逐项交付。已有实现符合时补验证并记录复用。每项提交评审材料包括修改列表、测试命令与退出码、未验证项、开关默认值、回退方法。禁止在生产设备验证变更，安装、触碰真实数据、发布和切流分别按所有者的授权范围执行。

## 1　目标架构与边界

### 1.1　六条不可破坏的约束

1. 同一所有者可切换手机。所有变更在提交、出队、发出、回调四处校验目标。地址、通道、设备显示名不能单独作为身份。无法确认目标则停在确认页。
2. 只有业务层给出可验证完成结果才能显示成功。传输完成、请求受理、执行完成、用户已看到反馈是四个不同事件。
3. 同一清理批次最多生效一次。终态不能被旧回调改写。发生中断时允许保守地显示未知，禁止据此自动重发。
4. 手机仍拥有能力判断和变更决策。标准模式只清理自身。增强模式的既有权限、机型及二次确认要求不变。图库、清理、安装、文件传输互不代替对方的权限或回执。
5. 原件和落地副本保留独立状态。源版本或本机提交不确定，禁止继续请求移入回收站。二进制大文件内存有界，临时文件有明确持有者和终止点。
6. 保留 SwiftUI / AppKit、Android 原生 View、现有 Go 模块、Java 17 + D8 和 shell / Python 构建链。保留手机主动连接、离线处理与两档能力。无全局换框架、换语言、引入服务或统一数据库的依赖。

### 1.2　改造边界的完整目标树

以下树列出本规范每一项新增和修改文件。`+` 新增，`~` 修改，`=` 为保留的运行边界。图库专项新增文件另按 G 规范 `1.2` 原位叠加。未触及的文件继承基线。禁止按此树删除其他文件。M、A、J、L、G、S、R 是下文路径的精确前缀，G 后接数字时仅表示图库任务。

```text
phone/
├── .github/
│   └── workflows/
│       └── ~ check.yml
├── app/
│   ├── i18n/
│   │   └── ~ en.json
│   └── mac/    [M]
│       ├── microphone/
│       │   └── = Driver.c
│       ├── ~ ActivityList.swift
│       ├── ~ AIProviderTest.swift
│       ├── ~ AppsPage.swift
│       ├── ~ CameraSessionTest.swift
│       ├── + CleanProtocol.swift
│       ├── + CleanProtocolTest.swift
│       ├── + CleanSession.swift
│       ├── ~ ClipboardProtocol.swift
│       ├── ~ ClipboardSessionTest.swift
│       ├── ~ ClipboardTransportTest.swift
│       ├── ~ CommandSessionTest.swift
│       ├── ~ ConnectionStatusTest.swift
│       ├── + FileDelivery.swift
│       ├── + FileDeliveryTest.swift
│       ├── = FileShare.swift
│       ├── ~ FileTransfer.swift
│       ├── ~ FileTransferTest.swift
│       ├── + InboxSnapshot.swift
│       ├── + InboxSnapshotTest.swift
│       ├── + InstallCoordinator.swift
│       ├── + InstallCoordinatorTest.swift
│       ├── = InstallTask.swift
│       ├── + InstallVerdict.swift
│       ├── + InstallVerdictTest.swift
│       ├── ~ LibraryWorkspace.swift
│       ├── ~ McpSession.swift
│       ├── ~ MicrophoneSessionTest.swift
│       ├── ~ NotificationSessionTest.swift
│       ├── + OperationContract.swift
│       ├── + OperationContractTest.swift
│       ├── + OperationEnvelopeTest.swift
│       ├── + OperationLedger.swift
│       ├── ~ PhoneBrowser.swift
│       ├── = PhoneStationApp.swift
│       ├── ~ PhoneVolumeTest.swift
│       ├── ~ PhotoLibrary.swift
│       ├── ~ RemoteEventSessionTest.swift
│       ├── ~ RemoteScreenSessionTest.swift
│       ├── = SetupSession.swift
│       ├── ~ Station.swift
│       ├── ~ StationDialog.swift
│       ├── ~ StationLocalization.swift
│       ├── ~ StationLocalizationTest.swift
│       ├── ~ StorageWorkspace.swift
│       ├── ~ TransferQueue.swift
│       ├── ~ WorkstationConnection.swift
│       └── ~ WorkstationView.swift
├── docs/
│   ├── ~ architecture.md
│   ├── ~ releases.md
│   ├── + ui-acceptance.md
│   └── ~ validation.md
├── lib/
│   ├── android/
│   │   ├── microphone/
│   │   │   └── = MicrophoneAgent.java
│   │   ├── res/
│   │   │   ├── values/
│   │   │   │   └── ~ colors.xml
│   │   │   └── values-night/
│   │   │       └── ~ colors.xml
│   │   ├── screen/
│   │   │   └── = main.go
│   │   ├── src/
│   │   │   └── dev/
│   │   │       └── phonestation/    [A]
│   │   │           ├── link/
│   │   │           │   ├── ~ LinkReceipts.java
│   │   │           │   └── + ReceiptReader.java
│   │   │           ├── ~ ActivityLog.java
│   │   │           ├── + ActivityProjection.java
│   │   │           ├── + ActivitySelection.java
│   │   │           ├── + CleanBatch.java
│   │   │           ├── + CleanContract.java
│   │   │           ├── + CleanStore.java
│   │   │           ├── ~ FeaturePolicy.java
│   │   │           ├── ~ FileMcpService.java
│   │   │           ├── ~ FileOps.java
│   │   │           ├── ~ LinkTools.java
│   │   │           ├── ~ MainActivity.java
│   │   │           ├── ~ McpCatalog.java
│   │   │           ├── ~ McpProtocol.java
│   │   │           ├── + NotificationAppPage.java
│   │   │           ├── ~ NotificationAppsActivity.java
│   │   │           ├── ~ RemotePolicy.java
│   │   │           ├── = ShellRunner.java
│   │   │           ├── ~ StationActivity.java
│   │   │           ├── ~ StationChrome.java
│   │   │           ├── ~ StationDesk.java
│   │   │           ├── ~ StationText.java
│   │   │           └── ~ StorageClean.java
│   │   ├── terminal/
│   │   │   └── = main.go
│   │   ├── test/    [J]
│   │   │   ├── ~ ActivityLogTest.java
│   │   │   ├── + ActivitySelectionTest.java
│   │   │   ├── ~ CameraCatalogTest.java
│   │   │   ├── + CleanBatchTest.java
│   │   │   ├── + CleanStoreTest.java
│   │   │   ├── ~ CrossLinkTest.java
│   │   │   ├── ~ FeaturePolicyTest.java
│   │   │   ├── ~ LinkReceiptTest.java
│   │   │   ├── ~ McpProtocolTest.java
│   │   │   ├── ~ MicrophoneLeaseTest.java
│   │   │   ├── + NotificationAppPageTest.java
│   │   │   ├── ~ NotificationSyncStateTest.java
│   │   │   ├── + OperationContractTest.java
│   │   │   ├── ~ OperationJobsTest.java
│   │   │   ├── + ReceiptReaderTest.java
│   │   │   ├── ~ RemoteLinkTest.java
│   │   │   ├── ~ RemotePolicyTest.java
│   │   │   ├── ~ ShellRunnerTest.java
│   │   │   ├── ~ StorageScanTest.java
│   │   │   └── ~ TerminalJobsTest.java
│   │   ├── testdata/
│   │   │   └── + operation-contract.json
│   │   └── ~ build.sh
│   ├── link/    [L]
│   │   ├── = engine.go
│   │   ├── + original_file_test.go
│   │   ├── + original_file.go
│   │   ├── ~ route_test.go
│   │   ├── ~ route.go
│   │   ├── ~ share_test.go
│   │   └── ~ share.go
│   ├── remote-gateway/    [G]
│   │   ├── ~ catalog_test.go
│   │   ├── ~ catalog.go
│   │   ├── ~ control_health_test.go
│   │   ├── + link_gate_test.go
│   │   ├── + link_gate.go
│   │   ├── ~ link_proxy_test.go
│   │   ├── ~ link_proxy.go
│   │   ├── ~ main.go
│   │   ├── + operation_contract_test.go
│   │   ├── + original_file_test.go
│   │   ├── ~ relay_contract_test.go
│   │   ├── ~ relay_integration_test.go
│   │   ├── ~ scheduler_test.go
│   │   └── ~ share_path_test.go
│   ├── stationd/    [S]
│   │   ├── ~ screen_local_test.go
│   │   ├── ~ serve_test.go
│   │   └── = serve.go
│   ├── ~ check.py
│   ├── ~ release_manifest.py
│   ├── ~ test_adb_mdns.py
│   ├── + test_build_inventory.py
│   ├── ~ test_check.py
│   ├── ~ test_feature_scripts.py
│   ├── + test_operation_contract.py
│   ├── ~ test_release_manifest.py
│   ├── ~ test_remote_ops.py
│   ├── + test_station_lifecycle.py
│   └── + test_ui_contract.py
├── scripts/
│   ├── ~ build-mac-app.sh
│   ├── ~ build-relay.sh
│   └── = check.sh
├── server/
│   └── relay/    [R]
│       ├── cmd/
│       │   └── phone-relay/
│       │       ├── ~ main_test.go
│       │       ├── = main.go
│       │       └── + restart_test.go
│       └── internal/
│           └── v6/
│               └── ~ client_link_test.go
└── ~ DESIGN.md
```

### 1.3　谁能依赖谁

| 所有者 | 允许 | 禁止 |
|---|---|---|
| M 展示层 | 视图 → 可观察的页面模型或常驻协调器 → 纯值类型，显示状态和发送意图 | 监听传输完成来决定安装、从文案反推结果、直接在 View 拼装有副作用的 RPC、主线程遍历目录 |
| M 组合与会话 | Station 负责组装与订阅。协调器 → 协议，现有连接与传输适配器实现协议。测试以假时钟和替身注入 | 纯模型反向引用 Station、跨设备复用上次请求、把凭据或完整 RPC 保存到任务历史 |
| A 领域 | CleanBatch → CleanContract 定义的存储、时钟和主机端口。UI → 只读投影。平台接线由 FileMcpService、FileOps 和适配器承担 | 批次核心引用 Activity、网络、Android View 或自行申请权限。直接解析另一模块的私有存储格式 |
| A 工具入口 | McpCatalog / McpProtocol / LinkTools → 校验与既有权限 → 领域端口 → 回执。所有入口共享同一批次写入器 | 旧工具转发绕过检查、清理与图库共享长期持有的文件锁、未知结果当作可重试 |
| G 与 L | G 路由、预算及信封 → L 会话、帧与文件句柄。L 只依赖其模块和既有依赖。控制、事件、媒体维持现有专用路径 | L 反向依赖 G 或 UI、在中继解释业务结局、给同一连接直接加多路并发写、让同一文件跨路续拼 |
| S、R 与辅助进程 | S 保持本地设备与进程管理，R 保持 v6 连接和转发。终端、驱动、屏幕、OBS 及工程技能依各自入口回归 | 让 UI 重新实现发现与进程管理，将用户正文塞入诊断，迁移期间删除旧回归 |
| 夹具、CI 和发布 | 测试单向读取固定合成样本，构建读取单一测试清单，文档按实际运行路径更新 | 运行时依赖测试目录、用测试样本充当线上数据、测试自动操作用户设备、打包脚本自动部署 |

## 2　强类型接口与契约

### 2.1　身份、结果与故障

下面代码为可独立检查的声明。按所标文件放置，同一语言每个类型只定义一次。字段的序列化规则见本节各表。SDK 接口、业务逻辑、视图和线程实现由任务单补齐。

`M/OperationContract.swift`

```swift
import Foundation

struct OperationOwner: Hashable, Sendable {
    let deviceID: String
    let generation: UUID
}
struct OperationKey: Hashable, Sendable {
    let owner: OperationOwner
    let taskID: UUID
}
enum DispatchPhase: String, Codable, Sendable {
    case queued, dispatched, replied
}
enum FailureLayer: String, Codable, Sendable {
    case local, transport, rpc, tool, payload
}
enum OperationCode: String, Codable, Sendable {
    case invalid, unsupported, targetChanged, denied, busy, timedOut
    case badReply, conflict, notFound, expired, unavailable, incomplete
    case diskFull, cancelled, partial, unknown
}
struct OperationFault: Error, Equatable, Sendable {
    let layer: FailureLayer
    let code: OperationCode
    let rawCode: String?
    let phase: DispatchPhase
    let message: String
}
struct OperationTicket: Sendable {
    let key: OperationKey
    let deadline: ContinuousClock.Instant
}
@MainActor protocol OperationRouteChecking: AnyObject {
    var currentOwner: OperationOwner? { get }
    func check(_ ticket: OperationTicket) throws
}
enum MutationResult<Value: Sendable>: Sendable {
    case completed(Value)
    case rejected(OperationFault)
    case uncertain(OperationFault)
}
```

| 标识 | 规则及有效期 |
|---|---|
| deviceID | 来自已确认的当前设备或配对目标。仅当可证明别名同属一台手机时使用 PhoneRoster.Seat.identity。`WorkstationReadRoute.device` 当前来自可空 link.serial。远端没有可靠对应关系时显示「请先确认目标手机」，不按 endpoint 猜，也不启用基线中标明未使用的 DeviceKey 路径 |
| generation | 由 Station 持有。进程启动、选中设备变化、暂停、失联、重连、路由绑定变化时先换 UUID，再发布新状态。即使 A→B→A 的字段恢复原样，旧回调仍失效。只读恢复可在重连核实同一 deviceID 后用新票据发起 |
| taskID | Mac 每次用户确认生成 UUID。上传、放置、安装共享此关联号，子步骤各有单次传输号。Mac 仅持久化必要摘要。任务表不序列化 endpoint、token、访问书签、正文、完整路径或命令输出 |
| batchId、previewId | 由手机预览返回。均为独立随机 16 字节对应 32 位小写十六进制。每个预览仅能绑定一个批次。未提交的预览只存内存，已提交的请求存入该手机应用私有目录，不能跨手机使用。previewId 不进入长期活动列表 |
| RPC id、链路 op、jobId | RPC id 原样往返。新工具每次调用使用新的 op，status 查询不继承 execute 的 op。旧 jobId、sessionId 及 PTY 特例保持原义。批次去重在手机按 batchId 与请求内容执行，禁止用 RPC id 替代 |

**信封解码顺序**　先按 HTTP 和连接结果判 transport，再看 JSON-RPC error（保留数值 code 与 data.code），再按 MCP result.isError 与 content 中首个 text 判 tool，最后按工具定义解业务载荷。要求结构化结果的工具遇空体、无 text、非法 JSON、字段类型错误或矛盾状态时返回 badReply。未知字符串码保留为 rawCode，展示本地化兜底文案，不把未知码解释为“不支持”。有原始 JSON 的边界直接用 Data 严格解码，避免 NSDictionary 布尔转 NSNumber。图库协商只在 G10 指定的条件下降级。保持旧 Failure 构造可用，增加有默认值的层级和原始码。

**动作判定**　queued 且能证明未发出的错误可显示“未执行”。开始提交给网络前记录 dispatched，此后连接丢失、超时、用户取消、响应畸形、代际失效均为 uncertain。服务端明示未执行的业务拒绝可归 rejected。replied 仍须核对拥有者和业务载荷。对已失效拥有者只归档到其原任务，不向当前页面发布。超时结束等待不会撤销设备上的动作。

### 2.2　清理批次核心

`A/CleanContract.java`

```java
package dev.phonestation;

import java.io.IOException;
import java.util.List;
import java.util.Optional;

interface CleanContract {
    enum Mode { STANDARD, ENHANCED }
    enum BatchState { PREVIEW, RUNNING, COMPLETE, PARTIAL, FAILED, UNKNOWN }
    enum StepState { PENDING, RUNNING, COMPLETE, FAILED, UNKNOWN, SKIPPED }
    enum Code {
        INVALID, UNSUPPORTED, DENIED, EXPIRED, CONFLICT, NOT_FOUND, BUSY,
        IO, CORRUPT, TARGET_CHANGED, EXECUTION_FAILED, UNKNOWN
    }
    record Target(String packageName, long estimatedBytes, boolean own) {}
    record Preview(String previewId, String batchId, Mode mode, long expiresAtMs,
                   List<Target> targets) {}
    record Execute(String previewId, String batchId, Mode mode, boolean confirm,
                   List<String> packages) {}
    record Step(String packageName, long estimatedBytes, StepState state, Code code) {}
    record Receipt(int schema, String batchId, Mode mode, long revision,
                   BatchState state, List<Step> items, long updatedAtMs) {}
    record Entry(Execute request, Receipt receipt) {}
    record Rejection(Code code, String batchId, String message) {}
    interface TimeSource {
        long wallMs();
        long elapsedMs();
    }
    interface Host {
        List<Target> visible(Mode mode) throws IOException;
        void clear(Mode mode, Target target) throws IOException;
    }
    interface Store {
        Optional<Entry> read(String batchId) throws IOException;
        void create(Entry entry) throws IOException;
        void replace(long expectedRevision, Entry next) throws IOException;
        List<String> unfinished() throws IOException;
    }
    sealed interface Reply permits Offered, Report, Refused {}
    record Offered(Preview preview) implements Reply {}
    record Report(Receipt receipt) implements Reply {}
    record Refused(Rejection failure) implements Reply {}
    interface Service {
        Reply preview(Mode mode);
        Reply execute(Execute request);
        Reply status(String batchId);
    }
}
```

**工具面**　单独增加 `storage_batch` → `station_storage_batch` → `storage.batch`。新名字使旧手机无法把 V2 变更当成旧 execute 执行。字面量按以下 JSON，成功放入已有 MCP 文本信封。无二次 JSON-RPC 包装。存量 `storage_clean` 仍用其旧字段。新工具与旧工具采用相同能力、远程 files.write 分类与确认限制。目录出现不证明手机版本。

```json
[
  {"action":"preview","v":2,"mode":"enhanced"},
  {"action":"execute","v":2,"mode":"enhanced","confirm":true,"previewId":"11111111111111111111111111111111","batchId":"22222222222222222222222222222222","packages":["example.first","example.second"]},
  {"action":"status","v":2,"batchId":"22222222222222222222222222222222"}
]
```

```json
[
  {"v":2,"state":"preview","mode":"enhanced","previewId":"11111111111111111111111111111111","batchId":"22222222222222222222222222222222","expiresAtMs":1900000000000,"undoable":false,"targets":[{"package":"example.first","estimatedBytes":4,"own":false},{"package":"example.second","estimatedBytes":8,"own":false}]},
  {"v":2,"state":"partial","mode":"enhanced","batchId":"22222222222222222222222222222222","revision":5,"updatedAtMs":1899999999010,"items":[{"package":"example.first","estimatedBytes":4,"state":"complete"},{"package":"example.second","estimatedBytes":8,"state":"failed","code":"execution_failed"}]},
  {"error":"批次内容已变化","code":"conflict","batchId":"22222222222222222222222222222222"}
]
```

- **格式**　UTF-8。字段名以示例为准，区分大小写。枚举按 Java 名以 Locale.ROOT 小写，保留下划线。Receipt.schema 对外字段为 v。毫秒为非负 Int64，revision 从 1 单调增加。estimatedBytes 是预览估值，非负且加法溢出报 invalid。Step.code 只在 failed、unknown、skipped 时必填。确认必须是 JSON 真值。模式、动作、版本、ID、包名按定义严格校验，禁用大小写归并、隐式类型转换与重复包名。请求出现未声明的键即 invalid，响应允许未知的非关键扩展键。错误为 isError=true 下的 JSON 文本，batchId 只在已知合法值时返回。
- **预览**　内存中按当前调用方与设备作用域保存，最多 8 个，每个自创建起用单调时钟计 5 分钟。输出墙钟仅供显示。进程重启、撤权和作用域切换使未提交预览失效。可见列表大于 1,024 项、重复目标元数据不一致、最终消息超出当前链路上限时拒绝，禁止截断冒充全集。每批 1–64 项，按预览顺序落盘。超限让用户减少选择。预览超限时可独立选标准模式，不自动变更模式。新增限制只适用于 V2。
- **消息预算**　`A/link/LinkReceipts.java:33–34,226–236,516–523` 按 method 判断是否持久化，`storage.batch` 的 preview 与 status 也可能留下传输记录。以 UTF-8 实际编码的最终信封校验当前通道上限，并对会被持久化的结果取 `BODY_LIMIT`（当前 64 KiB）与通道上限的较小值。执行前按所选包名和最长合法分项编码验证结果能放下，超限返回 invalid，主机调用数为零。预览和查询不创建业务回执，不计为清理操作。传输正文总预算当前 8 MiB，正文被淘汰时仍须按业务编号查询。
- **提交**　先校验调用方和确认，再在同一串行写入器读取已有 Entry。已存在且规范化请求相同返回现有结果，不再检查旧预览期限，不执行任何包。请求包含原 previewId、batchId、模式、确认及按包名升序规范化的唯一选择集合。相同 ID 不同内容 conflict。同号查询和重读先验证原调用方与设备作用域。Entry 的存储目录按已验证的调用方分区，禁止用数据载荷自报身份。首次提交必须有同作用域、同版本、未过期的预览及一致模式和 batchId。校验每个包仍可见、own 和能力未变，变化即 target_changed。允许预览估值变化，回执保留原估值。先持久化清单，再消耗预览并开始执行。
- **落盘与恢复**　私有子目录 `clean-receipts/v2/<scope>/` 存 `<batchId>.json`，scope 由已验证的稳定主体标识做 SHA-256 并编码为小写十六进制。无法区分调用方的入口只可归到既有单所有者作用域，不能凭网络地址推断。磁盘对象为 `{schema:2,request,receipt}`，内嵌 request 和 receipt 按上述 execute 与报告形状。只记录必要字段。每次写同目录唯一临时文件，刷盘，原子移动，再确认目录持久化。平台无法保证原子替换或持久化时拒绝新执行，保留读操作。单进程唯一 writer，第二写者拒绝 busy。若发现有多个进程可开同一目录，先为该目录加跨进程独占，再允许上线。status 只读最近一次已提交快照，无需等外部清理完成。损坏记录保持原件，返回 corrupt，禁止按“不存在”重建。
- **批次状态**　初始 RUNNING，全部项 PENDING。每项持久化 RUNNING 成功后才调用主机。主机明确完成写 COMPLETE，明确未执行写 FAILED，可能已执行、抛出无明确语义异常或超时写 UNKNOWN。首个失败或未知即停止，其余置 SKIPPED，和最后一步结果同次提交。全部完成为 COMPLETE，有 UNKNOWN 则 UNKNOWN，否则部分完成为 PARTIAL，无完成为 FAILED。一次提交只推进一个 revision。最终落盘失败停止后续项，返回 io 并附 batchId，客户端转待核实。重新启动时把残留 RUNNING 项置 UNKNOWN、PENDING 项置 SKIPPED，按上述规则汇总并写新 revision。若没有任何项开始则 FAILED。恢复写失败只读并返回 io。未完成批次不自动清理或重跑。
- **兼容结果**　V1 仍可查询历史 32 位 id。新手机处理旧 execute 时先去重校验并用内部预览生成批次，走相同写入器。全部完成后才生成旧格式成功投影，保留 `mode/shizuku/undoable/bytes/packages/impact/action/id`，bytes 明确表示估计。其余结局用旧错误信封附可读批次号。V1 的 id 读取历史格式并检查是否有同号 V2 记录。两者同时存在则按 3.3 对照，仅有 V2 且已成功则投影，禁止因错误而重新清理。旧客户端无法传稳定的批次键，独立提交两次无法跨请求保证幂等，不能向用户宣称这一能力。

### 2.3　Mac 批次、安装与文件状态

按注释文件名分开，每个文件均导入 Foundation。共享依赖为 OperationContract，文件之间不重复定义类型。

```swift
// CleanProtocol.swift
import Foundation
enum CleanMode: String, Codable, Sendable { case standard, enhanced }
enum CleanPhase: String, Codable, Sendable {
    case preview, running, complete, partial, failed, unknown
}
enum CleanStepPhase: String, Codable, Sendable {
    case pending, running, complete, failed, unknown, skipped
}
struct CleanTarget: Codable, Equatable, Sendable {
    let package: String
    let estimatedBytes: Int64
    let own: Bool
}
struct CleanOffer: Decodable, Sendable {
    let v: Int
    let state: CleanPhase
    let mode: CleanMode
    let previewId: String
    let batchId: String
    let expiresAtMs: Int64
    let undoable: Bool
    let targets: [CleanTarget]
}
struct CleanStep: Decodable, Equatable, Sendable {
    let package: String
    let estimatedBytes: Int64
    let state: CleanStepPhase
    let code: String?
}
struct CleanReceipt: Decodable, Sendable {
    let v: Int
    let state: CleanPhase
    let mode: CleanMode
    let batchId: String
    let revision: Int64
    let updatedAtMs: Int64
    let items: [CleanStep]
}
enum CleanCommand: Sendable {
    case preview(CleanMode)
    case execute(offer: CleanOffer, packages: [String], confirmed: Bool)
    case status(batchId: String)
}
enum CleanResponse: Sendable {
    case preview(CleanOffer)
    case receipt(CleanReceipt)
}
@MainActor protocol CleanServing {
    func perform(_ command: CleanCommand, ticket: OperationTicket) async throws -> CleanResponse
}

// InstallVerdict.swift
import Foundation
struct InstallReply: Decodable, Sendable {
    let exitCode: Int32?
    let timedOut: Bool
    let stderr: String?
    let stdout: String?
    let outputIncomplete: Bool?
    let outputTruncated: Bool?
}
enum InstallVerdict: Equatable, Sendable {
    case succeeded
    case failed(exitCode: Int32, detail: String)
    case unverified(OperationCode)
}

// InstallCoordinator.swift
import Foundation
enum InstallPhase: String, Codable, Sendable {
    case queued, uploading, delivered, installing, succeeded, failed, unknown, cancelled
}
struct InstallRequest: Sendable {
    let key: OperationKey
    let transferID: UUID
    let phonePath: String
}
@MainActor protocol Installing: AnyObject {
    func run(_ request: InstallRequest, ticket: OperationTicket) async -> MutationResult<InstallVerdict>
}
@MainActor protocol InstallCoordinating: AnyObject {
    func register(_ request: InstallRequest) throws
    func transferEnded(_ transferID: UUID, owner: OperationOwner, result: Result<String, OperationFault>)
    func cancel(_ key: OperationKey)
    func phase(of key: OperationKey) -> InstallPhase?
}

// FileDelivery.swift
import Foundation
struct OriginalSource: Equatable, Sendable {
    let path: String
    let version: String
    let size: Int64
}
struct StagedOriginal: Sendable {
    let temporaryURL: URL
    let length: Int64
}
enum SourceDisposition: Equatable, Sendable {
    case untouched, trashed(receiptID: String), retained(OperationCode), unknown
}
enum DeliveryOutcome: Equatable, Sendable {
    case notSaved(OperationCode)
    case saved(url: URL, source: SourceDisposition)
}
protocol OriginalDownloading: Sendable {
    func stage(_ source: OriginalSource, ticket: OperationTicket,
               in folder: URL) async throws -> StagedOriginal
}
@MainActor protocol DeliveringFiles: AnyObject {
    func receive(_ source: OriginalSource, ticket: OperationTicket,
                 destination: URL, move: Bool) async -> DeliveryOutcome
}
```

| 流程 | 有效迁移与拒绝条件 |
|---|---|
| 清理 | idle → preview → confirming → sending → running → complete / partial / failed / unknown。预览过期退回重新预览。收到不同 batchId、不同选择、重复目标、较低 revision、终态倒退或汇总与分项矛盾，拒绝覆盖。相同 revision 与内容同时相同可忽略，内容不同进入待核实。状态查询不复用 execute |
| 安装 | queued → uploading → delivered → installing → succeeded / failed / unknown。前两步可明确取消，上传是否落地无法判断时提示可能存在副本，绝不因此启动安装。delivered 发起安装前可取消，保留已传送提示。安装已发出后取消仅结束本机等待并转 unknown。每个 transferID 最多消费一次 |
| 安装判定 | 只有严格解码、timedOut=false 且 exitCode 为整数 0 才算该安装命令成功。timedOut=true 优先，任何 exitCode 均待核实。缺失、null、布尔、超范围、字符串、带小数或指数形式的 exitCode 一律 badReply。要求词法整数时，在原始载荷按 JSON 词法检查对应值，不能假设 Decodable 会拒绝 0.0。明确非零且未超时才失败，优先 stderr、其次 stdout、最后本地文案，清理控制字符，最多 180 个字符。输出缺失或截断只能影响诊断完整度，不能充当成功依据 |
| 文件 | fresh stat → staging → 复核大小、版本和拥有者 → 本机无覆盖提交 → 按用户意图可选 trash_put。复制完成为 untouched。回收成功需要返回有效回执，明确拒绝为 retained，响应丢失或不合契约为 unknown。本机已提交后不能返回 notSaved。禁止重新下载同一文件来重试回收 |
| 重启 | Mac 使用原子替换的私有 JSON 摘要，schema=1，记录 taskID、deviceID、kind、phase、可选 batchId、revision、更新时间与本地显示名。重启不恢复执行操作，安装中的项归 unknown，未提交安装的上传项归 cancelled 并提示核对副本。同一设备重连后清理使用 status。旧拖包安装没有可用的专属查询 API，只提供“查看应用列表”和人工核验，不以已存在同名应用认定本次成功 |

### 2.4　Go 文件与调度端口

`L/original_file.go` 承担经校验后可关闭的流。`G/link_gate.go` 负责当前会话的所有权。以下两个文件属于不同 Go 模块。

```go
package link

import (
    "context"
    "io"
)

type OriginalFile interface {
    io.ReadCloser
    Size() int64
}
type OriginalFetcher func(context.Context, string) (OriginalFile, error)
type FilePlan struct {
    Direct OriginalFetcher
    Peer OriginalFetcher
    Relay OriginalFetcher
}
type FileRoute string
const (
    FileDirect FileRoute = "direct"
    FilePeer FileRoute = "peer"
    FileRelay FileRoute = "relay"
)
type OriginalAccess interface {
    PullFile(context.Context, string) (OriginalFile, error)
}
type FileResolver interface {
    FetchFile(context.Context, string, FilePlan) (OriginalFile, FileRoute, error)
}
```

```go
package main

import "context"

type LinkLease interface {
    Release()
}
type LinkGate interface {
    Acquire(context.Context) (LinkLease, error)
    TryAcquire() (LinkLease, bool)
}
type CallPhase uint8
const (
    BeforeSend CallPhase = iota
    AfterDispatch
    ReplyReceived
)
type CallOutcome struct {
    Phase CallPhase
    State string
    Body []byte
    Err error
}
```

- **文件所有权**　若 err 非空，则无可交付句柄，生产者回收所有临时资源。成功只把一个已校验、定位至零的只读 OriginalFile 交给调用者。Close 幂等并回收临时文件，读取失败也必须调用。先完成帧、结束、长度、既有会话校验，方可写 HTTP 200 和 Content-Length。写出以后只中断，不再换路、拼接、补发 JSON。使用 io.CopyBuffer 或等价有界复制，首版 256 KiB / 流，每网关最多 2 个在途下载，同一会话维持原有单次 pull 约束。
- **限制与映射**　保留 MaxShareBytes 和原有路径、访问及会话检查。未知长度的流计数至上限加 1 后终止。格式错误使用 HTTP 400，已知超限 413，队列满 503，未发截止 504，来源不完整 502，本机暂存空间不足 507。既有 RPC 入口保留其 JSON-RPC / MCP 信封，禁止给工具调用直接返回这些二进制接口的 HTTP 语义。路由仅在读操作、前路尚未交付且可恢复的连接错误时按 direct → peer → relay 前进。权限、取消、数据不一致、空间不足、超过上限均直接停止。
- **并发与截止**　接收时创建单调时钟截止点，排队、建连、实际 I/O 和解码共用剩余预算。保留普通队列的 64 个等待位以及既有公平策略。Go 端准入建议最多 64 个等待者，超额直接 busy。上下文取消须解除等待，成功取得互斥权后再次检查 ctx.Err。Release 只生效一次，清理会话和重连也用同一 gate，禁止在持有 lease 时递归 acquire。短状态快照、心跳与现有事件特例分别保留，不将长轮询串到普通变更之后。
- **兼容**　控制调用初版保留上层现有超时值。URLSession 使用剩余时间，同时保留任务级取消。所有无法证明未发出的传输失败按 Go 的 AfterDispatch 与 Swift 的 dispatched 处理。回退期间小文件旧包装只允许 ≤8 MiB，超过后必须分块或明确拒绝。线上大文件不得重新绕回 Data / []byte。

### 2.5　展示投影、可访问性与共用样本

`A/ActivityProjection.java` 只定义界面所需的值。`M/InboxSnapshot.swift` 只承载后台扫描结果。保持手机活动记录与本机文件的业务边界。

```java
package dev.phonestation;

import java.util.List;

interface ActivityProjection {
    enum Outcome { REQUESTED, RUNNING, COMPLETE, PARTIAL, FAILED, UNKNOWN }
    record Selection(String id, long generation) {}
    record Row(String id, String source, String action, long timeMs,
               Outcome outcome, String businessId) {}
    record Page(List<Row> rows, int damagedCount, boolean available) {}
    interface Reader {
        Page list();
        Page detail(String id);
    }
}
```

```swift
import Foundation

struct InboxRow: Identifiable, Equatable, Sendable {
    let id: URL
    let displayName: String
    let modified: Date?
    let size: Int64?
}
enum InboxSnapshot: Sendable {
    case loaded(rows: [InboxRow], skipped: Int)
    case inaccessible(OperationCode)
}
protocol InboxScanning: Sendable {
    func scan(_ folder: URL, requestID: UUID) async throws -> InboxSnapshot
}
```

**渲染规则**　状态使用稳定 ID，排序先按时间降序，再按完整 ID 升序。列表更新保留仍存在的选择。请求令牌不一致、页面关闭或选择变化即舍弃晚到结果。首次载入、刷新中保留旧数据、成功为空、不可访问、局部失败分开表现。loading 不触发完成播报。使用系统焦点、选中语义和键盘操作，颜色不能作为唯一提示。动效只用系统反馈且服从减少动态效果。日夜、小窗和大字的具体通过标准见第 5 节。

**共用夹具**　`lib/android/testdata/operation-contract.json` 是测试唯一字节来源。根对象 `schema=1`，`cases` 是数组。每行包含唯一 `id`、`tool`、`inputText`、`replyText`、`phase`、`expectedLayer`、`expectedState`、`expectedCode`、`expectedDispatches`。两个 Text 字段存原始 UTF-8 JSON 字符串，畸形样本原样保留。缺少返回时 replyText=null。成功时 expectedLayer 与 expectedCode 为 null。由测试启动器设置并传入仓库根目录环境变量 `PHONE_TEST_ROOT`，独立运行的编译测试也可由测试源码路径解析绝对位置，不能依赖当下 cwd。Java、Go、Swift 都校验样本 ID 集合、未识别键和预期，禁止复制三份会漂移的真值表。

## 3　兼容与迁移策略

### 3.1　按能力迁移

| 批次 | 进入条件与启用方式 | 失败时如何退 |
|---|---|---|
| 0　契约 | 先固定旧版金样、失败样本和构建清单。只在离线测试中对同一份字节运行新旧解码器，记录不一致 | 保留原实现，将未解释差异列为阻断。严禁为比较结果而实际执行两次 |
| 1　结果正确性 | 先交付安装严格判定和 Mac 操作归属。手机内部统一 V1 批次写入器，再由手机、网关、Mac 分步支持新名字 | 严格判定没有宽松回退。新安装入口关闭时保留上传与人工核对。手机批次写入器关闭后继续保留已接收批次和 status |
| 2　图库 | G01–G04 与 G10–G11 以夹具并行。G05–G09 接实端，G12 接页面，G13 接旧协议，G14 验证八组组合。执行本规范 Task 10 处理交叉点 | 先关 Mac 优先 V2，清空当前快照和游标，重新读摘要。按专项逐级退出。不得将旧页与新游标混用 |
| 3　文件与排队 | 先换 L 内部句柄，再换 G 路由和 HTTP 输出，再换 Mac 落盘。控制 gate 单独压测。路径、协议和 HTTP 头保持旧端可读 | 停止接收新大文件，已在处理的只读请求允许取消并清理。小文件走已验证的有界通道。控制准入异常时停止新变更，排空旧会话再换回已验证程序 |
| 4　交互和交付 | 手机活动及页签、通知列表、Mac 收件箱可分别上线。完成两个主题、两种语言、离线与大字验证。v6 启动重启与打包清单作为发布门槛 | UI 单独回退，保留新回执读取能力和诚实结果提示。缺少发布证据时停在测试构建 |

新增开关仅用于独立能力，默认关。采用现有工程可读取的本地配置或构建常量，通过初始化参数注入测试。Mac `cleanBatchEnabled` 和 `managedInstallEnabled`，Android `cleanBatchWritesEnabled`（新旧写入口接入同一写入器后均受控，先在测试构建启用验证，正式切换时显式配置，紧急关闭时两版均停止新增清理），网关 `fileBackedDownloadEnabled`。Mac 新文件路径在联测后随版本启用，不依赖网关版本号。图库沿用专项开关。每次开始新任务时冻结选项。关开关不杀死已经进入主机的动作。启动发现未知配置值按关闭处理，保留查询。禁止新增远程配置服务。

### 3.2　新旧端组合

M、G、A 此表从左到右表示 Mac、网关和 Android。0 表示基线，1 表示该批能力已实现且本地开关允许。直连 Android 工具入口绕过 G 时按 M 与 A 判断。图库使用独立协商矩阵。

| M G A | 缓存清理 | 安装与下载 |
|---|---|---|
| 0 0 0 | 旧行为，只用于对照 | 旧行为，不能作为新能力验收 |
| 0 0 1 | V1 由手机批次核心承接，历史查询可用 | 保留旧 Mac 已知局限 |
| 0 1 0 | V1 原义，目录新增不能代表手机支持 | 网关文件内存有界，旧 Mac 仍整包接收 |
| 0 1 1 | 同 001，网关保留旧投影与错误 | 同 010 |
| 1 0 0 | 尝试新名字的只读预览。明确不支持则只展示旧预览，变更禁用 | 严格判断。Mac 落盘，旧网关仍可能整包分配 |
| 1 0 1 | 经旧网关若能确认合法 V2 预览则可在同路由提交，否则同 100 | 同 100 |
| 1 1 0 | 不从目录推断版本。新预览失败禁止发送 V2 execute。明确不支持才转只读旧预览 | 新 Mac 与新网关文件链路可验，安装仍需有效目标和能力 |
| 1 1 1 | 新预览成功才允许新提交。相同 batchId 查询恢复 | 严格判断、按任务协调、全链文件有界。移动仍需版本与回执保证 |

旧 Mac 的误报不能靠升级 Android 完全修复。对未知错误、超时、权限不足或部署中断，禁止把新 execute 换成旧 execute。用户重新发起独立动作必须重新预览、确认并提示未核实的同目标历史。新安装协调器不可用时只提供文件传送，明确说明“尚未安装”。旧 Mac / 旧网关组合不能宣称通过大文件资源门槛。

### 3.3　持久数据、单写与回滚

1. **写入顺序**　V2 Entry 是新批次唯一真值。旧回执在成功后从 Entry 生成兼容投影，首次创建不覆盖已有同名文件。投影写失败返回“已执行，兼容回执待补”，保留 batchId。只重建投影，清理次数保持不变。历史 JSON 原样只读，不批量重算。链路原有 .rec 文件仍由 LinkReceipts 管理。
2. **双读验证**　对同一批合成成功记录读两种投影，核对 ID、包集合、模式、估值和不可撤销属性。旧文件冲突或新记录损坏时隔离并显示待核实。同号旧文件和新文件矛盾不得优先宣告成功。读取时上限 1 MiB / 批次，拒绝未知 schema。新记录不改写旧文件。旧客户端看不到分项时错误文本给出查询编号。
3. **保留与容量**　不自动清除原件、旧回执或未决项。新批次目录建议上限 64 MiB，每批预留 1 MiB、另留一次替换的空间，写入前检查并在异常时按第 2 节停止。容量耗尽保持 status 可用并返回 io。Mac 摘要最多 500 条，优先移除最早已核实终态，全部待核实则拒绝新增变更并提示整理。格式损坏保留原副本，禁止空历史覆盖。
4. **回退次序**　停止新提交 → 记录未决 taskID 和 batchId → 等已经启动的动作完成或标未知 → 保留新格式只读支持 → 按批回退 UI / 网关 / 手机。旧手机二进制无法理解新回执时必须保留可查询的新版本，禁止卸载、清空数据或将“未找到”改写为“未执行”。临时下载只回收本进程已释放或明确失去持有者的专用文件。
5. **立即停止扩大使用**　出现一次重复副作用、错设备写入、失败显示成功、损坏或覆盖原件、丢失未决批次、不完整文件被交付，立即关闭相关写入或下载，保留最小诊断和原始数据。任何新旧金样不一致、旧接口查询失败、实测资源或交互超出第 5 节门槛，也停止该批放量。回退验证通过前禁止重开。
6. **观测**　当前测试构建只计操作类型、阶段、错误枚举、版本、路由类别、排队与 I/O 毫秒、文件大小区间、临时资源数、迟到响应丢弃数。不要记录路径、包名、正文、密钥、原始载荷或永久设备身份。对比同机同数据的前后两轮，未采样显示“未测”。不接入新的外部分析服务。

## 4　原子化执行任务单

所有命令从仓库根运行，默认是开发环境隔离回归。每项都必须通过指定命令和文字断言。新增 Java 纯逻辑测试在 `lib/android/test/*Test.java`，同步登记 `lib/android/build.sh` 的源文件、测试编译和运行列表。新增 Swift 测试在 `app/mac/*Test.swift`，为 `lib/check.py` 的 MAC_TESTS 增加最小源依赖，修改现有依赖时同步所有引用项。`ConnectionStatusTest.swift` 继续走全源码特例。Task 22 收敛打包清单。在它之前，凡涉及 Mac 独立测试依赖变化，也要同步 `scripts/build-mac-app.sh` 对应条目。重复出现文件表示在已有实现上修改，禁止复制第二个同名类型。新状态进入界面当项即加中英词条，Task 20 统一复验。

**可并行起点**　Task 01 通过后可并行启动 02、04、11、17。03 依赖 02，07 和 14 均需等 03。合并前按前置项确认公共文件变更。图库按 G01 独立启动，G10 与 Task 03 只实现一次同一信封解析。任务间依赖见各条。


### Task 01　冻结基线与跨端金样

**前置**　无。

**文件**

- `[NEW]`　`lib/android/testdata/operation-contract.json`、`lib/test_operation_contract.py`
- `[MODIFY]`　`lib/check.py`、`lib/test_check.py`
- `[DELETE]`　无

**实施**　先运行未修改基线，再按第 2.5 节建立合成夹具。收录清理两包中断、重复输入、旧回执、安装六种样本、工具错与 RPC 错、移动后半失败、未知响应、图库版本拒绝。每条记录应有唯一 ID 和明确期望。把审计附录的三个反例保留为测试输入。引入 Python 测试，检查 schema、枚举、必填键及案例覆盖，并把变更路径映射到 python、java、go、mac 四个受影响范围。夹具缺失或语法错误令测试退出非零，禁止跳过。

**验收**　`./scripts/check.sh -j 4`。核对每个案例只出现一次，删除任意必填字段或重复 ID 均由负例测试拒绝。首项此时只断言夹具和旧成功格式，后续每项增加对应新行为断言，不长期保留错误行为为期望。

### Task 02　引入操作归属和可恢复摘要

**前置**　Task 01。

**文件**

- `[NEW]`　`M/OperationContract.swift`、`M/OperationLedger.swift`、`M/OperationContractTest.swift`
- `[MODIFY]`　`M/Station.swift`、`M/WorkstationConnection.swift`、`M/McpSession.swift`、`M/LibraryWorkspace.swift`、`M/ConnectionStatusTest.swift`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　实现 2.1 的票据与路由校验。把 owner 更新绑定到选机、连接代际、暂停和路由变化，先作废旧代再通知 UI。新加 libraryCallData，复用现有调用前、排队后和返回后的守卫，原 libraryCall 继续做字典适配。用注入的 Application Support 子目录保存 2.3 的摘要，写失败拒绝启动变更。设备身份缺失暂停有关变更并提供重新确认路径，不能阻止不依赖目标的本地浏览。

**验收**　`./scripts/check.sh --scope 'mac,python'`。A→B→A、同地址重连、serial 缺失、写盘失败、损坏 schema、重启未决项、500 条容量均有测试。假网络的旧代发送计数为 0，旧回调更新当前设备次数为 0。

### Task 03　统一工具错误层级和跨端夹具读取

**前置**　Task 01、Task 02。

**文件**

- `[NEW]`　`M/OperationEnvelopeTest.swift`、`G/operation_contract_test.go`、`J/OperationContractTest.java`
- `[MODIFY]`　`M/ClipboardProtocol.swift`、`G/catalog.go`、`G/link_proxy.go`、`G/catalog_test.go`、`A/LinkTools.java`、`J/McpProtocolTest.java`、`lib/android/build.sh`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　在现有 ClipboardRPC.Failure 加默认值，保留工具层字符串码与 RPC data.code 的不同来源。与 G10 共用纯解析入口，独立编译 ClipboardProtocol 的目标若需 OperationContract 均补依赖。网关对安装、批次、图库、回收工具使用明确的结构化返回规则，空或畸形结果报 badReply，不能改动合法空结果的 meta.ping。保持 Android 既有纯文本错误原文和结构化错误结构。三端读同一夹具文件，按工具验证各自负责的字节边界。

**验收**　`./scripts/check.sh --scope 'java,go,mac'`。工具错与 RPC 层同名码、纯文本错误、无 text、错误 JSON、合法业务空列表、非 complete 和已知成功分开。旧 Failure 构造仍能编译，任何失败样本不得成为业务成功。

### Task 04　手机清理核心先记账再执行

**前置**　Task 01。

**文件**

- `[NEW]`　`A/CleanContract.java`、`A/CleanBatch.java`、`A/CleanStore.java`、`J/CleanBatchTest.java`、`J/CleanStoreTest.java`
- `[MODIFY]`　`lib/android/build.sh`
- `[DELETE]`　无

**实施**　实现 2.2 的纯 Java 接口和唯一写入器。注入 Host、TimeSource、Store 和 ID 生成器，列表入栈时防御复制并冻结。并发相同提交返回已有快照或 busy，不执行两次。在每次落盘、主机执行和恢复处注入可控中断。明确未生效的主机拒绝与可能已生效的异常分别编码，原始异常文本不得当稳定码。首个落盘失败返回 io 且不调用主机。

**验收**　`./scripts/check.sh --scope 'java'`。两包第二项明确拒绝得到 complete / failed 与 partial，任意不明异常得到 unknown。重复目标零次执行，同 ID 同内容每包最多一次，不同内容 conflict。首写失败、每一步崩溃、目录刷盘失败、损坏、过期及容量超限测试通过。

### Task 05　将新旧清理入口接到一个写入器

**前置**　Task 03、Task 04。

**文件**

- `[NEW]`　无
- `[MODIFY]`　`A/StorageClean.java`、`A/FileMcpService.java`、`A/FileOps.java`、`A/McpCatalog.java`、`A/McpProtocol.java`、`A/FeaturePolicy.java`、`A/RemotePolicy.java`、`A/LinkTools.java`、`J/StorageScanTest.java`、`J/McpProtocolTest.java`、`J/FeaturePolicyTest.java`、`J/RemotePolicyTest.java`、`J/LinkReceiptTest.java`、`G/catalog.go`、`G/link_proxy.go`、`G/catalog_test.go`、`G/link_proxy_test.go`
- `[DELETE]`　无

**实施**　将平台枚举与 clearOwn、增强 Host 包到 CleanContract.Host，保留自有目录判断、现有授权和不可撤销确认。新增 storage_batch 的 Android 两处映射、内部名、schema 和路由，显式归入原 storage_clean 的能力与远程范围。网关透传 v、batchId 等字段，所有新调用使用独立链路 op。status 读取最后提交快照。旧版 adapter 保留旧输入输出，V1 重复包直接拒绝。关批次写入开关时，所有经此写入器的新 execute 都返回明确未执行的错误，不能切断状态查询。 按 2.2 核对真实链路信封的字节数。

**验收**　`./scripts/check.sh --scope 'java,go'`。在本地 MCP 与 LinkTools 两个入口各跑标准、增强、无能力、预览失效、状态查询和同号重试。检查 status 不触发 clear，旧 JSON 仍能按号读取，旧工具 partial / unknown 不得返回成功。网关旧端拒绝时发送 execute 次数为零。 增加恰好 64 KiB、超出 1 字节和连续 status 的样例。

### Task 06　Mac 交付按包可核对的清理流程

**前置**　Task 02、Task 03、Task 05。

**文件**

- `[NEW]`　`M/CleanProtocol.swift`、`M/CleanSession.swift`、`M/CleanProtocolTest.swift`
- `[MODIFY]`　`M/StorageWorkspace.swift`、`M/Station.swift`、`M/ConnectionStatusTest.swift`、`app/i18n/en.json`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　Station 持有 CleanSession。按 2.2–2.3 严格解码，确认页展示目标、估计大小和不可撤销说明。保存 batchId 与选择后才允许提交一次。状态行显示已完成、未执行、待核实的数量，部分失败保留清单。重连时只允许同设备刷新 status，已知不支持则给只读旧预览和升级提示。撤权后收起失效的操作，不提供一键全部重试。 在现有合约测试内用可注入的回环地址，以第 5.1 节两包输入重放网关响应。离线分端测试与跨端联测分别记结果。

**验收**　`./scripts/check.sh --scope 'mac,docs'`。断网、退出页面、回到原设备、乱序 revision、旧手机和重启均可验证。第二包失败仍可看到第一包完成。点击核对三次，execute 总计一次。新旧组合按 3.2 表比对。 联测按 5.1 复验各层计数。

### Task 07　堵住安装假成功分支

**前置**　Task 01、Task 02、Task 03。

**文件**

- `[NEW]`　`M/InstallVerdict.swift`、`M/InstallVerdictTest.swift`
- `[MODIFY]`　`M/AppsPage.swift`、`J/ShellRunnerTest.java`、`app/i18n/en.json`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　直接解析 libraryCallData 返回的原始文本，按 2.3 判定。把 AppsPage 的可选 NSNumber 判断替换为穷尽枚举处理。未超时且退出码非零保留可读失败摘要。返回空、类型错误或已发送后中断均提示待核实，不渲染成功也不重发。Java 用替身进程锁定 ShellRunner 退出码、超时与空值的输出形状。

**验收**　`./scripts/check.sh --scope 'mac,java'`。审计附录 B 的六例中只有首例成功。补 timedOut=false 且非零、缺 timedOut、0.0、指数、字符串及溢出。超时与 0 同时出现仍待核实。验证文案最多 180 字符。

### Task 08　为每个传输记录目标与唯一完成事件

**前置**　Task 02。

**文件**

- `[NEW]`　无
- `[MODIFY]`　`M/TransferQueue.swift`、`M/Station.swift`、`M/AppsPage.swift`、`M/PhoneBrowser.swift`、`M/ConnectionStatusTest.swift`、`app/i18n/en.json`
- `[DELETE]`　无

**实施**　为 Item 记录 OperationKey 和传输用途。入队前分配 transferID，确保可在调度前注册消费者。出队按 owner 从当前有效会话取得配置，禁止使用上一项的共享 endpoint 和 token。回调同时核对 transferID、URLSession task 标识和代际，显式结束 queued 取消、sending 取消、启动失败及成功分支。每次都对安全范围资源释放一次，完成通知一次。重试创建新尝试标识，不能静默换目标。

**验收**　`./scripts/check.sh --scope 'mac'`。两台手机交错入队、中途切换、旧回调迟到、同步拒绝、取消后迟到、重试与正常文件放置均测试。每次已取得的访问权只释放一次，前一项失败后下一项可继续，错误设备收到的请求为零。

### Task 09　用常驻安装协调器替换单槽监听

**前置**　Task 07、Task 08。

**文件**

- `[NEW]`　`M/InstallCoordinator.swift`、`M/InstallCoordinatorTest.swift`
- `[MODIFY]`　`M/Station.swift`、`M/AppsPage.swift`、`M/TransferQueue.swift`、`M/ConnectionStatusTest.swift`、`app/i18n/en.json`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　Station 在传输可启动前注册安装意图与目标路径，按设备串行处理。删除 pendingAPK、pendingAPKRoute 和 View 的 done 触发器，普通文件仍走原放置回调。以唯一临时上传名避免连续同名包相互覆盖，沿用 FileShare 的合法名和路径规则。完成后核对实际上传路径、拥有者与确认，持久化 installing，再调用 app_install。收件确认与安装结果分行显示。未知结果只提供人工核对。保持 SetupSession 与 InstallTask 的原路径。

**验收**　`./scripts/check.sh --scope 'mac'`。连续两包、两份同名包、离开页面、第二窗口、旧完成重入、安装中断和取消后重启。每份已确认任务最多一次 install.run，未确认或失效目标零次。页面生命期变化不影响后台状态。

### Task 10　合入图库 B 并验证公共接缝

**前置**　Task 03、G01–G14。

**文件**

- `[NEW]`　无
- `[MODIFY]`　`M/ClipboardProtocol.swift`、`M/PhotoLibrary.swift`、`M/ConnectionStatusTest.swift`、`G/catalog_test.go`、`J/McpProtocolTest.java`、`docs/validation.md`
- `[DELETE]`　无

**实施**　按附件 G01–G14 的顺序与各自前置实施，专项独立维护索引、快照、V1 兼容和相册进度。此项只负责合入后的跨域验证。合并 G10 的错误层级和 Task 03，使用 Task 02 的设备代际作外层失效条件，同时保留相册请求令牌。原图入口留给 Task 13。相册错误只影响本组，协议级快照失效按 G 规范重开整轮。

**验收**　`./scripts/check.sh -j 4`。重放首 37 行含一无效行、旧页不续期、某相册失败后重进补读、乱序、切机、最终消息预算与专项八组新旧端矩阵。工具级与 RPC 同名错误仅前者按专项允许降级。

### Task 11　让链路交付已验证的原件句柄

**前置**　Task 01。

**文件**

- `[NEW]`　`L/original_file.go`、`L/original_file_test.go`
- `[MODIFY]`　`L/share.go`、`L/route.go`、`L/share_test.go`、`L/route_test.go`
- `[DELETE]`　无

**实施**　实现 2.4 的 OriginalFile 和 FilePlan。将现有 LocalSession.Pull 中的临时文件改为成功后转交持有权，保留会话单读约束。为 ReadShareFrames 加按帧写入暂存的入口。每帧累加前检查剩余额度，结束与声明长度一致才可交付。旧 []byte API 暂留作适配，Task 12 完成切换后限制调用大小。调用方取消、短读、磁盘满、Seek 失败必须关闭并移除本次专用临时文件。

**验收**　`go -C 'lib/link' test -race ./...`。0 字节按原有协议处理，增加 1、8 MiB、8 MiB+1、MaxShareBytes、上限+1、截断与结束帧错误。极限样本用计数器和稀疏文件，独立验真实大流。重复 Close 不泄漏，失败后可再拉取。

### Task 12　网关切换三条下载路径和回退条件

**前置**　Task 11。

**文件**

- `[NEW]`　`G/original_file_test.go`
- `[MODIFY]`　`G/link_proxy.go`、`G/main.go`、`G/share_path_test.go`、`G/link_proxy_test.go`、`L/share.go`、`L/route.go`、`L/share_test.go`、`L/route_test.go`
- `[DELETE]`　无

**实施**　替换 originalBytes、pullDirect、pullPeer、relay 交接与 shareDownload 的整包输出。为每次尝试建立独立暂存，失败关闭后再决定是否允许下一路。限制同时暂存数，不把 HTTP 输出耗时计入会话互斥区。保留现有授权、路径、Content-Length 和内容类型。严格限制旧适配器，先判上限再分配。若旧测试仍使用大字节适配器，将大流用例迁到新句柄并保留对照小样本。

**验收**　`go -C 'lib/link' test -race ./... && go -C 'lib/remote-gateway' test -race ./...`。逐个模拟 direct、peer、relay 成功，前路部分写入后断开、取消、磁盘满、对端短读、HTTP 客户端断开和第 3 个并发请求。交付内容与单一来源逐字节相同，未写 200 前错误码符合 2.4，写出后换路次数为零。

### Task 13　Mac 文件交付与移动分项结果

**前置**　Task 02、Task 03、Task 12。

**文件**

- `[NEW]`　`M/FileDelivery.swift`、`M/FileDeliveryTest.swift`
- `[MODIFY]`　`M/FileTransfer.swift`、`M/FileTransferTest.swift`、`M/PhoneBrowser.swift`、`M/Station.swift`、`M/PhotoLibrary.swift`、`M/LibraryWorkspace.swift`、`M/ConnectionStatusTest.swift`、`J/McpProtocolTest.java`、`app/i18n/en.json`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　把 PhoneBrowser 的拖出、打开、预览和下载，Station.exportDragged 与 PhotoOriginal 的保存统一到文件暂存。使用 URLSession 下载文件或受限分块委托，实时检查最大接收量。目标目录同卷建独占暂存，跨卷有界复制并刷盘。解码预览用有像素上限的缩图，首版最长边 2,048 px。前后两次 stat 核对路径、长度、非空版本和 owner，无覆盖原子提交。发生重名按现有命名策略重选或提示冲突，不覆盖。核验 Android trash_put 是否在同一变更内检查 targetVersion 并给出 id，无法证明时只开放复制。移动后半失败按 2.3 保留本地路径与源端状态。

**验收**　`./scripts/check.sh --scope 'mac,java'`。在临时目录与本地假 HTTP 服务跑同长度换版本、短读、重名、只读目录、磁盘满、断网、换机、Finder 拖出、原图保存和回收拒绝。前置失败的 trash_put 次数均为 0。副本提交后无论源端返回什么，本机文件保持完整。与 G12 同时修改 PhotoLibrary 时分别复跑两组用例。

### Task 14　控制请求从入队开始计时并支持取消

**前置**　Task 01、Task 02、Task 03。

**文件**

- `[NEW]`　`G/link_gate.go`、`G/link_gate_test.go`
- `[MODIFY]`　`G/main.go`、`G/link_proxy.go`、`G/scheduler_test.go`、`G/control_health_test.go`、`G/link_proxy_test.go`、`M/ClipboardProtocol.swift`、`M/ClipboardTransportTest.swift`、`M/ConnectionStatusTest.swift`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　用支持 context 的单持有者 gate 统一替代现有 linkMu 获取路径，含上传、普通调用、shareSession、事件清理、armLocalShare 与健康检查 TryLock。构造支持 gateway 零值，测试也走同一路径。迁移所有调用者之后再删除旧字段。Mac 将绝对截止点随请求入队，出队按剩余时间构造 I/O，callDetached 同样遵守自身预算。等待取消要从队列摘除并且只恢复一次 continuation。保留对 event.wait / event.states 的专门处理和现有公平性。上下文已过期绝不发送。

**验收**　`go -C 'lib/remote-gateway' test -race -count=3 -run 'Gate|Deadline|Scheduler|Health' ./... && ./scripts/check.sh --scope 'go,mac'`。用通道屏障持有 lease，30 ms 超时请求必须在释放前返回 DeadlineExceeded，底层发送为零。以 1 s 为测试防挂上限，不能把调度噪声误判为毫秒级产品指标。测试取消与释放同时发生、队列满、心跳忙、长上传、旧会话迟到关闭，race 为零。

### Task 15　活动只读投影与稳定业务编号

**前置**　Task 03、Task 05。

**文件**

- `[NEW]`　`A/ActivityProjection.java`、`A/link/ReceiptReader.java`、`J/ReceiptReaderTest.java`
- `[MODIFY]`　`A/ActivityLog.java`、`A/link/LinkReceipts.java`、`J/ActivityLogTest.java`、`J/OperationJobsTest.java`、`J/LinkReceiptTest.java`、`M/ActivityList.swift`、`M/ConnectionStatusTest.swift`、`lib/android/build.sh`、`app/i18n/en.json`
- `[DELETE]`　无

**实施**　把 ActivityLog.row 内对旧 v1 制表字段的读取移入 link 包内唯一 Reader。保留 11 / 12 列、显式 ID 查找、来源、背景动作过滤、原有大小和列表上限。读取只返回元数据，不回传正文。独立分支投影新批次的结果，按 batchId 关联，不用时间猜配。保持摄像头 requested 与 saved 的区别。未关联的传输结果只标传输状态，不推断业务成功。损坏记录单独计数，目录不可读返回 available=false。 过滤 storage.batch 的预览和查询噪声。旧传输行无法识别 action 时只标为传输，禁止合成为清理成功。

**验收**　`./scripts/check.sh --scope 'java,mac'`。混合旧格式、坏行、空文件、同一时间多条、超大记录、缺失目录、未知状态、相机待确认和清理部分完成。显式 ID 无匹配显示缺失，不自动选择第一条。查详情零次调用执行入口，旧记录内容与修改时间不变。

### Task 16　消除手机活动详情乱序并恢复页签

**前置**　Task 15。

**文件**

- `[NEW]`　`A/ActivitySelection.java`、`J/ActivitySelectionTest.java`
- `[MODIFY]`　`A/StationDesk.java`、`A/StationChrome.java`、`A/MainActivity.java`、`A/StationActivity.java`、`J/ActivityLogTest.java`、`lib/android/build.sh`、`app/i18n/en.json`
- `[DELETE]`　无

**实施**　每次选择和离开活动页均递增代际，详情加载改为单后台执行器，最多保留一个最新等待请求。回主线程时核对 Activity 生命周期、当前页、选择 ID 与代际。重建只保存页签、选中 ID 与滚动锚点，再次只读查询。找不到目标时回列表并给可读提示。页签同步 setSelected、非颜色选中标记与焦点。销毁时停止排队请求并释放引用。

**验收**　`./scripts/check.sh --scope 'java,docs'`。A、B 逆序返回，A 报错而 B 成功，退出后迟到，同 ID 连点，旋转后记录消失。选择器单测通过且不重发业务操作。平台 View 编译和 TalkBack 由 Task 20、22 补验。

### Task 17　限制 Android 通知应用列表的单次工作量

**前置**　Task 01。

**文件**

- `[NEW]`　`A/NotificationAppPage.java`、`J/NotificationAppPageTest.java`
- `[MODIFY]`　`A/NotificationAppsActivity.java`、`A/StationChrome.java`、`lib/android/build.sh`、`app/i18n/en.json`
- `[DELETE]`　无

**实施**　保留系统应用查询和 120 ms 防抖，提取纯选择与分页模型。按包名维持勾选，标题同名以包名排序。先只取名称和包名，每批 50 行，复用当前页视图，使用上一页和下一页。图标按本页后台加载，最多 64 项且总计不超过 8 MiB，行绑定同时核对包名和筛选代际。失败显示占位图。销毁时取消查询，零结果和加载失败分别给清空筛选或重试入口。

**验收**　`./scripts/check.sh --scope 'java,docs'`。0、1、49、50、51、1,000 项与快速连续输入，最后一页删除、外部修改、慢图标回写。渲染的应用行最多 50 项，不跨包复用勾选或图标。设备上另验大字、分页焦点和滚动。

### Task 18　Mac 收件箱后台扫描和键盘选择

**前置**　Task 02。

**文件**

- `[NEW]`　`M/InboxSnapshot.swift`、`M/InboxSnapshotTest.swift`
- `[MODIFY]`　`M/PhoneBrowser.swift`、`M/ConnectionStatusTest.swift`、`app/i18n/en.json`、`lib/check.py`、`scripts/build-mac-app.sh`
- `[DELETE]`　无

**实施**　枚举、资源读取和排序移出 MainActor，以 requestID 合并刷新。一次活动扫描加一次最新等待，后台分批检查取消。用 URL 作为当前目录内的稳定 ID。缺属性保留行并标未知，无法列目录显示访问失败，刷新失败保留旧快照并标注。使用原生 List 选择或等价系统语义，保留双击、拖放、上下文菜单与刷新。支持箭头、Shift 范围、⌘A、⌘O、⌘R，编辑文字时不得劫持快捷键。

**验收**　`./scripts/check.sh --scope 'mac'`。10,000 个合成目录项，重复刷新、反序返回、部分不可读、目录移除、同名不同路径与选择丢失。检查只有最新请求发布，MainActor 无目录 I/O，旧选择交集正确。VoiceOver 与键盘走查由 Task 20 记录。

### Task 19　补齐跨端生命周期和其余能力的回归

**前置**　Task 02、Task 03、Task 08、Task 14。

**文件**

- `[NEW]`　`lib/test_station_lifecycle.py`
- `[MODIFY]`　`M/RemoteEventSessionTest.swift`、`M/ClipboardSessionTest.swift`、`M/NotificationSessionTest.swift`、`M/RemoteScreenSessionTest.swift`、`M/MicrophoneSessionTest.swift`、`M/CameraSessionTest.swift`、`M/CommandSessionTest.swift`、`M/AIProviderTest.swift`、`M/PhoneVolumeTest.swift`、`M/ConnectionStatusTest.swift`、`J/MicrophoneLeaseTest.java`、`J/CameraCatalogTest.java`、`J/OperationJobsTest.java`、`J/TerminalJobsTest.java`、`J/NotificationSyncStateTest.java`、`S/serve_test.go`、`S/screen_local_test.go`、`lib/test_adb_mdns.py`、`lib/test_remote_ops.py`、`lib/test_feature_scripts.py`、`docs/validation.md`
- `[DELETE]`　无

**实施**　沿现有测试端口注入 A→B→A、权限撤回、掉线恢复、重复游标、半帧、麦克风租约终止、相机仅受理、交互终端关闭、命令无输出、AI 建议含越界 ID、挂载失败、找不到工具和辅助进程提前结束。让测试替身检查释放、取消与重试计数。新增 Python 测试只覆盖脚本启停与超时，禁止启动真实服务。测试暴露生产偏差时保留失败输入，按该模块单列最小修复，修复前冻结对应发布。

**验收**　`./scripts/check.sh -j 4`。前设备的通知、剪贴板、画面、音频和命令结果不得污染新设备。用户停止后无继续采集或自动重发。AI 不可用仍可手工操作。文件挂载、发现和子进程重复停止无泄漏。音频驱动、OBS 等硬件行为保留实机待验标识。

### Task 20　执行全页面交互、文字和主题验收

**前置**　Task 06、Task 09、Task 10、Task 13、Task 16、Task 17、Task 18、Task 19。

**文件**

- `[NEW]`　`docs/ui-acceptance.md`、`lib/test_ui_contract.py`
- `[MODIFY]`　`DESIGN.md`、`docs/validation.md`、`M/WorkstationView.swift`、`M/StationDialog.swift`、`M/StationLocalization.swift`、`M/StationLocalizationTest.swift`、`M/ConnectionStatusTest.swift`、`A/StationChrome.java`、`A/StationText.java`、`lib/android/res/values/colors.xml`、`lib/android/res/values-night/colors.xml`、`app/i18n/en.json`
- `[DELETE]`　无

**实施**　从当前页面订阅清单生成验收表，补 Android 三页签、抽屉、通知选择、权限、分享、活动详情和双端确认弹窗。逐项记录第 5 节场景、预期、实得、平台版本、证据或未测原因。自动检查新增中英文键、占位符集合、状态动作映射和已知组件色对。按实际渲染结果仅修改不满足门槛的颜色、焦点、尺寸或语义，已满足的文件无需改动。不允许测试只匹配源码字符串就宣告读屏通过。

**验收**　`./scripts/check.sh --scope 'docs,python,java,mac'`。两主题、两语言、键盘、VoiceOver、TalkBack、大字、缩窄与旋转按 5.3 做实际走查。自动测试通过后若设备或窗口证据缺失，标部分验证并阻断对应发布，不得标为已通过。

### Task 21　把 v6 真实启动和重启加入中继联测

**前置**　Task 01、Task 03、Task 14。

**文件**

- `[NEW]`　`R/cmd/phone-relay/restart_test.go`
- `[MODIFY]`　`R/cmd/phone-relay/main_test.go`、`R/internal/v6/client_link_test.go`、`G/relay_integration_test.go`、`G/relay_contract_test.go`、`J/RemoteLinkTest.java`、`J/CrossLinkTest.java`、`docs/architecture.md`、`docs/validation.md`
- `[DELETE]`　无

**实施**　复用 cmd/phone-relay 已有 writeCert、start、running.close 和测试临时状态目录。回环随机端口启动当前 v6，使用已有 v6 测试客户端完成两端连接、只读往返和带计数的虚拟变更。在应答前断开，关闭并用同一状态目录重新 start，按协议重新连接后只查结果。使用现有 Java 跨端测试方法对照。明确旧 Open 联测与 v6 使用范围，保留旧测试。文档按本地服务、直接连接、网关和 v6 实际路径改写。

**验收**　`go -C 'server/relay' test -race -count=3 ./... && ./scripts/check.sh --scope 'go,java,docs'`。分别验证启动、重启、无响应、同一业务号重查、旧组合回归。测试应证明虚拟变更总数为 1 或明确未执行，证据不足返回未知。退出后端口和测试进程释放，未连接外网。

### Task 22　收敛构建清单并演练分批回退

**前置**　Task 06、Task 09、Task 10、Task 13、Task 14、Task 15、Task 16、Task 17、Task 18、Task 19、Task 20、Task 21。

**文件**

- `[NEW]`　`lib/test_build_inventory.py`
- `[MODIFY]`　`lib/check.py`、`lib/test_check.py`、`lib/android/build.sh`、`scripts/build-mac-app.sh`、`scripts/build-relay.sh`、`lib/release_manifest.py`、`lib/test_release_manifest.py`、`.github/workflows/check.yml`、`docs/releases.md`、`docs/validation.md`、`docs/architecture.md`
- `[DELETE]`　无

**实施**　以 lib/check.py 的 MAC_TESTS 为独立 Swift 测试清单，提供只输出文件与依赖的确定性读取入口。打包脚本直接消费该清单，保留 ConnectionStatusTest 特例、驱动、图标、编译参数及产物检查。Android 比较测试发现、显式编译运行清单与平台 APK 源，例外需逐项写明原因。CI 保留现有双平台，增清单负例、v6 重启与回退夹具。manifest 验证实际产物、版本、架构与摘要，文档列明各开关。单项失败禁止继续分发。

**验收**　`./scripts/check.sh -j 4 && go -C 'server/relay' test -race ./...`。全量回归通过。故意在临时清单中删一项测试或替换一份产物，必须使验证失败。在隔离构建环境按 5.4 构建三端并逐批关开关，旧查询仍有效，保留未知记录与本地副本。无正式签名或设备资料时以待验结束，不发布。

## 5　边缘风险与 MVP 闭环

### 5.1　首批能够独立验证的结果

**优先验清理恢复**　执行 Task 01 → 02 → 03，04 可在 01 后独立推进，03 与 04 合并后做 05 → 06。仅使用 Java 可计数的 Host、临时私有目录、Go 假路由与 Mac 纯解码器。三端使用同一组固定的 UTF-8 样本。先验证每端输入输出一致，再用回环服务串起请求。命令为 `./scripts/check.sh --scope 'python,java,go,mac'`。缺少端到端回环证据时，只能报告三个独立测试的结果。

1. 预览两包并记录 ID。用户只确认一次。第一包成功，第二包让替身在执行后抛出无确定语义的异常。阻断回复并销毁服务实例，使用同一测试目录重新初始化。
2. Mac 从摘要恢复，重新核实手机后连续查询三次。应看到第一包已完成、第二包待核实、批次 unknown。重启后只能有 status，原 execute 发送计数为 1，每包主机调用至多 1 次。另测第二包明确拒绝，结果应为 partial。
3. 绕过 UI 在协议测试里重复原请求，返回现有快照。交换选择顺序不改变等价性，换包、换模式或换预览返回 conflict。另取同一预览配新批次号应拒绝。所有反例均不得增加主机调用次数。
4. 关新写入开关，再查刚才两批并读一张旧回执。不可新增清理，旧格式成功记录仍可读，未知项不得转为成功。对无有效权限的调用方仍按原权限规则拒绝读取。

**安装可以单独修复**　Task 01、02、03、07 先验证审计附录 B 六组输入，只允许无超时且整数退出码为零的合法结果显示成功。再加 08、09 验证双窗口和连续同名包，逐项对照上传 ID 与实际安装计数。执行 `./scripts/check.sh --scope 'java,mac'`。未接入协调器时不宣称页面离开后的安装行为已修复。

**图库可并行验证**　G01–G04、G10–G11 使用专项第 5 节的合成行、消息预算和 Mac 进度断言，执行 `./scripts/check.sh --scope 'java,mac'`。G10 复用 Task 03 的解析器，G12 与 Task 13 共享 `M/PhotoLibrary.swift` 时保留各自测试。合入后执行 Task 10。三个最小闭环都不能替代平台集成、混合版本和发布验收。

### 5.2　故障注入及资源门槛

所有注入都通过替身、临时目录、测试时钟和回环服务完成。每次记录输入、发出计数、主机生效计数、持久化前后版本、回调次数、观察结果及清理后的资源。以下上限是首轮工程建议，需在指定硬件取样后复核。

| 场景 | 注入点 | 应有结果与失败判据 |
|---|---|---|
| 切换设备或路由 | A→B→A、同地址重连、身份缺失、预览后撤权、旧响应最后到 | 未发送的旧任务发送 0 次。已发送项只更新原任务的核对状态，当前页面被旧结果改写 0 次。新代确认后才能操作 |
| 重复与中断 | 同一批次并发 20 次，同号不同内容。分别在创建清单、写 running、主机返回、写结果及旧投影前后终止 | 同一包至多生效 1 次。旧投影失败可补建。未开始项不执行，无法证明生效与否的项保留 unknown。损坏记录原样保留，拒绝覆盖 |
| 协议脏数据 | 错误层同名码、缺字段、错误布尔类型、重复关键键、负数、整数溢出、非法 UTF-8、同 revision 不同结果 | 拒绝含歧义的消息。发送前报 invalid，已发出且结果不可信时转待核实。未出现成功、跨版本重试或终态倒退 |
| 队列与取消 | 令上传占住 gate，控制预算 30 ms。并发触发取消和释放，填满等待队列，插入状态快照和长轮询 | 控制请求在释放 gate 前因截止退出，下层发送 0 次。单测 1 s 防挂。超额返回 busy，已接受请求各结束一次。竞争检测无告警，最终持有和排队均为 0 |
| 原件与移动 | 精确上限、超 1 字节、短读、同长度换版本、重名、磁盘写满、复制提交后回收响应丢失 | 交付字节与单一来源的合成摘要一致。前置校验失败时零次回收。已复制后保留完整文件，回收结果独立展示。任何覆盖、拼接或截断交付均失败 |
| 版本混用与回退 | 第 3.2 节 8 组及图库专项 8 组分别测，额外切换各开关，保留旧成功与未决样本 | 新写不得因旧端拒绝而降级执行。旧查询有效。无法安全移动时只复制。旧客户端自身缺陷在结果栏单列，不计为新版通过 |
| 中继与生命周期 | 当前 v6 重启、回环断线、首帧前退出、权限撤销、应用切后台、辅助进程提前退出 | 已发请求不自动重放。只读恢复或明确提示待核实。旧会话无回调污染，退出后端口、文件、租约和后台任务均释放 |
| 图库一致性 | 首 37 行含一无效行且后续有照片、同一相册跨页、失效时刷新、切机、失败后重进 | 同代去重总数等于摘要，旧代页不混入，失败相册可单独补读。容量和延迟按 G 规范第 5 节执行 |

**大文件测量**　每条可用路径用同一份确定性生成器分别传 8 MiB、128 MiB、1 GiB，单流后再测两流，第三路应被限流。流式生成和核对摘要，避免测试程序把整个输入放到被测进程。每档重新启动被测进程，预热一次，空闲采样 10 秒取 RSS 中位数，接着每 100 ms 采样到完成后 10 秒。分别报告网关、Mac 进程、手机受管堆的峰值增量和临时磁盘峰值。Mac 单独区分纯复制与图像解码。每档至少 3 轮，取最差值。建议纯复制单流从 128 MiB 增至 1 GiB 时，网关与 Mac 各自的峰值增量差不超过 32 MiB。中途取消 20 次后，专用临时文件、未释放句柄与持有租约均为 0。旧端整包路径单列，避免用用户设备做大流压力测试。达不到时保持大文件入口关闭，先定位分配栈。

### 5.3　界面与使用体验验收

按 `docs/ui-acceptance.md` 记录每个可到达页面和弹窗，至少覆盖首次载入、成功、有旧数据刷新、空、局部失败、权限缺失、离线、重连与取消。有些状态对某页不适用时写明理由。优先走查“确认目标 → 发起操作 → 中途离开 → 返回核对 → 恢复或安全退出”。所有截图只用合成内容并遮蔽身份。

| 对象 | 操作路径 | 通过条件 |
|---|---|---|
| Mac | macOS 14 最低运行档及当前测试系统。900×560、默认和放大窗口。浅深色 × 中英文。两窗口交替操作，系统高对比、减少动态效果、键盘与 VoiceOver | 关键动作、状态和取消始终可达。焦点顺序正确，弹窗关闭回到触发处，操作默认焦点不得落到不可逆按钮。读屏可辨设备、对象、进度与失败原因，状态改变只播报一次 |
| Android | 按已有产品范围优先在获准的荣耀 PGT-AN20 / Android 15 测试。两主题、两语言、竖横屏，字体倍率 1.0、1.3、2.0，TalkBack，页签、返回、抽屉、分享、通知选择和活动详情 | 主操作触控区域至少 48×48 dp。文字不挤掉确认、取消和核对入口。选中态包含非颜色提示和系统语义。旋转后保留页签及有效选择，不复发业务操作。读屏能逐项选择和返回 |
| 结果与恢复 | 清理部分完成、安装结果未知、原件已复制但回收失败、相册首次失败后重进、权限撤销 | 文案分别指出已完成的部分、未确认的部分和安全的下一步。已落地副本可直接定位。未知结果不展示一键重试。危险操作明确展示当前设备、数量和影响 |
| 视觉与文案 | 最终渲染的前景与实际背景组合，包括选中、焦点、错误、辅助文字。核对两语言插值与复数表达 | 普通正文亮度比建议 ≥4.5，大字与必要的控件轮廓 ≥3。颜色不单独承载结论。显示名称过长仍可查全名。新增用户文案无缺键、无原始协议码代替说明 |
| 列表与响应 | 1,000 个合成应用、10,000 个合成收件文件，快速筛选、滚动、连续刷新、删除选中项和切页 | 只发布最新快照，焦点不跳回首项。应用页至多 50 行，图标缓存最多 64 项且总计不超过 8 MiB。Mac 主线程目录 I/O 为 0。失败保留可解释的旧状态 |

建议每台设备、每一压力档至少 30 次，冷启动与热操作分开记录。用单调时钟从输入事件到首次可见反馈，建议 p95 ≤100 ms。应用列表预加载完成后的筛选从末次输入计入 120 ms 防抖，至首批可选行 p95 ≤400 ms。Mac 本机临时目录的 10,000 项刷新至可选择 p95 ≤2 s。按升序取第 `ceil(0.95 × n)` 个值，同时报告最大值、超时和失败数。缺少时间证据或采样器时标为未测。发生错误、漏项、错选或读屏无法执行关键动作时不可仅按时延通过。图库读页另用专项门槛。

### 5.4　构建、验收证据与实际验证范围

从隔离工作副本根目录开始。检查编译环境和当前仓库约束。macOS 运行下限与构建 SDK 版本独立，基线检查器要求完整 Mac 检查使用 macOS 26 或更新 SDK。

```sh
./scripts/check.sh -j 4
go -C 'server/relay' test -race -count=3 ./...
```

非 Mac 环境可运行 `./scripts/check.sh --core`，该命令跳过 Swift，不能据此判定桌面端通过。完整构建只在获准的隔离构建环境内执行，检查脚本所需的本地依赖、输出目录和签名设置。逐条执行，任一退出非零即停。不得自动安装、替换正在使用的应用、上传产物或连接生产中继。

```sh
./lib/android/build.sh
./scripts/build-mac-app.sh
./scripts/build-relay.sh
```

核对每项产物的目标架构、版本、资源、签名类别、摘要与 manifest。对照 Task 22 的负例演练，在回环测试环境按第 3 节逐批打开和关闭开关，确认旧数据仍能读、未决项未丢失、无自动重放。每一项任务均附以下最小证据。

```text
任务编号 | 基线和候选提交 | 改动文件 | 平台及构建版本 | 开关组合
案例 ID | 确认次数 | 发送次数 | 主机生效次数 | 重启后可见结果
命令及退出码 | 样本数 | p50 / p95 / 最大值 | 失败及超时 | 峰值与残留
预期和实际差异 | 回退动作及复验 | 通过 / 失败 / 未验证 | 尚缺条件
```

**本次审计已完成**　对未修改基线的隔离副本运行全量检查，结果及独立反例见审计附件。独立提取本规范的声明做 Java 17 编译及 Android SDK 35 D8 转换（min API 29）、Swift 6 类型检查与两个 Go 文件的单文件编译检查，并解析 JSON 样例。图库附件保留其原交付时的验证记录。

**待实施验证**　Task 01–22 与 G01–G14 为供后续执行的工作。本次没有改动产品代码。未完成新逻辑集成、真实设备操作、窗口与读屏走查、内存及延迟测量、正式包验证或部署。任何缺测项都要在对应批次单列，不能以基线测试通过替代。
