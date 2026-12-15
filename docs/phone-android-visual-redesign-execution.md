# 手机工位 Android 视觉与交互重设计（留白版）· 架构重构执行规范

- **对应事项**：[手机工位 Android 视觉与交互重设计](item:21)
- **已确认路线**：**留白版**（保留已批准的 B 路线「首页 / 能力 / 活动」三页签信息架构与底层安全不变量；不实施单卡版）
- **开发基线**：工作区 `/Users/glow/orca/workspaces/phone/Android改版`，分支 `qx0657/Android改版`，HEAD `f676ce8dfe3bef1f467a0bf0e561f949ab8b41f3`（PR #17）
- **技术栈与构建硬约束**：Java 17、原生 Android Views（零第三方 UI 库）、`minSdkVersion 29`、`targetSdkVersion 35`；资源与 APK 构建脚本 `lib/android/build.sh`，仓库统一检查入口 `scripts/check.sh`
- **契约独立编译实测**：本规范第 2 节全部 Java 17 接口声明（`RedesignContract.java`、`SharingStopContract.java`）已在独立临时沙箱中针对基线 `f676ce8` 实测通过 `javac --release 17` 与 `d8 --min-api 29 --lib android-35/android.jar`（生成 `90K` `classes.dex`）；色板 22 组前景/背景组合已全部实测通过 WCAG AA（文字 `>= 4.5:1`，开关描边 `>= 3.41:1`）。
- **视觉参照物**：同交接包内 `Home-Comparison.png`（中列「留白版」）、`Core-Screens.png`、`Recovery-Screens.png`、`preview/01-home.png`、`03-capabilities.png` ~ `16-idle.png`（排除 `02-card.png` 单卡对照图）及可交互原型 `phone-station-bf5038d0.html`（默认即「留白版」）。

---

## 给下游 AI 编程模型的执行入口

1. **先核基线**：在 `/Users/glow/orca/workspaces/phone/Android改版` 确认当前 `HEAD` 仍为 `f676ce8dfe3bef1f467a0bf0e561f949ab8b41f3` 且工作区干净；先跑一次 `./scripts/check.sh --scope java,python` 确认基线全绿。
2. **严守范围红线**：
   - 只改本规范任务单列出的 Android 模块、`app/i18n/en.json`、`lib/test_ui_contract.py`、`docs/ui-acceptance.md` 与 `lib/android/build.sh`；**严禁**改动 Mac Swift 端、Go 网关/中继、通信协议、MCP 工具名或“顺手重构”无关页面。
   - **严禁**跳过 `lib/android/build.sh` 中的测试清单同步：`lib/check.py` 的 `require_android_inventory()` 强制要求 `lib/android/test/*Test.java` 与 `build.sh` 中的编译列表及运行列表 100% 一致，且 `lib/android/src/` 下禁止出现 `*Test.java`。
   - **严禁**在纯 Java 契约与策略类（`RedesignContract`、`SharingStopContract`、`VisualPolicy`）中引入任何 `android.*` 导入，否则 `scripts/check.sh --scope java`（宿主机 JVM 编译）会直接失败。
   - **严禁**未经用户明确指令擅自合并 PR、安装到真机或发布；`docs/ui-acceptance.md` 在未真机打开窗口与未跑 TalkBack 前，**严禁**写「TalkBack 通过」或「可发布」。
3. **推荐推进顺序**：先跑通 **MVP Spike 闭环（Task 01 → Task 02 → Task 03 → Task 04 → Task 05 → Task 06 → Task 07 → Task 08）** 验证数据/租约护栏 + 新视觉系统 + 新首页完整编译与单测通过，再依次收尾 `Task 09` ~ `Task 14`。

---

## 第 1 节：目标架构与边界

### 1.1 改造后的完整目录树（仅列出改造涉及与紧邻协作的目录和文件）

```text
/Users/glow/orca/workspaces/phone/Android改版/
├── app/
│   └── i18n/
│       └── en.json                                  [MODIFY] 补齐「留白版」新增中文词条与占位符英文翻译
├── docs/
│   └── ui-acceptance.md                             [MODIFY] 同步留白版视觉/无障碍待真机走查项与版本标识，保持未验证诚实标注
├── lib/
│   ├── test_ui_contract.py                          [MODIFY] 补充留白版新增语义色对（rose/soft/leaf/nav/track）对比度断言
│   └── android/
│       ├── AndroidManifest.xml                      [MODIFY] versionCode/versionName 由 84 递增至 85（区分 main 与改版包）
│       ├── build.sh                                 [MODIFY] 登记纯 Java 新源文件与新单测类的编译与执行
│       ├── res/
│       │   ├── drawable/
│       │   │   ├── bg_home_hero_art.xml             [NEW]    原创 Mac + 手机山景组合矢量底图（供 HomeHeroView 组合状态徽章）
│       │   │   ├── ic_tab_home.xml                  [NEW]    底栏「首页」24dp 线性图标
│       │   │   ├── ic_tab_capability.xml            [NEW]    底栏「能力」24dp 线性图标
│       │   │   ├── ic_tab_activity.xml              [NEW]    底栏「活动」24dp 线性图标
│       │   │   ├── ic_action_send.xml               [NEW]    首页主按钮「发送文件」图标
│       │   │   ├── ic_action_retry.xml              [NEW]    检查连接/重读图标
│       │   │   ├── ic_action_pair.xml               [NEW]    配对电脑图标
│       │   │   ├── ic_status_screen_cast.xml        [NEW]    投屏/录屏与操控专属图标
│       │   │   ├── ic_status_file_edit.xml          [NEW]    修改文件专属图标
│       │   │   ├── ic_status_file_open.xml          [NEW]    在手机上打开文件专属图标
│       │   │   ├── ic_status_capture.xml            [NEW]    截取画面专属图标
│       │   │   ├── ic_status_awake.xml              [NEW]    保持亮屏专属图标
│       │   │   ├── ic_status_torch.xml              [NEW]    手电筒专属图标
│       │   │   ├── ic_status_prompt.xml             [NEW]    接收电脑提醒专属图标
│       │   │   ├── ic_status_clock.xml              [NEW]    待核对/等待中状态图标
│       │   │   ├── ic_status_alert.xml              [NEW]    警示/异常状态图标
│       │   │   └── (复用已有) ic_settings / ic_back / ic_close / ic_chevron / ic_check /
│       │   │       ic_pause / ic_play / ic_status_usb / ic_status_wifi / ic_status_cloud /
│       │   │       ic_status_cloud_off / ic_status_computer / ic_status_mic /
│       │   │       ic_status_clipboard / ic_status_notify / ic_status_mcp /
│       │   │       ic_status_files / ic_status_terminal / ic_status_tone / ic_status_permission
│       │   ├── values/
│       │   │   └── colors.xml                       [MODIFY] 升级为留白版浅色语义色板 + 新增 leaf/rose/soft/nav/track/lift
│       │   └── values-night/
│       │       └── colors.xml                       [MODIFY] 升级为留白版深色语义色板 + 新增 leaf/rose/soft/nav/track/lift
│       ├── src/dev/phonestation/
│       │   ├── RedesignContract.java                [NEW]    [纯 Java] 留白版三页视图模型、枚举、不变量与投影接口
│       │   ├── SharingStopContract.java             [NEW]    [纯 Java] 配对快照、麦克风/投屏停止报告与试听取消句柄契约
│       │   ├── VisualPolicy.java                    [NEW]    [纯 Java] RedesignContract.Projector 无状态纯逻辑实现
│       │   ├── LinkGrants.java                      [MODIFY] [纯 Java] 新增 snapshot() 区分 PAIRED / UNPAIRED / READ_FAILED
│       │   ├── ProjectionSessions.java              [MODIFY] [纯 Java] 新增 stopReport(SessionKey) 封装强类型停止结果
│       │   ├── DeskContract.java                    [KEEP]   [纯 Java] 保持零破坏兼容（不改现有 record 构造签名）
│       │   ├── DeskPolicy.java                      [KEEP]   [纯 Java] 保持零破坏兼容
│       │   ├── SendContract.java                    [KEEP]   [纯 Java] 保持零破坏兼容
│       │   ├── MicrophoneLease.java                 [KEEP]   [纯 Java] 复用已有 sample()/claimStop()/finishStop()
│       │   ├── MicrophoneProvider.java              [MODIFY] [Android] 暴露 sampleLease()/stopOwnedReport()/retryPreferenceOff()
│       │   ├── AlertSound.java                      [MODIFY] [Android] 新增 startPreview() 返回 SharingStopContract.PreviewHandle
│       │   ├── AlertToneActivity.java               [MODIFY] [Android] 持有 PreviewHandle，切选/onPause/onDestroy 立即停播
│       │   ├── DeskFacts.java                       [MODIFY] [Android] 采样真实配对快照、双共享租约、本机待核对首项与能力前置状态
│       │   ├── HomeHeroView.java                    [NEW]    [Android] 留白版顶部设备组合插画 + 动态状态圆徽章 + 200% 字号降级徽章视图
│       │   ├── StationChrome.java                   [MODIFY] [Android] 留白无框区块、分栏主次按钮、红底共享条、琥珀提醒条、细线列表行、图标+胶囊底栏
│       │   ├── HomePane.java                        [MODIFY] [Android] 接入 VisualPolicy.projectHome()，彻底去巨型单卡与重复文案
│       │   ├── CapabilityPane.java                  [MODIFY] [Android] 接入 VisualPolicy.projectCapabilities()，去 12 个冗余「处理」按钮，接敏感确认
│       │   ├── HistoryPane.java                     [MODIFY] [Android] 接入 VisualPolicy.projectActivity()，隔离回执异常与本机待核对
│       │   ├── MainActivity.java                    [MODIFY] [Android] 传入带图标的三页签配置，保持 startPick() 与 StationDesk 生命周期
│       │   └── StationDesk.java                     [KEEP]   [Android] 保留 HOME_PANE / CAPABILITY_PANE / HISTORY_PANE 回退常量
│       └── test/
│           ├── VisualPolicyTest.java                [NEW]    [纯 Java 测试] 覆盖 32 场景状态投影、200% 字号排序、无重发不变量
│           ├── SharingStopBoundaryTest.java         [NEW]    [纯 Java 测试] 覆盖 LinkGrants.snapshot() 三态、ProjectionSessions.stopReport() 与契约不变量
│           └── (保留全部既有 *Test.java 零退化)
```

### 1.2 核心目录与层级职责边界

| 分层 / 目录 | 允许放什么 | 严禁放什么 |
|---|---|---|
| **纯 Java 契约层** (`RedesignContract.java`, `SharingStopContract.java`, `DeskContract.java`, `SendContract.java`) | 纯 Java 17 `interface` / `record` / `enum`、构造期非空与不变量校验 | 严禁任何 `android.*` 导入、严禁静态可变状态、严禁文件/网络/线程操作、严禁业务分支实现 |
| **纯 Java 策略与状态机层** (`VisualPolicy.java`, `DeskPolicy.java`, `MicrophoneLease.java`, `ProjectionSessions.java`, `LinkGrants.java`) | 确定性状态投影、路由/文案/图标键决策、租约匹配校验、结构化错误快照 | 严禁 `android.*` 导入、严禁直接持有 `Context`/`Activity`/`View`、严禁吞异常伪造“未配对”或“已在线” |
| **Android 采集与控制适配层** (`DeskFacts.java`, `MicrophoneProvider.java`, `AlertSound.java`, `StationFeatures.java`) | 后台线程读取系统/文件/服务事实、封装线程安全停止与资源释放、把底层结果映射为纯 Java 契约对象 | 严禁在 UI 线程做磁盘 I/O（如同步读 `sendJournal`）、严禁在旧租约校验失败时写偏好或关新会话 |
| **Android 视图呈现层** (`StationChrome.java`, `HomeHeroView.java`, `HomePane.java`, `CapabilityPane.java`, `HistoryPane.java`, `AlertToneActivity.java`, `MainActivity.java`) | 依据 `HomeViewModel` / `CapabilityViewModel` / `ActivityViewModel` 绘制原生 View、处理点击分发、弹窗确认、无障碍属性与焦点回归 | 严禁在 View 层硬编码业务状态推断（如用在线推配对、用 `break` 截断多路共享）、严禁写单卡版 `#10382F` 深绿英雄卡分支、严禁在活动页提供重发按钮 |
| **资源与词典层** (`lib/android/res/`, `app/i18n/en.json`) | 浅/深色语义色值、24dp 线性 VectorDrawable、中英完整词条映射 | 严禁写入未通过 WCAG AA 对比度的实色对、严禁把 `核对`/`待核对` 译为 `Retry`、严禁把业务硬编码颜色散落进 Java 代码 |

### 1.3 单向依赖规则（强制编译拓扑）

```text
[res/drawable + res/values/colors.xml + app/i18n/en.json]
                         ▲
                         │ (资源/翻译引用)
[Android 视图层: MainActivity / StationDesk / HomePane / CapabilityPane / HistoryPane / HomeHeroView / StationChrome / AlertToneActivity]
         │                                       │
         │ (调用后台采样/停止/试听控制)              │ (只读调用投影)
         ▼                                       ▼
[Android 适配层: DeskFacts / MicrophoneProvider / AlertSound]   [纯 Java 策略层: VisualPolicy / DeskPolicy]
         │                                       │
         └───────────────► (依赖) ◄──────────────┘
                         ▼
[纯 Java 契约与状态机层: RedesignContract / SharingStopContract / DeskContract / SendContract / MicrophoneLease / ProjectionSessions / LinkGrants]
```

**禁止的反向/跨层依赖**：
1. 纯 Java 契约层与策略层 **严禁** 反向依赖任何 Android 适配层或视图层类（通过 `scripts/check.sh --scope java` 宿主机编译硬阻断）。
2. `HomePane` / `CapabilityPane` / `HistoryPane` **严禁** 绕过 `VisualPolicy` 直接拼装连接文案、直接用 `FileMcpService.sendJournal().read()` 在主线程读盘、或直接调用 `MicrophoneProvider.stopCurrent()` / `ProjectionSessions.closeNow()`。
3. 活动页与通知页 **严禁** 调用发送提交链路（`SendContract.Delivery.send()`），保证活动页只查询不重做。

---

## 第 2 节：强类型接口与契约

以下两份完整 Java 17 契约源码已针对基线 `f676ce8` 独立通过 `javac --release 17` 与 `d8 --min-api 29 --lib android-35/android.jar` 校验。下游实现必须逐字保留类型名、包名、枚举项与不变量校验，锁死编译边界。

### 2.1 `lib/android/src/dev/phonestation/RedesignContract.java`（完整定义）

```java
package dev.phonestation;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

/** 手机工位 Android「留白版」纯 Java 视图契约。仅定义输入、输出、状态枚举与不变量，不依赖 Android Framework。 */
interface RedesignContract {
    enum HeroBadge { CONNECTED, CHECKING, DISCONNECTED, UNPAIRED, PAIR_UNKNOWN, PAUSED }
    enum RouteIcon { LOCAL_USB, LOCAL_WIFI, LOCAL_GENERIC, REMOTE_ONLINE, CHECKING, UNCONFIGURED, OFFLINE }
    enum ActionIntent {
        SEND_FILE, WAIT_DELIVERY, RESUME_STATION, PAIR_DEVICE,
        RELOAD_PAIRING, RELOAD_JOURNAL, CHECK_TARGETS, CHECK_CONNECTION
    }
    enum Tone { NEUTRAL, POSITIVE, ATTENTION, DANGER }
    enum IconKey {
        HOME, CAPABILITY, ACTIVITY, SETTINGS, SEND, PAUSE, PLAY, RETRY, PAIR,
        LOCAL, USB, WIFI, REMOTE, MIC, SCREEN, CLIPBOARD, NOTIFY, PROMPT,
        FOLDER, EDIT, OPEN, CAPTURE, AWAKE, TORCH, SHELL, MCP, CLOCK, ALERT, CHECK, SHIELD
    }
    enum SharingKind { MICROPHONE, PROJECTION }
    enum SharingAction { STOP, VERIFY, DISABLED_STOPPING }
    enum StopFault {
        NONE, STALE, ALREADY_REQUESTED, PREFERENCE_SAVE_FAILED,
        RELEASE_UNVERIFIED, NO_HOOK, IO_ERROR
    }
    enum CapabilityGate {
        NONE, SENSITIVE_CONFIRM, STOP_ACTIVE_MIC, VERIFY_ACTIVE_MIC, RETRY_MIC_SAVE
    }
    enum PairingReadStatus { PAIRED, UNPAIRED, READ_FAILED }
    enum LocalTransport { UNKNOWN, USB, WIFI }

    record Viewport(int widthDp, float fontScale) {
        public Viewport {
            if (widthDp <= 0 || !Float.isFinite(fontScale) || fontScale <= 0f) {
                throw new IllegalArgumentException("viewport");
            }
        }
        boolean isUrgentFirst() { return fontScale >= 1.95f; }
        boolean isLargeFont() { return fontScale > 1.3f; }
        int horizontalMarginDp() { return widthDp <= 274 ? 12 : widthDp <= 330 ? 16 : 22; }
    }

    record LeaseRef(DeskContract.Media media, String id, UUID instance, long epoch) {
        public LeaseRef {
            if (media == null || id == null || id.isEmpty() || instance == null || epoch < 0) {
                throw new IllegalArgumentException("lease");
            }
        }
        DeskContract.SessionKey toSessionKey() {
            return new DeskContract.SessionKey(media, id, instance);
        }
    }

    record ShortcutSummary(
            String clipboardLabel, Tone clipboardTone,
            String notifyLabel, Tone notifyTone,
            String mcpLabel, Tone mcpTone) {
        public ShortcutSummary {
            if (clipboardLabel == null || clipboardTone == null
                    || notifyLabel == null || notifyTone == null
                    || mcpLabel == null || mcpTone == null) {
                throw new IllegalArgumentException("shortcuts");
            }
        }
    }

    record HomeInput(
            DeskContract.Facts facts,
            PairingReadStatus pairingStatus,
            LocalTransport localTransport,
            Optional<LeaseRef> micLease,
            Optional<LeaseRef> projectionLease,
            boolean micStopping,
            boolean micVerifyStop,
            boolean micSaveFailed,
            boolean projectionStopping,
            ShortcutSummary shortcuts,
            Viewport viewport) {
        public HomeInput {
            if (facts == null || pairingStatus == null || localTransport == null
                    || shortcuts == null || viewport == null) {
                throw new IllegalArgumentException("homeInput");
            }
            micLease = micLease == null ? Optional.empty() : micLease;
            projectionLease = projectionLease == null ? Optional.empty() : projectionLease;
        }
    }

    record RouteChip(
            DeskContract.Route route,
            RouteIcon icon,
            String label,
            Tone tone,
            boolean online) {
        public RouteChip {
            if (route == null || icon == null || label == null || label.isEmpty() || tone == null) {
                throw new IllegalArgumentException("routeChip");
            }
        }
    }

    record HeroModel(
            HeroBadge badge,
            boolean activeVisual,
            String title,
            String accessibilityLabel,
            boolean showRoutes,
            List<RouteChip> routes,
            Optional<String> guidance) {
        public HeroModel {
            if (badge == null || title == null || title.isEmpty()
                    || accessibilityLabel == null || accessibilityLabel.isEmpty()) {
                throw new IllegalArgumentException("hero");
            }
            routes = routes == null ? List.of() : List.copyOf(routes);
            guidance = guidance == null ? Optional.empty() : guidance;
        }
    }

    record ActionBarModel(
            ActionIntent primaryIntent,
            String primaryLabel,
            IconKey primaryIcon,
            boolean showPause,
            boolean pauseNeedsConfirm,
            Optional<String> pauseConfirmMessage) {
        public ActionBarModel {
            if (primaryIntent == null || primaryLabel == null || primaryLabel.isEmpty() || primaryIcon == null) {
                throw new IllegalArgumentException("actionBar");
            }
            pauseConfirmMessage = pauseConfirmMessage == null ? Optional.empty() : pauseConfirmMessage;
            if (pauseNeedsConfirm && pauseConfirmMessage.isEmpty()) {
                throw new IllegalArgumentException("pauseConfirmMessage");
            }
        }
    }

    record SharingItem(
            SharingKind kind,
            Optional<LeaseRef> lease,
            DeskContract.Use phase,
            String title,
            String subtitle,
            SharingAction action,
            String actionLabel,
            String actionDescription) {
        public SharingItem {
            if (kind == null || phase == null || title == null || title.isEmpty()
                    || subtitle == null || action == null || actionLabel == null || actionLabel.isEmpty()
                    || actionDescription == null || actionDescription.isEmpty()) {
                throw new IllegalArgumentException("sharingItem");
            }
            lease = lease == null ? Optional.empty() : lease;
        }
    }

    record NudgeBanner(IconKey icon, String label, Tone tone, String actionKey) {
        public NudgeBanner {
            if (icon == null || label == null || label.isEmpty() || tone == null
                    || actionKey == null || actionKey.isEmpty()) {
                throw new IllegalArgumentException("nudge");
            }
        }
    }

    record ShortcutRow(
            IconKey icon,
            String title,
            String statusLabel,
            Tone tone,
            DeskContract.Destination destination) {
        public ShortcutRow {
            if (icon == null || title == null || title.isEmpty()
                    || statusLabel == null || tone == null || destination == null) {
                throw new IllegalArgumentException("shortcutRow");
            }
        }
    }

    record HomeViewModel(
            boolean urgentFirst,
            HeroModel hero,
            ActionBarModel actions,
            List<SharingItem> activeSharing,
            Optional<NudgeBanner> micSaveNudge,
            Optional<String> noTargetHint,
            Optional<NudgeBanner> pendingSendNudge,
            List<ShortcutRow> shortcuts) {
        public HomeViewModel {
            if (hero == null || actions == null) {
                throw new IllegalArgumentException("homeViewModel");
            }
            activeSharing = activeSharing == null ? List.of() : List.copyOf(activeSharing);
            micSaveNudge = micSaveNudge == null ? Optional.empty() : micSaveNudge;
            noTargetHint = noTargetHint == null ? Optional.empty() : noTargetHint;
            pendingSendNudge = pendingSendNudge == null ? Optional.empty() : pendingSendNudge;
            shortcuts = shortcuts == null ? List.of() : List.copyOf(shortcuts);
        }
    }

    record CapabilityInput(
            DeskContract.Facts facts,
            boolean micActive,
            boolean micStopping,
            boolean micVerifyStop,
            boolean micSaveFailed,
            boolean projectionActive,
            boolean projectionStopping,
            int selectedNotifyApps,
            boolean notifyPermissionMissing,
            boolean notifyListenerReady,
            boolean macReady,
            boolean serviceAvailable) {
        public CapabilityInput {
            if (facts == null || selectedNotifyApps < 0) {
                throw new IllegalArgumentException("capabilityInput");
            }
        }
    }

    record CapabilityItemModel(
            DeskContract.Feature feature,
            String key,
            IconKey icon,
            String title,
            String hint,
            Tone hintTone,
            boolean checked,
            boolean selectedUnknown,
            CapabilityGate toggleGate,
            DeskContract.Destination detailDestination) {
        public CapabilityItemModel {
            if (feature == null || key == null || key.isEmpty() || icon == null
                    || title == null || title.isEmpty() || hint == null || hintTone == null
                    || toggleGate == null || detailDestination == null) {
                throw new IllegalArgumentException("capabilityItem");
            }
        }
    }

    record CapabilityGroupModel(
            DeskContract.Group group,
            String title,
            List<CapabilityItemModel> items) {
        public CapabilityGroupModel {
            if (group == null || title == null || title.isEmpty()) {
                throw new IllegalArgumentException("capabilityGroup");
            }
            items = items == null ? List.of() : List.copyOf(items);
        }
    }

    record CapabilityViewModel(
            Optional<NudgeBanner> pausedNudge,
            List<CapabilityGroupModel> groups) {
        public CapabilityViewModel {
            pausedNudge = pausedNudge == null ? Optional.empty() : pausedNudge;
            groups = groups == null ? List.of() : List.copyOf(groups);
        }
    }

    record ActivityInput(
            DeskContract.History serverHistory,
            SendContract.Recovery localRecovery,
            Optional<SendContract.State> inflightSend,
            long nowMillis,
            long todayStartMillis,
            long yesterdayStartMillis) {
        public ActivityInput {
            if (serverHistory == null || localRecovery == null || nowMillis < 0
                    || todayStartMillis < 0 || yesterdayStartMillis < 0) {
                throw new IllegalArgumentException("activityInput");
            }
            inflightSend = inflightSend == null ? Optional.empty() : inflightSend;
        }
    }

    record ActivityRowModel(
            DeskContract.Origin origin,
            String id,
            IconKey icon,
            String title,
            String meta,
            String statusLabel,
            Tone statusTone,
            boolean allowResend) {
        public ActivityRowModel {
            if (origin == null || id == null || id.isEmpty() || icon == null
                    || title == null || title.isEmpty() || meta == null
                    || statusLabel == null || statusLabel.isEmpty() || statusTone == null) {
                throw new IllegalArgumentException("activityRow");
            }
            if (allowResend) {
                throw new IllegalArgumentException("resend_forbidden");
            }
        }
    }

    record ActivityViewModel(
            boolean showEmptyState,
            Optional<NudgeBanner> localJournalError,
            List<ActivityRowModel> needsAttention,
            Optional<ActivityRowModel> currentSend,
            Optional<NudgeBanner> receiptError,
            List<ActivityRowModel> todayRows,
            List<ActivityRowModel> yesterdayRows,
            List<ActivityRowModel> earlierRows) {
        public ActivityViewModel {
            localJournalError = localJournalError == null ? Optional.empty() : localJournalError;
            needsAttention = needsAttention == null ? List.of() : List.copyOf(needsAttention);
            currentSend = currentSend == null ? Optional.empty() : currentSend;
            receiptError = receiptError == null ? Optional.empty() : receiptError;
            todayRows = todayRows == null ? List.of() : List.copyOf(todayRows);
            yesterdayRows = yesterdayRows == null ? List.of() : List.copyOf(yesterdayRows);
            earlierRows = earlierRows == null ? List.of() : List.copyOf(earlierRows);
        }
    }

    interface Projector {
        HomeViewModel projectHome(HomeInput input);
        CapabilityViewModel projectCapabilities(CapabilityInput input);
        ActivityViewModel projectActivity(ActivityInput input);
    }
}
```

### 2.2 `lib/android/src/dev/phonestation/SharingStopContract.java`（完整定义）

```java
package dev.phonestation;

import java.util.Optional;

/** 共享停止、配对读取与铃声试听取消的强类型边界契约（纯 Java 17）。 */
interface SharingStopContract {
    record PairingSnapshot(
            RedesignContract.PairingReadStatus status,
            int deviceCount,
            Optional<String> errorCode) {
        public PairingSnapshot {
            if (status == null || deviceCount < 0) {
                throw new IllegalArgumentException("pairingSnapshot");
            }
            errorCode = errorCode == null ? Optional.empty() : errorCode;
            if (status == RedesignContract.PairingReadStatus.PAIRED && deviceCount == 0) {
                throw new IllegalArgumentException("paired_without_devices");
            }
            if (status == RedesignContract.PairingReadStatus.UNPAIRED && deviceCount != 0) {
                throw new IllegalArgumentException("unpaired_with_devices");
            }
            if (status == RedesignContract.PairingReadStatus.READ_FAILED && errorCode.isEmpty()) {
                throw new IllegalArgumentException("missing_error_code");
            }
        }
    }

    record MicrophoneStopReport(
            boolean leaseMatched,
            boolean preferenceSaved,
            boolean captureReleased,
            RedesignContract.StopFault fault,
            DeskContract.Use phaseAfter) {
        public MicrophoneStopReport {
            if (fault == null || phaseAfter == null) {
                throw new IllegalArgumentException("microphoneStopReport");
            }
            if (!leaseMatched && (preferenceSaved || captureReleased)) {
                throw new IllegalArgumentException("stale_lease_must_not_mutate");
            }
        }
    }

    record ProjectionStopReport(
            DeskContract.StopResult result,
            DeskContract.Use phaseAfter) {
        public ProjectionStopReport {
            if (result == null || phaseAfter == null) {
                throw new IllegalArgumentException("projectionStopReport");
            }
        }
    }

    interface PreviewHandle {
        void stop();
        boolean isActive();
    }

    interface StopController {
        MicrophoneStopReport stopMicrophone(RedesignContract.LeaseRef expected);
        MicrophoneStopReport retryMicrophonePreferenceOff();
        ProjectionStopReport stopProjection(DeskContract.SessionKey expected);
    }
}
```

### 2.3 核心状态流转契约（锁死无歧义决策顺序）

1. **首页 Hero 状态优先级（从高到低互斥判定）**：
   - `master == NO` → `PAUSED`（「工位已暂停」，`activeVisual=false`，`showRoutes=false`，`guidance="查看连接设置"`）
   - `pairingStatus == READ_FAILED` → `PAIR_UNKNOWN`（「配对状态待确认」，`activeVisual=false`，`showRoutes=true`）
   - `pairingStatus == UNPAIRED` → `UNPAIRED`（「配对你的 Mac」，`activeVisual=false`，`showRoutes=false`，`guidance="在 Mac 上打开「手机工位」"`）
   - `local == ONLINE || remote == ONLINE` → `CONNECTED`（「已连接 Mac」，`activeVisual=true`，`showRoutes=true`）
   - `local == CHECKING || remote == CHECKING` → `CHECKING`（「正在确认连接」，`activeVisual=false`，`showRoutes=true`）
   - 其余（已配对但两路未在线且未检查）→ `DISCONNECTED`（「连接已断开」，`activeVisual=false`，`showRoutes=true`；**严禁诱导重配**）
2. **首页主动作优先级（从高到低互斥判定）**：
   - `sending.isPresent() && sending.phase == AWAITING` → `WAIT_DELIVERY`（「等待 Mac 确认」，`CLOCK`）
   - `master == NO` → `RESUME_STATION`（「恢复工位」，`PLAY`，`showPause=false`）
   - `pairingStatus == UNPAIRED` → `PAIR_DEVICE`（「配对电脑」，`PAIR`）
   - `pairingStatus == READ_FAILED` → `RELOAD_PAIRING`（「重读配对记录」，`RETRY`）
   - `journalStatus == FAILED || journalStatus == DAMAGED` → `RELOAD_JOURNAL`（「重读发送记录」，`RETRY`）
   - `targets.availability() == READY && !targets.choices().isEmpty()` → **`SEND_FILE`（「发送文件」，`SEND`）**（无论单目标还是多目标，均打开选文件后由 `ShareActivity` 处理单/多目标确认，彻底消除「接收电脑」按钮误跳连接设置）
   - `(local == ONLINE || remote == ONLINE)` 但 `targets.choices().isEmpty()` → `CHECK_TARGETS`（「检查接收端」，`RETRY`，且显示 `noTargetHint="已连上电脑，暂时没有可接收文件的设备。"`）
   - 其余 → `CHECK_CONNECTION`（「检查连接」，`RETRY`）
3. **麦克风停止状态流转**：
   - `ACTIVE` + 点击停止（绑定渲染快照 `LeaseRef`）→ UI 置 `DISABLED_STOPPING`（按钮禁用防连点）→ 调用 `MicrophoneProvider.stopOwnedReport(ctx, expected)`：
     - `leaseMatched == false` → `StopFault.STALE`，零写入、不关新会话，Toast「共享会话已更新，请核对后再停止」，立刻重新采样刷新 UI；
     - `leaseMatched == true && !preferenceSaved` → `StopFault.PREFERENCE_SAVE_FAILED`，若 `captureReleased` 已释放在 UI 展示 `micSaveNudge`（「麦克风已停止，共享开关未保存。重试保存」），用户点重试只调 `retryMicrophonePreferenceOff()`；
     - `leaseMatched == true && preferenceSaved && !captureReleased` → `StopFault.RELEASE_UNVERIFIED`，UI 保持 `VERIFY_STOP` 行并切为「核对」按钮；
     - `leaseMatched == true && preferenceSaved && captureReleased` → `StopFault.NONE` / `Use.STOPPED`，收起共享条并 Toast「麦克风已停止，共享已关闭」。

---

## 第 3 节：兼容与迁移策略

1. **三页签回退开关零破坏保留**：
   - `StationDesk.HOME_PANE`、`StationDesk.CAPABILITY_PANE`、`StationDesk.HISTORY_PANE` 三个布尔常量保持为 `true` 且不删除旧卡片降级视图。
   - 若真机窗口或 TalkBack 验收中任一新页面阻断主操作或读屏，将对应常量改回 `false` 重新执行 `./lib/android/build.sh` 即可在 30 秒内回退该页视图，而 Task 01/02/04 修复的配对三态、租约停止、铃声停播与本机待核对安全护栏继续生效。
2. **既有接口向后兼容 Adapter（不改现有测试与调用方）**：
   - `LinkGrants.java`：**保留** `List<LocalLink.Device> devices()` 原方法签名供 `LinkPairDesk` 与 `FileMcpService.openDirect()` 零改动调用；新增 `SharingStopContract.PairingSnapshot snapshot()` 供 `DeskFacts` 精确区分 `PAIRED / UNPAIRED / READ_FAILED`。
   - `MicrophoneProvider.java`：**保留** `int stopOwned(Context, String, UUID, long)` 供既有通知栏停止广播与单测调用；新增 `stopOwnedReport(...)`、`retryPreferenceOff(Context)` 和 `Optional<RedesignContract.LeaseRef> sampleLease()` 供新 UI 使用；**废弃但暂不删除** `stopCurrent()`（确保旧代码若回退仍可编译，但 `HomePane` 严禁再调用）。
   - `ProjectionSessions.java`：**保留** `closeNow(String)` 与 `stop(SessionKey)`；新增 `stopReport(SessionKey)` 供 `HomePane` 拿到精确结果与 `phaseAfter`。
   - `AlertSound.java`：**保留** `int play(Context, AlertSoundPlan)` 供后台找手机/提醒播报调用；新增 `SharingStopContract.PreviewHandle startPreview(Context, AlertSoundPlan)` 专供 `AlertToneActivity` 试听与离页取消。
   - `StationChrome.java`：**保留**既有 `card()`、`action()`、`statusLinkRow()`、`switchRow()` 给二级设置页（`ConnectionActivity`、`RemoteActivity` 等）及回退旧视图复用；**新增**留白版专用构建方法（`sectionHeader()`、`primarySecondaryBar()`、`sharingStrip()`、`nudgeBanner()`、`borderlessRow()`、`enableIconTabs()`），避免波及无关页面。
3. **版本标识迁移**：
   - 将 `lib/android/AndroidManifest.xml` 中 `android:versionCode` 和 `android:versionName` 从 `84` 递增至 `85`，彻底解决当前手机安装 `f676ce8` 与 `main` 版本号同为 `84` 无法分辨的问题。无 SharedPreferences / SQLite / 磁盘 schema 迁移，覆盖安装平滑保留全部已配对设备与能力选择。
4. **回滚触发条件（任一触发即阻断放行或触发单页开关回退）**：
   - `./scripts/check.sh --scope java,python` 或 `./lib/android/build.sh` 任意子项非零退出；
   - `lib/test_ui_contract.py` 任一浅/深色对比度低于 `4.5:1`（非文本轮廓低于 `3.0:1`）；
   - 真机 `200%` 字号或 `320dp` 窄屏下，首页活跃共享停止入口被挤出首屏或无法点击；
   - 真机或自动化测试复现：已配对断线诱导重配、旧按钮误停新会话、回执异常吞掉本机待核对记录、发送页面出现重发按钮、离页铃声试听不止。

---

## 第 4 节：原子化执行任务单（Task 01 ~ Task 14）

> 严格按依赖拓扑编号；严禁跳步或合并无关修改。

### Task 01：落地纯 Java 契约与静态测试骨架
- **文件清单**：
  - `[NEW] lib/android/src/dev/phonestation/RedesignContract.java`
  - `[NEW] lib/android/src/dev/phonestation/SharingStopContract.java`
  - `[MODIFY] lib/android/build.sh`（将两份新契约加入 policy `javac` 编译列表）
- **前置依赖**：无
- **精确改造指令**：
  1. 按第 2.1 节与第 2.2 节原文完整写入 `RedesignContract.java` 与 `SharingStopContract.java`，不得删减任何构造期参数校验与 `resend_forbidden` / `stale_lease_must_not_mutate` / `paired_without_devices` 断言。
  2. 在 `lib/android/build.sh` 的 policy `javac --release 17` 列表中，紧跟 `DeskContract.java` / `SendContract.java` 之后加入 `$here/src/dev/phonestation/RedesignContract.java` 和 `$here/src/dev/phonestation/SharingStopContract.java`。
  3. **异常处理与降级**：所有 record 构造遇非法输入抛 `IllegalArgumentException`，集合与 `Optional` 参数为 `null` 时按契约自动归一为空集合 / `Optional.empty()`。
- **可执行验收标准**：
  - `./scripts/check.sh --scope java` 退出码 `0`。

### Task 02：修复配对三态快照、投屏停止报告与麦克风租约/保存分离接口
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/LinkGrants.java`
  - `[MODIFY] lib/android/src/dev/phonestation/ProjectionSessions.java`
  - `[MODIFY] lib/android/src/dev/phonestation/MicrophoneProvider.java`
  - `[NEW] lib/android/test/SharingStopBoundaryTest.java`
  - `[MODIFY] lib/android/build.sh`（登记 `SharingStopBoundaryTest.java` 编译与运行）
- **前置依赖**：`Task 01`
- **精确改造指令**：
  1. **`LinkGrants.java`**：新增方法 `SharingStopContract.PairingSnapshot snapshot()`：
     - 读取 `file` 的所有非空行并做 Base64 解码；
     - 成功且列表非空 → 返回 `new PairingSnapshot(PAIRED, allowed.size(), Optional.empty())`；
     - 成功且列表为空 → 返回 `new PairingSnapshot(UNPAIRED, 0, Optional.empty())`；
     - 捕获 `IOException | IllegalArgumentException | RuntimeException` → **严禁返回空列表冒充未配对**，必须返回 `new PairingSnapshot(READ_FAILED, 0, Optional.of(error.getClass().getSimpleName()))`。
     - 原 `devices()` 方法签名与降级行为保持不变，不影响既有调用方。
  2. **`ProjectionSessions.java`**：新增方法 `static SharingStopContract.ProjectionStopReport stopReport(DeskContract.SessionKey expected)`：
     - 若 `expected == null`，返回 `new ProjectionStopReport(DeskContract.StopResult.STALE, usage().phase())`；
     - 调用既有 `DeskContract.StopResult res = stop(expected)`，在 `LOCK` 下读取当前 `phaseAfter = usage().phase()` 并封装返回。
  3. **`MicrophoneProvider.java`**：
     - 新增 `static Optional<RedesignContract.LeaseRef> sampleLease()`：在 `LOCK` 下先调用 `expireIfPending(SystemClock.elapsedRealtime())`，若 `LEASE.hasActive()` 且 `LEASE.activeId() != null && LEASE.instance() != null`，返回 `Optional.of(new RedesignContract.LeaseRef(DeskContract.Media.MICROPHONE, LEASE.activeId(), LEASE.instance(), LEASE.epoch()))`，否则返回 `Optional.empty()`；
     - 新增 `static boolean isVerifyStop()`：在 `LOCK` 下返回 `LEASE.verifyStop()`；
     - 新增 `static SharingStopContract.MicrophoneStopReport stopOwnedReport(Context context, RedesignContract.LeaseRef expected)`：
       - 若 `expected == null || expected.media() != DeskContract.Media.MICROPHONE`，直接返回 `new MicrophoneStopReport(false, false, false, StopFault.STALE, DeskContract.Use.IDLE)`；
       - 在 `LOCK` 下调 `MicrophoneLease.Stop claim = LEASE.claimStop(expected.id(), expected.instance(), expected.epoch())`：
         - 若 `claim.code == STALE` → 返回 `MicrophoneStopReport(false, false, false, StopFault.STALE, LEASE.isRecording() ? ACTIVE : IDLE)`（**零偏好写入、零 writer 关闭**）；
         - 若 `claim.code == ALREADY_REQUESTED` → 返回 `MicrophoneStopReport(true, false, false, StopFault.ALREADY_REQUESTED, DeskContract.Use.STOPPING)`；
       - 若 `ACCEPTED`：先在 `LOCK` 下释放采集器（`cleanupWriterLocked(context)` 得 `released = (activeWriter == null)`），再在锁外写偏好 `saved = context != null && StationFeatures.commitMicrophone(context, false)`（注意：捕获 `RuntimeException` 置 `saved = false`），再入锁二次校验 `LEASE.same(...)` 并调用 `LEASE.finishStop(saved, released)`：
         - `saved && released` → `MicrophoneStopReport(true, true, true, StopFault.NONE, STOPPED)`；
         - `!saved && released` → 释放录制但不吞掉偏好失败：返回 `MicrophoneStopReport(true, false, true, StopFault.PREFERENCE_SAVE_FAILED, STOPPED)`（并在 `LOCK` 下清除录制状态但标记待重试保存，避免麦克风继续录制）；
         - `saved && !released` → 返回 `MicrophoneStopReport(true, true, false, StopFault.RELEASE_UNVERIFIED, VERIFY_STOP)`；
         - `!saved && !released` → 返回 `MicrophoneStopReport(true, false, false, StopFault.PREFERENCE_SAVE_FAILED, VERIFY_STOP)`。
     - 新增 `static SharingStopContract.MicrophoneStopReport retryPreferenceOff(Context context)`：仅当当前无活跃录制时执行 `StationFeatures.commitMicrophone(context, false)`，成功返回 `(true, true, true, NONE, STOPPED)`，失败返回 `(true, false, true, PREFERENCE_SAVE_FAILED, STOPPED)`；绝不误动活跃新租约。
  4. **`SharingStopBoundaryTest.java`**：编写纯 Java 单测覆盖：`LinkGrants.snapshot()` 的有效文件 / 空文件 / 损坏 Base64 / 不存在路径（通过 `Files` 临时目录测试）、`ProjectionSessions.stopReport()` 的匹配/过期/重复停止、`SharingStopContract` 与 `RedesignContract` 构造不变量（含 `allowResend=true` 必抛异常）。
- **可执行验收标准**：
  - `./scripts/check.sh --scope java` 退出码 `0`（包含 `SharingStopBoundaryTest` 通过且 `require_android_inventory` 通过）。

### Task 03：实现纯 Java「留白版」视图投影策略 `VisualPolicy` 与 32 场景全覆盖单测
- **文件清单**：
  - `[NEW] lib/android/src/dev/phonestation/VisualPolicy.java`
  - `[NEW] lib/android/test/VisualPolicyTest.java`
  - `[MODIFY] lib/android/build.sh`（登记 `VisualPolicy.java` 与 `VisualPolicyTest.java`）
- **前置依赖**：`Task 01`
- **精确改造指令**：
  1. 实现 `final class VisualPolicy implements RedesignContract.Projector`（单例 `VisualPolicy.INSTANCE`，零 `android.*` 导入，纯函数无静态可变状态）。
  2. **`projectHome(HomeInput input)` 必须精确实现**：
     - `urgentFirst = input.viewport().isUrgentFirst()`（`fontScale >= 1.95f`）；
     - Hero 标题、徽章与线路严格遵循第 2.3 节优先级；本地线路标签按 `LocalTransport`：`ONLINE` + `USB` → `"USB 在线"`/`LOCAL_USB`，`ONLINE` + `WIFI` → `"无线在线"`/`LOCAL_WIFI`，`ONLINE` + `UNKNOWN` → `"本地在线"`/`LOCAL_GENERIC`，`CHECKING` → `"本地待确认"`/`CHECKING`/`ATTENTION`，其余 → `"本地已断开"`/`OFFLINE`/`NEUTRAL`；远程线路：`ONLINE` → `"远程在线"`/`REMOTE_ONLINE`/`POSITIVE`，`CHECKING` → `"远程待确认"`/`CHECKING`/`ATTENTION`，`UNCONFIGURED`/`DISABLED` → `"远程未配置"`/`UNCONFIGURED`/`NEUTRAL`，其余 → `"远程已断开"`/`OFFLINE`/`NEUTRAL`。
     - 主动作严格遵循第 2.3 节优先级；当 `master != NO` 时 `showPause = true`；若存在活跃麦克风/投屏或等待发送确认，置 `pauseNeedsConfirm = true` 并拼接精确影响文案（含「暂停会中断连接，保留你的能力开关。」及按需追加的麦克风释放/投屏核对/已写出文件核对说明）。
     - `activeSharing`：**遍历全部活跃共享，严禁 `break` 截断**！麦克风条目与投屏条目按「麦克风优先，其次投屏」依次加入列表：
       - 麦克风：`micVerifyStop` → 标题 `"麦克风停止待确认"`、副标题 `"共享已关闭，仍在核对录音状态"`、`SharingAction.VERIFY`、按钮 `"核对"`；`micStopping` → 标题 `"正在停止麦克风"`、`DISABLED_STOPPING`、按钮 `"停止中"`；正常活跃 → 标题 `"正在共享麦克风"`、副标题 `"停止后需重新开启共享"`、`STOP`、按钮 `"停止"`、`actionDescription="停止并关闭麦克风共享"`（**彻底杜绝状态文本与按钮文本重复**）。
       - 投屏：`projectionStopping` → 标题 `"正在停止投屏"`、`DISABLED_STOPPING`、按钮 `"停止中"`；活跃/启动中/确认中 → 标题 `"正在共享屏幕"`（确认中为 `"等待你确认投屏"`、启动中为 `"正在启动投屏"`）、副标题 `"仅结束这次投屏"`、`STOP`、按钮 `"停止"`、`actionDescription="停止本次投屏"`。
     - `micSaveNudge`：当 `!micActive && input.micSaveFailed()` 时生成 `NudgeBanner(ALERT, "麦克风已停止，共享开关未保存。重试保存", ATTENTION, "retryMicSave")`。
     - `pendingSendNudge`：当 `facts.unresolved() > 0` 时生成 `NudgeBanner(CLOCK, "有 " + facts.unresolved() + " 次发送需要核对", ATTENTION, "openActivity")`。
     - `shortcuts`：固定 3 行「共享剪贴板」「通知」「MCP 服务」，使用 `input.shortcuts()` 中的真实状态与色调。
  3. **`projectCapabilities(CapabilityInput input)` 必须精确实现**：
     - 暂停时生成 `pausedNudge = Optional.of(new NudgeBanner(PAUSE, "工位已暂停，点按恢复", ATTENTION, "resume"))`。
     - 按 `DeskPolicy.INSTANCE.group(group)` 生成固定 4 组 12 项，每项映射独立 `IconKey`（`CLIPBOARD / NOTIFY / PROMPT / FOLDER / EDIT / OPEN / CAPTURE / SCREEN / MIC / AWAKE / TORCH / SHELL`，**严禁复用权限图标**）。
     - 敏感能力门控：未开启时点击 `WRITE`（修改文件）、`MICROPHONE`（麦克风共享）、`SHELL`（终端与应用安装）输出 `CapabilityGate.SENSITIVE_CONFIRM`；麦克风处于 `micVerifyStop` 输出 `VERIFY_ACTIVE_MIC`，处于 `micActive` 输出 `STOP_ACTIVE_MIC`，处于 `micSaveFailed` 输出 `RETRY_MIC_SAVE`。
     - 麦克风已开启但未采集时，副文案为 `"已允许请求，当前未使用"`（**绝不把允许等同于正在采集**）。
  4. **`projectActivity(ActivityInput input)` 必须精确实现**：
     - **核心安全不变量**：先独立投影 `localRecovery` 与 `inflightSend`，**无论 `serverHistory.read()` 为 `NOT_READY`、`UNAVAILABLE` 或 `INVALID`，`needsAttention` 中的全部本机待核对记录必须完整保留、绝不返回空！**
     - 当 `localRecovery.status() == FAILED || DAMAGED` 时生成 `localJournalError = NudgeBanner(RETRY, "本机发送记录不可读，重新读取", ATTENTION, "reloadJournal")`，同时下方历史回执仍正常渲染。
     - 当 `serverHistory.read() == UNAVAILABLE || INVALID || NOT_READY` 时，仅在 `receiptError` 输出 `NudgeBanner(RETRY, "暂时读不到回执，重新读取", ATTENTION, "reloadReceipts")`，不清空 `needsAttention`。
     - 所有 `ActivityRowModel` 构造时强制 `allowResend = false`。
     - 当 `localJournalError`、`needsAttention`、`currentSend`、`receiptError` 与全部历史行均为空时，`showEmptyState = true`。
  5. **`VisualPolicyTest.java`**：编写至少 24 组纯 Java 断言用例，覆盖全部 32 类核心与异常状态：双路在线/单路 USB/无线/远程、配对不可读 vs 未配对 vs 已配对断线、多目标发送主按钮仍为「发送文件」、在线无接收端禁发、麦克风+投屏双共享同时渲染且各自绑定租约、停止中防连点、偏好保存失败降级、暂停影响确认、`fontScale=2.0f` 时 `urgentFirst=true`、4 组 12 项专属图标无重复、敏感确认门控、回执失败不遮挡本机待核对、本机记录损坏不遮挡历史回执、空态判定。
- **可执行验收标准**：
  - `./scripts/check.sh --scope java` 退出码 `0`（`VisualPolicyTest` 全部断言通过）。

### Task 04：修复铃声试听离页停播缺陷（闭合 S6-19）
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/AlertSound.java`
  - `[MODIFY] lib/android/src/dev/phonestation/AlertToneActivity.java`
- **前置依赖**：`Task 01`
- **精确改造指令**：
  1. 在 `AlertSound.java` 中新增 `static SharingStopContract.PreviewHandle startPreview(Context context, AlertSoundPlan plan)`：
     - 若 `context == null || plan == null || plan.kind == AlertSoundPlan.SILENT || plan.kind == AlertSoundPlan.MISSING`，返回一个空操作句柄（`isActive() == false`，`stop()` 无副作用）。
     - 否则在专属 `HandlerThread("alert-preview-play")` 上创建 `MediaPlayer` 播放，使用 `AtomicBoolean active = new AtomicBoolean(true)` 与 `AtomicReference<MediaPlayer>` 管理生命周期；设置 30 秒自动停止保护定时器；
     - `PreviewHandle.stop()` 幂等执行：原子将 `active` 置 `false`，向 `HandlerThread` 投递停止/释放 `MediaPlayer`（捕获 `IllegalStateException`/`RuntimeException` 后调用 `release(player)`）并调用 `thread.quitSafely()`；播完或出错回调同样自动释放并退出线程。
  2. 在 `AlertToneActivity.java` 中新增字段 `private SharingStopContract.PreviewHandle activePreview;`：
     - 新增 `stopPreview()`：若 `activePreview != null`，调用 `activePreview.stop()` 并置 `null`；
     - 在 `preview(String stored)` 开始新试听前先调 `stopPreview()`，再调 `AlertSound.startPreview(getApplicationContext(), plan)` 保存句柄；
     - 在 `choose(String stored)` 保存设置时**不再**于 `finish()` 前启动无人托管的试听线程（或仅在独立「试听」按钮触发，选择即保存并 `stopPreview()` 后返回）；
     - 覆写 `onPause()` 与 `onDestroy()`，均无条件调用 `stopPreview()`。
- **可执行验收标准**：
  - `./lib/android/build.sh` 编译打包成功，退出码 `0`；静态检查确认 `AlertToneActivity` 已不再直接 `new Thread(() -> AlertSound.play(...))` 且 `onPause`/`onDestroy` 均调用 `stopPreview()`。

### Task 05：重构 `DeskFacts` 后台采样（真配对三态、双租约快照、无主线程读盘、能力前置映射）
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/DeskFacts.java`
- **前置依赖**：`Task 01`, `Task 02`
- **精确改造指令**：
  1. 新增纯数据结构 `record SampleBundle(DeskContract.Facts facts, RedesignContract.PairingReadStatus pairingStatus, RedesignContract.LocalTransport localTransport, Optional<RedesignContract.LeaseRef> micLease, Optional<RedesignContract.LeaseRef> projectionLease, boolean micVerifyStop, Optional<UUID> firstPendingId, int selectedNotifyApps, boolean notifyPermissionMissing, boolean notifyListenerReady, boolean macReady, boolean serviceAvailable, RedesignContract.ShortcutSummary shortcuts)`（包私有静态 record，零主线程 I/O）。
  2. 新增 `SampleBundle sampleBundle(DeskContract.Tab tab, long revision)`（原有 `sample(Tab, long)` 改为委托 `sampleBundle(tab, revision).facts()` 保持接口完全兼容）：
     - **真实配对态**：调用 `LinkGrants.open(activity.getFilesDir().toPath().resolve("link-grants")).snapshot()` 获取 `PairingSnapshot`（捕获 `IOException | RuntimeException` 映射为 `READ_FAILED`）；`DeskContract.Tri paired` 严格按 `PAIRED -> YES`、`UNPAIRED -> NO`、`READ_FAILED -> UNKNOWN` 赋值——**彻底移除旧版 `DeskFacts.java:34` 用 `host.linked` 充当 `paired` 的错误代码！**
     - **本地传输形态**：从 `HostProbe.current(activity).localTransport` 解析为 `USB / WIFI / UNKNOWN`；
     - **双路共享与租约**：
       - 投屏：从 `ProjectionSessions.usage()` 获取 `DeskContract.Usage` 与 `SessionKey`，构建 `projectionLease`（`epoch=0`）；
       - 麦克风：调用 `MicrophoneProvider.sampleLease()` 与 `MicrophoneProvider.isVerifyStop()`，当录制中或 `verifyStop` 时同时填入 `usage` 与 `micLease`（携带真实 `id, instance, epoch`）；
     - **待核对首项 ID**：在后台读取 `FileMcpService.sendJournal(activity).read()` 时顺带取出首条 `Pending.id()` 放入 `firstPendingId`，**彻底消灭 `HomePane` 在主线程调用 `firstPending()` 读盘的问题**；
     - **常用汇总状态**：在后台调用现有 `ClipboardState` / `PhoneNotifications` / `McpStatus.present(...)` 计算 `ShortcutSummary`（剪贴板、通知、MCP 六态），任一读取抛异常时单字段降级为 `"需检查"`/`Tone.ATTENTION`，不拖垮整轮采样；
     - **能力前置状态**：在 `rows(master)` 中填充各能力基础 `Gate`（系统授权、配置、服务可用性）而非永远传 `Map.of()`；单能力读取异常时该项降级为 `Tri.UNKNOWN`。
- **可执行验收标准**：
  - `./lib/android/build.sh` 编译通过；`grep -n "host\.linked" lib/android/src/dev/phonestation/DeskFacts.java` 返回空（确认已彻底移除用在线态冒充配对态）。

### Task 06：升级浅/深色语义色板与 WCAG 对比度自动化守卫
- **文件清单**：
  - `[MODIFY] lib/android/res/values/colors.xml`
  - `[MODIFY] lib/android/res/values-night/colors.xml`
  - `[MODIFY] lib/test_ui_contract.py`
- **前置依赖**：无
- **精确改造指令**：
  1. 更新 `lib/android/res/values/colors.xml` 为留白版浅色精确值：
     - 既有保留名更新：`held=#FF09694F`、`emphasis=#FF09694F`、`on_held=#FFFFFFFF`、`error=#FFB12734`、`waiting=#FF90540B`、`note_text=#FF14201E`、`note_muted=#FF596764`、`connection_strip=#FFF5F8F6`、`icon_background=#FF1F5EC9`（不变）、`page=#FFFCFDFC`、`card=#FFFFFFFF`、`hairline=#FFE1E8E5`、`well=#FFEDF2F0`、`muted=#FF596764`。
     - 新增留白版语义色：`leaf=#FFD8F3E7`、`rose=#FFFFF0EF`、`soft=#FFF8EACB`、`nav=#FFF5F8F6`、`track=#FF7D8D88`、`lift=#FFFFFFFF`。
  2. 更新 `lib/android/res/values-night/colors.xml` 为留白版深色精确值：
     - 既有保留名更新：`held=#FF89E3C1`、`emphasis=#FF89E3C1`、`on_held=#FF003B2A`、`error=#FFFFACAD`、`waiting=#FFFFCE8B`、`note_text=#FFEEF5F0`、`note_muted=#FFABBDB5`、`connection_strip=#FF16201C`、`icon_background=#FF1F5EC9`（不变）、`page=#FF111816`、`card=#FF1C2823`、`hairline=#FF2F3C38`、`well=#FF23302B`、`muted=#FFABBDB5`。
     - 新增留白版语义色：`leaf=#FF174D3C`、`rose=#FF402528`、`soft=#FF493821`、`nav=#FF16201C`、`track=#FF899B94`、`lift=#FF1C2823`。
  3. 在 `lib/test_ui_contract.py` 的 `test_declared_solid_pairs_meet_text_contrast` 中追加留白版色对断言：`("error", "rose")`、`("waiting", "soft")`、`("emphasis", "leaf")`、`("note_text", "well")`、`("note_text", "lift")`、`("muted", "nav")`、`("emphasis", "nav")`、`("note_text", "rose")`、`("muted", "rose")` 均 `>= 4.5`，以及 `contrast(theme["track"], theme["page"]) >= 3.0`。
- **可执行验收标准**：
  - `./scripts/check.sh --scope python` 退出码 `0`（`test_ui_contract.py` 全量通过）。

### Task 07：补齐原生矢量图标资源与 `HomeHeroView` 设备插画组件
- **文件清单**：
  - `[NEW] lib/android/res/drawable/bg_home_hero_art.xml`
  - `[NEW] lib/android/res/drawable/ic_tab_home.xml`
  - `[NEW] lib/android/res/drawable/ic_tab_capability.xml`
  - `[NEW] lib/android/res/drawable/ic_tab_activity.xml`
  - `[NEW] lib/android/res/drawable/ic_action_send.xml`
  - `[NEW] lib/android/res/drawable/ic_action_retry.xml`
  - `[NEW] lib/android/res/drawable/ic_action_pair.xml`
  - `[NEW] lib/android/res/drawable/ic_status_screen_cast.xml`
  - `[NEW] lib/android/res/drawable/ic_status_file_edit.xml`
  - `[NEW] lib/android/res/drawable/ic_status_file_open.xml`
  - `[NEW] lib/android/res/drawable/ic_status_capture.xml`
  - `[NEW] lib/android/res/drawable/ic_status_awake.xml`
  - `[NEW] lib/android/res/drawable/ic_status_torch.xml`
  - `[NEW] lib/android/res/drawable/ic_status_prompt.xml`
  - `[NEW] lib/android/res/drawable/ic_status_clock.xml`
  - `[NEW] lib/android/res/drawable/ic_status_alert.xml`
  - `[NEW] lib/android/src/dev/phonestation/HomeHeroView.java`
- **前置依赖**：`Task 01`, `Task 06`
- **精确改造指令**：
  1. 新增的 15 个 24dp 线性图标均采用 `viewportWidth="24" viewportHeight="24"`、`strokeWidth="1.8"`、`strokeLineCap="round"`、`strokeLineJoin="round"`、`android:strokeColor="#FF000000"`（由运行时 `setColorFilter` / `tint` 着语义色），路径与 `phone-station-bf5038d0.html` 对应图标语义一致。
  2. `bg_home_hero_art.xml` 为 `242×130` 原创 MacBook + 手机山景矢量插画（仅使用 Android `aapt2` / `minSdk 29` 原生支持的 `<vector>`、`<path>`、`<clip-path>`、`<aapt:attr name="android:fillColor"><gradient .../></aapt:attr>`，严禁使用 Android 不支持的 CSS/SVG filter）。
  3. 创建 `HomeHeroView.java`（继承 `FrameLayout`）：
     - 内部组合 `ImageView`（加载 `bg_home_hero_art`，常规宽 `207dp`、`135%` 字号缩至 `125dp`）与右下角 `35dp` 动态状态圆徽章（带 `3.5dp` `R.color.page` 外描边，按 `HeroBadge` 着色：`CONNECTED -> #087454` + `ic_check`、`PAIR_UNKNOWN -> #996019` + `ic_status_alert`、`CHECKING -> #52655F` + `ic_status_clock`、`PAUSED -> #52655F` + `ic_pause`、`UNPAIRED -> #52655F` + 加号、`DISCONNECTED -> #52655F` + `ic_status_cloud_off`）；
     - 当 `activeVisual == false` 时，对底图 `ImageView` 应用灰度 `ColorMatrixColorFilter`（饱和度 `0f`）并将透明度设为 `0.66f`；
     - 当 `fontScale >= 1.95f`（`200%` 大字号）时隐藏设备插画，改显 `36dp` 圆形线框状态徽章，防止挤压首屏空间；
     - 整个 `HomeHeroView` 设为 `IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS`（由外层可点击中枢按钮统一播报完整 `accessibilityLabel`）。
- **可执行验收标准**：
  - `./lib/android/build.sh` 的 `aapt2 compile`、`aapt2 link`、`javac`、`d8 --min-api 29` 全流程通过，退出码 `0`。

### Task 08：扩展 `StationChrome` 留白版基础组件库与图标+胶囊底栏
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/StationChrome.java`
  - `[MODIFY] lib/android/src/dev/phonestation/MainActivity.java`
- **前置依赖**：`Task 06`, `Task 07`
- **精确改造指令**：
  1. 在 `StationChrome.java` 中保留所有既有组件方法（保证 `ConnectionActivity` 等二级页及回退开关零破坏），并新增以下留白版组件原语：
     - `int iconRes(RedesignContract.IconKey key)` 与 `int toneColor(RedesignContract.Tone tone)` 映射表；
     - `LinearLayout framelessContainer()`：无外框卡片、无阴影、`R.color.page` 背景、水平内边距按 `Viewport.horizontalMarginDp()`（`22dp / 16dp / 12dp`）自适应；
     - `TextView sectionLabel(LinearLayout parent, String title)`：`13sp` `R.color.muted`，`heading(view)` 标为无障碍标题，顶距 `14dp`、底距 `4dp`；
     - `LinearLayout actionPairBar(LinearLayout parent)` + `pillButton(String label, int iconRes, boolean primary, View.OnClickListener listener)`：高度 `>= 52dp`、圆角 `16dp`、主按钮背景 `R.color.held` + 前景 `R.color.on_held`、次按钮背景 `R.color.well` + 前景 `R.color.note_text`；正常字号按 `1.75f : 1f` 横排（间距 `11dp`），`fontScale > 1.3f` 或宽度 `<= 274dp` 自动切单列全宽堆叠；
     - `LinearLayout sharingContainer(LinearLayout parent)` + `addSharingRow(...)`：`R.color.rose` 圆角 `16dp` 容器，每条活跃共享最小高 `70dp`，左 `22dp` `R.color.error` 图标、中主副标题（`14sp` SemiBold `note_text` + `12sp` `muted`）、右独立停止按钮（最小 `64dp × 48dp`，红色小方块 + 文字，带显式 `contentDescription`，禁用态透明度 `0.67f` 且不可点击）；多条共享间画淡红分割线；
     - `Button nudgeBanner(LinearLayout parent, int iconRes, String label, View.OnClickListener listener)`：`R.color.soft` 底色、`R.color.waiting` 图标与文字、圆角 `14dp`、最小高 `54dp`、右箭头；
     - `BorderlessRow borderlessRow(LinearLayout parent, int iconRes, String title, String sub, String tail, int tailColor, boolean showDivider, View.OnClickListener listener)`：最小高 `61dp`（活动页可设 `68dp`）、左 `21dp` 图标、无框点击水波纹、左缩进 `36dp` `R.color.hairline` 细线；大字号下自动将 `tail` 换行到标题下方左对齐（缩进 `35dp`）；
     - `Switch` 样式增强：确保关闭态轨道描边使用 `R.color.track`（对比度 `3.41:1`），开启态轨道使用 `R.color.held`、滑块使用 `R.color.on_held`，触控区 `>= 54dp × 48dp`；
     - `void enableIconTabs(String[] labels, int[] icons, IntConsumer select)`：底栏背景 `R.color.nav`，每个页签最小高 `57dp`，上方 `56dp × 30dp` 圆角 `22dp` 胶囊（选中填 `R.color.leaf`，未选中透明）居中放 `22dp` 图标，下方 `12sp` 标签（选中 `R.color.emphasis` Bold，未选中 `R.color.muted`）；切换页签时更新 `setSelected` 与 `contentDescription`（`name + "，已选中"`），**不再无条件调用 `button.requestFocus()` 避免打断 TalkBack 阅读流**，仅在键盘焦点原本就在底栏时保持焦点。
  2. 在 `MainActivity.java:133` 将 `ui.enableTabs(new String[] {"首页", "能力", "活动"}, desk::show)` 升级为 `ui.enableIconTabs(new String[] {"首页", "能力", "活动"}, new int[] {R.drawable.ic_tab_home, R.drawable.ic_tab_capability, R.drawable.ic_tab_activity}, desk::show)`。
  3. 严守 `StationChrome.Metrics.touch = 48` 常量不改名（`lib/test_ui_contract.py:171` 显式校验该常量字符串）。
- **可执行验收标准**：
  - `./lib/android/build.sh` 与 `./scripts/check.sh --scope python` 均退出码 `0`。

### Task 09：按「留白版」全面重构 `HomePane`（完成 MVP Spike 核心呈现）
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/HomePane.java`
- **前置依赖**：`Task 02`, `Task 03`, `Task 05`, `Task 07`, `Task 08`
- **精确改造指令**：
  1. 移除旧版 `ui.card()` 巨型外框与四个全宽堆叠按钮，改用 `ui.framelessContainer()` 承载首页。
  2. `render()` 后台线程调用 `facts.sampleBundle(DeskContract.Tab.HOME, token)`，回到主线程后先核对 `activity.isDestroyed() || token != revision.get()`，构造 `RedesignContract.HomeInput`（从当前 `Resources.getConfiguration()` 读取 `screenWidthDp` 与 `fontScale`），调用 `VisualPolicy.INSTANCE.projectHome(input)` 得到 `HomeViewModel` 并渲染：
     - **200% 大字号重排**：当 `vm.urgentFirst() == true` 时，将「实时共享条 + 麦克风保存失败重试条」渲染在顶部连接中枢与主操作栏之前；否则按「连接中枢 → 主次操作栏 → 实时共享条 → 异常提示 → 常用 3 行」顺序渲染。
     - **连接中枢**：`HomeHeroView` + `24sp` 标题（右附微弱箭头，点击跳转 `ConnectionActivity`）+ 双线路图标短标签行（每条线路最小 `48dp` 高，点击弹出轻量 `StationDialog` 展示该通道说明并提供「连接设置 / 重新检查」入口）。
     - **主次操作栏**：主按钮按 `vm.actions().primaryIntent()` 精确路由：
       - `SEND_FILE` → `((MainActivity) activity).startPick()`（单/多目标均进入文件选择再由 `ShareActivity` 完成确认）；
       - `WAIT_DELIVERY` → 若有 `inflight` 则打开 `ShareActivity.pending(activity, id)`；
       - `RESUME_STATION` → 后台执行 `StationFeatures.setMaster(activity, true)` 并刷回 UI；
       - `PAIR_DEVICE` → 打开 `PairingActivity`；
       - `RELOAD_PAIRING` / `RELOAD_JOURNAL` → 触发一次新的 `render()` 后台重读并 Toast 反馈；
       - `CHECK_TARGETS` / `CHECK_CONNECTION` → 打开 `ConnectionActivity`。
       - 次按钮「暂停」：若 `vm.actions().pauseNeedsConfirm()` 为 `true`，先弹 `StationDialog.confirm(activity, R.drawable.ic_pause, "暂停工位？", msg, "取消", "暂停工位", true, this::executePause)`（危险确认默认聚焦「取消」）；否则直接后台执行 `executePause()`。
     - **多路实时共享条**：遍历 `vm.activeSharing()` 全量渲染每一项，点击「停止」时：
       - 先立即将本地 `micStopping`/`projectionStopping` 置 `true` 并重绘（按钮禁用防连点）；
       - 麦克风项：后台调用 `MicrophoneProvider.stopOwnedReport(activity, item.lease().orElse(null))`，依据返回 `StopFault` 精确更新 `micSaveFailed` 状态并 Toast（`STALE` → `"共享会话已更新，请核对后再停止"`；`NONE` → `"麦克风已停止，共享已关闭"`；`PREFERENCE_SAVE_FAILED` → 显示 `micSaveNudge`；`RELEASE_UNVERIFIED` → 保持待核对态）；
       - 投屏项：后台调用 `ProjectionSessions.stopReport(item.lease().map(LeaseRef::toSessionKey).orElse(null))`，依据返回 `StopResult` 提示并刷新；
       - 点击 `micSaveNudge` 仅后台调用 `MicrophoneProvider.retryPreferenceOff(activity)`，成功则清除失败标志并 Toast `"共享开关已关闭"`。
     - **待核对提醒条**：点击跳转活动页签（或传入 `StationDesk` 回调切换到 `ACTIVITY` 页签），彻底删除旧 `firstPending()` 主线程磁盘读取。
     - **「常用」分区**：用 `borderlessRow` 渲染「共享剪贴板」「通知」「MCP 服务」，右侧展示 `vm.shortcuts()` 真实状态与色调，彻底移除旧版末尾孤立的 `"开启后仅影响本地 MCP"` 段落。
  3. **异常降级**：若 `sampleBundle` 抛出异常返回 `null`，页面不崩溃，连接标题降级为 `"暂时无法确认"`，主按钮降级为 `"检查连接"`，保留设置与常用入口可用。
- **可执行验收标准**：
  - `./lib/android/build.sh` 与 `./scripts/check.sh --scope java,python` 退出码 `0`；
  - `grep -n "stopCurrent\|closeNow\|firstPending" lib/android/src/dev/phonestation/HomePane.java` 返回空。

### Task 10：按「留白版」重构 `CapabilityPane`（去 12 个冗余大按钮，接专属图标与敏感确认）
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/CapabilityPane.java`
- **前置依赖**：`Task 03`, `Task 05`, `Task 08`
- **精确改造指令**：
  1. 移除旧版 `ui.card()` 与循环中硬编码的 `ic_status_permission` 和 12 个全宽 `"处理" + label` 按钮，改用 `ui.framelessContainer()`。
  2. 后台调用 `facts.sampleBundle(DeskContract.Tab.CAPABILITIES, token)`，经 `VisualPolicy.INSTANCE.projectCapabilities(...)` 投影出 `CapabilityViewModel`：
     - 若存在 `pausedNudge`，在顶部展示「工位已暂停，点按恢复」提醒条，点击后台恢复总开关；
     - 渲染 4 组 12 项无框细线列表行：每行左侧显示专属 `IconKey` 图标，点击行主体跳转对应详情页（`CLIPBOARD -> ClipboardActivity`、`NOTIFICATIONS -> NotificationActivity`，其余打开 `PermissionActivity` 携带 `feature` extra）；右侧挂载原生 `Switch`（只改偏好选择，严禁因缺权限自动重置用户的已选状态）。
  3. **开关交互门控（严格按 `item.toggleGate()` 分发）**：
     - 当用户尝试开启带 `SENSITIVE_CONFIRM` 的能力（`files.write` / `microphone` / `shell`）时，先将开关回弹为关闭，弹出 `StationDialog.confirm(...)` 展示具体风险说明（如「允许电脑修改文件。永久删除的文件不会进入回收站。」），仅在用户点击确认后调用 `save(key, true)`；
     - 当麦克风开关处于 `STOP_ACTIVE_MIC` 时，调用 `MicrophoneProvider.stopOwnedReport(...)` 走租约停止而非裸写偏好；处于 `RETRY_MIC_SAVE` 时调用 `retryPreferenceOff(...)`；
     - `save(key, on)` 保存失败时在对应行副文案显示 `"设置未保存，请重试。"`（`Tone.ATTENTION`）并重读状态复位开关，不静默吞错。
- **可执行验收标准**：
  - `./lib/android/build.sh` 退出码 `0`；`grep -n '"处理"' lib/android/src/dev/phonestation/CapabilityPane.java` 返回空。

### Task 11：按「留白版」重构 `HistoryPane`（彻底隔离回执异常与本机待核对记录）
- **文件清单**：
  - `[MODIFY] lib/android/src/dev/phonestation/HistoryPane.java`
- **前置依赖**：`Task 03`, `Task 08`
- **精确改造指令**：
  1. 移除旧版 `ui.card()` 和 `ui.action()` 全宽按钮列表，改用 `ui.framelessContainer()` 与 `borderlessRow`（行高 `68dp`）。
  2. 后台线程并行独立读取两路来源并构造 `RedesignContract.ActivityInput`：
     - 回执库：`ActivityLog.history(ActivityLog.receiptRoot, null, token)`（异常降级为 `Read.UNAVAILABLE`）；
     - 本机发送日志：`FileMcpService.sendJournal(activity).read()`（异常降级为 `new SendContract.Recovery(StoreResult.FAILED, List.of())`）；
     - 在途发送：`ShareActivity.inflight(activity)`；
     - 计算本机当日零点 `todayStartMillis` 与昨日零点 `yesterdayStartMillis`。
  3. 回到主线程调用 `VisualPolicy.INSTANCE.projectActivity(input)` 并按区域渲染：
     - 若 `vm.showEmptyState()` 为 `true`：展示空态文案 `"暂无活动。发送文件或使用手机能力后，可以在这里核对结果。"` 与 `"回到首页"` 次按钮；
     - **「需要处理」置顶区**：渲染 `localJournalError` 重试条（如有）、全部 `needsAttention` 本机待核对行（标时间、来源、线路与琥珀色「待核对」）及 `currentSend`；
     - **「操作回执」或「今天 / 昨天 / 更早」区**：若存在 `receiptError`，仅在此区域渲染「暂时读不到回执，重新读取」提醒条（点击 `load()` 重读），**绝不影响上方「需要处理」区的可见性与点击**；否则分组渲染历史回执行；
     - **详情视图约束**：点开本机待核对行进入 `ShareActivity.pending(activity, uuid)`（或页内详情仅提供「我已核对，移除提示」+ 危险确认弹窗），点开历史回执行仅提供「核对结果」（只读原编号，不重做原操作）；**严禁在任何分支出现「重发」按钮**。
- **可执行验收标准**：
  - `./lib/android/build.sh` 与 `./scripts/check.sh --scope java` 退出码 `0`；检查 `HistoryPane.paint()` 在 `server.read() != OK` 时不再跳过 `needsAttention` 渲染。

### Task 12：补齐中英国际化词典 `app/i18n/en.json`（覆盖全部 67 条留白版新增文案）
- **文件清单**：
  - `[MODIFY] app/i18n/en.json`
  - `[MODIFY] lib/android/test/StationTextTest.java`（增加留白版核心新文案与 `{0}` 占位符英文翻译断言）
- **前置依赖**：`Task 03`, `Task 09`, `Task 10`, `Task 11`
- **精确改造指令**：
  1. 在 `app/i18n/en.json` 中按字母/分组顺序补齐所有留白版新增的 67 条中文词条（禁止重复 key，禁止漏配 `{0}` 占位符，**严格遵守 `test_ui_contract.py` 规则：凡含「核对 / 待核对」的词条一律译为 `Verify` / `Needs verification`，严禁译为 `Retry`**）：
     - 连接中枢与线路：`已连接 Mac` → `Connected to Mac`、`连接已断开` → `Disconnected`、`配对你的 Mac` → `Pair your Mac`、`配对状态待确认` → `Pairing status needs verification`、`正在确认连接` → `Checking connection`、`工位已暂停` → `Station paused`、`本地在线` → `Local online`、`远程在线` → `Remote online`、`USB 在线` → `USB online`、`无线在线` → `Wi-Fi online`、`本地已断开` → `Local disconnected`、`远程已断开` → `Remote disconnected`、`本地待确认` → `Local checking`、`远程待确认` → `Remote checking`、`远程未配置` → `Remote not configured`、`在 Mac 上打开「手机工位」` → `Open Phone Station on Mac`、`查看连接设置` → `View connection settings`。
     - 主动作与实时共享：`发送文件` → `Send file`、`恢复工位` → `Resume station`、`配对电脑` → `Pair computer`、`重读配对记录` → `Reload pairing records`、`重读发送记录` → `Reload send records`、`检查接收端` → `Check receivers`、`正在共享麦克风` → `Sharing microphone`、`停止后需重新开启共享` → `Turn sharing back on to use again`、`正在停止麦克风` → `Stopping microphone`、`麦克风停止待确认` → `Microphone stop needs verification`、`共享已关闭，仍在核对录音状态` → `Sharing is off; verifying recording state`、`仅结束这次投屏` → `Ends only this screen session`、`正在停止投屏` → `Stopping screen share`、`停止中` → `Stopping`、`麦克风已停止，共享开关未保存。重试保存` → `Microphone stopped, but sharing switch was not saved. Retry saving`、`已连上电脑，暂时没有可接收文件的设备。` → `Connected, but no computer is ready to receive files.`、`有 {0} 次发送需要核对` → `{0} sends need verification`、`暂停工位？` → `Pause station?`、`暂停工位` → `Pause station`、`共享会话已更新，请核对后再停止` → `Sharing session changed; verify before stopping`、`麦克风已停止，共享已关闭` → `Microphone stopped and sharing turned off`、`本次投屏已停止` → `Screen share stopped`、`共享开关已关闭` → `Sharing switch turned off`。
     - 常用、能力与活动：`常用` → `Quick access`、`同步就绪` → `Sync ready`、`工位已暂停，点按恢复` → `Station paused. Tap to resume`、`设备与高级` → `Device & advanced`、`手机通知发到 Mac` → `Phone notifications to Mac`、`读取文件` → `Read files`、`修改文件` → `Modify files`、`在手机上打开文件` → `Open files on phone`、`麦克风共享` → `Microphone sharing`、`终端与应用安装` → `Terminal & app install`、`包括永久删除` → `Includes permanent deletion`、`已允许请求，当前未使用` → `Allowed on request; not in use`、`需要增强授权` → `Requires enhanced permission`、`已选中 · 工位已暂停` → `Enabled · Station paused`、`正在共享` → `Sharing now`、`已停止，开关未保存` → `Stopped; switch not saved`、`本次发送` → `Current send`、`操作回执` → `Action receipts`、`今天` → `Today`、`昨天` → `Yesterday`、`更早` → `Earlier`、`本机发送记录不可读，重新读取` → `Local send records unreadable. Reload`、`暂时读不到回执，重新读取` → `Receipts unavailable. Reload`、`待核对` → `Needs verification`、`本机记录` → `Local record`、`暂无活动。发送文件或使用手机能力后，可以在这里核对结果。` → `No activity yet. Send a file or use phone capabilities to verify results here.`、`回到首页` → `Back to Home`。
  2. 在 `StationTextTest.java` 新增断言覆盖 `"有 2 次发送需要核对"` → `"2 sends need verification"`、`"已连接 Mac"` → `"Connected to Mac"`、`"待核对"` → `"Needs verification"`。
- **可执行验收标准**：
  - `./scripts/check.sh --scope python,java` 退出码 `0`（`test_ui_localization.py`、`test_ui_contract.py`、`StationTextTest` 全量通过）。

### Task 13：递增 Android 版本标识并更新验收台账文档
- **文件清单**：
  - `[MODIFY] lib/android/AndroidManifest.xml`
  - `[MODIFY] docs/ui-acceptance.md`
- **前置依赖**：`Task 04`, `Task 09`, `Task 10`, `Task 11`, `Task 12`
- **精确改造指令**：
  1. 在 `lib/android/AndroidManifest.xml` 将 `android:versionCode="84"` 改为 `85`，`android:versionName="84"` 改为 `"85"`。
  2. 在 `docs/ui-acceptance.md` 补充「留白版视觉与交互重设计（版本 85）」验收条目：列清新增的 200% 字号首页停止条置顶、双路共享独立停止、配对不可读三态、回执失败保留待核对与 S6-19 铃声停播的待真机走查项；**必须保留「没有打开应用窗口」「读屏结论：未验证」与冻结发布声明，以满足 `lib/test_ui_contract.py:164-169` 的诚实性守卫**。
- **可执行验收标准**：
  - `./scripts/check.sh --scope docs,python` 退出码 `0`。

### Task 14：全量仓库检查、APK 打包与交付证据汇总
- **文件清单**：无源码修改（纯验证与证据输出）
- **前置依赖**：`Task 01` ~ `Task 13` 全部完成
- **精确改造指令**：
  1. 在 `/Users/glow/orca/workspaces/phone/Android改版` 依次执行：
     - `./scripts/check.sh`（覆盖 `docs,go,python,java,mac` 或按本地环境明确记录每个 scope 退出码）；
     - `./lib/android/build.sh`（验证资源打包、Java 17 编译、`d8 --min-api 29` DEX 转换、Go PTY/Screen 桥与签名 APK 生成，确认 `build/phone-app.apk` 生成且版本为 `85`）；
     - `git diff --check` 与 `git status -sb` 检查无残留临时文件、无格式错误。
  2. **禁止项**：未获用户明确指令前，不安装到真机、不合并 PR、不推送发布；把本机检查退出码与待真机/TalkBack/Mac 联调的未测清单如实汇报。
- **可执行验收标准**：
  - `./scripts/check.sh` 与 `./lib/android/build.sh` 与 `git diff --check` 全部退出码 `0`。

---

## 第 5 节：边缘风险与 MVP 闭环

### 5.1 并发竞态、超时与脏数据防御契约

| 风险类别 | 具体场景 | 强制防御契约 |
|---|---|---|
| **停止竞态 / 旧入口误停** | 首页刚渲染租约 `epoch=41`，后台麦克风断开并开启新租约 `epoch=42`，此时用户点旧按钮 | `HomePane` 按钮回调捕获渲染期 `LeaseRef(id, instance, 41)`；`MicrophoneProvider.stopOwnedReport()` 在锁内比对 `LEASE.same(id, instance, 41)` 返回 `STALE`，**写入偏好 0 次、释放新 writer 0 次**，并立刻重绘刷新。 |
| **连点重入** | 用户快速双击「停止」或「发送文件」 | 停止点击立刻将对应共享行切换至 `DISABLED_STOPPING` 禁用按钮；选文件沿用 `MainActivity.picking != null` 防重入守卫；发送确认沿用 `ShareActivity.confirming` 守卫。 |
| **停止半成功（偏好失败 vs 释放失败）** | 录制已停止但 `SharedPreferences.commit()` 返回 `false`；或偏好已保存但采集器未确认释放 | `MicrophoneStopReport` 拆分 `preferenceSaved` 与 `captureReleased` 两个布尔位：前者失败触发 `micSaveNudge` 仅重试保存偏好；后者未释放保持 `VERIFY_STOP`「核对」入口，绝不谎报「已停止」。 |
| **异步采样乱序覆盖** | 快速切页或连接抖动时，旧 `render()` 线程晚于新 `render()` 返回 | `HomePane` / `CapabilityPane` / `HistoryPane` 沿用单线程串行执行器 + 单调递增 `revision`/`generation` 校验，丢弃过期批次且在 `again == true` 时补跑一轮。 |
| **磁盘/回执脏数据** | `link-grants` 文件损坏（非法 Base64）或权限不足；`sendJournal` 损坏；操作回执库不可用 | 三路读取完全解耦：`LinkGrants.snapshot()` 返回 `READ_FAILED`（不冒充未配对、不覆盖原文件）；`sendJournal` 损坏时阻止新发并给重读条、不遮挡历史回执；回执库不可用时仅在回执区给重读条、绝不遮挡本机待核对。 |
| **铃声试听资源泄漏** | 连续点多个铃声或试听中按系统返回/切后台 | `AlertSound.startPreview()` 每次仅允许一个 `PreviewHandle` 活跃，新试听前先停旧试听；`onPause()` 与 `onDestroy()` 无条件调用 `stopPreview()`；底层自带 30 秒超时兜底释放 `MediaPlayer` 并退出 `HandlerThread`。 |
| **发送写入边界与超时** | 选好接收电脑后网络切换；首笔写出前断线；写出后断线或丢回执 | 保留既有 `SendContract` 全部不变量：首笔写出前断线写入 `0` 且不入本机待核对；写出后断线/丢回执入本机待核对且进程重建后仍可核对；`ActivityRowModel` 构造期强制 `allowResend == false` 杜绝任何重发路径。 |
| **极端字号与窄屏截断** | 系统字体 `200%` + `280dp–320dp` 窄屏同时开启双路共享 | `Viewport.isUrgentFirst()` 在 `fontScale >= 1.95f` 时隐藏设备插画改用 `36dp` 徽章，并将活跃共享条与停止入口提升到连接中枢之上，保障停止按钮首屏直接可达；所有可点控件高度 `>= 48dp`。 |

### 5.2 最小可运行验证闭环（MVP Spike）

下游模型应先以以下 **8 项任务组合** 构成最小可运行、可编译、可单测验证的 MVP Spike：

```text
Task 01 (契约) ──┬──► Task 02 (配对三态 + 租约停止边界 + 单测) ──► Task 05 (DeskFacts 后台采样) ──┐
                 ├──► Task 03 (VisualPolicy + 32场景单测) ────────────────────────────────────────┼──► Task 09 (留白版新首页)
                 └──► Task 06 (语义色板 + 对比度测试) ──► Task 07 (矢量图 + Hero) ──► Task 08 (Chrome + 图标底栏) ──┘
```

**MVP Spike 完成判定标准**：
1. `./scripts/check.sh --scope java,python` 退出码 `0`（含 `VisualPolicyTest`、`SharingStopBoundaryTest`、`test_ui_contract.py` 全部新增色对校验）；
2. `./lib/android/build.sh` 成功产出可安装的 `build/phone-app.apk`；
3. 留白版新首页完整闭合「设备插画 + 双线路图标 + 主动作发送文件 + 双路共享独立停止 + 常用三行 + 图标胶囊底栏 + 200% 字号停止条置顶」，且可通过 `StationDesk.HOME_PANE = false` 一键回退。

MVP Spike 绿灯后，顺次完成 **Task 04（铃声停播）→ Task 10（能力页）→ Task 11（活动页）→ Task 12（67 条英文词典）→ Task 13（版本号 85 与验收文档）→ Task 14（全量构建与检查）**。

### 5.3 真机与原生最终验收门禁（开发完成后执行，不可用浏览器原型替代）

1. **视觉与多形态真机走查（PGT-AN20 等真机）**：覆盖浅色/深色、简体中文/英文、竖屏/横屏、系统字号 `1.0x / 1.35x / 2.0x`、状态栏与手势条安全区避让；核实版本号显示为 `85`。
2. **核心链路真机联调（需同步 Mac 端）**：
   - 本地+远程双在线时点首页「发送文件」→ 选文件 → 无默认选中手动选电脑 → 确认发送 → 分别验证成功、首写前断线（0 写入）、写出后断线（进活动页「需要处理」且无重发按钮）；
   - 同时开启麦克风共享与投屏，验证首页分行显示、先停投屏不影响麦克风、再停麦克风同步关闭共享偏好，以及旧通知/旧入口不误停新会话；
   - 断线验证保留原配对且不诱导重配；通知权限拒绝后验证保留已选应用并在原处引导系统设置；
   - 进入提醒铃声页试听并立刻按返回键，验证音频在 200ms 内停止（S6-19 闭合）。
3. **TalkBack 与外接键盘真机走查**：逐页验证底栏切换播报、连接中枢整块播报、危险确认弹窗默认聚焦「取消」、关闭弹窗焦点归还原控件，以及 48dp 触控区无遮挡重叠。
