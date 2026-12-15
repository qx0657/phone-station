package dev.phonestation;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.Set;
import java.util.UUID;

/** 留白版 32 类状态。不连接手机。 */
final class VisualPolicyTest {
    public static void main(String[] args) {
        bothOnline();
        usbOnly();
        wifiOnly();
        remoteOnly();
        pairingStates();
        sendTargets();
        journalFirst();
        sharing();
        pauseAndFont();
        capabilities();
        activity();
        System.out.println("visual policy ok");
    }

    private static void bothOnline() {
        RedesignContract.HomeViewModel home = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(home.hero().badge() == RedesignContract.HeroBadge.CONNECTED && home.hero().activeVisual(), "both online");
        check(home.hero().routes().size() == 2 && home.hero().routes().get(0).label().equals("USB 在线")
                && home.hero().routes().get(1).label().equals("远程在线"), "both chips");
        check(home.actions().primaryIntent() == RedesignContract.ActionIntent.SEND_FILE, "both send");
    }

    private static void usbOnly() {
        RedesignContract.HomeViewModel home = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(home.hero().routes().get(0).icon() == RedesignContract.RouteIcon.LOCAL_USB, "usb icon");
        check(home.hero().routes().get(1).label().equals("远程已断开"), "remote off");
    }

    private static void wifiOnly() {
        RedesignContract.HomeViewModel home = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.UNCONFIGURED, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.WIFI, 1f));
        check("无线在线".equals(home.hero().routes().get(0).label())
                && home.hero().routes().get(0).icon() == RedesignContract.RouteIcon.LOCAL_WIFI, "wifi");
        check("远程未配置".equals(home.hero().routes().get(1).label()), "remote unset");
    }

    private static void remoteOnly() {
        RedesignContract.HomeViewModel home = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.OFFLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.UNKNOWN, 1f));
        check(home.hero().badge() == RedesignContract.HeroBadge.CONNECTED, "remote connected");
        check("本地已断开".equals(home.hero().routes().get(0).label())
                && home.hero().routes().get(1).icon() == RedesignContract.RouteIcon.REMOTE_ONLINE, "remote chip");
    }

    private static void pairingStates() {
        RedesignContract.HomeViewModel unknown = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.READ_FAILED, RedesignContract.LocalTransport.USB, 1f));
        check(unknown.hero().badge() == RedesignContract.HeroBadge.PAIR_UNKNOWN && unknown.hero().showRoutes()
                && unknown.actions().primaryIntent() == RedesignContract.ActionIntent.RELOAD_PAIRING, "read failed");
        check("重读配对记录".equals(unknown.actions().primaryLabel()), "reload pairing label");
        RedesignContract.HomeViewModel unpaired = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.OFFLINE, DeskContract.Link.OFFLINE, none(), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.UNPAIRED, RedesignContract.LocalTransport.UNKNOWN, 1f));
        check(unpaired.hero().badge() == RedesignContract.HeroBadge.UNPAIRED && !unpaired.hero().showRoutes(), "unpaired routes hidden");
        check(unpaired.hero().guidance().orElse("").equals("在 Mac 上打开「手机工位」"), "unpaired guidance");
        check(unpaired.actions().primaryIntent() == RedesignContract.ActionIntent.PAIR_DEVICE, "pair action");
        RedesignContract.HomeViewModel offline = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.OFFLINE, DeskContract.Link.OFFLINE, none(), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(offline.hero().badge() == RedesignContract.HeroBadge.DISCONNECTED && offline.hero().showRoutes(), "paired offline");
        check("检查连接".equals(offline.actions().primaryLabel()) && !offline.actions().primaryLabel().contains("配对"), "no repair prompt");
        RedesignContract.HomeViewModel checking = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.CHECKING, DeskContract.Link.CHECKING, none(), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.UNKNOWN, 1f));
        check(checking.hero().badge() == RedesignContract.HeroBadge.CHECKING, "both checking");
        check(checking.hero().routes().get(0).tone() == RedesignContract.Tone.ATTENTION
                && "远程待确认".equals(checking.hero().routes().get(1).label()), "checking chips");
        RedesignContract.HomeViewModel partial = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.CHECKING, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(partial.hero().badge() == RedesignContract.HeroBadge.CONNECTED
                && partial.hero().routes().get(1).tone() == RedesignContract.Tone.ATTENTION, "partial remote");
        RedesignContract.HomeViewModel generic = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.DISABLED, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.UNKNOWN, 1f));
        check("本地在线".equals(generic.hero().routes().get(0).label())
                && generic.hero().routes().get(0).icon() == RedesignContract.RouteIcon.LOCAL_GENERIC, "generic local");
        check("远程未配置".equals(generic.hero().routes().get(1).label()), "disabled remote");
    }

    private static void sendTargets() {
        List<SendContract.Target> two = List.of(target("甲"), target("乙"));
        RedesignContract.HomeViewModel multi = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, ready(two), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(multi.actions().primaryIntent() == RedesignContract.ActionIntent.SEND_FILE
                && "发送文件".equals(multi.actions().primaryLabel()), "multi still send");
        RedesignContract.HomeViewModel empty = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, none(), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(empty.actions().primaryIntent() == RedesignContract.ActionIntent.CHECK_TARGETS, "no receiver");
        check("已连上电脑，暂时没有可接收文件的设备。".equals(empty.noTargetHint().orElse("")), "no target hint");
        SendContract.State waiting = new SendContract.State(UUID.randomUUID(), SendContract.Source.PICKER,
                SendContract.Phase.AWAITING, SendContract.Fault.NONE, Optional.empty(), Optional.of(target("甲")), true, true);
        RedesignContract.HomeViewModel await = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK, Optional.of(waiting)),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(await.actions().primaryIntent() == RedesignContract.ActionIntent.WAIT_DELIVERY, "await delivery");
    }

    private static void journalFirst() {
        RedesignContract.HomeViewModel damaged = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.DAMAGED),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(damaged.actions().primaryIntent() == RedesignContract.ActionIntent.RELOAD_JOURNAL, "damaged journal first");
        RedesignContract.HomeViewModel pending = home(input(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 2, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f));
        check(pending.pendingSendNudge().isPresent()
                && "有 2 次发送需要核对".equals(pending.pendingSendNudge().get().label()), "pending count");
    }

    private static void sharing() {
        UUID micId = UUID.randomUUID();
        UUID screenId = UUID.randomUUID();
        RedesignContract.LeaseRef mic = new RedesignContract.LeaseRef(DeskContract.Media.MICROPHONE, "mic", micId, 41);
        RedesignContract.LeaseRef screen = new RedesignContract.LeaseRef(DeskContract.Media.PROJECTION, "screen", screenId, 0);
        RedesignContract.HomeInput both = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK,
                        Optional.empty(), List.of(
                                new DeskContract.Usage(DeskContract.Media.MICROPHONE, Optional.of(mic.toSessionKey()),
                                        DeskContract.Use.ACTIVE, Optional.empty(), true),
                                new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.of(screen.toSessionKey()),
                                        DeskContract.Use.ACTIVE, Optional.empty(), true))),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.of(mic), Optional.of(screen), false, false, false, false, shortcuts(), view(1f));
        RedesignContract.HomeViewModel home = home(both);
        check(home.activeSharing().size() == 2, "both leases");
        check(home.activeSharing().get(0).kind() == RedesignContract.SharingKind.MICROPHONE
                && home.activeSharing().get(0).lease().orElseThrow().equals(mic)
                && "停止并关闭麦克风共享".equals(home.activeSharing().get(0).actionDescription()), "mic stop copy");
        check(home.activeSharing().get(1).kind() == RedesignContract.SharingKind.PROJECTION
                && "停止本次投屏".equals(home.activeSharing().get(1).actionDescription())
                && "仅结束这次投屏".equals(home.activeSharing().get(1).subtitle()), "projection stop copy");
        RedesignContract.HomeInput stopping = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.of(mic), Optional.empty(), true, false, false, false, shortcuts(), view(1f));
        RedesignContract.HomeViewModel stop = home(stopping);
        check(stop.activeSharing().get(0).action() == RedesignContract.SharingAction.DISABLED_STOPPING
                && "停止中".equals(stop.activeSharing().get(0).actionLabel()), "stopping disabled");
        RedesignContract.HomeInput verify = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.of(mic), Optional.empty(), false, true, false, false, shortcuts(), view(1f));
        check(home(verify).activeSharing().get(0).action() == RedesignContract.SharingAction.VERIFY, "verify action");
        RedesignContract.HomeInput failedSave = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.empty(), Optional.empty(), false, false, true, false, shortcuts(), view(1f));
        RedesignContract.HomeViewModel nudge = home(failedSave);
        check(nudge.activeSharing().isEmpty() && nudge.micSaveNudge().isPresent()
                && "retryMicSave".equals(nudge.micSaveNudge().get().actionKey()), "save nudge");
        DeskContract.Usage confirming = new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.of(screen.toSessionKey()),
                DeskContract.Use.CONFIRMING, Optional.empty(), true);
        RedesignContract.HomeInput confirm = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, ready(one()), 0, SendContract.StoreResult.OK,
                        Optional.empty(), List.of(confirming)),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.empty(), Optional.of(screen), false, false, false, false, shortcuts(), view(1f));
        check("等待你确认投屏".equals(home(confirm).activeSharing().get(0).title()), "confirming projection");
    }

    private static void pauseAndFont() {
        RedesignContract.LeaseRef mic = new RedesignContract.LeaseRef(DeskContract.Media.MICROPHONE, "mic", UUID.randomUUID(), 3);
        RedesignContract.HomeInput paused = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.NO, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.of(mic), Optional.empty(), false, false, false, false, shortcuts(), view(1f));
        RedesignContract.HomeViewModel home = home(paused);
        check(home.hero().badge() == RedesignContract.HeroBadge.PAUSED && !home.hero().showRoutes(), "paused hero");
        check(!home.actions().showPause() && home.actions().primaryIntent() == RedesignContract.ActionIntent.RESUME_STATION, "resume");
        RedesignContract.HomeInput live = new RedesignContract.HomeInput(
                facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB,
                Optional.of(mic), Optional.empty(), false, false, false, false, shortcuts(), view(2f));
        RedesignContract.HomeViewModel urgent = home(live);
        check(urgent.urgentFirst(), "font 200");
        check(urgent.actions().pauseNeedsConfirm()
                && urgent.actions().pauseConfirmMessage().orElse("").contains("暂停会中断连接，保留你的能力开关。"), "pause copy");
        check(home(input(facts(DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, ready(one()), 0, SendContract.StoreResult.OK),
                RedesignContract.PairingReadStatus.PAIRED, RedesignContract.LocalTransport.USB, 1f)).shortcuts().size() == 3, "three shortcuts");
    }

    private static void capabilities() {
        List<DeskContract.Row> rows = new ArrayList<>();
        for (DeskContract.Feature feature : DeskContract.Feature.values()) {
            DeskContract.Tri selected = feature == DeskContract.Feature.WRITE || feature == DeskContract.Feature.SHELL
                    || feature == DeskContract.Feature.MICROPHONE ? DeskContract.Tri.NO : DeskContract.Tri.YES;
            rows.add(new DeskContract.Row(feature, 0, selected, java.util.Map.of(), DeskContract.Write.IDLE, DeskContract.Problem.NONE));
        }
        RedesignContract.CapabilityInput input = new RedesignContract.CapabilityInput(
                new DeskContract.Facts(1, 1, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE,
                        List.of(), rows, ready(one()), Optional.empty(), SendContract.StoreResult.OK, 0),
                false, false, false, false, true, false, 2, false, true, true, true);
        RedesignContract.CapabilityViewModel model = VisualPolicy.INSTANCE.projectCapabilities(input);
        check(model.groups().size() == 4, "four groups");
        check("设备与高级".equals(model.groups().get(3).title()), "device group");
        Set<RedesignContract.IconKey> icons = new LinkedHashSet<>();
        int count = 0;
        RedesignContract.CapabilityItemModel write = null;
        RedesignContract.CapabilityItemModel mic = null;
        for (RedesignContract.CapabilityGroupModel group : model.groups()) {
            for (RedesignContract.CapabilityItemModel item : group.items()) {
                icons.add(item.icon());
                count++;
                if (item.feature() == DeskContract.Feature.WRITE) {
                    write = item;
                }
                if (item.feature() == DeskContract.Feature.MICROPHONE) {
                    mic = item;
                }
            }
        }
        check(count == 12 && icons.size() == 12, "twelve icons");
        check(write != null && write.toggleGate() == RedesignContract.CapabilityGate.SENSITIVE_CONFIRM, "write confirm");
        check(mic != null && mic.toggleGate() == RedesignContract.CapabilityGate.SENSITIVE_CONFIRM, "mic confirm");
        RedesignContract.CapabilityInput activeMic = new RedesignContract.CapabilityInput(
                input.facts(), true, false, false, false, false, false, 1, true, false, false, true);
        RedesignContract.CapabilityItemModel live = find(VisualPolicy.INSTANCE.projectCapabilities(activeMic), DeskContract.Feature.MICROPHONE);
        check(live.toggleGate() == RedesignContract.CapabilityGate.STOP_ACTIVE_MIC && "正在共享".equals(live.hint()), "stop active mic");
        RedesignContract.CapabilityInput verify = new RedesignContract.CapabilityInput(
                input.facts(), false, false, true, false, false, false, 0, false, false, false, true);
        check(find(VisualPolicy.INSTANCE.projectCapabilities(verify), DeskContract.Feature.MICROPHONE).toggleGate()
                == RedesignContract.CapabilityGate.VERIFY_ACTIVE_MIC, "verify mic");
        RedesignContract.CapabilityInput retry = new RedesignContract.CapabilityInput(
                input.facts(), false, false, false, true, false, false, 0, false, false, false, true);
        check(find(VisualPolicy.INSTANCE.projectCapabilities(retry), DeskContract.Feature.MICROPHONE).toggleGate()
                == RedesignContract.CapabilityGate.RETRY_MIC_SAVE, "retry mic save");
        RedesignContract.CapabilityInput allowed = new RedesignContract.CapabilityInput(
                new DeskContract.Facts(1, 1, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE,
                        List.of(), List.of(new DeskContract.Row(DeskContract.Feature.MICROPHONE, 0, DeskContract.Tri.YES, java.util.Map.of(),
                        DeskContract.Write.IDLE, DeskContract.Problem.NONE)), ready(one()), Optional.empty(), SendContract.StoreResult.OK, 0),
                false, false, false, false, false, false, 0, false, true, true, true);
        check("已允许请求，当前未使用".equals(find(VisualPolicy.INSTANCE.projectCapabilities(allowed), DeskContract.Feature.MICROPHONE).hint()), "allowed idle");
        RedesignContract.CapabilityInput screen = new RedesignContract.CapabilityInput(
                input.facts(), false, false, false, false, true, false, 0, false, true, true, true);
        check("正在投屏".equals(find(VisualPolicy.INSTANCE.projectCapabilities(screen), DeskContract.Feature.SCREEN).hint()), "screen hint");
    }

    private static void activity() {
        SendContract.Pending pending = new SendContract.Pending(1, UUID.randomUUID(), 50, SendContract.Route.LOCAL, "笔记.txt");
        SendContract.Recovery recovery = new SendContract.Recovery(SendContract.StoreResult.OK, List.of(pending));
        DeskContract.History failed = new DeskContract.History(1, DeskContract.Read.UNAVAILABLE, false, OptionalInt.empty(), List.of(), Optional.empty());
        RedesignContract.ActivityViewModel blocked = VisualPolicy.INSTANCE.projectActivity(
                new RedesignContract.ActivityInput(failed, recovery, Optional.empty(), 100, 80, 10));
        check(blocked.needsAttention().size() == 1 && !blocked.needsAttention().get(0).allowResend(), "receipt failure keeps pending");
        check(blocked.receiptError().isPresent() && blocked.localJournalError().isEmpty(), "receipt error only");
        DeskContract.Entry receipt = new DeskContract.Entry(DeskContract.Origin.RECEIPT, "r1", 90, "读取文件",
                Optional.of("本地"), DeskContract.Result.COMPLETE);
        DeskContract.History ok = new DeskContract.History(1, DeskContract.Read.OK, false, OptionalInt.empty(), List.of(receipt), Optional.empty());
        SendContract.Recovery damaged = new SendContract.Recovery(SendContract.StoreResult.DAMAGED, List.of(pending));
        RedesignContract.ActivityViewModel mixed = VisualPolicy.INSTANCE.projectActivity(
                new RedesignContract.ActivityInput(ok, damaged, Optional.empty(), 100, 80, 10));
        check(mixed.localJournalError().isPresent() && mixed.todayRows().size() == 1 && mixed.needsAttention().size() == 1, "damaged keeps receipts");
        RedesignContract.ActivityViewModel empty = VisualPolicy.INSTANCE.projectActivity(new RedesignContract.ActivityInput(
                new DeskContract.History(1, DeskContract.Read.OK, false, OptionalInt.empty(), List.of(), Optional.empty()),
                new SendContract.Recovery(SendContract.StoreResult.OK, List.of()), Optional.empty(), 100, 80, 10));
        check(empty.showEmptyState(), "empty");
        DeskContract.Entry older = new DeskContract.Entry(DeskContract.Origin.RECEIPT, "r2", 5, "通知", Optional.empty(), DeskContract.Result.FAILED);
        RedesignContract.ActivityViewModel buckets = VisualPolicy.INSTANCE.projectActivity(new RedesignContract.ActivityInput(
                new DeskContract.History(1, DeskContract.Read.OK, false, OptionalInt.empty(), List.of(receipt, older), Optional.empty()),
                new SendContract.Recovery(SendContract.StoreResult.OK, List.of()), Optional.empty(), 100, 80, 10));
        check(buckets.todayRows().size() == 1 && buckets.earlierRows().size() == 1 && !buckets.showEmptyState(), "buckets");
        SendContract.State inflight = new SendContract.State(UUID.randomUUID(), SendContract.Source.PICKER,
                SendContract.Phase.SENDING, SendContract.Fault.NONE, Optional.empty(), Optional.empty(), false, true);
        RedesignContract.ActivityViewModel current = VisualPolicy.INSTANCE.projectActivity(new RedesignContract.ActivityInput(
                new DeskContract.History(1, DeskContract.Read.NOT_READY, false, OptionalInt.empty(), List.of(), Optional.empty()),
                new SendContract.Recovery(SendContract.StoreResult.OK, List.of()), Optional.of(inflight), 100, 80, 10));
        check(current.currentSend().isPresent() && current.receiptError().isPresent() && !current.currentSend().get().allowResend(), "inflight kept");
    }

    private static RedesignContract.CapabilityItemModel find(RedesignContract.CapabilityViewModel model, DeskContract.Feature feature) {
        for (RedesignContract.CapabilityGroupModel group : model.groups()) {
            for (RedesignContract.CapabilityItemModel item : group.items()) {
                if (item.feature() == feature) {
                    return item;
                }
            }
        }
        throw new AssertionError("missing " + feature);
    }

    private static RedesignContract.HomeViewModel home(RedesignContract.HomeInput input) {
        return VisualPolicy.INSTANCE.projectHome(input);
    }

    private static RedesignContract.HomeInput input(DeskContract.Facts facts, RedesignContract.PairingReadStatus pairing,
                                                    RedesignContract.LocalTransport transport, float font) {
        return new RedesignContract.HomeInput(facts, pairing, transport, Optional.empty(), Optional.empty(),
                false, false, false, false, shortcuts(), view(font));
    }

    private static RedesignContract.Viewport view(float font) {
        return new RedesignContract.Viewport(360, font);
    }

    private static RedesignContract.ShortcutSummary shortcuts() {
        return new RedesignContract.ShortcutSummary("同步就绪", RedesignContract.Tone.POSITIVE,
                "均已就绪", RedesignContract.Tone.POSITIVE, "运行中", RedesignContract.Tone.POSITIVE);
    }

    private static DeskContract.Facts facts(DeskContract.Tri master, DeskContract.Link local, DeskContract.Link remote,
                                            SendContract.Targets targets, int unresolved, SendContract.StoreResult journal) {
        return facts(master, local, remote, targets, unresolved, journal, Optional.empty());
    }

    private static DeskContract.Facts facts(DeskContract.Tri master, DeskContract.Link local, DeskContract.Link remote,
                                            SendContract.Targets targets, int unresolved, SendContract.StoreResult journal,
                                            Optional<SendContract.State> sending) {
        return facts(master, local, remote, targets, unresolved, journal, sending, List.of());
    }

    private static DeskContract.Facts facts(DeskContract.Tri master, DeskContract.Link local, DeskContract.Link remote,
                                            SendContract.Targets targets, int unresolved, SendContract.StoreResult journal,
                                            Optional<SendContract.State> sending, List<DeskContract.Usage> usage) {
        return new DeskContract.Facts(1, 1, master, DeskContract.Tri.YES, local, remote, usage, List.of(),
                targets, sending, journal, unresolved);
    }

    private static SendContract.Targets ready(List<SendContract.Target> choices) {
        return new SendContract.Targets(SendContract.Availability.READY, choices);
    }

    private static SendContract.Targets none() {
        return new SendContract.Targets(SendContract.Availability.NONE, List.of());
    }

    private static List<SendContract.Target> one() {
        return List.of(target("办公室"));
    }

    private static SendContract.Target target(String label) {
        return new SendContract.Target(UUID.randomUUID(), SendContract.Route.LOCAL, 1, label);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
