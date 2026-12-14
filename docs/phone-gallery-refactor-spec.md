# 手机工位 · 图库核心架构重构执行规范

**已选路线**　重写图库核心，分阶段迁移接口。先在 Android 建立一份过滤后的有序索引，让相册统计和分页使用相同的记录集合。Mac 按相册保存进度，以整页为单位提交结果。最后将旧版 offset 接口接到同一个核心。

**适用基线**　`/Users/glow/dev/phone` · `main` · `ff0368a87c94b37704bc12c199c75a6e453e116f` · 2026-12-14  
**交付边界**　这份设计供后续获得实施授权的编程模型使用。路线已确认。版本字段、资源预算、开关和放量阈值均为本规范建议的初始值，仍须用合成数据及获准的设备验证。文中的任务和验收命令尚未在项目执行。

执行时从仓库根目录读 `AGENTS.md` 和对应子目录约束。先核对当前提交和本地改动，按符号名追踪下表，记录相对本基线的差异。只在获准范围内使用现有 `main`，保留他人修改。提交、推送、安装、操作手机、发布和公网切流均需另有明确授权。

## 1. 目标架构与边界

### 1.1 为什么重写这部分

下表行号来自基线。故障路径依据源码推演，未声称在真机复现。

| 编号 | 现状与触发条件 | 交付后必须成立 |
|---|---|---|
| R1 | `MediaThumbnailHost.java:149–188,298–311` 先取原始 `limit+1` 行再过滤。首 37 行中一行无效，后面仍有照片时，首屏可能给出 `hasMore=false`。`MediaLibraryTest.java:300–312` 的替身却先过滤后切片。 | 同一代内先确定有效集合。摘要数量等于各页合计。翻到末尾无重复、无遗漏，测试直接喂原始行。 |
| R2 | `MediaLibrary.java:205–262` 的摘要和全部页面共用 `libraryAt`。第 9 分钟装入新页会给首屏续期，同一根目录重新读取也可能复用旧页。 | 一代只有一个固定到期点。刷新、文件变化、权限变化和进程重启后，旧请求不能写回或续读新代。 |
| R3 | `app/mac/PhotoLibrary.swift:155–158,311–320,385–386` 在已有内容时跳过失败计划并标记完成。`LibraryCache.swift:34–52` 重用同设备模型，重进可能一直缺组。 | 每个相册独立保存首个未成功的位置。失败不吞组，已展示内容可保留，重试只补缺口。 |
| R4 | `MediaLibrary.java:311–338` 用裸页估算大小。`McpProtocol.java:167–182,981` 先把 JSON 变为 MCP 文本，`link/LocalLink.java:1436` 又将结果编码为 Base64。 | 摘要、各版页面和错误都按真实消息计量。过大时只在完整行之间缩页，绝不截 JSON。 |
| R5 | `McpProtocol.java:121,204–206` 对相册摘要是否持有文件事务锁的处理不一致。`MediaPages.java` 和 `MediaLibrary.java` 共用单线程，后者以线程名判断重入。 | 所有图库列表入口都避开文件事务锁和链路读循环，队列有界且不会等待自身。 |
| R6 | `lib/remote-gateway/catalog.go:124–131,315–318,445–488` 和 Android 各自公布契约。网关本地返回工具目录，手机能力可与目录不同。 | 工具名和权限保持不变。只有成功解析本轮摘要后才能选择分页协议，禁止从目录推断手机版本。 |

### 1.2 改造范围的完整目录树

`+` 为新增，`~` 为修改，`=` 为必须保留的接缝。下文用 A、J、G、M 分别代指树中 Android 源码、Java 测试、网关、Mac 目录。未列出的文件不在本次改造范围。所有新增 Java 文件都位于现有包内，Swift 文件继续放在平层。

```text
phone/
├── lib/
│   ├── android/
│   │   ├── build.sh ~
│   │   ├── src/dev/phonestation/                         A
│   │   │   ├── GalleryContract.java +    纯值类型、错误、端口
│   │   │   ├── GalleryIndex.java +       行规则、摘要、按相册排列的位置
│   │   │   ├── GallerySession.java +     代际、读预算、游标与分页
│   │   │   ├── GalleryStoreHost.java +   唯一新增的 Android 平台查询适配器
│   │   │   ├── GalleryWire.java +        双版本编解码、消息预算、开关
│   │   │   ├── MediaPages.java ~         调度与排队超时
│   │   │   ├── MediaLibrary.java ~       入口、旧实现隔离、统一失效
│   │   │   ├── MediaCatalog.java =       旧版格式与现有测试参考
│   │   │   ├── MediaThumbnailHost.java ~ 安装平台端口，保留单图处理
│   │   │   ├── MediaScan.java ~          文件变更失效通知
│   │   │   ├── FileOps.java ~            传递受约束的存储根
│   │   │   ├── McpCatalog.java ~         对外工具说明
│   │   │   ├── McpProtocol.java ~        内部工具说明、入口与错误信封
│   │   │   ├── LinkTools.java ~          链路错误转换
│   │   │   └── link/
│   │   │       ├── LocalLink.java ~      非阻塞提交、拒绝响应
│   │   │       └── LinkFlow.java =       现有消息上限
│   │   └── test/                                          J
│   │       ├── GalleryIndexTest.java +
│   │       ├── GallerySessionTest.java +
│   │       ├── GalleryWireTest.java +
│   │       ├── MediaLibraryTest.java ~
│   │       ├── McpProtocolTest.java ~
│   │       └── LocalLinkTest.java ~
│   ├── remote-gateway/                                    G
│   │   ├── catalog.go ~
│   │   ├── catalog_test.go ~
│   │   └── clients.go =
│   ├── link/route.go =
│   └── check.py ~
├── app/
│   ├── mac/                                               M
│   │   ├── GalleryProtocol.swift +       传输值、协商、解码
│   │   ├── GalleryReadState.swift +      读状态、请求身份、可重试位置
│   │   ├── GalleryProtocolTest.swift +
│   │   ├── GalleryReadStateTest.swift +
│   │   ├── ClipboardProtocol.swift ~     保留工具错误码
│   │   ├── LibraryWorkspace.swift ~      Station 到纯传输端口的适配
│   │   ├── PhotoLibrary.swift ~          执行读效果、展示及重试入口
│   │   ├── ConnectionStatusTest.swift ~  全应用集成回归
│   │   ├── PhotoGroups.swift =           分组和组内展示顺序
│   │   ├── PhotoThumbCache.swift =       磁盘缩略图匹配规则
│   │   ├── LibraryCache.swift =          设备隔离、文件变化通知
│   │   └── FileShare.swift =             浏览边界
│   └── i18n/en.json ~
└── docs/
    ├── features.md ~
    ├── architecture.md ~
    └── validation.md ~
```

### 1.3 单向依赖与职责

- Android 的调用方向为 `LocalLink → MediaPages → LinkTools → McpProtocol → FileOps → MediaLibrary → GalleryWire → GallerySession → GalleryIndex → GalleryContract`。HTTP 的 `tools/call` 从 `McpProtocol` 进入同一入口。`GalleryStoreHost` 实现 `GalleryContract.Source`，由 `MediaThumbnailHost.install` 注入。`GalleryWire` 只通过传入的编码器测量 MCP 包装，避免反向依赖 `McpProtocol`。任务调度包装器不持有业务对象。
- `GalleryIndex` 和 `GallerySession` 只依赖 JDK 与契约。禁止引用 Android SDK、`Json`、界面、文件操作、链路及静态全局时钟。只有平台适配器能查询 ContentResolver。禁止在生产查询失败时走 `MediaLibrary.walk`，禁止打开原图、预取缩略图或递归扫描共享存储。目录遍历只保留给现有 JVM 夹具。
- Go 只维护工具说明、原参数转发与回归测试。保留 `clients.go` 的 `files.read`、`lib/link/route.go` 的现有路由以及 `media.albums`、`media.items` 方法名。禁止引入新服务、数据库、网关会话表和中继协议版本。
- Mac 的调用方向为 `PhotosPage → PhotoLibraryModel → GalleryReadState / GalleryProtocol → GalleryTransport`。`Station` 在 `LibraryWorkspace.swift` 绑定本次 `WorkstationReadRoute` 并实现传输。纯状态与协议文件只依赖 Foundation 及明确列出的纯值文件，不引用 SwiftUI、AppKit、Vision 或 Station。模型仍是界面的唯一写入者。
- 保留 `docs/features.md` 规定的首次三组、首个相册先显示、后续按滚动读取、失败时保留内容和中文权限入口。列表只含元数据。缩略图仍单独读取，沿用并发上限 2 和设备、路径、修改时间、大小匹配规则。原图传输、OCR、相似清理、删除与回收站的业务流程均不改。`PhotoLibrary.swift:502–523` 的 stat、版本及回执校验继续生效。

### 1.4 核心取舍

基线的 `collectAlbums` 已逐行读 MediaStore 摘要。新核心在这一次遍历中多保留有效行的有序编号、时间、大小及相册归属，翻页只按该页编号补元数据。这样同一份索引既能支持旧 offset，又能支持带代际的新游标，避开两套过滤逻辑和逐页 `count(*)`。

代价是首次摘要增加排序和内存成本，首次等待仍随索引规模增长。保留轻量编号的方案必须通过第 5 节的冷启动与内存门槛。未过门槛时暂停放量，先保留旧入口。不要把一次索引查询描述为常数时间或已实现性能提升。

## 2. 强类型接口与契约

### 2.1 Android 核心

以下文件可用 Java 17 独立编译。接口只描述边界。`record` 的列表入参在实现边界用 `Collections.unmodifiableList(new ArrayList<>(source))` 作防御性复制并冻结，数组不对调用方暴露。`Raw` 中可缺失的列用装箱类型或可空字符串。`Fault` 只携带稳定错误码，用户提示由 `GalleryWire` 统一生成。

```java
package dev.phonestation;

import java.nio.file.Path;
import java.util.List;

interface GalleryContract {
    enum Version { V1, V2 }
    enum Mode { LEGACY_ONLY, OPT_IN, SHARED }
    enum Kind { PHOTO, VIDEO }
    enum Reason { FRESH, FILE_CHANGE, PERMISSION, HOME_CHANGE, EXPIRED, SOURCE_CHANGE, MODE_CHANGE }
    enum Code {
        UNSUPPORTED_GALLERY_VERSION, INVALID_REQUEST, INVALID_CURSOR, SNAPSHOT_EXPIRED,
        PERMISSION_DENIED, SOURCE_UNAVAILABLE, INDEX_LIMIT, RESULT_TOO_LARGE,
        BUSY, TIMEOUT, CANCELLED
    }
    final class Fault extends RuntimeException {
        final Code code;
        Fault(Code code) { super(code.name()); this.code = code; }
    }
    record Scope(Path home, String volume, String visibility) {}
    record Raw(Long id, Long modifiedSeconds, Long bytes, String data, String relative,
               String display, String bucketName, Integer mediaType, String mime,
               Long durationMs, boolean pending, boolean trashed) {}
    record Album(String id, String name, int count, long bytes, String path) {}
    record Entry(long id, String path, String name, Kind kind, long bytes,
                 long modifiedMs, String album, long durationMs) {}
    record Summary(String snapshot, List<Album> albums) {}
    record Items(String snapshot, String album, int start, int count,
                 List<Entry> items, String nextCursor) {}
    record Open(Version version, boolean fresh) {}
    sealed interface Position permits Offset, Cursor {}
    record Offset(int value, boolean fresh, boolean includeAlbums) implements Position {}
    record Cursor(String snapshot, String value) implements Position {}
    record Read(String album, int limit, Position position) {}
    record Key(long id, long modifiedSeconds, long bytes, int slot) {}
    interface Registration extends AutoCloseable {
        @Override void close();
    }
    interface Budget {
        long deadlineNanos();
        void check() throws Fault;
        void claimSuccess() throws Fault;
        Registration onCancel(Runnable action);
    }
    record Batch(Summary summary, Items candidates, int slot) {}
    interface Encoder<T, R> { R encode(T value) throws Fault; }
    interface Sink { void accept(Raw row) throws Fault; }
    interface Source {
        Scope scope(Path home) throws Fault;
        void scan(Scope scope, Budget budget, Sink sink) throws Fault;
        void read(Scope scope, List<Long> ids, Budget budget, Sink sink) throws Fault;
    }
    interface Index {
        List<Album> albums();
        int slot(String album) throws Fault;
        int count(int slot);
        Key key(int slot, int position);
    }
    interface Reader {
        <R> R open(Path home, Open request, Budget budget,
                   Encoder<Summary, R> encoder) throws Fault;
        <R> R read(Path home, Read request, Budget budget,
                   Encoder<Batch, R> encoder) throws Fault;
        void invalidate(Reason reason);
    }
}
```

`GalleryContract` 的 `Entry.id` 只在 Android 内部使用。`Items.start` 为本页第一行在有效集合中的零基位置，`count` 为该相册总条数。`nextCursor=null` 为末页。`Cursor.value=null` 只代表首个请求。`Offset` 和 `Cursor` 的类型决定版本，不能混用。`Batch` 携带同一代摘要引用、尚未缩短的候选页与相册槽位。仅 V1 的未知相册用槽位 −1 表示空页。`Encoder` 同步返回已通过预算的结果，生产中 R 为待交给 `toolOk` 的 `Json` 载荷。它不可重入读操作、发包或修改会话。编码抛错则不发布候选代。缩页后按最终行数从 `Batch` 重算游标，禁止复用候选页的末尾位置。`onCancel` 注册已过期时立即触发一次，`close` 幂等注销。

**有效行的唯一判定。** `scan` 与 `read` 都先调用 `GalleryIndex.normalize(scope, raw)`。它返回有效 `Entry` 或空值。摘要名额外取该相册首个非空 `bucketName`，缺失时用现有相册命名规则的等价纯函数，根目录为「手机存储」。源适配器和 Mac 均不得另造一套决定 Android 总数的过滤算法。

1. 只纳入主共享卷 `external_primary` 的图片和视频（`media_type` 为 1 或 3）。排除待写入、已移入回收站、没有正整数 `_id` 的行。数据源证明不了所需可见性时整次失败。缺失的大小或负值按 0 计，缺失或负时长不输出。有效时间按秒读取、毫秒返回。缺失时间内部按 −1 排在最后，对外返回 0。负时间或秒转毫秒溢出的行排除。总字节数加法溢出返回 `INDEX_LIMIT`，禁止回绕。
2. 首选 `DATA` 的绝对路径。缺失时只用 `home + RELATIVE_PATH + DISPLAY_NAME` 组合，文件名必须是单个非空路径段。相对目录可有一个尾斜杠。标准化前先核验原始字符串，包括绝对 `DATA` 去掉开头分隔符后的各段。拒绝 NUL、反斜杠、以斜杠开头的相对目录、空中间段、独立的 `.` 和 `..`。用标准化后的路径按路径段确认是 home 的严格子项，排除根下 `Android` 与 `.phonestation-trash` 整棵树。不得以字符串前缀代替路径判断。若两套目录同时出现且彼此冲突，排除该行。只读索引不触碰文件系统，原有单文件操作仍独立核验路径和版本。
3. 用实际父目录相对于 home 的路径作目录键。V2 聚合键为 `all`，真实相册键为 `dir/` 加目录键，根相册为 `dir/`，字面目录 all 为 `dir/all`。文件名从最终路径取末段。`media_type=3` 或 MIME 以 `video/` 开头时为 `video`，其余有效图片为 `photo`。时长仅对正值视频输出。空相册不进入摘要，`all` 在空库时也保留。
4. 按 `date_modified DESC, _id DESC` 读取并验证每个有效键严格递减，空时间在最后。查到重复编号或顺序相反时拒绝发布索引，返回 `SOURCE_UNAVAILABLE`。用临时原生 `long[]` 的排序副本检查非相邻重复编号。相册槽位以首次有效出现次序从 1 编号，0 留给 `all`。按槽位顺序输出摘要。对同秒的记录，Android 页顺序按编号，Mac 仅对已装入集合按 `PhotoGroups.newer` 的时间降序、路径升序展示。展示次序不参与翻页。
5. 一次流式扫描累积三个 `long` 数组（编号、原始秒数、大小）和一个 `int` 数组（槽位），按各相册计数做前缀和，再填一个 `int` 数组保存各槽位到全局行号的映射。`all` 直接使用全局行号。每条有效记录的最终原生数组占用 32 字节，另计目录字符串、数组头与临时空间。禁止保留整库的路径、`Raw` 对象、缩略图或序列化页面。摘要按有效行累计，`all.count` 和 `all.bytes` 分别等于全部真实相册之和。
6. 每页计算 `n=min(limit, max(0, count-start))`，只对这 n 个编号作一次参数绑定的 `_id IN (…)` 查询，仍带媒体类型和可见性条件。按请求编号重排返回行。缺行、重复行、多出编号、槽位变化、大小或时间变化、重新过滤不通过，均丢弃整页并失效该代，返回 `SNAPSHOT_EXPIRED`。禁止递补旧位置、返回空成功或执行全库计数。只在可选时长列确实不可用时允许原编号重查一次。
7. 这是一份固定成员和顺序的索引。翻页期间新增媒体要在新一代才能出现。没有收到变化通知且编号、目录、大小和秒级时间都相同的同目录改名，页可返回当前名称。不可用快照替代删除时的 `targetVersion` 校验。设备上持续变动的图库不能保证跨刷新逐条一致。

### 2.2 代际、读调度和容量

| 项目 | 建议初值与精确定义 |
|---|---|
| 作用范围 | 新核心在同一 Android 进程只保留一个当前代。键为规范化 home、卷、可见性范围以及本地失效计数。每次建代产生新的 32 位小写十六进制随机标识，进程重启不尝试恢复。 |
| 生命周期 | `READY` 发布时用单调时钟记录 `born`。`now-born >= 600 s` 或时钟倒退立即失效。读取、命中、重试、翻页均不修改 `born`。失效后不保留任何旧页缓存。 |
| 索引上限 | 最多 250,000 条有效行、4,096 个真实相册、总计 16 MiB 的原生数组及目录 UTF-8 内容预算。分块分配，扩容同时计入新旧数组及排序副本。超过任一项即在分配前中止，释放候选并返回 `INDEX_LIMIT`。真实进程堆另实测。 |
| 调度 | 一个 `media-page` 执行线程，最多 8 个等待任务，额外提交立即返回 `BUSY`。链路只投递并返回。同步入口可等剩余预算。用执行器包装器的 `ThreadLocal` 标记识别已有执行上下文，在 `finally` 清理。禁止按线程名判断，禁止嵌套 submit 后 get。 |
| 超时 | 从入队开始共享 45 秒 Android 预算，Mac 图库请求沿用 60 秒网络超时，从离开 `StationRPCQueue` 开始计算，另行记录等候时间。出队、遍历、重试、编码和发布前检查。平台调用用 `CancellationSignal` 配合可取消定时任务，结束时清理。数据源若忽略取消，禁止额外启动第二条扫描线程。晚到结果丢弃。 |
| 请求边界 | V2 页大小 1 到 200，默认 36。游标最多 64 个 ASCII 字节。Android 持有的 V2 相册键含 `dir/` 前缀最多 1,024 个 UTF-8 字节，超限返回 `INDEX_LIMIT`，不截相册名。实际请求还要满足已有链路输入限制。 |

状态按 `EMPTY → BUILDING(epoch) → READY(epoch, snapshot)` 转移。`invalidate` 在短临界区内递增 epoch、摘除当前代、标记在途读取取消。平台调用、等待、编码和发包全部在锁外。失败的构建回到 `EMPTY`，仅当 epoch 仍匹配时才允许改状态。快照失效优先于同请求的取消错误，权限撤销优先于快照失效。

- 首次摘要或共享核心下的 V1 首次读取可建代。已有同范围、未过期索引时直接复用。并发相同范围的普通读取在队列中顺序复查，最多建一次。V2 页始终只读指定代，绝不隐式建代。
- `fresh=true` 在校验参数与授权后、开始读取前使两条路径的缓存失效一次。排队中的刷新按出队顺序生效。`MediaScan.changed` 对非空变更在提交媒体扫描时失效一次，异步扫描完成后再次失效，允许该批合并通知。保留 `MediaLibrary.delete` 成功后的失效。外部相机新增在手动刷新或下次建代时出现，不承诺实时订阅。
- `Source.scope` 每次读前及发布前重验权限与范围。沿用当前 `canRead` 对系统存储访问、图片和视频读取权限的判定。若范围收窄、丢权或发生 `SecurityException`，立即作废旧代，返回 `PERMISSION_DENIED`，不把旧结果作为成功返回。可见性变化但仍可读时更换代。平台端口使用 application context，同一进程重复 `install` 不得清空健康代。
- 仅在建代时全量读取最小投影。API 29 和较新设备分别构造其支持的排除条件，使用项目 SDK 验证列可用性。确认缺少可选 `DURATION` 时按 Task 06 重试一次。禁止捕获任意 `IllegalArgumentException` 后去掉全部待写入及回收站条件。无法保证过滤时报告 `SOURCE_UNAVAILABLE`。游标一律 try-with-resources 关闭。


### 2.3 两个工具的双版本契约

外层保持 MCP `tools/call`。下表描述 `arguments` 和第一个 `content[type=text].text` 反序列化后的对象。网关、Android 对外名称分别保持 `media_albums`、`media_items`，链路仍为 `media.albums`、`media.items`，Android 内部仍为 `station_media_albums`、`station_media_items`。已退休的 `station_` 外部别名不得重新开放。

| 调用 | 入参和缺省值 | 成功载荷的必填字段 |
|---|---|---|
| V1 摘要 | 省略 `galleryVersion` 或传整数 1。`fresh=false` | `albums: Album[]`，`truncated: Bool`。不增加版本和快照字段。 |
| V1 页 | `album="all"`，`offset=0`，`limit=200`，`includeAlbums=false`，`fresh=false`。可不先取摘要。 | `album: String`，`items: Entry[]`，`count: Int`，`offset: Int`，`hasMore: Bool`，`truncated: Bool`。仅 `includeAlbums=true` 时附同代 `albums`。 |
| V2 摘要 | `galleryVersion=2`，可选 `fresh=false` | `galleryVersion: 2`，`snapshot: String`，`albums: Album[]`，`truncated: false`。 |
| V2 页 | `galleryVersion=2`、`snapshot` 必传。`album="all"`，`limit=36`。首请求省略 `cursor`，后续回传上一页的 `nextCursor`。 | `galleryVersion: 2`，`snapshot`，`album`，`start: Int`，`count: Int`，`items: Entry[]`，`hasMore: Bool`，`nextCursor: String 或 null`，`truncated: false`。 |

- 入参中的版本、分页数值必须是十进制 JSON 整数，拒绝布尔、字符串、小数、指数及溢出。`offset` 取 0 到 2,147,483,647，`limit` 取 1 到 200。已知字段类型错误返回 `INVALID_REQUEST`，未支持的整数版本返回 `UNSUPPORTED_GALLERY_VERSION`。V1 保留现有可选字段的空值兼容和无关扩展字段处理。V1 带 `snapshot` 或 `cursor` 时拒绝。V2 只接收表列字段，拒绝显式 null、空字符串和混合版本字段，页上即使 `fresh=false`、`includeAlbums=false` 或 `offset=0` 也拒绝。先校验，后失效缓存。
- `Album` 有 `id: String`、`name: String`、`count: Int`、`bytes: Int64`，非根真实目录附 `path: String`。聚合和根目录省略路径。`Entry` 有 `path: String`、`name: String`、`kind: "photo" 或 "video"`、`bytes: Int64`、`modified: Int64`、`album: String`。可选 `duration: Int64`。两个时间字段均为毫秒，字节、时间和数量均非负。行的 `album` 是所属真实相册，即使请求的是 `all`。不得出现 `thumbnail`、图像字节或内部编号。
- 新核心 V1 适配器把 `null`、空串与 `all` 作为全部，统一返回 `all`。普通目录沿用原相对路径。为解决旧协议的根目录和同名目录冲突，**仅在共享核心的 V1 摘要与页**中保留两个虚拟 ID，`.` 代表 `dir/`，`./all` 代表 `dir/all`。这两者只在相册 ID 对照表内精确匹配，禁止传入路径解析器或旧核心的路径过滤器。其他名称按目录段匹配，不能把普通 `dir/Camera` 二次去前缀。未知但合法的 V1 相册回空页，`count=0`。V1 越尾时回显原 offset，空行且 `hasMore=false`。旧手机或旧核心不具备这些别名，不向其合成发送。
- V2 只接受本代摘要中的 ID。`snapshot` 正则为 `^[0-9a-f]{32}$`。游标为 `<snapshot>.<slot>.<next>`，槽位允许 0，位置为正数，均为无前导零的 ASCII 十进制数字。按实际字节长和整数范围校验后，先检查请求代是否有效，再核对游标代、相册槽位与 `0 < next < count`。首个请求的起点为 0。合法但已淘汰的请求代返回 `SNAPSHOT_EXPIRED`。游标格式错、跨相册、与请求代不符或越界返回 `INVALID_CURSOR`。快照格式错、缺必填字段或未知相册返回 `INVALID_REQUEST`。游标可重复使用，不承担授权或防篡改功能。
- 新核心以实际发出的完整行数 `k` 推进。`hasMore = start + k < count`，续页游标的 next 为 `start + k`，末页显式输出 `nextCursor=null`。非末页必须至少一行。无损缩页时 `truncated=false`。V1 同理按 `offset+k` 计算，使用 64 位中间值。旧核心已有的 `truncated=true` 仍向用户提示只读到部分内容。

**贯通样例**　数组仅作对照，线上每次发送一个对象。以下合成数据在同一秒内先后返回两行，客户端原样回传游标。

```json
[
  {
    "tool": "media_albums",
    "arguments": {"galleryVersion": 2, "fresh": true},
    "payload": {
      "galleryVersion": 2, "snapshot": "0123456789abcdef0123456789abcdef", "truncated": false,
      "albums": [
        {"id": "all", "name": "全部", "count": 2, "bytes": 3096},
        {"id": "dir/DCIM/Camera", "name": "相机", "count": 2, "bytes": 3096, "path": "/storage/emulated/0/DCIM/Camera"}
      ]
    }
  },
  {
    "tool": "media_items",
    "arguments": {"galleryVersion": 2, "snapshot": "0123456789abcdef0123456789abcdef", "album": "dir/DCIM/Camera", "limit": 1},
    "payload": {
      "galleryVersion": 2, "snapshot": "0123456789abcdef0123456789abcdef",
      "album": "dir/DCIM/Camera", "start": 0, "count": 2, "hasMore": true, "truncated": false,
      "items": [{"path": "/storage/emulated/0/DCIM/Camera/b.mp4", "name": "b.mp4", "kind": "video", "bytes": 2048, "modified": 1700000000000, "album": "dir/DCIM/Camera", "duration": 7500}],
      "nextCursor": "0123456789abcdef0123456789abcdef.1.1"
    }
  },
  {
    "tool": "media_items",
    "arguments": {"galleryVersion": 2, "snapshot": "0123456789abcdef0123456789abcdef", "album": "dir/DCIM/Camera", "cursor": "0123456789abcdef0123456789abcdef.1.1", "limit": 1},
    "payload": {
      "galleryVersion": 2, "snapshot": "0123456789abcdef0123456789abcdef",
      "album": "dir/DCIM/Camera", "start": 1, "count": 2, "hasMore": false, "truncated": false,
      "items": [{"path": "/storage/emulated/0/DCIM/Camera/a.jpg", "name": "a.jpg", "kind": "photo", "bytes": 1048, "modified": 1700000000000, "album": "dir/DCIM/Camera"}],
      "nextCursor": null
    }
  },
  {
    "tool": "media_items",
    "arguments": {"album": "DCIM/Camera", "offset": 1, "limit": 36, "includeAlbums": false},
    "payload": {
      "album": "DCIM/Camera", "offset": 1, "count": 2, "hasMore": false, "truncated": false,
      "items": [{"path": "/storage/emulated/0/DCIM/Camera/a.jpg", "name": "a.jpg", "kind": "photo", "bytes": 1048, "modified": 1700000000000, "album": "DCIM/Camera"}]
    }
  }
]
```

### 2.4 消息大小与错误

`McpProtocol` 为两个图库工具提供与实际发送相同的编码函数。先生成最终版本的 JSON，再执行 `toolOk(payload).emit()` 或对应错误编码，取 UTF-8 长度 `B`。`LocalLink.Msg.outcome` 在 32 位操作号、`result` 和 `complete` 的条件下生成的完整消息大小为 `88 + 4 × ceil(B / 3)`。用 64 位运算比较 `LinkFlow.MAX_MESSAGE = 1,048,576`，当前最大 `B = 786,366` 字节。该上限针对链路消息。网关外层 JSON-RPC 的 id 与 HTTP 头均不计入。若链路格式改变，以真实序列化测试为准。

1. 先编码请求的全部候选行，超限后在 `[1,n-1]` 内二分最大可发前缀。每次重算 `hasMore`、游标和可选摘要，最终再量一次。末页多一行可能因为去掉游标而更短，所以必须先试全部。无需再次查询平台。摘要、合法空页、必带摘要或最小一行仍超限，返回 `RESULT_TOO_LARGE`。禁止悄悄丢摘要或退到另一版本。旧核心在隔离期如果先被原 `bound` 拒绝，映射为同一错误，允许整页拒绝。
2. 只有平台查询和编码成功、作用范围与 epoch 仍有效且预算未耗尽时才能提交。摘要过大不得使一个此前未发布的候选代可见。可在会话内部暂存候选，由同一线程的编码闭包成功后再发布。最后一次核验与发布同处一个短临界区。核验通过后调用 `budget.claimSuccess()`，以原子操作让未决请求转为成功。已到期或已取消则抛对应的 `Fault` 并丢弃候选。成功后只执行不会抛错的引用赋值，禁止再调用外部代码。随后由外层负责封装发送，接收端按请求身份隔离晚到结果。
3. 对可识别的图库业务失败，链路状态用 `complete`，MCP 信封用 `isError=true`，第一条文本是含 `error`、`code` 的 JSON。HTTP 工具调用保留相同信封。`failed`、未知结果、连接断开及 JSON-RPC 层失败仍按原通道处理。`G/catalog.go:534–607` 对非 complete 仅取文案，不能依靠这条路径传递版本信号。实际发送失败时结束该连接的本次工作，不对相同 op 再写一次结果。
4. 错误文案来自固定映射，未知错误统一为「读取照片和视频没有完成。」。保留旧 `error` 字段和纯文本兼容。禁止透出平台异常、目录、令牌、相册名或游标。以下为已经包装的工具错误。

```json
{"content":[{"type":"text","text":"{\"error\":\"图库已变化，请重新读取。\",\"code\":\"SNAPSHOT_EXPIRED\"}"}],"isError":true}
```

| 稳定码 | 中文提示 | 当前动作 |
|---|---|---|
| `UNSUPPORTED_GALLERY_VERSION` | 当前手机暂不支持这个图库版本。 | 仅在摘要协商期允许一次 V1 请求。已进入分页时结束本轮，下次从摘要开始。 |
| `INVALID_REQUEST` | 图库请求无效，请刷新后再试。 | 停止本轮，记录无敏感信息的契约错误。 |
| `INVALID_CURSOR` | 读取位置无效，请重新读取。 | 废弃进度，等待显式刷新。 |
| `SNAPSHOT_EXPIRED` | 图库已变化，请重新读取。 | 本轮最多自动重取一次普通摘要，第二次等待用户显式刷新。 |
| `PERMISSION_DENIED` | 没有读取照片和视频的权限。 | 停止请求、清除可继续读取的位置，显示「查看连接与权限」，不自动重试。 |
| `SOURCE_UNAVAILABLE` | 系统图库暂时读不出来。 | 保留可见内容和失败位置，提供重试。 |
| `INDEX_LIMIT` | 图库超过当前读取容量。 | 停止扫描，不降级到遍历，不把不完整索引冒充全部。 |
| `RESULT_TOO_LARGE` | 这一页太大，读不出来。 | 停止同参重试，保留上次结果。外部 V1 调用方可主动减小 limit 或去掉可选摘要。 |
| `BUSY` | 图库正在忙，请稍后再试。 | 保留原位置，等待重试。 |
| `TIMEOUT` | 读取超时，可以再试。 | 按 `PhotoRead` 的有无内容分支提示，保留原位置。 |
| `CANCELLED` | 这次已经取消。 | 结束匹配请求。主动离页、换机、刷新引起的取消不显示错误。 |

### 2.5 Mac 强类型边界

第一段为 `M/GalleryProtocol.swift`。线上可空值用于接收两个版本的差异。先按原始键集合校验缺键与显式 null，再解码并构造受约束的值。不得用 `decodeIfPresent` 把畸形 V2 当成旧响应。

```swift
import Foundation

enum GalleryPreference: Equatable { case legacy, preferV2 }
enum GalleryVersion: Equatable { case v1, v2(snapshot: String) }
enum GalleryKind: String, Decodable, Equatable { case photo, video }
enum GalleryCode: String, Decodable, Equatable {
    case unsupported = "UNSUPPORTED_GALLERY_VERSION"
    case invalidRequest = "INVALID_REQUEST"
    case invalidCursor = "INVALID_CURSOR"
    case expired = "SNAPSHOT_EXPIRED"
    case permission = "PERMISSION_DENIED"
    case source = "SOURCE_UNAVAILABLE"
    case limit = "INDEX_LIMIT"
    case oversized = "RESULT_TOO_LARGE"
    case busy = "BUSY"
    case timeout = "TIMEOUT"
    case cancelled = "CANCELLED"
}
enum GalleryFailure: Error, Equatable {
    case remote(GalleryCode)
    case transport(String)
    case malformed
    case routeChanged
}
struct GalleryAlbum: Decodable, Equatable {
    let id: String
    let name: String
    let count: Int
    let bytes: Int64
    let path: String?
}
struct GalleryEntry: Decodable, Equatable {
    let path: String
    let name: String
    let kind: GalleryKind
    let bytes: Int64
    let modified: Int64
    let album: String
    let duration: Int64?
}
struct GalleryWireSummary: Decodable, Equatable {
    let galleryVersion: Int?
    let snapshot: String?
    let albums: [GalleryAlbum]
    let truncated: Bool
}
struct GalleryWirePage: Decodable, Equatable {
    let galleryVersion: Int?
    let snapshot: String?
    let album: String
    let start: Int?
    let offset: Int?
    let count: Int
    let items: [GalleryEntry]
    let hasMore: Bool
    let nextCursor: String?
    let truncated: Bool
}
enum GalleryPosition: Equatable {
    case offset(Int)
    case cursor(snapshot: String, value: String?, expectedStart: Int)
}
struct GalleryPageRequest: Equatable {
    let album: String
    let position: GalleryPosition
    let limit: Int
}
enum GalleryRequest: Equatable {
    case albums(GalleryPreference, fresh: Bool)
    case items(GalleryPageRequest)
}
struct GallerySummary: Equatable {
    let version: GalleryVersion
    let albums: [GalleryAlbum]
    let partial: Bool
}
struct GalleryPage: Equatable {
    let request: GalleryPageRequest
    let rows: [GalleryEntry]
    let next: GalleryPosition?
    let partial: Bool
}
enum GalleryReply: Equatable {
    case albums(GallerySummary)
    case items(GalleryPage)
}
@MainActor protocol GalleryTransport {
    func send(_ request: GalleryRequest, timeout: TimeInterval) async throws -> Data
}
protocol GalleryDecoding {
    func summary(_ data: Data, preference: GalleryPreference) throws -> GallerySummary
    func page(_ data: Data, request: GalleryPageRequest, album: GalleryAlbum) throws -> GalleryPage
}
```

第二段为 `M/GalleryReadState.swift`。`revision` 是一次逻辑加载的本地标识，`route` 是本轮完整路由的随机代号，`serial` 是单次物理请求的标识。它们均由模型注入，可用固定 UUID 测试。纯状态不保存 endpoint、token 或 Station。读取计划由 `PhotoGroups.plan` 转为下列有序值，整页成功才让模型应用 `commit`。

```swift
import Foundation

struct GalleryPlan: Equatable {
    let group: String
    let title: String
    let albums: [GalleryAlbum]
}
struct GalleryTicket: Equatable {
    let revision: UUID
    let route: UUID
    let serial: UUID
    let request: GalleryRequest
}
enum GalleryPhase: Equatable {
    case idle, opening, initial, ready, paging, stale, blocked
}
struct GalleryProgress: Equatable {
    let group: String
    let album: GalleryAlbum
    var next: GalleryPosition?
    var firstPageAccepted: Bool
    var acceptedCursors: Set<String>
}
enum GalleryDemand: Equatable {
    case first(String)
    case more(group: String, album: String)
}
struct GalleryReadState: Equatable {
    var revision: UUID
    var route: UUID
    var phase: GalleryPhase
    var version: GalleryVersion?
    var plans: [GalleryPlan]
    var aggregateLegacy: Bool
    var progress: [String: GalleryProgress]
    var pending: [GalleryDemand]
    var later: [GalleryPlan]
    var active: GalleryTicket?
    var interrupted: GalleryRequest?
    var failed: GalleryRequest?
    var failure: GalleryFailure?
    var usedLegacyFallback: Bool
    var usedReopen: Bool
    var hasCommittedContent: Bool
    var partial: Bool
    var scrolled: Bool
}
enum GalleryEvent: Equatable {
    case begin(revision: UUID, route: UUID, fresh: Bool, preference: GalleryPreference)
    case summary(GalleryTicket, GallerySummary, [GalleryPlan], aggregateLegacy: Bool)
    case page(GalleryTicket, GalleryPage)
    case failed(GalleryTicket, GalleryFailure)
    case scroll
    case loadNextGroup
    case loadMore(String)
    case retry
    case resume
    case expire
    case cancel
}
enum GalleryEffect: Equatable {
    case cancelActive
    case send(GalleryTicket)
    case commit(group: String, page: GalleryPage, replaceOld: Bool)
    case showEmpty
    case report(GalleryFailure)
}
protocol GalleryReducing {
    mutating func apply(_ event: GalleryEvent, newID: () -> UUID) -> [GalleryEffect]
}
```

实现时令 `GalleryReadState` 通过扩展遵守 `GalleryReducing`，在 `GalleryProtocol.swift` 定义无状态的 `struct GalleryProtocol: GalleryDecoding`。`plans` 按本轮分组顺序保存完整标题及成员，`later` 只保留未排队的后缀。`summary` 的 `aggregateLegacy` 标记只在下述 V1 合并读取时为真。没有效果返回 `[]`。新状态和所有同步展示效果在一次主线程操作内完成，所有 `send` 均在提交后开始。禁止在 await 之后用之前拷贝的整个旧模型覆盖当前状态。

### 2.6 Mac 解码、分组和恢复规则

**协商。** 每个新加载周期先固定 owner 和完整路由。`legacy` 发送无版本摘要。`preferV2` 发 `galleryVersion=2` 的摘要。只有两种情况允许本轮使用 V1。

1. 返回不含版本、快照或其他 V2 专属键的完整旧版摘要，直接使用，避免重复刷新。基线旧手机忽略新增参数时属于此情形。
2. 摘要明确返回 `UNSUPPORTED_GALLERY_VERSION`，且本轮尚未降级时，以原 `fresh` 值重发一次无版本摘要。新端在拒绝版本前没有清缓存。任何再次拒绝、损坏载荷、未知版本、超时、权限错误、无稳定码的 RPC 错误都不得触发降级。

V2 摘要须含唯一的首项 `all` 和格式正确的快照。各真实相册 ID 唯一、数量为正，真实相册的计数和字节数以带溢出检查的加法汇总，必须与 `all` 一致。V1 摘要保留旧 `truncated` 语义，不对旧计数强作同代保证。旧端根相册 ID 为空时，单独调用它会退成全部。遇此歧义时只在本轮 V1 使用单个 `all` 读取计划，由 `PhotoGroups.sections` 按返回行的真实目录和已知名称分组，首轮只读一页，滚动续读，标记兼容模式。不得再并行读其他相册造成重复。此时 `plans` 只有内部组 `__legacy_all__`，成员为聚合相册，`commit` 先把整页合入本轮按路径索引的已读集合，再用 `PhotoGroups.sections` 重建可见组。组名从本轮摘要映射取，找不到时按父目录末段或「手机存储」显示。所有可见组只共用一个续读位置，界面仅在列表末尾放一个续读入口。

**逐页校验。** 用原请求核对版本、回显相册、起点、数量上限和行归属。V2 还需同代、总数与摘要相符、实际进度不越尾、`hasMore` 与剩余数量一致，且续页有非空、未重复的合法游标，末页键存在且值为 null。Mac 将游标视为不透明值，只检查长度、ASCII 和前进性，不根据展示位置合成游标。解码器核对 `start == expectedStart` 和本次请求的游标。状态机为本代每个相册维护初始为空的 `acceptedCursors`。提交前若新后继已经在集合中，整页以 `malformed` 拒绝。仅在成功提交时插入非空后继。重试发送原请求不会改集合，换代清空。V1 按原始返回行数推进 offset，允许不准确的旧总数。V1 已知 `hasMore=false` 但进度小于摘要预期时提示部分结果，避免无限请求。两个版本均拒绝 `hasMore=true` 且行数为零的页。

每行须通过 `FileShare.browseAllowed`，路径和标准化结果相同、严格位于手机根下、末段等于 name，数值与类型合规。V2 还要核对父目录与行相册。相同路径在同一代重复出现视作数据异常，禁止在静默去重后推进 V2。V1 延续兼容的路径去重并标记 partial。异常行不进入模型、缩略图缓存、预览、OCR 或删除流程。V2 验证失败整页拒绝，V1 缺必要字段同样拒绝，只有行相册字段可在 V1 明确的非聚合请求中先从请求补齐，再解码为 `GalleryEntry`。V1 聚合行的空串相册代表根目录。新模型先构造完整页的 `PhotoTile`，再同步提交进度和展示。

| 事件 | 状态转换与可观察结果 |
|---|---|
| 首次打开、刷新 | 取消旧任务，生成 revision，置 `opening`，重置两个限次标志并请求摘要。`hasCommittedContent` 只表示新一轮已提交非空页，开始时设为 false。每次换代清除上一轮的计划、进度、排队、失败和中断请求。旧图是否可见由模型另行判断。保留同设备旧画面直到当前代首个有效页或明确空摘要。刷新请求才带 `fresh=true`，文件变化后的重开同刷新。 |
| 摘要成功 | 绑定本轮版本，将前 3 组中每个相册的首请求按组和相册原顺序压入 pending，余组进入 later。每个真实相册各有一份 progress，初始 offset 为 0 或游标为 nil。空且完整的摘要才清旧图、发 `showEmpty` 并转 `ready`。截断或矛盾的空摘要保留旧图，置 `blocked`，提示重新读取且不排入页请求。 |
| 当前页成功 | 核对 active 的三个标识、原请求和当前路由。只移除已成功的队首，更新对应进度，按原计划位置归组。首个非空页以 `replaceOld=true` 立即替换旧代数据，设 `hasCommittedContent=true`，再发下一相册。后续页用 `replaceOld=false`。首批排空即 `ready`，此时可仍有 later 和续页。新代绝不混入旧代的组或指针。 |
| 真实滚动 | `scroll` 只开启本次访问的滚动门槛。`loadNextGroup` 一次移入一个后续组的首请求。`loadMore(group)` 只为该组未结束的相册各排一页。忙碌或有失败待处理时忽略重复触发，顺序执行，最多一个图库列表 RPC 在途。离开后重置滚动标志。 |
| 首批、合并组中途、后续组或翻页失败 | 保留失败请求原参数和未执行队列，当前相册不前进，已成功相册不重读。清 active，转 `blocked`。有图时显示行内提示与重试，无图时使用 `LibraryReadError`。可恢复错误在点击重试或重进页面时只重发失败请求一次，重新分配 serial。无自动轮询。 |
| 过期或刷新竞争 | 第一次 `SNAPSHOT_EXPIRED` 换 revision，从普通摘要重开，保留 `usedReopen=true` 和原降级预算。放弃旧进度，从首批重读，不试图跳过新代前几页。第二次阻塞至显式刷新。`INVALID_CURSOR` 与页版本突变不自动重开。 |
| 文件变化、换路由、取消 | `expire` 立即取消活动票据、置 `stale`，下次确保加载时刷新。相同 endpoint 与设备但令牌或通道切换只作废在途请求，保留画面，下一读重新协商。owner 不同用 `LibraryCache.photos(for:)` 的新模型，绝不展示旧机内容。任务取消后晚到的成功、失败和清理回调一律无效果。 |

`ensure` 只有在同一 owner、当前路由有效、首批已经交付且无 stale、无待补失败时才可复用已加载页面。重新进页的重试由一次明确的进入事件触发，不能由 SwiftUI 的重复绘制触发。因权限或参数阻塞时按 2.4 的动作优先处理。点击「重新读取」与「重试本页」分开，前者开新代，后者保留位置。切换设备、目录变更后已排队的缩略图也要核对现有模型 epoch。磁盘命中始终复核设备、路径、修改时间和大小。

## 3. 兼容与迁移策略

### 3.1 分批启用

**确认范围。** 已确认的是重写图库核心并分段迁移。这里建议本轮全程保留旧协议和旧引擎的切回入口。旧端最低版本、性能指标和灰度规模尚无线上数据，本规范以当前基线作为旧端样本。更早的历史版本若没有实测或合约夹具，列为未验证。

Android 的 `GalleryWire` 持有进程级不可变 `Mode`，Mac 由图库模型初始化参数注入 `GalleryPreference`。生产默认值集中在各自一处，测试按实例指定。按构建批次切换，不新增远端配置、用户开关或持久化字段。回切使用前一批已验证构建，保留应用数据。运行期仅测试允许换挡，切换时作废 epoch、旧缓存与在途请求。公网服务和中继无变更。

| 阶段 | Android | Mac | 验证范围与进入下一阶段的条件 |
|---|---|---|---|
| S0 锁定基线 | 保持旧读法 | 保持 V1 | 固化旧版工具、路径、错误和请求序列。先在独立夹具中复现 R1–R4，记录预期差异。 |
| S1 接好新核心 | `LEGACY_ONLY`。V1 走旧读法，明确拒绝 V2 | `legacy` | 先在测试内开启新核心。索引、单页、失效、限流、真实消息计量和所有 V1 断言通过。可独立更新网关工具说明。 |
| S2 验证新协议 | `OPT_IN`。明确请求 V2 才进新核心，V1 沿用旧读法 | 只给验证批次注入 `preferV2` | 对同一合成库跑两种客户端和两种网关。新端通过一致性、恢复和性能门槛，旧端未增加故障。真实设备检查另按授权执行。 |
| S3 共享读核心 | `SHARED`。两版都走新索引，V1 用 offset 适配器 | 验证过的批次逐步默认 `preferV2` | 验证存量 V1 调用、显式刷新、根目录、同名目录、缩页和旧客户端滚动。所有可回滚构建和第 5 节记录齐全才扩大范围。 |
| S4 保持兼容 | 保留三档及 V1 对外契约 | 保留强制 V1 的构建能力 | 本轮到此结束。旧实现删除另作决定。没有客户端版本覆盖数据时，不推断旧接口已无人使用。 |

禁止因单次异常暗中从新核心切回旧引擎。旧核心隔离期间仍可能出现基线的提前结束和缓存问题。共用的权限复核、失效、调度和消息上限在所有模式下生效。旧核心只允许在缺省 V1 或选定的回滚档使用。

### 3.2 组合验证矩阵

“旧网关”指已检查的基线 `G/catalog.go`，其 `rewriteAICall` 转发这两个工具的参数。验证时保留其旧目录快照，模拟调用必须经过真实 `answerAI` 和 `completeCall`。网关可能本地回答 `tools/list`，它的声明不能替代手机的版本确认。

| Mac / 其他调用端 | 网关 | Android | 期望结果 |
|---|---|---|---|
| 旧 V1 | 旧 | 旧 | 旧版基准。 |
| 旧 V1 | 新 | 旧 | 名称、参数和响应与基准一致。 |
| 旧 V1 | 旧 | 新 | 所有模式返回 V1。仅 SHARED 使用新读法。 |
| 旧 V1 | 新 | 新 | 同上一行，额外验证工具描述不强制新字段。 |
| 新 Mac | 旧 | 旧 | 旧手机忽略新字段，接受一次合法旧摘要后用 V1。 |
| 新 Mac | 新 | 旧 | 即使目录列出 V2，仍按旧摘要使用 V1。 |
| 新 Mac | 旧 | 新 | 参数透传时 OPT_IN、SHARED 使用 V2。LEGACY_ONLY 明确拒绝后仅降级一次。 |
| 新 Mac | 新 | 新 | 与上一行一致，额外验证结构化错误穿透和 V1 强制回切。 |

额外故障注入覆盖三种组合。网关在摘要时剥掉版本字段且手机给出完整 V1，则按 V1 继续。若在 V2 分页时丢字段、热换设备或手机重启，丢弃该响应，禁止拼接 V1 页面。无法识别的网关错误按连接失败提示，不能用字符串匹配猜版本。旧协议缺少代号，多次 offset 请求跨过刷新、过期或模式切换时无法承诺全局一致。切换批次时新客户端主动从摘要重开，外部旧调用方需重新从 offset 0 开始。

### 3.3 数据与回滚

这里只有读取。新索引仅在 Android 进程内，Mac 的版本和读取位置只在当前模型内，不新建表、不改图库文件或删除回执、不做持久化双写。对照测试从同一份不可变的原始行夹具各跑一次，不在真实设备后台重扫。现有缩略图目录和键格式保持不动。失效仅移除内存中的关联和进度。

| 触发条件 | 立即行动 | 恢复证据 |
|---|---|---|
| 任一越界行、丢权后仍返回数据、串设备、错误删除目标或泄露敏感信息 | 停止该批读取与放量，保留不含路径的失败记录。确认旧构建也满足安全条件后才能回滚，否则保持停用。 | 对应负例全过，旧请求晚到不再提交，文件版本校验和回收站语义未变。 |
| V2 页面漏项、重项、游标停滞、超大消息、同一请求多次终结、文件操作被图库长期占锁 | 停止放量。S3 的 V1 适配问题先回 `OPT_IN`。仅 V2 索引有问题时 Android 回 `LEGACY_ONLY`，Mac 回 `legacy`。若故障位于各档共用的调度、计量或链路，则回退到引入故障前的已验证构建。 | 固定夹具复现、修复后同代全量比对通过，混合版本回归通过。 |
| 仅新 Mac 错误切代、缺组或重试循环 | 停止新 Mac 批次。若问题出在协议选择，回 `legacy`。若在共用状态机，切回前一已验证 Mac 构建。 | 先验同端点路由变化和多相册失败，再验两个版本的首屏及滚动。 |
| 超出第 5 节的性能门槛、出现进程内存不足，或目标资料库超过选定容量 | 不扩批。Android 先恢复上一可用档位，标记准确受限规模和故障码，复核预算后重测。 | 使用相同规模和条件重复采样，记录峰值与分位值。不得用扩大超时掩盖数据缺口。 |

回切时按「暂停发起新读 → 取消旧任务并废弃位置 → 切换受影响端 → 从摘要读首屏和第二页 → 核对故障场景」执行。每次记录构建标识、模式、样本规模、统计值、触发原因及恢复结论。物理安装、切流或部署由有权限的执行者另行操作，不能把这份规范当成发布授权。


## 4. 原子化执行任务单

文件路径按 1.2 的目录缩写展开。下面的「验收」供实施时执行，工作目录均为仓库根目录。每个任务同时交付实现及对应测试，命令须退出 0，且断言必须真正运行。后续任务复用既有夹具。所有网络响应、媒体行、时钟、设备与路径均由测试提供。某个前置条件不满足时，记录失败位置和复现输入，停在上一个通过的阶段，禁止跳过失败断言或静默放宽预算。

**注册规则。** `lib/check.py` 自动发现 `J/*Test.java`，每个新增测试使用 `package dev.phonestation` 和可执行的 `main`。`lib/android/build.sh` 的纯 Java 源码清单、测试清单和 `java -cp` 运行段分别追加相应文件与主类。平台类只参加带 Android SDK 的完整编译。`lib/check.py` 的 `MAC_TESTS` 必须登记每个新建的纯 Swift 测试，`ConnectionStatusTest.swift` 继续走现有全应用单独编译入口。测试不得引用生产账号或用户图库。

### Task 01 固化旧版响应与故障输入

**前置**　无。  
**文件**　[NEW] 无　[MODIFY] `J/MediaLibraryTest.java`、`J/McpProtocolTest.java`、`G/catalog_test.go`、`M/ConnectionStatusTest.swift`　[DELETE] 无。

1. 按 2.3 样例和 5.2 的数据，在各端测试内嵌稳定的合成输入。固定路径、时间、字节数和返回顺序。保留一份基线旧摘要、旧页面、纯文本错误、带 `error` 的错误以及网关旧目录的字段集。比较解析后的字段、数组次序与类型，另对最终信封比较字节数。
2. 在旧实现可直接调用的入口记录默认值、`fresh`、`includeAlbums`、越尾、禁用目录遍历与无图库源的行为。用独立对照函数展示「先取 37 行再过滤」与「过滤后取 37 行」的差异。构造旧页续期、第二组失败、裸页可发但包装超限的输入，注明哪些是算法对照，哪些走了真实实现。
3. 旧行为若与基线不同，先核对提交与测试替身，记录差别。将已知故障放在隔离的旧版对照中，禁止把漏项或吞错写成新核心必须通过的期望。

**验收**　`./scripts/check.sh --scope java,go,mac`。旧版无新增必填字段，旧摘要和页不会被判成 V2。对照能显示 73 条有效记录被旧算法误判为只剩首批 36 条。无源场景不能产生假空库。

### Task 02 建立有效行索引和目录映射

**前置**　Task 01。  
**文件**　[NEW] `A/GalleryContract.java`、`A/GalleryIndex.java`、`J/GalleryIndexTest.java`　[MODIFY] `lib/android/build.sh`　[DELETE] 无。

1. 按 2.1 建立类型和端口。实现包内 `GalleryIndex.Builder` 作为 `Sink`，入口为 `Builder(Scope scope)`、`accept(Raw row)` 和只可成功调用一次的 `Index finish()`。建造阶段使用固定大小分块，先检查数组长度、行数和累计字节数是否溢出，再申请内存。完成后不复制整套行数组，按槽位前缀和建立位置映射并释放临时编号副本。
2. 用同一个 `normalize` 处理扫描和补读，按 2.1 过滤路径及媒体类型。比较相对目录时去掉允许的单个尾斜杠，不裁剪合法文件名中的空格。`slot` 只查不可变 ID 表，未命中抛 `INVALID_REQUEST`。V1 未知相册的空结果在适配层单独处理。外部不存在任意路径打开能力。
3. 单条无效行跳过。发现变序、重复编号、源数据缺少必需列时整代失败。超过条数、槽位、键长、内存或求和上限时抛 `INDEX_LIMIT`，不得以截断成功返回。将容量限制作为可注入测试常量，保持发布默认值集中定义。

**验收**　`./scripts/check.sh --scope java`。断言全局和分组位置一一对应，空库只有零计数的 `all`，根、字面 all、嵌套同名目录各自独立。覆盖 5.2 的 F01、F02、F03 和 F11。纯 Java 测试不得编译或初始化 Android 类。

### Task 03 实现会话、快照和整页复核

**前置**　Task 02。  
**文件**　[NEW] `A/GallerySession.java`、`J/GallerySessionTest.java`　[MODIFY] `lib/android/build.sh`　[DELETE] 无。

1. 实现 `Reader`，构造器接收 `Source`、`LongSupplier` 单调纳秒时钟以及 `Supplier<String>` 代号工厂。生产中由安全随机源生成 16 字节并转为小写十六进制。缓存仅保留 scope、epoch、born、snapshot 和索引。`invalidate` 原子摘除当前代并取走取消句柄，锁外通知取消。建代时不持有旧索引继续分配。
2. 根据 2.2 实现普通读复用、到期重建、V2 禁止隐式建代。按 2.3 解析游标，先验证请求再查表。选中的编号最多 200 个。零行时不调用 `Source.read`。非空页按编号回填固定长度的本页数组，逐行复核身份。若发布前已过期或失效，拒绝整次返回。
3. `open` 和 `read` 在锁外调用传入编码器。发布前重新调用 `scope`，在短锁内最后核对 epoch、期限和预算。失败只能清理自己创建的候选。超时、取消或编码失败时保留仍然有效的已发布代，禁止恢复之前已失效的代。变更、权限与源数据冲突按 2.1、2.2 分别作废。
4. 用可计数的假源支持中途阻塞、逆序返回、漏行及重复行。为 `Budget` 提供确定性测试实现，禁止实等 600 秒。对所有失败都检查下一个请求能否恢复。

**验收**　`./scripts/check.sh --scope java`。F01 全读只发生一次 scan 和三次补读。F04、F05 的失效与过期全部命中预期错误。注入编码失败后用该候选代读页必须得到 `SNAPSHOT_EXPIRED`。反复读同一游标不改变 born 或下一位置。

### Task 04 编解码双版本请求并按最终消息缩页

**前置**　Task 03。  
**文件**　[NEW] `A/GalleryWire.java`、`J/GalleryWireTest.java`　[MODIFY] `lib/android/build.sh`　[DELETE] 无。

1. 实现两个工具各自的参数解析、版本和模式选择、摘要编码、页编码及稳定错误文案。输入使用项目 `Json`，数值调用 `longValue()` 后再校验范围和缩窄。把 `Open` 或 `Read` 交给会话。V1 的 `Offset` 先支持普通目录，保留 Task 13 对共享模式的专用接入口。生产入口在 Task 13 前禁止启用 SHARED。
2. 由调用方传入 `ToLongFunction<Json>`，参数为候选载荷，返回包装后 MCP 信封的 UTF-8 字节数。按 2.4 比较完整消息大小。把候选 `Batch` 变为恰好包含 k 行的载荷，每次都从原起点重算后继。二分过程中仅保留已知可行的最大 k，最后重建并校验一次。完整摘要和带摘要的页不得漏计任何相册。
3. 保留 `truncated`、`duration`、版本特有字段及末页显式 null 的语义。旧核心返回的页也必须经过最终计量，对无法可靠重新分页的旧结果整页返回 `RESULT_TOO_LARGE`。非法参数、未知版本、混用字段的失败不触发查询、缓存失效或自动改版。

**验收**　`./scripts/check.sh --scope java`。解析 2.3 四个样例并按字段比对。F06 的边界、特殊字符和末页反例均通过。枚举长度 0 到 200 的所有前缀，用线性穷举结果核对二分输出。按 2.3 拒绝新旧键混用、越界数字和过长输入，在源数据未改变时，同代重复提交合法游标返回相同页。

### Task 05 统一调度和旧缓存的失效边界

**前置**　Task 03。  
**文件**　[NEW] 无　[MODIFY] `A/MediaPages.java`、`A/MediaLibrary.java`、`J/MediaLibraryTest.java`、`J/GallerySessionTest.java`　[DELETE] 无。

1. 把 `MediaLibrary.pageExecutor` 的所有权移到 `MediaPages`。建立一个单工作线程、容量 8 的 `ArrayBlockingQueue` 和拒绝策略。同步读在执行上下文内直接调用并复用剩余预算，其他线程只等剩余时间。旧 `execute(Runnable)` 暂时保留到 Task 08 替换唯一调用点。保留原有测试直调签名。
2. 每个入队请求只有一个可原子终结的状态。使用一个进程共享的定时执行器管理截止时间，启用取消即移除，注册数量不超过已接纳的任务数。排队超时移出队列，运行超时标记预算失效并通知取消。成功路径的 `claimSuccess`、失败、超时与取消从同一个未决状态竞争。新核心在会话发布点认领成功，旧路径在最终计量和失效检查通过后认领，嵌套调用不得二次认领。另用独立的一次性标志约束传输回调，只有终态的胜者能交付。失败一方不得再发包、发布或清空新代。定时线程不做查询、JSON 编码或网络写。同步等待被中断时恢复中断标志，返回 `CANCELLED`。
3. 把旧 `libraryAlbums`、`libraryItems` 中的耗时查询挪到 `libraryLock` 外。锁内只读缓存或按旧路径的失效计数有条件地写回，禁止持锁调用 `askLibrary`、`present`、计量器或等待 future。旧缓存复用与查询前后均校验可见范围。`dropSnapshot` 统一失效旧页、旧摘要、目录遍历夹具与新会话，保留原方法和删除成功后的调用。
4. 保留旧核心的结果格式。新会话或平台端口尚未注入时，旧 JVM 夹具可使用现有替身。生产缺源须返回 `SOURCE_UNAVAILABLE`。临时保留的链路入口在 Task 08 接通前不得发布为新构建。

**验收**　`./scripts/check.sh --scope java`。用栅栏固定一个任务执行、八个排队，第十个立即拒绝。验证外部同名线程不会绕开队列，真实嵌套只执行一次。阻塞旧查询期间 `dropSnapshot` 能完成，放行后旧结果不能重新缓存。所有静态测试替身在 `finally` 还原。

### Task 06 接入 MediaStore 并同步文件变化

**前置**　Task 05。  
**文件**　[NEW] `A/GalleryStoreHost.java`　[MODIFY] `A/MediaThumbnailHost.java`、`A/MediaScan.java`、`A/MediaLibrary.java`、`J/GallerySessionTest.java`、`J/MediaLibraryTest.java`　[DELETE] 无。

1. `GalleryStoreHost` 实现 `Source`。只使用 application context 和 `MediaStore.Files.getContentUri("external_primary")`。从 `MediaThumbnailHost.canRead` 提取共享权限判定，旧核心继续调用它。可见性签名至少区分管理全部文件、两项媒体读取权限和旧存储读取权限。权限不足、受限且无法证明完整可见时拒绝，不能把部分授权当全库。
2. 扫描和补读共用投影生成器。必读 `_id`、`date_modified`、`_size`、`_data`、`relative_path`、`_display_name`、`bucket_display_name`、`media_type`、`mime_type` 和对应平台的状态列。API 29 排除 `is_pending`，API 30 及以上同时排除 `is_trashed`。扫描不带 offset 或 limit，补读仅追加绑定编号。查询时注册取消信号，读取行时检查预算，在 `finally` 注销并关闭游标。
3. 视频时长只在补读时查询。仅在确认平台不支持 `DURATION` 时，去掉这一列，用同一批编号、条件和剩余预算重查一次。重试仍失败或无法确定是否由此列引起的查询错误返回 `SOURCE_UNAVAILABLE`。禁止去掉必需条件。平台返回 null 游标、必需列不存在或未兑现排序时返回 `SOURCE_UNAVAILABLE`。权限异常按 2.2 处理。平台取消异常回查预算和失效原因。
4. `MediaThumbnailHost.install` 重复绑定同一应用时复用会话，保持 `directoryWalk=false`、`library` 旧源、原缩略图与 JPEG 处理。`MediaScan.changed` 空列表直接返回，非空时先失效再提交。跟踪该批每条路径的完成回调，最后一项完成时再失效一次，失败回调也结算。提交抛错时保留首次失效并沿用现有文件操作错误处理，不再次执行文件变更。回调不持文件锁、不主动建代。
5. 不把 Android 类引入纯 Java 编译清单。模拟源测取消、权限变化、重复安装等价的端口复用和重复失效。真实投影、厂商返回行为和扫描回调留给 5.3 的设备验收。

**验收**　`./scripts/check.sh --scope java` 和 `./lib/android/build.sh`。缺源、丢权和错误游标不会变为空成功。文件变化前后的旧代不能复活。完整构建应包含平台适配器，APK 只在本机构建，不执行安装。

### Task 07 统一 Android 工具入口和错误信封

**前置**　Task 04、Task 06。  
**文件**　[NEW] 无　[MODIFY] `A/FileOps.java`、`A/MediaLibrary.java`、`A/McpCatalog.java`、`A/McpProtocol.java`、`A/LinkTools.java`、`J/McpProtocolTest.java`、`J/GalleryWireTest.java`　[DELETE] 无。

1. 向 `FileOps` 添加仅供两个图库读工具使用的包内方法，将解析后的请求、真实计量函数和 `policy.home` 交给 `MediaLibrary`。保留现有便捷方法。去掉 `dispatch` 对 `media_items.fresh` 的抢先清缓存，所有刷新在鉴权、版本和参数检查完成后由选中路径执行一次。
2. 让 HTTP 的 `message` 调用已有 `runCall`，统一使用 `locksFile`。保留现有整批预检、`host.authorize`、`retired`、`legacy` 映射和非图库事务边界。禁止给删除、其他写操作或未知工具放宽锁或授权。`invokeLink` 和 HTTP 最终都走 `dispatch` 的两个图库分支。
3. 把 `payload -> toolOk(payload).emit().getBytes(StandardCharsets.UTF_8).length` 对应的计量器传入 GalleryWire。业务层始终返回未包装的载荷，最外层只包一次。扩展 `toolError` 为图库专用重载，输出 2.4 结构。HTTP 的 `call` 与 `LinkTools.exec` 在通用异常前处理 `Fault`。旧平台读取错误在源边界按原因映射，禁止解析中文来判断错误码。原鉴权或 RPC 失败保留原语义。
4. 更新 `McpCatalog` 的公开目录及 `McpProtocol.tools` 的内部目录。摘要新增可选整数 `galleryVersion`。分页新增该字段和可选字符串 `snapshot`、`cursor`。写清 1、2 的缺省参数与互斥条件，工具级不新增统一 required 字段。`LEGACY_ONLY` 仍对显式 V2 给出确定的未支持错误。仅通过测试注入 `OPT_IN`。

**验收**　`./scripts/check.sh --scope java`。HTTP、`invokeTool` 与 `LinkTools.exec` 对同一有效请求交付相同的工具结果。授权失败时源调用为 0，退休别名继续拒绝。用另一线程持有 `FileOps.TRANSACTIONS`，两个图库读都能在释放锁前完成，文件写仍须等锁。未知版本和坏参数不改变原代号。

### Task 08 让链路读循环及时返回并确保单次应答

**前置**　Task 07。  
**文件**　[NEW] 无　[MODIFY] `A/MediaPages.java`、`A/link/LocalLink.java`、`J/LocalLinkTest.java`、`J/McpProtocolTest.java`　[DELETE] 无。

1. 向 `MediaPages` 提供跨包可调用的异步入口 `public static Runnable submit(Callable<byte[]> work, Consumer<byte[]> complete, Consumer<Exception> failed)`。返回值为幂等取消函数。将 `BUSY`、`TIMEOUT` 和可报告的取消封装为预先编码的工具错误字节，通过 complete 回传。业务 `Fault` 用同一映射处理。跨包签名不得暴露包内的 `GalleryContract`。移除无人使用的旧 `execute` 包装。
2. 仅替换 `LocalLink` 处理 `media.albums`、`media.items` 的分支。提交前捕获当前连接、op、方法和参数，交由 `job.run` 执行，立刻回读。为连接内每次提交保存取消句柄，完成或断开后移除。处理立即拒绝先于注册返回的竞态，禁止留下永久未决句柄。
3. complete 生成 `Msg.result(op,"complete",body)`，真正的执行框架异常才产生一次 `failed`。回调只向当前连接的有界写队列作非阻塞投递。建议每个有图库请求的连接按需创建一个串行写线程，最多缓存两个待发结果，复用 `writeMessage` 和 `ioLock`。队列满或写失败则结束该连接并清理未决任务，禁止在读循环、超时线程写流或对同一 op 再发一次失败。`finish/close` 幂等释放写队列，不影响其他连接。
4. 在最终 `Msg.result` 字节处核对 `LinkFlow.MAX_MESSAGE`。若与预估不合，丢弃超限成功包，在尚未尝试写入时换成一次小型 `RESULT_TOO_LARGE` 响应，记录纯数字长度偏差。不得把重复提交、重发或执行回执引入其他业务。

**验收**　`./scripts/check.sh --scope java` 和 `./lib/android/build.sh`。用 `LocalLinkTest` 的局部通信夹具在扫描阻塞时完成独立小请求，再释放扫描。验证队列拒绝、超时、取消、写失败、连接关闭与晚到成功的交错。每个已交付的 op 恰有一个结果，断开后写入次数不增加。F06、F07 通过。

### Task 09 更新 Go 工具目录并保护透明转发

**前置**　Task 01、Task 04。  
**文件**　[NEW] 无　[MODIFY] `G/catalog.go`、`G/catalog_test.go`　[DELETE] 无。

1. 修改 `media_albums` 和 `media_items` 的输入说明，键名、类型、缺省值和互斥规则与 Task 07 一致。保持只读标识、危险操作标识、原有作用域及路由。禁止由网关补版本、生成快照、改写游标或缓存协商结果。
2. 用可记录的假手机回调经过 `answerAI → rewriteAICall → completeCall`。分别检查旧请求、2.3 的两个版本、新错误信封、中文目录、二次翻页、确实未传的键和显式 null。以 `json.RawMessage` 核对数值与缺省键，不把整批参数转成浮点再编码。
3. `complete` 下的 `isError` 和内层 `code` 必须保留。连接失败、非 complete 或畸形响应不得被伪造为 `UNSUPPORTED_GALLERY_VERSION`。保持本地工具目录可独立返回，目录与手机版本可不同。

**验收**　`go -C lib/remote-gateway test -race ./...` 和 `./scripts/check.sh --scope go`。两次分页的游标字符串原样一致，旧调用不出现 V2 键。两种工具的远端回调各调用一次，单独查询目录时调用次数为 0。旧版快照与新版目录的差异仅含本次说明和可选字段。

### Task 10 在 Mac 保留工具错误并严格解码

**前置**　Task 01、Task 04。  
**文件**　[NEW] `M/GalleryProtocol.swift`、`M/GalleryProtocolTest.swift`　[MODIFY] `M/ClipboardProtocol.swift`、`lib/check.py`　[DELETE] 无。

1. 实现 2.5 的第一段契约和 2.6 的校验。让 `GalleryRequest` 导出工具名和参数对象，V1 页仅发送相册、offset、limit、`includeAlbums=false`，V2 首请求省略 cursor。省略值不得转为 `NSNull`。只在显式刷新摘要时发送 `fresh=true`。解析时先检查必填键、空值以及整数、布尔、字符串的真实类型，再做 Decodable 映射。所有数量及起点加法检查溢出。
2. `ClipboardRPC` 对 `isError=true` 的文本对象提取字符串 `code`，保留 `toolErrorMessage` 原来的中文和纯文本处理。另以带默认值的来源字段或等价的局部结果类型标记「来自工具信封」，避免把 JSON-RPC 的 `error.data.code` 当作版本拒绝。此文件不可引用任何 Gallery 类型。未知错误码保留通用错误，禁止展示原始英文或异常正文。
3. V1 可缺的行相册在解码前补齐，V2 所有必填字段严格校验。局部页内查重，跨页查重留给模型提交前执行。结构不符统一抛 `GalleryFailure.malformed`，不重试、不降级。传输错误仅保留可展示的安全提示。校验版本偏好为 legacy 时不得接纳 V2。
4. 在 `MAC_TESTS` 注册 `"GalleryProtocol": ["GalleryProtocol", "FileShare", "ClipboardProtocol"]`。测试工具信封解析帮助函数，不创建网络会话。覆盖一个原样的旧成功响应、2.3 全部样例、2.4 错误样例，以及 malformed 的反例。

**验收**　`./scripts/check.sh --scope mac`。验证 F08 中单个摘要的分类及 F10 中单页非法响应的判定。跨请求的协商次数、游标历史和晚到回调由 Task 11 验证，跨页路径查重由 Task 12 验证。其他只编译 `ClipboardProtocol.swift` 的测试仍通过。明确错误码、未知错误码、纯文本和 JSON-RPC 层同名错误可区分，只有第一种工具级版本拒绝允许一次降级。

### Task 11 以相册为单位实现可重试进度

**前置**　Task 10。  
**文件**　[NEW] `M/GalleryReadState.swift`、`M/GalleryReadStateTest.swift`　[MODIFY] `lib/check.py`　[DELETE] 无。

1. 实现第二段契约，初始状态为 idle、无版本、无活动请求、空队列与计划、所有布尔值为 false。把已校验的摘要按 `PhotoGroups.plan` 转成有序 `GalleryPlan`。非空真实相册在计划中恰好出现一次。`first(String)` 的参数为相册 ID。`more` 必须同时匹配组和相册。`pending` 按稳定顺序保留尚未成功的请求意图，活动请求始终对应队首，摘要单独处理。
2. 按 2.6 的事件表编写纯函数。每次最多生成一个 `send`。对摘要、页面和失败事件先校验票据与请求，再做状态转换。`commit` 或 `showEmpty` 在同批次下一次 `send` 之前执行。重复响应、旧 revision、旧 route、旧 serial 及无有效下一位置的请求返回 `[]`。V2 累计位置按原始行数推进，不能使用合并组的可见数量。
3. `retry` 仅从 blocked 的可恢复错误取出原失败请求，以新 serial 发一次。`UNSUPPORTED_GALLERY_VERSION` 仅适用于 preferV2 的摘要。快照过期自动重开时从已协商的偏好继续，保持两项预算。明确用户刷新才重新获得两项预算。离页调用 `cancel`，把仍在途的摘要或页请求存入 `interrupted`，清 active 并保留未完成的队首。重复取消不抹去已保存请求。重进同一路由时只发一次 `resume`。若过期或路由已换则清除中断记录，从摘要重开。否则优先重试可恢复的失败，其次用新 serial 重发中断的原请求并清空 `interrupted`。无中断、无失败且首批已完成时保留画面。
4. 将 `"GalleryReadState": ["GalleryProtocol", "GalleryReadState", "FileShare", "PhotoGroups"]` 注册到 `MAC_TESTS`。注入固定 UUID 序列，逐事件比较全部效果和状态。纯状态文件及其依赖不引用 `ClipboardRPC`。

**验收**　`./scripts/check.sh --scope mac`。F08、F09、F10 的请求顺序、重试次数和滚动门槛均符合预期。晚到结果不改变任何状态，重复的后继游标不触发提交。首批第二个相册失败时，第一个只提交一次，失败相册重试前的进度与失败前完全相同。

### Task 12 将 Mac 界面绑定到路由和读取状态

**前置**　Task 11。  
**文件**　[NEW] 无　[MODIFY] `M/LibraryWorkspace.swift`、`M/PhotoLibrary.swift`、`M/ConnectionStatusTest.swift`、`app/i18n/en.json`　[DELETE] 无。

1. 从 `Station.libraryCall` 提取返回原始文本 Data 的同路由调用方法。原字典方法继续调用它并保持已有默认超时。以 `GalleryTransport` 适配器绑定创建时的完整 `WorkstationReadRoute`。派发前、队列回调中、await 返回或抛错时均检查路由和取消。图库列表显式传 60 秒。不可用路由不发请求。
2. `PhotoLibraryModel` 默认 preference 为 legacy，允许注入假传输和 ID 工厂。保留现有外部方法与可观察属性，用单一 `GalleryReadState` 取代列表侧原有的多套 generation、游标和完成标记。缩略图的 epoch 独立保留。`PhotosPage` 按完整 route 触发任务，路由转不可用也必须取消。`onDisappear` 取消当前访问，重绘不能触发额外重试。一个 owner 同时存在多次访问时，只允许当前访问令牌取消自己的请求。
3. 先校验回包，准备整页 `PhotoTile` 和去重结果，全部成功才发送 page 事件。新代首个非空页在一次 MainActor 更新里清理旧分组、旧进度关联和旧缩略图任务，再展示本轮页。后续只更新所属组，`hasMore` 来自组内任意有效后继。V1 单 all 模式依 2.6 重新归组。禁止把跨代同路径当成当前代的重复。失败不更新缩略图缓存。
4. 维持现有滚动阈值和搜索、预览、检查及删除入口。无图时显示明确的空库或错误，有图失败时保留可见结果和行内提示。按错误类型选择「重试本页」「重新读取」或「查看连接与权限」。权限错误立即停止新请求和旧图操作，已失去读取权限时隐藏该端旧画面，重新授权后由显式读取恢复。复用 `StationL10n`，只给新增文案补英文键值。
5. `ConnectionStatusTest` 用假传输控制挂起与完成，验证真实模型、路由、owner、旧回调和进度提交。沿用已有文件变更、缩略图并发、版本校验与回收站回执测试。合成检查不对手机执行删除。

**验收**　`./scripts/check.sh --scope mac`。F09、F10、F12 通过。旧画面刷新失败后仍在，成功空库能清空，换设备和丢权不能看到旧机内容。无有效滚动时第四组请求数为 0。中英文提示均无原始协议词。人工界面验收另按 5.3 记录。

### Task 13 接通共享核心的 V1 适配器

**前置**　Task 08、Task 09、Task 12。  
**文件**　[NEW] 无　[MODIFY] `A/GalleryWire.java`、`A/GallerySession.java`、`A/MediaLibrary.java`、`J/GalleryWireTest.java`、`J/MediaLibraryTest.java`、`J/McpProtocolTest.java`、`M/GalleryProtocolTest.swift`、`M/ConnectionStatusTest.swift`、`G/catalog_test.go`　[DELETE] 无。

1. 在 SHARED 下启用 V1 到同一会话的 offset 读取。按 2.3 建立真实 ID 与 V1 相册名的双向映射。先精确匹配两个虚拟 ID，再校验普通路径段。根目录无 `path`，字面 all 的 path 指向真实目录。相册名及行相册值必须成对转换。V1 的聚合、越尾、合法未知目录和 `includeAlbums` 都不得泄露 V2 专属键。
2. 新增跨版本测试。先取 V2 摘要，再以 V1 读取同一目录和位置，两者的路径序列一致，普通读的 scan 计数不增加。V1 带 fresh 的读须使旧 V2 页过期。V1 可独立首次建代，附加摘要与页来自同一次操作。对缩短的 V1 页面，调用方以收到的行数推进。
3. 分别在三档模式与两种 Mac 偏好运行 3.2 的适用组合。以测试配置切换模式，旧实现不删除。此任务只使各构建档位可选，生产缺省值仍为 `LEGACY_ONLY / legacy`。验证批次通过后，才按 3.1 单独改变构建默认值。

**验收**　`./scripts/check.sh --scope java,go,mac` 和 `./lib/android/build.sh`。F01、F02、F06、F08、F12 和 3.2 的矩阵均留有断言。旧端能从摘要原样回传虚拟 ID，在共享模式中不重读全部。无法识别这些 ID 的历史调用方列为兼容风险，不扩批。

### Task 14 完成文档、全量验证与回滚演练

**前置**　Task 13。  
**文件**　[NEW] 无　[MODIFY] `docs/features.md`、`docs/architecture.md`、`docs/validation.md`　[DELETE] 无。

1. 在功能文档区分当前构建已启用能力、可选模式和待设备验证项。架构文档补索引、作用范围、分页双版本、超限及失效规则。验证文档列出 3.2 的八种组合、5.2 的数据和 5.3 的记录模板。保留已有尚未发布、尚未装机的事实。
2. 先运行下列本地检查。再用夹具模拟 `SHARED → OPT_IN → LEGACY_ONLY` 与 `preferV2 → legacy`，每次销毁旧会话和旧进度，从摘要重新读取。独立记录旧端基线缺陷、回归项和未验项，不把旧版问题标成新核心已修复的线上结果。
3. 仅在获得相应授权后执行真机和构建批次验证。未能完成设备、界面或性能验证时，以「本地验证完成，放量条件未满足」结项说明为上限。任一硬性正确性断言失败，退回对应任务，按 3.3 停止扩批。

**验收**　顺序执行 `git diff --check`、`./scripts/check.sh`、`./lib/android/build.sh`、`git status --short`。前 3 项须退出 0，最后核对只有授权文件变化。输出逐项标注通过、失败或未验证的记录，并给出可回滚的端、构建和模式。禁止借验收执行提交、推送、设备安装或发布。

## 5. 边缘风险与 MVP 闭环

### 5.1 先验证最小闭环

**最小可运行验证组合为 Task 01 → 02 → 03 → 04，再做 Task 10 → 11。** 这六项用 JVM 假源、真实 MCP 成功包装、相同的 JSON 样例和纯 Swift 状态机验证读协议。它们不依赖 Android 平台、真实网关或界面。先跑 `./scripts/check.sh --scope java,mac`。若只完成了这组任务，结论限于合成数据下的协议与状态流转。

1. Android 以 74 条原始行建代，按 36 行请求。比较三页路径的拼接结果和独立计算的有效行序列，同时断言摘要、起点和终止标志。让假源按逆序回填，复测一次。改变一个待补读键的大小，确认整页拒绝。
2. 用 2.3 的样例让 Java 测试对实际编码结果逐字段断言，Swift 测试对相同固定对象执行解码和后继请求生成。第二页请求必须携带第一响应原样返回的游标。用 2.4 的错误信封验证重新打开的次数上限。
3. 用 F09 让第二个相册失败、再进入、成功补齐，接着滚动至第四组。核对每个 send、commit 和当前内容。用旧版摘要重放，确保没有给旧页加入新字段。
4. 以上都通过后，补 Task 05 至 09 和 Task 12，以假平台源、真实工具入口、局部链路、Go 假手机回调和 Mac 假传输逐段验证。完成 Task 13、14 和获准的装机检查后，才有依据讨论 SHARED 放量。各层共享相同样本，不把分段测试称为真实端到端验证。

### 5.2 固定夹具与失败判据

夹具使用合成根 `/storage/emulated/0`。下表的「原始第几行」从 1 计数，协议位置从 0 计数。每个用例重置假时钟、随机序列、源调用计数和模型，除非明确说明复用上一操作。比较路径和编号的顺序与集合时都要检查总数，不能只比较去重后的集合。

| 编号 | 输入及操作 | 必须观察到的结果 |
|---|---|---|
| F01 先过滤再分页 | 依次给出编号 74 到 1，时间相同，每行 1 字节。正常路径为 `DCIM/Camera/<编号>.jpg`。原始第 37 行即编号 38 改为被排除的目录。请求上限 36。 | 真实相册和 all 的 count、bytes 各为 73。三页编号为 74 到 39、37 到 2、1，起点 0、36、72。每页长度 36、36、1，后继位置 36、72、null。额外把无效行挪到首行、末行，仍与独立过滤序列相等。 |
| F02 身份和顺序 | 同秒编号 8、7、6、5 分别位于根、`all`、`A/Camera`、`B/Camera`。补读反序。在另一轮使编号非相邻重复或时间逆序。 | V2 真 ID 为 `dir/`、`dir/all`、`dir/A/Camera`、`dir/B/Camera`。V1 共享适配分别回 `.`、`./all`、`A/Camera`、`B/Camera`。聚合页仍按 8、7、6、5，两个 Camera 合并展示但位置独立。重复编号或源顺序错误导致 `SOURCE_UNAVAILABLE`。 |
| F03 脏行和空库 | 输入根本身、根的同名前缀目录、路径跳转段、空文件名、相对目录冲突、受限目录、pending、trashed、异常时间、大小和时长。重复一轮只有无效行。 | 路径不合规和时间溢出的行被排除。大小缺失或负数计 0，时间缺失最后返回 0，视频无有效时长时省略。空库只含零计数 all，空页无下一位置。缺必需列或 null 游标应失败。 |
| F04 到期与刷新 | t=0 发布，t=540 秒读新页，t=599 秒重试首个游标，t=600 秒再读。另测时钟倒退、同 home 显式刷新、切换 home、进程重建。 | 前两次命中不续期。600 秒及倒退后拒绝旧游标，下一次摘要只建一代。刷新前后的代号不同。跨 home 或进程重建的旧请求不得命中新代。 |
| F05 失效竞态 | 在建代、补读、编码三个位置分别暂停，触发 `changed`、扫描回调、丢权或超时再放行。另将一页改为少一行、多一行、重号、移目录、改大小或改时间。 | 权限不足优先返回 `PERMISSION_DENIED`，成员失配或失效返回 `SNAPSHOT_EXPIRED`，纯超时返回 `TIMEOUT`。旧请求不得写回或清空新代。前后两次文件失效均生效。连续建代失败没有半份摘要。 |
| F06 消息上限 | 在真实 `toolOk` 文本包装中用 ASCII 填充构造 B=786,366 和 786,367。另测中文、引号、换行、反斜杠、附摘要页、全页刚好是末页、单行和摘要单独超限。 | 对应完整消息分别为 1,048,576 和 1,048,580 字节。后一种必须缩页或明确拒绝。每次 k 为穷举可行的最大完整前缀，游标推进 k。单行或必选内容装不下时报 `RESULT_TOO_LARGE`，发送次数最多 1。 |
| F07 队列与响应 | 一个扫描被栅栏挂住，接纳 8 个排队者并提交第 10 个。推进假时钟到 45 秒。让源无视取消后晚到，另模拟写队列满、连接断开和同步等待线程中断。 | 第 10 个为 `BUSY`。耗尽预算的未决请求各终结一次。没有第二条并发扫描，定时任务和取消句柄可回收。忽略取消的源返回前新请求只能排队、超时或被拒。断开后无补发，外部中断标志被保留。 |
| F08 能力协商 | 新 Mac 依次对四个独立假端点读取，返回合法 V1、合法 V2、明确拒绝再返回 V1、连续两次明确拒绝。再测普通超时、权限错误、未知版本、JSON-RPC 同名错误。 | 前四次实验的摘要调用数分别为 1、1、2、2，模式分别为 V1、V2、V1、阻塞。后四种失败均只调用一次且不降级。V2 分页收到 V1 时禁止拼页。 |
| F09 分组续读 | 相机组含 A、B，截图组 C，微信组 D，普通组 E。A 首次成功并有后继，B 首次超时再重进，C、D 成功。真实滚动后请求下一组，再显式触发相机续读。B 首次成功页为末页。 | 去掉摘要后的发送顺序严格为 A₁、B₁失败、B₁重试、C₁、D₁、E₁、A₂。A₁ 在 B₁ 失败前可见，C₁ 在成功补 B 后才发。重试使用新 serial。额外分别令 C₁、E₁、A₂ 失败，均只补自己。 |
| F10 晚到与损坏 | 刷新前后先后返回旧成功和旧失败。切换 token、channel、设备或断网再恢复。重放不匹配的相册、起点、快照、零行非末页、末页缺 null、跨页重路径、后继游标循环、错类型和缺键。另在读摘要和续页时分别离页再重进。 | 旧回调无效果，换设备旧数据不可见。畸形页整页拒绝且不推进。连续两次过期只自动重开一次。失去权限不自动重试。中断请求只用新 serial 重发一次，旧 serial 无效。重复 SwiftUI 更新不产生额外 RPC。 |
| F11 容量 | 依次测试 250,000 与 250,001 条有效行，4,096 与 4,097 个真实目录，用多级合成目录构造含 `dir/` 前缀的键长 1,024 与 1,025 字节，预算恰好 16 MiB 与多 1 字节，两个大小之和溢出。每轮仅改变一个变量。 | 边界内可建索引，其他限制仍独立适用。超过任一值都在越限分配或求和之前返回 `INDEX_LIMIT`。摘要另受消息上限约束。超大摘要不发布候选。小库随后可正常建代。 |
| F12 旧端兼容 | 旧摘要存在空串根 ID，单 all 页覆盖不同目录。再测共享 V1 的单独首读、未知合法相册、越尾、带摘要、缩页、同代普通读、V1 刷新后旧 V2 翻页。 | 旧端仅有一个 all 读取序列，按真实目录分组。合法未知目录 count 为 0，越尾回显 offset，无意外全库读取。带摘要页与目录一致，旧 V2 页失效。旧端提前结束只显示部分结果，不循环追读。 |

补充两类不能仅靠页码消除的风险。其一，MediaStore 的编号、大小和秒级时间不足以证明文件内容未替换，任何删除仍以现有 stat、版本匹配、用户确认和回执为准。其二，V1 没有代号。遇到旧端的错误总数、重复路径或提前结束，只能提示部分结果并允许重新读取，不能宣称无遗漏。若调用方需要跨页强一致性，必须完成 V2 协商并在同一代内读完。

### 5.3 性能、设备验证与放量条件

以下数值均为**建议的首轮验收目标**，当前没有项目跑分或真实图库规模作为依据。达不到时先报告测量结果和变化原因，保留原批次。不得自行提高目标数值、超时或资源上限来判通过。

| 项目 | 测量方式 | 建议通过条件 |
|---|---|---|
| 冷摘要与首屏 | 用 1,000、10,000、100,000、250,000 条有效行，100 个相册，固定 10% 视频，每 20 条再插入 1 条无效原始行。比较同机同链路下基线和新端。每次清本次测试的内存索引，区分进程冷启动和会话冷读。 | 10 万条以内本地链路从发摘要到首批第一张元数据出现的 p95 ≤ 5 秒，且较旧版可比较的正确样本增幅 ≤ 25%。25 万条压力档 p95 ≤ 15 秒，无崩溃和错误空库。 |
| 热读与翻页 | 索引未过期时重复摘要，按单相册及 all 各取 36 行。分别记录 Mac 排队、传输、Android 排队、扫描、补读、编码和主线程展示耗时。 | 热摘要新增全量扫描数为 0。普通页只有一次按编号补读，确认缺可选列时最多 2 次。本地链路热页 p95 ≤ 1 秒。远程链路单独报告网络条件和耗时。 |
| 内存与恢复 | 在同一进程执行 20 次刷新及取消，再完成一次正常加载。记录索引预算计数、最大活动扫描数、排队峰值、受管堆和清理后保留量。 | 索引受控分配 ≤ 16 MiB，活动扫描 ≤ 1、等待 ≤ 8。建议 25 万条时 Android 读路径受管堆增量峰值 ≤ 48 MiB，稳定后无旧代、已取消计时器或已关闭连接被持续持有。 |
| 交互与兼容 | 核对浅深色、空库、无权限、首批局部失败、滚动翻页、刷新、离页重进、换机、断线和中英文提示。验证实际可用的旧机、新机和两档网关。 | 关键机型与目标版本范围内零串设备、权限越界、重复终结、V2 漏项及重项。连接恢复后可从摘要读到第二页。所有旧端差异可解释，回滚演练成功。 |

每组延迟建议至少取得 30 次独立样本。按升序取第 `ceil(0.95 × n)` 个值为 p95，另报中位数、最大值、超时与错误次数。失败和超时单列，不得从分母移除后直接判通过。涉及设备时，优先覆盖 API 29、30 至 32、33 及以上的权限分支，以及支持部分照片访问的机型。只在授权的测试设备和合成资料库上执行写入、权限切换、安装和扫描触发。设备不可得时写「未验证」，不把编译通过视为设备通过。

每组记录以下字段。只保存汇总与脱敏标识，不记录真实文件路径、相册、图像、令牌、完整游标或用户设备序列号。

```text
日期 | 构建与模式 | Android API / 设备档位 | 网关版本与链路 | Mac 版本与偏好
有效行 / 无效行 / 相册数 | 场景编号 | 样本数 / 成功数 / 错误数 / 超时数
p50 / p95 / 最大值 | 扫描 / 补读次数 | 队列峰值 | 索引预算 / 受管堆增量峰值
首次不一致的位置与稳定错误码 | 回滚到的构建与复测结果 | 通过 / 失败 / 未验证
```

### 5.4 本次交付的验证边界

本次已对照基线源码、构建清单和测试登记方式，独立抽取第 2 节 Java 契约，用 `javac --release 17` 编译并以 Android 35 的 D8、`--min-api 29` 转换，抽取两段 Swift 契约以 `swiftc -swift-version 5 -parse-as-library -typecheck` 检查。已核对 JSON 样例、任务前置关系、文件覆盖和消息边界算式。这些检查只覆盖规范及其示例。

本次没有修改项目、执行项目测试或构建、读取真实图库、连接手机、安装应用或部署。第 4 节各项任务、混合版本实测、设备行为、界面效果、内存峰值与性能门槛均待实施验证。路线由负责人确认，其余兼容细节、资源预算和批次策略是供实施核对的建议。
