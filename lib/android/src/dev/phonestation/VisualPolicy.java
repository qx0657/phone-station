package dev.phonestation;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/** 留白版纯函数投影。不读设备，也不碰 Android。 */
final class VisualPolicy implements RedesignContract.Projector {
    static final VisualPolicy INSTANCE = new VisualPolicy();

    private VisualPolicy() {}

    @Override
    public RedesignContract.HomeViewModel projectHome(RedesignContract.HomeInput input) {
        DeskContract.Facts facts = input.facts();
        boolean urgentFirst = input.viewport().isUrgentFirst();
        RedesignContract.HeroModel hero = hero(input);
        RedesignContract.ActionBarModel actions = actions(input);
        List<RedesignContract.SharingItem> sharing = sharing(input);
        Optional<RedesignContract.NudgeBanner> micSave = Optional.empty();
        boolean micActive = micVisible(input);
        if (!micActive && input.micSaveFailed()) {
            micSave = Optional.of(new RedesignContract.NudgeBanner(
                    RedesignContract.IconKey.ALERT,
                    "麦克风已停止，共享开关未保存。重试保存",
                    RedesignContract.Tone.ATTENTION,
                    "retryMicSave"));
        }
        Optional<String> noTarget = actions.primaryIntent() == RedesignContract.ActionIntent.CHECK_TARGETS
                ? Optional.of("已连上电脑，暂时没有可接收文件的设备。")
                : Optional.empty();
        Optional<RedesignContract.NudgeBanner> pending = facts.unresolved() > 0
                ? Optional.of(new RedesignContract.NudgeBanner(
                        RedesignContract.IconKey.CLOCK,
                        "有 " + facts.unresolved() + " 次发送需要核对",
                        RedesignContract.Tone.ATTENTION,
                        "openActivity"))
                : Optional.empty();
        RedesignContract.ShortcutSummary shortcuts = input.shortcuts();
        List<RedesignContract.ShortcutRow> rows = List.of(
                new RedesignContract.ShortcutRow(RedesignContract.IconKey.CLIPBOARD, "共享剪贴板",
                        shortcuts.clipboardLabel(), shortcuts.clipboardTone(), DeskContract.Destination.CLIPBOARD),
                new RedesignContract.ShortcutRow(RedesignContract.IconKey.NOTIFY, "通知",
                        shortcuts.notifyLabel(), shortcuts.notifyTone(), DeskContract.Destination.NOTIFICATIONS),
                new RedesignContract.ShortcutRow(RedesignContract.IconKey.MCP, "MCP 服务",
                        shortcuts.mcpLabel(), shortcuts.mcpTone(), DeskContract.Destination.MCP));
        return new RedesignContract.HomeViewModel(urgentFirst, hero, actions, sharing, micSave, noTarget, pending, rows);
    }

    @Override
    public RedesignContract.CapabilityViewModel projectCapabilities(RedesignContract.CapabilityInput input) {
        Optional<RedesignContract.NudgeBanner> paused = input.facts().master() == DeskContract.Tri.NO
                ? Optional.of(new RedesignContract.NudgeBanner(
                        RedesignContract.IconKey.PAUSE, "工位已暂停，点按恢复",
                        RedesignContract.Tone.ATTENTION, "resume"))
                : Optional.empty();
        List<RedesignContract.CapabilityGroupModel> groups = new ArrayList<>();
        for (DeskContract.Group group : DeskContract.Group.values()) {
            List<RedesignContract.CapabilityItemModel> items = new ArrayList<>();
            for (DeskContract.Feature feature : DeskPolicy.INSTANCE.group(group)) {
                items.add(capabilityItem(input, feature));
            }
            groups.add(new RedesignContract.CapabilityGroupModel(group, groupTitle(group), items));
        }
        return new RedesignContract.CapabilityViewModel(paused, groups);
    }

    @Override
    public RedesignContract.ActivityViewModel projectActivity(RedesignContract.ActivityInput input) {
        List<RedesignContract.ActivityRowModel> attention = new ArrayList<>();
        for (SendContract.Pending pending : input.localRecovery().entries()) {
            String hint = pending.targetHint();
            attention.add(new RedesignContract.ActivityRowModel(
                    DeskContract.Origin.LOCAL_SEND,
                    pending.id().toString(),
                    RedesignContract.IconKey.CLOCK,
                    hint.isEmpty() ? "本机记录" : hint,
                    pending.route() == SendContract.Route.LOCAL ? "本地" : "远程",
                    "待核对",
                    RedesignContract.Tone.ATTENTION,
                    false));
        }
        Optional<RedesignContract.ActivityRowModel> current = Optional.empty();
        if (input.inflightSend().isPresent()) {
            SendContract.State state = input.inflightSend().get();
            if (state.phase() == SendContract.Phase.OPENING
                    || state.phase() == SendContract.Phase.SENDING
                    || state.phase() == SendContract.Phase.AWAITING) {
                String status = state.phase() == SendContract.Phase.AWAITING ? "等待 Mac 确认" : "进行中";
                current = Optional.of(new RedesignContract.ActivityRowModel(
                        DeskContract.Origin.LOCAL_SEND,
                        state.id().toString(),
                        RedesignContract.IconKey.SEND,
                        "本次发送",
                        state.target().isPresent() && state.target().get().route() == SendContract.Route.REMOTE ? "远程" : "本地",
                        status,
                        RedesignContract.Tone.ATTENTION,
                        false));
            }
        }
        Optional<RedesignContract.NudgeBanner> journalError = Optional.empty();
        SendContract.StoreResult journal = input.localRecovery().status();
        if (journal == SendContract.StoreResult.FAILED || journal == SendContract.StoreResult.DAMAGED) {
            journalError = Optional.of(new RedesignContract.NudgeBanner(
                    RedesignContract.IconKey.RETRY,
                    "本机发送记录不可读，重新读取",
                    RedesignContract.Tone.ATTENTION,
                    "reloadJournal"));
        }
        Optional<RedesignContract.NudgeBanner> receiptError = Optional.empty();
        DeskContract.Read read = input.serverHistory().read();
        if (read == DeskContract.Read.UNAVAILABLE || read == DeskContract.Read.INVALID || read == DeskContract.Read.NOT_READY) {
            receiptError = Optional.of(new RedesignContract.NudgeBanner(
                    RedesignContract.IconKey.RETRY,
                    "暂时读不到回执，重新读取",
                    RedesignContract.Tone.ATTENTION,
                    "reloadReceipts"));
        }
        List<RedesignContract.ActivityRowModel> today = new ArrayList<>();
        List<RedesignContract.ActivityRowModel> yesterday = new ArrayList<>();
        List<RedesignContract.ActivityRowModel> earlier = new ArrayList<>();
        if (read == DeskContract.Read.OK) {
            for (DeskContract.Entry entry : input.serverHistory().rows()) {
                RedesignContract.ActivityRowModel row = receiptRow(entry);
                if (entry.timeMillis() >= input.todayStartMillis()) {
                    today.add(row);
                } else if (entry.timeMillis() >= input.yesterdayStartMillis()) {
                    yesterday.add(row);
                } else {
                    earlier.add(row);
                }
            }
        }
        boolean empty = journalError.isEmpty() && attention.isEmpty() && current.isEmpty() && receiptError.isEmpty()
                && today.isEmpty() && yesterday.isEmpty() && earlier.isEmpty();
        return new RedesignContract.ActivityViewModel(
                empty, journalError, attention, current, receiptError, today, yesterday, earlier);
    }

    private static RedesignContract.HeroModel hero(RedesignContract.HomeInput input) {
        DeskContract.Facts facts = input.facts();
        RedesignContract.HeroBadge badge;
        String title;
        boolean active;
        boolean routes;
        Optional<String> guidance = Optional.empty();
        if (facts.master() == DeskContract.Tri.NO) {
            badge = RedesignContract.HeroBadge.PAUSED;
            title = "工位已暂停";
            active = false;
            routes = false;
            guidance = Optional.of("查看连接设置");
        } else if (input.pairingStatus() == RedesignContract.PairingReadStatus.READ_FAILED) {
            badge = RedesignContract.HeroBadge.PAIR_UNKNOWN;
            title = "配对状态待确认";
            active = false;
            routes = true;
        } else if (input.pairingStatus() == RedesignContract.PairingReadStatus.UNPAIRED) {
            badge = RedesignContract.HeroBadge.UNPAIRED;
            title = "配对你的 Mac";
            active = false;
            routes = false;
            guidance = Optional.of("在 Mac 上打开「手机工位」");
        } else if (facts.local() == DeskContract.Link.ONLINE || facts.remote() == DeskContract.Link.ONLINE) {
            badge = RedesignContract.HeroBadge.CONNECTED;
            title = "已连接 Mac";
            active = true;
            routes = true;
        } else if (facts.local() == DeskContract.Link.CHECKING || facts.remote() == DeskContract.Link.CHECKING) {
            badge = RedesignContract.HeroBadge.CHECKING;
            title = "正在确认连接";
            active = false;
            routes = true;
        } else {
            badge = RedesignContract.HeroBadge.DISCONNECTED;
            title = "连接已断开";
            active = false;
            routes = true;
        }
        String access = guidance.isPresent() ? title + "，" + guidance.get() : routes ? title + "，查看连接设置" : title;
        return new RedesignContract.HeroModel(badge, active, title, access, routes, routes ? chips(input) : List.of(), guidance);
    }

    private static List<RedesignContract.RouteChip> chips(RedesignContract.HomeInput input) {
        DeskContract.Facts facts = input.facts();
        RedesignContract.RouteIcon localIcon;
        String localLabel;
        RedesignContract.Tone localTone;
        if (facts.local() == DeskContract.Link.ONLINE && input.localTransport() == RedesignContract.LocalTransport.USB) {
            localIcon = RedesignContract.RouteIcon.LOCAL_USB;
            localLabel = "USB 在线";
            localTone = RedesignContract.Tone.POSITIVE;
        } else if (facts.local() == DeskContract.Link.ONLINE && input.localTransport() == RedesignContract.LocalTransport.WIFI) {
            localIcon = RedesignContract.RouteIcon.LOCAL_WIFI;
            localLabel = "无线在线";
            localTone = RedesignContract.Tone.POSITIVE;
        } else if (facts.local() == DeskContract.Link.ONLINE) {
            localIcon = RedesignContract.RouteIcon.LOCAL_GENERIC;
            localLabel = "本地在线";
            localTone = RedesignContract.Tone.POSITIVE;
        } else if (facts.local() == DeskContract.Link.CHECKING) {
            localIcon = RedesignContract.RouteIcon.CHECKING;
            localLabel = "本地待确认";
            localTone = RedesignContract.Tone.ATTENTION;
        } else {
            localIcon = RedesignContract.RouteIcon.OFFLINE;
            localLabel = "本地已断开";
            localTone = RedesignContract.Tone.NEUTRAL;
        }
        RedesignContract.RouteIcon remoteIcon;
        String remoteLabel;
        RedesignContract.Tone remoteTone;
        if (facts.remote() == DeskContract.Link.ONLINE) {
            remoteIcon = RedesignContract.RouteIcon.REMOTE_ONLINE;
            remoteLabel = "远程在线";
            remoteTone = RedesignContract.Tone.POSITIVE;
        } else if (facts.remote() == DeskContract.Link.CHECKING) {
            remoteIcon = RedesignContract.RouteIcon.CHECKING;
            remoteLabel = "远程待确认";
            remoteTone = RedesignContract.Tone.ATTENTION;
        } else if (facts.remote() == DeskContract.Link.UNCONFIGURED || facts.remote() == DeskContract.Link.DISABLED) {
            remoteIcon = RedesignContract.RouteIcon.UNCONFIGURED;
            remoteLabel = "远程未配置";
            remoteTone = RedesignContract.Tone.NEUTRAL;
        } else {
            remoteIcon = RedesignContract.RouteIcon.OFFLINE;
            remoteLabel = "远程已断开";
            remoteTone = RedesignContract.Tone.NEUTRAL;
        }
        return List.of(
                new RedesignContract.RouteChip(DeskContract.Route.LOCAL, localIcon, localLabel, localTone,
                        facts.local() == DeskContract.Link.ONLINE),
                new RedesignContract.RouteChip(DeskContract.Route.REMOTE, remoteIcon, remoteLabel, remoteTone,
                        facts.remote() == DeskContract.Link.ONLINE));
    }

    private static RedesignContract.ActionBarModel actions(RedesignContract.HomeInput input) {
        DeskContract.Facts facts = input.facts();
        RedesignContract.ActionIntent intent;
        String label;
        RedesignContract.IconKey icon;
        Optional<SendContract.State> sending = facts.sending();
        if (sending.isPresent() && sending.get().phase() == SendContract.Phase.AWAITING) {
            intent = RedesignContract.ActionIntent.WAIT_DELIVERY;
            label = "等待 Mac 确认";
            icon = RedesignContract.IconKey.CLOCK;
        } else if (facts.master() == DeskContract.Tri.NO) {
            intent = RedesignContract.ActionIntent.RESUME_STATION;
            label = "恢复工位";
            icon = RedesignContract.IconKey.PLAY;
        } else if (input.pairingStatus() == RedesignContract.PairingReadStatus.UNPAIRED) {
            intent = RedesignContract.ActionIntent.PAIR_DEVICE;
            label = "配对电脑";
            icon = RedesignContract.IconKey.PAIR;
        } else if (input.pairingStatus() == RedesignContract.PairingReadStatus.READ_FAILED) {
            intent = RedesignContract.ActionIntent.RELOAD_PAIRING;
            label = "重读配对记录";
            icon = RedesignContract.IconKey.RETRY;
        } else if (facts.journalStatus() == SendContract.StoreResult.FAILED
                || facts.journalStatus() == SendContract.StoreResult.DAMAGED) {
            intent = RedesignContract.ActionIntent.RELOAD_JOURNAL;
            label = "重读发送记录";
            icon = RedesignContract.IconKey.RETRY;
        } else if (facts.targets().availability() == SendContract.Availability.READY && !facts.targets().choices().isEmpty()) {
            intent = RedesignContract.ActionIntent.SEND_FILE;
            label = "发送文件";
            icon = RedesignContract.IconKey.SEND;
        } else if ((facts.local() == DeskContract.Link.ONLINE || facts.remote() == DeskContract.Link.ONLINE)
                && facts.targets().choices().isEmpty()) {
            intent = RedesignContract.ActionIntent.CHECK_TARGETS;
            label = "检查接收端";
            icon = RedesignContract.IconKey.RETRY;
        } else {
            intent = RedesignContract.ActionIntent.CHECK_CONNECTION;
            label = "检查连接";
            icon = RedesignContract.IconKey.RETRY;
        }
        boolean showPause = facts.master() != DeskContract.Tri.NO;
        boolean micLive = micVisible(input);
        boolean projectionLive = projectionVisible(input);
        boolean awaiting = sending.isPresent() && (sending.get().phase() == SendContract.Phase.AWAITING
                || sending.get().phase() == SendContract.Phase.OPENING
                || sending.get().phase() == SendContract.Phase.SENDING
                || sending.get().mayHaveSent());
        boolean confirm = showPause && (micLive || projectionLive || awaiting);
        Optional<String> message = Optional.empty();
        if (confirm) {
            StringBuilder body = new StringBuilder("暂停会中断连接，保留你的能力开关。");
            if (micLive) {
                body.append("正在使用的麦克风会停止。");
            }
            if (projectionLive) {
                body.append("正在进行的投屏需要核对是否已停止。");
            }
            if (awaiting) {
                body.append("已经写出的文件需要核对。");
            }
            message = Optional.of(body.toString());
        }
        return new RedesignContract.ActionBarModel(intent, label, icon, showPause, confirm, message);
    }

    private static List<RedesignContract.SharingItem> sharing(RedesignContract.HomeInput input) {
        List<RedesignContract.SharingItem> items = new ArrayList<>();
        if (micVisible(input)) {
            String title;
            String subtitle;
            RedesignContract.SharingAction action;
            String actionLabel;
            String description;
            if (input.micVerifyStop()) {
                title = "麦克风停止待确认";
                subtitle = "共享已关闭，仍在核对录音状态";
                action = RedesignContract.SharingAction.VERIFY;
                actionLabel = "核对";
                description = "核对麦克风是否已经停止";
            } else if (input.micStopping()) {
                title = "正在停止麦克风";
                subtitle = "停止后需重新开启共享";
                action = RedesignContract.SharingAction.DISABLED_STOPPING;
                actionLabel = "停止中";
                description = "请等待停止完成";
            } else {
                title = "正在共享麦克风";
                subtitle = "停止后需重新开启共享";
                action = RedesignContract.SharingAction.STOP;
                actionLabel = "停止";
                description = "停止并关闭麦克风共享";
            }
            items.add(new RedesignContract.SharingItem(
                    RedesignContract.SharingKind.MICROPHONE, input.micLease(), DeskContract.Use.ACTIVE,
                    title, subtitle, action, actionLabel, description));
        }
        if (projectionVisible(input)) {
            DeskContract.Use phase = phase(input.facts(), DeskContract.Media.PROJECTION);
            String title;
            RedesignContract.SharingAction action;
            String actionLabel;
            String description;
            if (input.projectionStopping() || phase == DeskContract.Use.STOPPING) {
                title = "正在停止投屏";
                action = RedesignContract.SharingAction.DISABLED_STOPPING;
                actionLabel = "停止中";
                description = "正在停止本次投屏";
            } else if (phase == DeskContract.Use.CONFIRMING) {
                title = "等待你确认投屏";
                action = RedesignContract.SharingAction.STOP;
                actionLabel = "停止";
                description = "停止本次投屏";
            } else if (phase == DeskContract.Use.STARTING) {
                title = "正在启动投屏";
                action = RedesignContract.SharingAction.STOP;
                actionLabel = "停止";
                description = "停止本次投屏";
            } else {
                title = "正在共享屏幕";
                action = RedesignContract.SharingAction.STOP;
                actionLabel = "停止";
                description = "停止本次投屏";
            }
            items.add(new RedesignContract.SharingItem(
                    RedesignContract.SharingKind.PROJECTION, input.projectionLease(), phase,
                    title, "仅结束这次投屏", action, actionLabel, description));
        }
        return items;
    }

    private static boolean micVisible(RedesignContract.HomeInput input) {
        return input.micLease().isPresent() || input.micStopping() || input.micVerifyStop()
                || active(phase(input.facts(), DeskContract.Media.MICROPHONE));
    }

    private static boolean projectionVisible(RedesignContract.HomeInput input) {
        return input.projectionLease().isPresent() || input.projectionStopping()
                || active(phase(input.facts(), DeskContract.Media.PROJECTION));
    }

    private static boolean active(DeskContract.Use phase) {
        return phase == DeskContract.Use.CONFIRMING || phase == DeskContract.Use.STARTING
                || phase == DeskContract.Use.ACTIVE || phase == DeskContract.Use.STOPPING
                || phase == DeskContract.Use.VERIFY_STOP;
    }

    private static DeskContract.Use phase(DeskContract.Facts facts, DeskContract.Media media) {
        for (DeskContract.Usage usage : facts.usage()) {
            if (usage.media() == media) {
                return usage.phase();
            }
        }
        return DeskContract.Use.IDLE;
    }

    private static RedesignContract.CapabilityItemModel capabilityItem(
            RedesignContract.CapabilityInput input, DeskContract.Feature feature) {
        DeskContract.Row row = null;
        for (DeskContract.Row candidate : input.facts().rows()) {
            if (candidate.feature() == feature) {
                row = candidate;
                break;
            }
        }
        DeskContract.Tri selected = row == null ? DeskContract.Tri.UNKNOWN : row.selected();
        boolean checked = selected == DeskContract.Tri.YES;
        boolean unknown = selected == DeskContract.Tri.UNKNOWN;
        RedesignContract.CapabilityGate gate = RedesignContract.CapabilityGate.NONE;
        if (feature == DeskContract.Feature.MICROPHONE) {
            if (input.micVerifyStop()) {
                gate = RedesignContract.CapabilityGate.VERIFY_ACTIVE_MIC;
            } else if (input.micActive() || input.micStopping()) {
                gate = RedesignContract.CapabilityGate.STOP_ACTIVE_MIC;
            } else if (input.micSaveFailed()) {
                gate = RedesignContract.CapabilityGate.RETRY_MIC_SAVE;
            } else if (!checked) {
                gate = RedesignContract.CapabilityGate.SENSITIVE_CONFIRM;
            }
        } else if ((feature == DeskContract.Feature.WRITE || feature == DeskContract.Feature.SHELL) && !checked) {
            gate = RedesignContract.CapabilityGate.SENSITIVE_CONFIRM;
        }
        String hint;
        RedesignContract.Tone tone;
        if (feature == DeskContract.Feature.MICROPHONE && input.micVerifyStop()) {
            hint = "麦克风停止待确认";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.MICROPHONE && input.micStopping()) {
            hint = "正在停止麦克风";
            tone = RedesignContract.Tone.NEUTRAL;
        } else if (feature == DeskContract.Feature.MICROPHONE && input.micActive()) {
            hint = "正在共享";
            tone = RedesignContract.Tone.POSITIVE;
        } else if (feature == DeskContract.Feature.MICROPHONE && input.micSaveFailed()) {
            hint = "已停止，开关未保存";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.SCREEN && input.projectionStopping()) {
            hint = "正在停止投屏";
            tone = RedesignContract.Tone.NEUTRAL;
        } else if (feature == DeskContract.Feature.SCREEN && input.projectionActive()) {
            hint = "正在投屏";
            tone = RedesignContract.Tone.POSITIVE;
        } else if (feature == DeskContract.Feature.NOTIFICATIONS && (input.notifyPermissionMissing() || (checked && !input.notifyListenerReady()))) {
            hint = "需处理";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.NOTIFICATIONS && checked && !input.macReady()) {
            hint = "待 Mac 接收";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.NOTIFICATIONS && checked) {
            hint = "均已就绪";
            tone = RedesignContract.Tone.POSITIVE;
        } else if (checked && input.facts().master() == DeskContract.Tri.NO) {
            hint = "已选中 · 工位已暂停";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.WRITE && checked) {
            hint = "包括永久删除";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.SHELL && checked) {
            hint = "需要增强授权";
            tone = RedesignContract.Tone.ATTENTION;
        } else if (feature == DeskContract.Feature.MICROPHONE && checked) {
            hint = "已允许请求，当前未使用";
            tone = RedesignContract.Tone.NEUTRAL;
        } else if (checked) {
            hint = "已开启";
            tone = RedesignContract.Tone.POSITIVE;
        } else if (unknown) {
            hint = "需检查";
            tone = RedesignContract.Tone.ATTENTION;
        } else {
            hint = "已关闭";
            tone = RedesignContract.Tone.NEUTRAL;
        }
        DeskContract.Destination destination = feature == DeskContract.Feature.CLIPBOARD
                ? DeskContract.Destination.CLIPBOARD
                : feature == DeskContract.Feature.NOTIFICATIONS
                ? DeskContract.Destination.NOTIFICATIONS
                : DeskContract.Destination.FEATURE;
        return new RedesignContract.CapabilityItemModel(
                feature, DeskPolicy.key(feature), icon(feature), title(feature), hint, tone,
                checked, unknown, gate, destination);
    }

    private static RedesignContract.ActivityRowModel receiptRow(DeskContract.Entry entry) {
        String title = entry.action() == null || entry.action().isEmpty() ? "操作回执" : entry.action();
        String status;
        RedesignContract.Tone tone;
        RedesignContract.IconKey icon;
        switch (entry.result()) {
            case COMPLETE:
                status = "已完成";
                tone = RedesignContract.Tone.POSITIVE;
                icon = RedesignContract.IconKey.CHECK;
                break;
            case FAILED:
                status = "失败";
                tone = RedesignContract.Tone.DANGER;
                icon = RedesignContract.IconKey.ALERT;
                break;
            case RUNNING:
                status = "进行中";
                tone = RedesignContract.Tone.ATTENTION;
                icon = RedesignContract.IconKey.CLOCK;
                break;
            case REQUESTED:
                status = "已请求";
                tone = RedesignContract.Tone.NEUTRAL;
                icon = RedesignContract.IconKey.CLOCK;
                break;
            case PARTIAL:
                status = "部分完成";
                tone = RedesignContract.Tone.ATTENTION;
                icon = RedesignContract.IconKey.ALERT;
                break;
            default:
                status = "结果未知";
                tone = RedesignContract.Tone.ATTENTION;
                icon = RedesignContract.IconKey.ALERT;
                break;
        }
        String meta = entry.source().isPresent() ? entry.source().get() : "回执";
        return new RedesignContract.ActivityRowModel(
                entry.origin(), entry.id(), icon, title, meta, status, tone, false);
    }

    private static String groupTitle(DeskContract.Group group) {
        switch (group) {
            case HANDOFF: return "消息与接力";
            case FILES: return "文件访问";
            case MEDIA: return "画面与声音";
            case DEVICE: return "设备与高级";
            default: return "能力";
        }
    }

    private static String title(DeskContract.Feature feature) {
        switch (feature) {
            case CLIPBOARD: return "剪贴板";
            case NOTIFICATIONS: return "手机通知发到 Mac";
            case ALERTS: return "接收电脑提醒";
            case READ: return "读取文件";
            case WRITE: return "修改文件";
            case OPEN: return "在手机上打开文件";
            case CAPTURE: return "截取画面";
            case SCREEN: return "共享屏幕";
            case MICROPHONE: return "麦克风共享";
            case AWAKE: return "保持亮屏";
            case TORCH: return "手电筒";
            case SHELL: return "终端与应用安装";
            default: return "能力";
        }
    }

    private static RedesignContract.IconKey icon(DeskContract.Feature feature) {
        switch (feature) {
            case CLIPBOARD: return RedesignContract.IconKey.CLIPBOARD;
            case NOTIFICATIONS: return RedesignContract.IconKey.NOTIFY;
            case ALERTS: return RedesignContract.IconKey.PROMPT;
            case READ: return RedesignContract.IconKey.FOLDER;
            case WRITE: return RedesignContract.IconKey.EDIT;
            case OPEN: return RedesignContract.IconKey.OPEN;
            case CAPTURE: return RedesignContract.IconKey.CAPTURE;
            case SCREEN: return RedesignContract.IconKey.SCREEN;
            case MICROPHONE: return RedesignContract.IconKey.MIC;
            case AWAKE: return RedesignContract.IconKey.AWAKE;
            case TORCH: return RedesignContract.IconKey.TORCH;
            case SHELL: return RedesignContract.IconKey.SHELL;
            default: return RedesignContract.IconKey.SHIELD;
        }
    }
}
