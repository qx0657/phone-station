package dev.phonestation;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;

/** 首页、能力和旧入口共用的纯决策。不读设备，也不写设置。 */
final class DeskPolicy implements DeskContract.Policy {
    static final DeskPolicy INSTANCE = new DeskPolicy();

    private static final Set<String> SCOPES = Set.of(
            "personal", "controls", "files.read", "files.write", "screen", "shell", "capture", "open", "awake", "torch");

    private DeskPolicy() {}

    @Override
    public List<DeskContract.Feature> group(DeskContract.Group group) {
        switch (group) {
            case HANDOFF:
                return List.of(DeskContract.Feature.CLIPBOARD, DeskContract.Feature.NOTIFICATIONS, DeskContract.Feature.ALERTS);
            case FILES:
                return List.of(DeskContract.Feature.READ, DeskContract.Feature.WRITE, DeskContract.Feature.OPEN);
            case MEDIA:
                return List.of(DeskContract.Feature.CAPTURE, DeskContract.Feature.SCREEN, DeskContract.Feature.MICROPHONE);
            case DEVICE:
                return List.of(DeskContract.Feature.AWAKE, DeskContract.Feature.TORCH, DeskContract.Feature.SHELL);
            default:
                return List.of();
        }
    }

    static String key(DeskContract.Feature feature) {
        switch (feature) {
            case CLIPBOARD: return "clipboard";
            case NOTIFICATIONS: return "notifications";
            case ALERTS: return "alerts";
            case READ: return "files.read";
            case WRITE: return "files.write";
            case OPEN: return "open";
            case CAPTURE: return "capture";
            case SCREEN: return "screen";
            case MICROPHONE: return "microphone";
            case AWAKE: return "awake";
            case TORCH: return "torch";
            case SHELL: return "shell";
            default: return "";
        }
    }

    static DeskContract.Feature feature(String key) {
        if (key == null || key.isEmpty()) {
            return null;
        }
        for (DeskContract.Feature feature : DeskContract.Feature.values()) {
            if (key(feature).equals(key)) {
                return feature;
            }
        }
        return null;
    }

    static List<String> keys() {
        List<String> all = new ArrayList<>();
        for (String key : FeaturePolicy.KEYS) {
            all.add(key);
        }
        all.add("microphone");
        return List.copyOf(all);
    }

    /** 安装和终端共用 shell 开关，安装还要读和写都可用。 */
    static boolean installReady(DeskContract.Tri master, DeskContract.Row shell, DeskContract.Row read, DeskContract.Row write) {
        return master == DeskContract.Tri.YES
                && shell.selected() == DeskContract.Tri.YES
                && anyReady(shell)
                && usable(read, DeskContract.Operation.PRIMARY)
                && usable(write, DeskContract.Operation.PRIMARY);
    }

    @Override
    public DeskContract.Summary describe(DeskContract.Tri master, DeskContract.Row row) {
        Set<DeskContract.Path> usable = usablePaths(row);
        List<DeskContract.Need> detail = detailNeeds(row, usable);
        if (row.status() == DeskContract.Write.FAILED) {
            return new DeskContract.Summary(DeskContract.Hint.SAVE_FAILED, detail, usable);
        }
        if (row.status() == DeskContract.Write.UNVERIFIED || row.status() == DeskContract.Write.PARTIAL) {
            return new DeskContract.Summary(DeskContract.Hint.VERIFY_SAVE, detail, usable);
        }
        if (row.status() == DeskContract.Write.SAVING) {
            return new DeskContract.Summary(DeskContract.Hint.SAVING, detail, usable);
        }
        if (row.status() == DeskContract.Write.NEEDS_CONSENT) {
            return new DeskContract.Summary(DeskContract.Hint.WAITING, detail, usable);
        }
        if (master == DeskContract.Tri.NO) {
            return new DeskContract.Summary(DeskContract.Hint.PAUSED, detail, Set.of());
        }
        if (row.selected() == DeskContract.Tri.NO) {
            return new DeskContract.Summary(DeskContract.Hint.OFF, detail, Set.of());
        }
        if (row.selected() == DeskContract.Tri.UNKNOWN || master == DeskContract.Tri.UNKNOWN) {
            return new DeskContract.Summary(DeskContract.Hint.UNVERIFIED, detail, Set.of());
        }
        if (!usable.isEmpty()) {
            boolean local = hasRoute(usable, DeskContract.Route.LOCAL);
            boolean remote = hasRoute(usable, DeskContract.Route.REMOTE);
            DeskContract.Hint hint = local && remote
                    ? DeskContract.Hint.BOTH
                    : local ? DeskContract.Hint.LOCAL_ONLY
                    : remote ? DeskContract.Hint.REMOTE_ONLY
                    : DeskContract.Hint.READY;
            return new DeskContract.Summary(hint, detail, usable);
        }
        if (anyUnknown(row)) {
            return new DeskContract.Summary(DeskContract.Hint.UNVERIFIED, detail, Set.of());
        }
        if (phoneConsentOnly(row)) {
            return new DeskContract.Summary(DeskContract.Hint.CONFIRM_ON_PHONE, detail, Set.of());
        }
        if (any(row, DeskContract.Tri.NO, Kind.SYSTEM)) {
            return new DeskContract.Summary(DeskContract.Hint.SYSTEM_REQUIRED, detail, Set.of());
        }
        if (any(row, DeskContract.Tri.NO, Kind.CONFIGURED)) {
            return new DeskContract.Summary(DeskContract.Hint.CONFIG_REQUIRED, detail, Set.of());
        }
        if (any(row, DeskContract.Tri.NO, Kind.SERVICE)) {
            return new DeskContract.Summary(DeskContract.Hint.SERVICE_UNAVAILABLE, detail, Set.of());
        }
        return new DeskContract.Summary(DeskContract.Hint.UNVERIFIED, detail, Set.of());
    }

    @Override
    public DeskContract.Primary primary(DeskContract.Facts facts) {
        SendContract.State sending = facts.sending().orElse(null);
        if (sending != null) {
            SendContract.Phase phase = sending.phase();
            if (phase == SendContract.Phase.OPENING || phase == SendContract.Phase.SENDING || phase == SendContract.Phase.AWAITING) {
                return DeskContract.Primary.WAIT_FOR_SEND;
            }
            if (phase == SendContract.Phase.REVIEW) {
                return DeskContract.Primary.REVIEW_SEND;
            }
        }
        if (facts.master() == DeskContract.Tri.NO) {
            return DeskContract.Primary.RESUME;
        }
        if (facts.paired() == DeskContract.Tri.NO) {
            return DeskContract.Primary.PAIR;
        }
        if (facts.master() == DeskContract.Tri.UNKNOWN || facts.local() == DeskContract.Link.UNKNOWN || facts.remote() == DeskContract.Link.UNKNOWN) {
            return DeskContract.Primary.RECHECK;
        }
        if (facts.local() == DeskContract.Link.OFFLINE && facts.remote() == DeskContract.Link.OFFLINE) {
            return DeskContract.Primary.CHECK_CONNECTION;
        }
        if (facts.targets().availability() == SendContract.Availability.READY) {
            if (facts.targets().choices().size() > 1) {
                return DeskContract.Primary.PICK_TARGET;
            }
            if (facts.targets().choices().size() == 1) {
                return DeskContract.Primary.PICK_FILE;
            }
        }
        return DeskContract.Primary.CHECK_CONNECTION;
    }

    static List<String> homeSections(DeskContract.Facts facts) {
        List<String> sections = new ArrayList<>();
        boolean showUsage = false;
        for (DeskContract.Usage usage : facts.usage()) {
            if (usage.phase() == DeskContract.Use.CONFIRMING || usage.phase() == DeskContract.Use.STARTING
                    || usage.phase() == DeskContract.Use.ACTIVE || usage.phase() == DeskContract.Use.STOPPING
                    || usage.phase() == DeskContract.Use.VERIFY_STOP) {
                showUsage = true;
            }
        }
        if (showUsage) {
            sections.add("usage");
        }
        sections.add("connection");
        sections.add("primary");
        if (facts.unresolved() > 0
                || facts.journalStatus() == SendContract.StoreResult.FAILED
                || facts.journalStatus() == SendContract.StoreResult.DAMAGED) {
            sections.add("pending");
        }
        sections.add("clipboard");
        sections.add("notifications");
        sections.add("mcp");
        return List.copyOf(sections);
    }

    @Override
    public DeskContract.Go resolve(String page, Optional<String> feature, Optional<String> scope) {
        String name = page == null ? "" : page;
        Optional<DeskContract.Feature> noFeature = Optional.empty();
        Optional<String> none = Optional.empty();
        switch (name) {
            case "features":
            case "capabilities":
                return new DeskContract.Go(DeskContract.Destination.FEATURE, noFeature, none, none);
            case "permissions":
                DeskContract.Feature parsed = feature(feature == null ? null : feature.orElse(null));
                if (parsed == null) {
                    return new DeskContract.Go(DeskContract.Destination.FEATURE, noFeature, none, none);
                }
                return new DeskContract.Go(DeskContract.Destination.SYSTEM_PERMISSION, Optional.of(parsed), none, none);
            case "remotePermissions":
                String raw = scope == null ? "" : scope.orElse("");
                if (!SCOPES.contains(raw)) {
                    return new DeskContract.Go(DeskContract.Destination.OVERVIEW, noFeature, none, none);
                }
                return new DeskContract.Go(DeskContract.Destination.REMOTE_PERMISSION, noFeature, Optional.of(raw), none);
            case "clipboard":
                return new DeskContract.Go(DeskContract.Destination.CLIPBOARD, noFeature, none, none);
            case "mcp":
                return new DeskContract.Go(DeskContract.Destination.MCP, noFeature, none, none);
            default:
                return new DeskContract.Go(DeskContract.Destination.OVERVIEW, noFeature, none, none);
        }
    }

    private static boolean anyReady(DeskContract.Row row) {
        for (DeskContract.Gate gate : row.paths().values()) {
            if (ready(gate)) {
                return true;
            }
        }
        return false;
    }

    private static boolean usable(DeskContract.Row row, DeskContract.Operation operation) {
        if (row.selected() != DeskContract.Tri.YES) {
            return false;
        }
        for (var entry : row.paths().entrySet()) {
            if (entry.getKey().operation() == operation && ready(entry.getValue())) {
                return true;
            }
        }
        return false;
    }

    private static Set<DeskContract.Path> usablePaths(DeskContract.Row row) {
        Set<DeskContract.Path> usable = new LinkedHashSet<>();
        for (var entry : row.paths().entrySet()) {
            if (ready(entry.getValue())) {
                usable.add(entry.getKey());
            }
        }
        return Set.copyOf(usable);
    }

    private static boolean ready(DeskContract.Gate gate) {
        return gate.system() == DeskContract.Tri.YES
                && gate.configured() == DeskContract.Tri.YES
                && gate.service() == DeskContract.Tri.YES
                && gate.allowed() == DeskContract.Tri.YES
                && gate.connected() == DeskContract.Tri.YES
                && gate.missing().isEmpty();
    }

    private static List<DeskContract.Need> detailNeeds(DeskContract.Row row, Set<DeskContract.Path> usable) {
        List<DeskContract.Need> needs = new ArrayList<>();
        for (var entry : row.paths().entrySet()) {
            if (usable.contains(entry.getKey())) {
                continue;
            }
            for (DeskContract.Need need : entry.getValue().missing()) {
                if (!needs.contains(need)) {
                    needs.add(need);
                }
            }
        }
        return List.copyOf(needs);
    }

    private static boolean hasRoute(Set<DeskContract.Path> paths, DeskContract.Route route) {
        for (DeskContract.Path path : paths) {
            if (path.route() == route) {
                return true;
            }
        }
        return false;
    }

    private static boolean anyUnknown(DeskContract.Row row) {
        for (DeskContract.Gate gate : row.paths().values()) {
            if (gate.system() == DeskContract.Tri.UNKNOWN || gate.configured() == DeskContract.Tri.UNKNOWN
                    || gate.service() == DeskContract.Tri.UNKNOWN || gate.allowed() == DeskContract.Tri.UNKNOWN
                    || gate.connected() == DeskContract.Tri.UNKNOWN) {
                return true;
            }
        }
        return false;
    }

    private static boolean phoneConsentOnly(DeskContract.Row row) {
        if (row.paths().isEmpty()) {
            return false;
        }
        for (DeskContract.Gate gate : row.paths().values()) {
            if (gate.system() != DeskContract.Tri.YES || gate.configured() != DeskContract.Tri.YES || gate.service() != DeskContract.Tri.YES) {
                return false;
            }
            if (gate.allowed() == DeskContract.Tri.YES && gate.connected() == DeskContract.Tri.YES && gate.missing().isEmpty()) {
                return false;
            }
            for (DeskContract.Need need : gate.missing()) {
                if (need != DeskContract.Need.PHONE_CONSENT) {
                    return false;
                }
            }
            if (!gate.missing().contains(DeskContract.Need.PHONE_CONSENT)) {
                return false;
            }
        }
        return true;
    }

    private enum Kind { SYSTEM, CONFIGURED, SERVICE }

    private static boolean any(DeskContract.Row row, DeskContract.Tri value, Kind kind) {
        for (DeskContract.Gate gate : row.paths().values()) {
            DeskContract.Tri current = kind == Kind.SYSTEM ? gate.system() : kind == Kind.CONFIGURED ? gate.configured() : gate.service();
            if (current == value) {
                return true;
            }
        }
        return false;
    }
}

/** 同一轮采样还在飞时，后来的请求只保留一份。 */
final class SampleCoalescer {
    private boolean running;
    private boolean pending;
    private int started;

    int started() {
        synchronized (this) {
            return started;
        }
    }

    void request(Runnable read) {
        synchronized (this) {
            if (running) {
                pending = true;
                return;
            }
            running = true;
        }
        for (;;) {
            synchronized (this) {
                started++;
            }
            read.run();
            synchronized (this) {
                if (!pending) {
                    running = false;
                    return;
                }
                pending = false;
            }
        }
    }
}
