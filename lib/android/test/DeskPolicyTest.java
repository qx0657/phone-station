package dev.phonestation;

import java.util.ArrayList;
import java.util.EnumMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** 能力分组、首页动作、旧入口和设置写入。不连接手机。 */
final class DeskPolicyTest {
    public static void main(String[] args) throws Exception {
        keys();
        groups();
        hints();
        actions();
        navigation();
        coalesce();
        settings();
        System.out.println("desk policy ok");
    }

    private static void keys() {
        List<String> round = new ArrayList<>();
        for (String key : DeskPolicy.keys()) {
            DeskContract.Feature feature = DeskPolicy.feature(key);
            check(feature != null && DeskPolicy.key(feature).equals(key), "round trip " + key);
            round.add(key);
        }
        check(round.size() == 12 && Set.copyOf(round).size() == 12, "twelve keys");
        for (String key : FeaturePolicy.KEYS) {
            check(round.contains(key), "existing key " + key);
        }
        check(round.contains("microphone"), "microphone stays separate");
        check(DeskPolicy.feature("nope") == null, "unknown key");
    }

    private static void groups() {
        List<DeskContract.Feature> all = new ArrayList<>();
        for (DeskContract.Group group : DeskContract.Group.values()) {
            List<DeskContract.Feature> features = DeskPolicy.INSTANCE.group(group);
            check(Set.copyOf(features).size() == features.size(), "duplicate " + group);
            all.addAll(features);
        }
        check(all.equals(List.of(
                DeskContract.Feature.CLIPBOARD, DeskContract.Feature.NOTIFICATIONS, DeskContract.Feature.ALERTS,
                DeskContract.Feature.READ, DeskContract.Feature.WRITE, DeskContract.Feature.OPEN,
                DeskContract.Feature.CAPTURE, DeskContract.Feature.SCREEN, DeskContract.Feature.MICROPHONE,
                DeskContract.Feature.AWAKE, DeskContract.Feature.TORCH, DeskContract.Feature.SHELL)), "group order");
        DeskContract.Row shell = row(DeskContract.Feature.SHELL, DeskContract.Tri.YES, gate(DeskContract.Tri.YES));
        DeskContract.Row read = row(DeskContract.Feature.READ, DeskContract.Tri.YES, gate(DeskContract.Tri.YES));
        DeskContract.Row write = row(DeskContract.Feature.WRITE, DeskContract.Tri.NO, gate(DeskContract.Tri.YES));
        check(DeskPolicy.installReady(DeskContract.Tri.YES, shell, read, read), "install shares shell and needs read and write");
        check(!DeskPolicy.installReady(DeskContract.Tri.YES, shell, read, write), "install stops when write is off");
        check(!DeskPolicy.keys().contains("install"), "install is not a second switch");
    }

    private static void hints() {
        DeskContract.Path local = new DeskContract.Path(DeskContract.Operation.PRIMARY, DeskContract.Route.LOCAL);
        DeskContract.Path remote = new DeskContract.Path(DeskContract.Operation.PRIMARY, DeskContract.Route.REMOTE);
        DeskContract.Path projection = new DeskContract.Path(DeskContract.Operation.PROJECTION, DeskContract.Route.LOCAL);
        DeskContract.Path enhanced = new DeskContract.Path(DeskContract.Operation.ENHANCED_SCREEN, DeskContract.Route.REMOTE);
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, DeskContract.Write.FAILED, DeskContract.Problem.WRITE_FAILED, gate(DeskContract.Tri.YES))) == DeskContract.Hint.SAVE_FAILED, "save failed");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, DeskContract.Write.UNVERIFIED, DeskContract.Problem.WRITE_FAILED, gate(DeskContract.Tri.YES))) == DeskContract.Hint.VERIFY_SAVE, "unverified save");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, DeskContract.Write.PARTIAL, DeskContract.Problem.WRITE_FAILED, gate(DeskContract.Tri.YES))) == DeskContract.Hint.VERIFY_SAVE, "partial save");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, DeskContract.Write.SAVING, DeskContract.Problem.NONE, gate(DeskContract.Tri.YES))) == DeskContract.Hint.SAVING, "saving");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, DeskContract.Write.NEEDS_CONSENT, DeskContract.Problem.NONE, gate(DeskContract.Tri.YES))) == DeskContract.Hint.WAITING, "consent");
        check(hint(DeskContract.Tri.NO, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, gate(DeskContract.Tri.YES))) == DeskContract.Hint.PAUSED, "paused");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.NO, gate(DeskContract.Tri.YES))) == DeskContract.Hint.OFF, "off");
        check(hint(DeskContract.Tri.UNKNOWN, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, gate(DeskContract.Tri.YES))) == DeskContract.Hint.UNVERIFIED, "master unknown");
        Map<DeskContract.Path, DeskContract.Gate> both = new LinkedHashMap<>();
        both.put(local, gate(DeskContract.Tri.YES));
        both.put(remote, gate(DeskContract.Tri.NO, DeskContract.Need.CONNECTION));
        DeskContract.Summary localOnly = DeskPolicy.INSTANCE.describe(DeskContract.Tri.YES, row(DeskContract.Feature.READ, DeskContract.Tri.YES, both));
        check(localOnly.hint() == DeskContract.Hint.LOCAL_ONLY && localOnly.actions().contains(DeskContract.Need.CONNECTION), "local ok remote failed");
        Map<DeskContract.Path, DeskContract.Gate> remoteOnly = new LinkedHashMap<>();
        remoteOnly.put(local, gate(DeskContract.Tri.NO, DeskContract.Need.CONNECTION));
        remoteOnly.put(remote, gate(DeskContract.Tri.YES));
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.READ, DeskContract.Tri.YES, remoteOnly)) == DeskContract.Hint.REMOTE_ONLY, "remote only");
        Map<DeskContract.Path, DeskContract.Gate> open = new LinkedHashMap<>();
        open.put(local, gate(DeskContract.Tri.YES));
        open.put(remote, gate(DeskContract.Tri.YES));
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.READ, DeskContract.Tri.YES, open)) == DeskContract.Hint.BOTH, "both paths");
        Map<DeskContract.Path, DeskContract.Gate> screen = new LinkedHashMap<>();
        screen.put(projection, gate(DeskContract.Tri.YES));
        screen.put(enhanced, gate(DeskContract.Tri.NO, DeskContract.Need.ENHANCED));
        DeskContract.Summary standard = DeskPolicy.INSTANCE.describe(DeskContract.Tri.YES, row(DeskContract.Feature.SCREEN, DeskContract.Tri.YES, screen));
        check(standard.hint() == DeskContract.Hint.LOCAL_ONLY && standard.actions().equals(List.of(DeskContract.Need.ENHANCED)), "projection without enhanced");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, Map.of(local, gate(DeskContract.Tri.NO, DeskContract.Need.STORAGE)))) == DeskContract.Hint.SYSTEM_REQUIRED, "system");
        DeskContract.Gate configured = new DeskContract.Gate(DeskContract.Tri.YES, DeskContract.Tri.NO, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, List.of(DeskContract.Need.CONFIGURATION));
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.TORCH, DeskContract.Tri.YES, Map.of(local, configured))) == DeskContract.Hint.CONFIG_REQUIRED, "config");
        DeskContract.Gate service = new DeskContract.Gate(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.NO, DeskContract.Tri.YES, DeskContract.Tri.YES, List.of(DeskContract.Need.MCP));
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.SHELL, DeskContract.Tri.YES, Map.of(local, service))) == DeskContract.Hint.SERVICE_UNAVAILABLE, "service");
        DeskContract.Gate phone = new DeskContract.Gate(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.NO, DeskContract.Tri.YES, List.of(DeskContract.Need.PHONE_CONSENT));
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.SCREEN, DeskContract.Tri.YES, Map.of(projection, phone))) == DeskContract.Hint.CONFIRM_ON_PHONE, "phone consent");
        DeskContract.Gate unknown = new DeskContract.Gate(DeskContract.Tri.UNKNOWN, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, List.of(DeskContract.Need.RECHECK));
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, Map.of(local, unknown))) == DeskContract.Hint.UNVERIFIED, "unknown fact");
        check(hint(DeskContract.Tri.YES, row(DeskContract.Feature.CAPTURE, DeskContract.Tri.YES, gate(DeskContract.Tri.YES))) == DeskContract.Hint.LOCAL_ONLY, "ready local");
    }

    private static void actions() {
        SendContract.Target one = target("A");
        SendContract.Target two = target("B");
        SendContract.State sending = new SendContract.State(UUID.randomUUID(), SendContract.Source.PICKER, SendContract.Phase.AWAITING,
                SendContract.Fault.NONE, Optional.empty(), Optional.of(one), true, true);
        check(DeskPolicy.INSTANCE.primary(facts(DeskContract.Tri.NO, DeskContract.Tri.NO, DeskContract.Link.OFFLINE, DeskContract.Link.OFFLINE,
                SendContract.Availability.NONE, List.of(), Optional.of(sending), 0, SendContract.StoreResult.OK)) == DeskContract.Primary.WAIT_FOR_SEND, "in flight first");
        check(primary(DeskContract.Tri.NO, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, SendContract.Availability.READY, List.of(one)) == DeskContract.Primary.RESUME, "paused");
        check(primary(DeskContract.Tri.YES, DeskContract.Tri.NO, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, SendContract.Availability.NONE, List.of()) == DeskContract.Primary.PAIR, "unpaired");
        check(primary(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.UNKNOWN, DeskContract.Link.ONLINE, SendContract.Availability.READY, List.of(one)) == DeskContract.Primary.RECHECK, "incomplete");
        check(primary(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.OFFLINE, DeskContract.Link.OFFLINE, SendContract.Availability.NONE, List.of()) == DeskContract.Primary.CHECK_CONNECTION, "offline");
        check(primary(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE, SendContract.Availability.READY, List.of(one, two)) == DeskContract.Primary.PICK_TARGET, "two targets");
        check(primary(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.OFFLINE, SendContract.Availability.READY, List.of(one)) == DeskContract.Primary.PICK_FILE, "one target");
        DeskContract.Facts pending = facts(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE,
                SendContract.Availability.READY, List.of(one), Optional.empty(), 1, SendContract.StoreResult.OK);
        check(DeskPolicy.homeSections(pending).equals(List.of("connection", "primary", "pending", "clipboard", "notifications", "mcp")), "pending section");
        DeskContract.Facts damaged = facts(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE,
                SendContract.Availability.READY, List.of(one), Optional.empty(), 0, SendContract.StoreResult.DAMAGED);
        check(DeskPolicy.homeSections(damaged).contains("pending"), "damaged journal is not an empty inbox");
        DeskContract.Usage active = new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.empty(), DeskContract.Use.ACTIVE, Optional.empty(), true);
        DeskContract.Facts sharing = new DeskContract.Facts(1, 1, DeskContract.Tri.NO, DeskContract.Tri.YES, DeskContract.Link.ONLINE, DeskContract.Link.ONLINE,
                List.of(active), List.of(), ready(List.of(one)), Optional.empty(), SendContract.StoreResult.OK, 0);
        check(DeskPolicy.homeSections(sharing).get(0).equals("usage"), "usage stays ahead of resume");
        check(active.canStop(), "stop stays available while paused");
    }

    private static void navigation() {
        check(go("", null, null).destination() == DeskContract.Destination.OVERVIEW, "empty");
        check(go("features", null, null).destination() == DeskContract.Destination.FEATURE, "features");
        check(go("capabilities", "nope", null).destination() == DeskContract.Destination.FEATURE && go("capabilities", "nope", null).feature().isEmpty(), "capabilities");
        DeskContract.Go permission = go("permissions", "files.read", null);
        check(permission.destination() == DeskContract.Destination.SYSTEM_PERMISSION && permission.feature().orElse(null) == DeskContract.Feature.READ, "permission");
        check(go("permissions", "missing", null).destination() == DeskContract.Destination.FEATURE, "bad feature");
        DeskContract.Go remote = go("remotePermissions", null, "screen");
        check(remote.destination() == DeskContract.Destination.REMOTE_PERMISSION && "screen".equals(remote.scope().orElse("")), "scope");
        check(go("remotePermissions", null, "root").destination() == DeskContract.Destination.OVERVIEW && go("remotePermissions", null, "root").scope().isEmpty(), "bad scope");
        check(go("clipboard", null, null).destination() == DeskContract.Destination.CLIPBOARD, "clipboard");
        check(go("mcp", null, null).destination() == DeskContract.Destination.MCP, "mcp");
        check(go("gallery", null, null).destination() == DeskContract.Destination.OVERVIEW, "unknown page");
    }

    private static void coalesce() throws Exception {
        SampleCoalescer coalescer = new SampleCoalescer();
        CountDownLatch entered = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        Thread worker = new Thread(() -> coalescer.request(() -> {
            entered.countDown();
            try {
                release.await(2, TimeUnit.SECONDS);
            } catch (InterruptedException error) {
                Thread.currentThread().interrupt();
            }
        }));
        worker.start();
        check(entered.await(2, TimeUnit.SECONDS), "entered");
        coalescer.request(() -> { });
        coalescer.request(() -> { });
        check(coalescer.started() == 1, "in flight keeps one read");
        release.countDown();
        worker.join(2000);
        check(coalescer.started() == 2, "one follow-up");
    }

    private static void settings() throws Exception {
        Memory memory = new Memory();
        SettingCoordinator coordinator = new SettingCoordinator(memory);
        UUID cancel = UUID.randomUUID();
        check(memory.writes.get() == 0, "cancel writes nothing");
        DeskContract.Change first = change(UUID.randomUUID(), 0, DeskContract.Setting.FEATURE, DeskContract.Feature.TORCH, null, true, false);
        DeskContract.Written saved = coordinator.apply(first);
        DeskContract.Written again = coordinator.apply(first);
        check(saved == again && saved.status() == DeskContract.Write.SAVED && memory.writes.get() == 1, "double tap writes once");
        DeskContract.Change clash = change(first.request(), 0, DeskContract.Setting.FEATURE, DeskContract.Feature.AWAKE, null, true, false);
        check(coordinator.apply(clash).error() == DeskContract.Problem.BAD_INPUT && memory.writes.get() == 1, "same request conflict");
        DeskContract.Change stale = change(UUID.randomUUID(), 4, DeskContract.Setting.FEATURE, DeskContract.Feature.TORCH, null, false, false);
        DeskContract.Written staleWritten = coordinator.apply(stale);
        check(staleWritten.error() == DeskContract.Problem.STALE && staleWritten.selectedAfter() == DeskContract.Tri.YES && memory.writes.get() == 1, "stale returns authority");
        DeskContract.Change bad = change(UUID.randomUUID(), 0, DeskContract.Setting.FEATURE, null, null, true, false);
        check(coordinator.apply(bad).error() == DeskContract.Problem.BAD_INPUT && memory.writes.get() == 1, "feature needs a key");
        memory.mcp = DeskContract.Tri.NO;
        DeskContract.Change clipboard = change(UUID.randomUUID(), 0, DeskContract.Setting.FEATURE, DeskContract.Feature.CLIPBOARD, null, true, false);
        check(coordinator.apply(clipboard).status() == DeskContract.Write.NEEDS_CONSENT && memory.mcpWrites.get() == 0 && memory.writes.get() == 1, "mcp consent");
        DeskContract.Change allowed = change(UUID.randomUUID(), 0, DeskContract.Setting.FEATURE, DeskContract.Feature.CLIPBOARD, null, true, true);
        memory.failFeature = true;
        DeskContract.Written partial = coordinator.apply(allowed);
        check(partial.status() == DeskContract.Write.PARTIAL && memory.mcp == DeskContract.Tri.YES && memory.selected(DeskContract.Feature.CLIPBOARD) == DeskContract.Tri.NO, "dependency saved feature failed");
        memory.failFeature = false;
        memory.lie = true;
        DeskContract.Change torch = change(UUID.randomUUID(), memory.revision(DeskContract.Setting.FEATURE, DeskContract.Feature.TORCH, null), DeskContract.Setting.FEATURE, DeskContract.Feature.TORCH, null, false, false);
        check(coordinator.apply(torch).status() == DeskContract.Write.UNVERIFIED, "false commit stays unverified");
        memory.lie = false;
        DeskContract.Written kept = coordinator.retained(torch.request());
        check(kept.status() == DeskContract.Write.UNVERIFIED, "redraw keeps the error");
        AtomicInteger both = new AtomicInteger();
        Thread left = new Thread(() -> {
            coordinator.apply(change(UUID.randomUUID(), 0, DeskContract.Setting.FEATURE, DeskContract.Feature.AWAKE, null, true, false));
            both.incrementAndGet();
        });
        Thread right = new Thread(() -> {
            coordinator.apply(change(UUID.randomUUID(), 0, DeskContract.Setting.FEATURE, DeskContract.Feature.SHELL, null, true, false));
            both.incrementAndGet();
        });
        left.start();
        right.start();
        left.join(2000);
        right.join(2000);
        check(both.get() == 2 && memory.selected(DeskContract.Feature.AWAKE) == DeskContract.Tri.YES && memory.selected(DeskContract.Feature.SHELL) == DeskContract.Tri.YES, "adjacent keys both complete");
        int before = memory.mcpWrites.get();
        coordinator.apply(change(UUID.randomUUID(), memory.revision(DeskContract.Setting.FEATURE, DeskContract.Feature.TORCH, null), DeskContract.Setting.FEATURE, DeskContract.Feature.TORCH, null, false, false));
        check(memory.mcpWrites.get() == before, "turning a feature off leaves mcp");
    }

    private static DeskContract.Hint hint(DeskContract.Tri master, DeskContract.Row row) {
        return DeskPolicy.INSTANCE.describe(master, row).hint();
    }

    private static DeskContract.Primary primary(DeskContract.Tri master, DeskContract.Tri paired, DeskContract.Link local, DeskContract.Link remote,
                                                SendContract.Availability availability, List<SendContract.Target> choices) {
        return DeskPolicy.INSTANCE.primary(facts(master, paired, local, remote, availability, choices, Optional.empty(), 0, SendContract.StoreResult.OK));
    }

    private static DeskContract.Facts facts(DeskContract.Tri master, DeskContract.Tri paired, DeskContract.Link local, DeskContract.Link remote,
                                            SendContract.Availability availability, List<SendContract.Target> choices, Optional<SendContract.State> sending,
                                            int unresolved, SendContract.StoreResult journal) {
        return new DeskContract.Facts(1, 1, master, paired, local, remote, List.of(), List.of(),
                availability == SendContract.Availability.READY ? ready(choices) : new SendContract.Targets(availability, List.of()),
                sending, journal, unresolved);
    }

    private static SendContract.Targets ready(List<SendContract.Target> choices) {
        return new SendContract.Targets(SendContract.Availability.READY, choices);
    }

    private static SendContract.Target target(String label) {
        return new SendContract.Target(UUID.randomUUID(), SendContract.Route.LOCAL, 1, label);
    }

    private static DeskContract.Go go(String page, String feature, String scope) {
        return DeskPolicy.INSTANCE.resolve(page, feature == null ? Optional.empty() : Optional.of(feature), scope == null ? Optional.empty() : Optional.of(scope));
    }

    private static DeskContract.Gate gate(DeskContract.Tri value) {
        return gate(value, null);
    }

    private static DeskContract.Gate gate(DeskContract.Tri value, DeskContract.Need need) {
        List<DeskContract.Need> missing = need == null ? List.of() : List.of(need);
        DeskContract.Tri system = need == DeskContract.Need.STORAGE || need == DeskContract.Need.ENHANCED ? DeskContract.Tri.NO : DeskContract.Tri.YES;
        if (value == DeskContract.Tri.NO && need == DeskContract.Need.CONNECTION) {
            return new DeskContract.Gate(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.NO, missing);
        }
        if (value == DeskContract.Tri.YES) {
            return new DeskContract.Gate(DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, List.of());
        }
        return new DeskContract.Gate(system, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, DeskContract.Tri.YES, missing);
    }

    private static DeskContract.Row row(DeskContract.Feature feature, DeskContract.Tri selected, DeskContract.Gate gate) {
        return row(feature, selected, DeskContract.Write.IDLE, DeskContract.Problem.NONE, Map.of(new DeskContract.Path(DeskContract.Operation.PRIMARY, DeskContract.Route.LOCAL), gate));
    }

    private static DeskContract.Row row(DeskContract.Feature feature, DeskContract.Tri selected, Map<DeskContract.Path, DeskContract.Gate> paths) {
        return row(feature, selected, DeskContract.Write.IDLE, DeskContract.Problem.NONE, paths);
    }

    private static DeskContract.Row row(DeskContract.Feature feature, DeskContract.Tri selected, DeskContract.Write status, DeskContract.Problem error, DeskContract.Gate gate) {
        return row(feature, selected, status, error, Map.of(new DeskContract.Path(DeskContract.Operation.PRIMARY, DeskContract.Route.LOCAL), gate));
    }

    private static DeskContract.Row row(DeskContract.Feature feature, DeskContract.Tri selected, DeskContract.Write status, DeskContract.Problem error, Map<DeskContract.Path, DeskContract.Gate> paths) {
        return new DeskContract.Row(feature, 0, selected, paths, status, error);
    }

    private static DeskContract.Change change(UUID request, long revision, DeskContract.Setting setting, DeskContract.Feature feature, String packageName, boolean desired, boolean allowMcp) {
        return new DeskContract.Change(request, revision, setting, feature == null ? Optional.empty() : Optional.of(feature),
                packageName == null ? Optional.empty() : Optional.of(packageName), desired, allowMcp);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static final class Memory implements SettingCoordinator.Store {
        final Map<DeskContract.Feature, DeskContract.Tri> features = new EnumMap<>(DeskContract.Feature.class);
        final Map<String, Long> revisions = new LinkedHashMap<>();
        final AtomicInteger writes = new AtomicInteger();
        final AtomicInteger mcpWrites = new AtomicInteger();
        DeskContract.Tri master = DeskContract.Tri.YES;
        DeskContract.Tri mcp = DeskContract.Tri.YES;
        boolean failFeature;
        boolean lie;

        Memory() {
            for (DeskContract.Feature feature : DeskContract.Feature.values()) {
                features.put(feature, DeskContract.Tri.NO);
            }
        }

        public long revision(DeskContract.Setting setting, DeskContract.Feature feature, String packageName) {
            return revisions.getOrDefault(token(setting, feature, packageName), 0L);
        }

        public DeskContract.Tri master() { return master; }
        public DeskContract.Tri selected(DeskContract.Feature feature) { return features.getOrDefault(feature, DeskContract.Tri.UNKNOWN); }
        public DeskContract.Tri mcp() { return mcp; }

        public boolean writeMaster(boolean desired) {
            writes.incrementAndGet();
            if (lie) return false;
            master = desired ? DeskContract.Tri.YES : DeskContract.Tri.NO;
            bump(DeskContract.Setting.MASTER, null, null);
            return true;
        }

        public boolean writeSelected(DeskContract.Feature feature, boolean desired) {
            writes.incrementAndGet();
            if (failFeature || lie) return false;
            features.put(feature, desired ? DeskContract.Tri.YES : DeskContract.Tri.NO);
            bump(DeskContract.Setting.FEATURE, feature, null);
            return true;
        }

        public boolean writeMcp(boolean desired) {
            mcpWrites.incrementAndGet();
            writes.incrementAndGet();
            if (lie) return false;
            mcp = desired ? DeskContract.Tri.YES : DeskContract.Tri.NO;
            bump(DeskContract.Setting.MCP, null, null);
            return true;
        }

        public boolean writeExtra(DeskContract.Setting setting, String packageName, boolean desired) {
            writes.incrementAndGet();
            bump(setting, null, packageName);
            return !lie;
        }

        private void bump(DeskContract.Setting setting, DeskContract.Feature feature, String packageName) {
            String token = token(setting, feature, packageName);
            revisions.put(token, revisions.getOrDefault(token, 0L) + 1);
        }

        private static String token(DeskContract.Setting setting, DeskContract.Feature feature, String packageName) {
            return setting + "/" + (feature == null ? "" : feature.name()) + "/" + (packageName == null ? "" : packageName);
        }
    }
}
