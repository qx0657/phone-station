package dev.phonestation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.Set;
import java.util.UUID;

/** 首页、能力和活动共用的纯 Java 事实。不读取设备，也不发起授权。 */
interface DeskContract {
    enum Tab { HOME, CAPABILITIES, ACTIVITY }
    enum Feature { CLIPBOARD, NOTIFICATIONS, ALERTS, READ, WRITE, OPEN,
        CAPTURE, SCREEN, MICROPHONE, AWAKE, TORCH, SHELL }
    enum Group { HANDOFF, FILES, MEDIA, DEVICE }
    enum Tri { YES, NO, UNKNOWN }
    enum Route { LOCAL, REMOTE }
    enum Link { DISABLED, UNCONFIGURED, CHECKING, PENDING, ONLINE, OFFLINE, UNKNOWN }
    enum Need { STORAGE, ENHANCED, WRITE_SETTINGS, SHOW_NOTIFICATIONS,
        NOTIFICATION_ACCESS, SELECT_APPS, MCP, CONNECTION, REMOTE_SCOPE,
        PHONE_CONSENT, MICROPHONE, CONFIGURATION, RECHECK }
    enum Operation { PRIMARY, PROJECTION, ENHANCED_SCREEN, INSTALL }
    enum Hint { SAVE_FAILED, VERIFY_SAVE, SAVING, PAUSED, OFF, UNVERIFIED,
        SYSTEM_REQUIRED, CONFIG_REQUIRED, LOCAL_ONLY, REMOTE_ONLY, BOTH,
        WAITING, READY, CONFIRM_ON_PHONE, SERVICE_UNAVAILABLE }
    enum Primary { RESUME, PAIR, CHECK_CONNECTION, PICK_TARGET, PICK_FILE,
        RECHECK, REVIEW_SEND, WAIT_FOR_SEND }
    enum Destination { OVERVIEW, FEATURE, SYSTEM_PERMISSION, REMOTE_PERMISSION,
        CONNECTION, PAIRING, CLIPBOARD, NOTIFICATIONS, APP_PICKER, MCP,
        RECEIPT, LOCAL_SEND, SETTINGS }
    enum Media { PROJECTION, MICROPHONE }
    enum Use { UNKNOWN, IDLE, CONFIRMING, STARTING, ACTIVE, STOPPING,
        VERIFY_STOP, STOPPED, DENIED, EXPIRED, FAILED }
    enum StopResult { ACCEPTED, ALREADY_REQUESTED, STALE, NO_HOOK, UNVERIFIED }
    enum Write { IDLE, NEEDS_CONSENT, SAVING, SAVED, FAILED, PARTIAL, UNVERIFIED }
    enum Problem { NONE, READ_FAILED, WRITE_FAILED, STALE, BUSY, NO_HANDLER,
        DEPENDENCY_FAILED, SERVICE_FAILED, INCOMPLETE, TIMEOUT, BAD_INPUT }
    enum Setting { MASTER, FEATURE, MCP, SYNC_PACKAGE, CLIPBOARD_IMAGE }
    enum Read { LOADING, OK, NOT_READY, UNAVAILABLE, MISSING, INVALID }
    enum Result { REQUESTED, RUNNING, COMPLETE, PARTIAL, FAILED, UNKNOWN }
    enum Origin { RECEIPT, LOCAL_SEND }

    record SessionKey(Media media, String id, UUID instance) {
        public SessionKey {
            if (media == null || id == null || id.isEmpty() || instance == null) {
                throw new IllegalArgumentException("session");
            }
        }
    }
    record Usage(Media media, Optional<SessionKey> key, Use phase,
                 Optional<String> verifiedSource, boolean canStop) {
        public Usage {
            if (media == null || phase == null) {
                throw new IllegalArgumentException("usage");
            }
            key = key == null ? Optional.empty() : key;
            verifiedSource = verifiedSource == null ? Optional.empty() : verifiedSource;
        }
    }
    record Gate(Tri system, Tri configured, Tri service, Tri allowed,
                Tri connected, List<Need> missing) {
        public Gate {
            if (system == null || configured == null || service == null || allowed == null || connected == null) {
                throw new IllegalArgumentException("gate");
            }
            missing = copyNeeds(missing);
        }
    }
    record Path(Operation operation, Route route) {
        public Path {
            if (operation == null || route == null) {
                throw new IllegalArgumentException("path");
            }
        }
    }
    record Row(Feature feature, long revision, Tri selected, Map<Path, Gate> paths,
               Write status, Problem error) {
        public Row {
            if (feature == null || selected == null || status == null || error == null || revision < 0) {
                throw new IllegalArgumentException("row");
            }
            if (status == Write.IDLE && error != Problem.NONE) {
                throw new IllegalArgumentException("row");
            }
            paths = copyPaths(paths);
        }
    }
    record Facts(long revision, long sampledAtMillis, Tri master, Tri paired,
                 Link local, Link remote, List<Usage> usage, List<Row> rows,
                 SendContract.Targets targets, Optional<SendContract.State> sending,
                 SendContract.StoreResult journalStatus, int unresolved) {
        public Facts {
            if (revision < 0 || sampledAtMillis < 0 || master == null || paired == null
                    || local == null || remote == null || targets == null || journalStatus == null || unresolved < 0) {
                throw new IllegalArgumentException("facts");
            }
            usage = usage == null ? List.of() : List.copyOf(usage);
            rows = rows == null ? List.of() : List.copyOf(rows);
            sending = sending == null ? Optional.empty() : sending;
            if (journalStatus == SendContract.StoreResult.FAILED || journalStatus == SendContract.StoreResult.DAMAGED) {
                // 读取失败不能被未决计数 0 掩盖，计数只描述已验证的记录。
            }
        }
    }
    record Summary(Hint hint, List<Need> actions, Set<Path> usable) {
        public Summary {
            if (hint == null) {
                throw new IllegalArgumentException("summary");
            }
            actions = copyNeeds(actions);
            usable = usable == null ? Set.of() : Set.copyOf(usable);
        }
    }
    record Anchor(String firstKey, int offsetPx, Optional<String> neighbor, Optional<String> focusKey) {
        public Anchor {
            if (firstKey == null || offsetPx < 0) {
                throw new IllegalArgumentException("anchor");
            }
            neighbor = neighbor == null ? Optional.empty() : neighbor;
            focusKey = focusKey == null ? Optional.empty() : focusKey;
        }
    }
    record PageState(Tab tab, Map<Tab, Anchor> positions, Optional<String> detailKey, long consumedIntent) {
        public PageState {
            if (tab == null || consumedIntent < 0) {
                throw new IllegalArgumentException("page");
            }
            positions = positions == null ? Map.of() : Map.copyOf(positions);
            detailKey = detailKey == null ? Optional.empty() : detailKey;
        }
    }
    record Go(Destination destination, Optional<Feature> feature, Optional<String> scope, Optional<String> itemId) {
        public Go {
            if (destination == null) {
                throw new IllegalArgumentException("go");
            }
            feature = feature == null ? Optional.empty() : feature;
            scope = scope == null ? Optional.empty() : scope;
            itemId = itemId == null ? Optional.empty() : itemId;
        }
    }
    record Change(UUID request, long revision, Setting setting,
                  Optional<Feature> feature, Optional<String> packageName,
                  boolean desired, boolean allowMcpChange) {
        public Change {
            if (request == null || setting == null || revision < 0) {
                throw new IllegalArgumentException("change");
            }
            feature = feature == null ? Optional.empty() : feature;
            packageName = packageName == null ? Optional.empty() : packageName;
        }
    }
    record Written(UUID request, Write status, Tri selectedAfter, Tri mcpAfter,
                   Tri inUseAfter, Problem error) {
        public Written {
            if (request == null || status == null || selectedAfter == null || mcpAfter == null
                    || inUseAfter == null || error == null) {
                throw new IllegalArgumentException("written");
            }
            if (error == Problem.NONE && (status == Write.FAILED || status == Write.PARTIAL || status == Write.UNVERIFIED)) {
                throw new IllegalArgumentException("written");
            }
        }
    }
    record Entry(Origin origin, String id, long timeMillis, String action,
                 Optional<String> source, Result result) {
        public Entry {
            if (origin == null || id == null || id.isEmpty() || timeMillis < 0 || action == null || result == null) {
                throw new IllegalArgumentException("entry");
            }
            source = source == null ? Optional.empty() : source;
        }
    }
    record History(long generation, Read read, boolean truncated, OptionalInt damaged,
                   List<Entry> rows, Optional<String> selectedId) {
        public History {
            if (generation < 0 || read == null) {
                throw new IllegalArgumentException("history");
            }
            damaged = damaged == null ? OptionalInt.empty() : damaged;
            if (damaged.isPresent() && damaged.getAsInt() < 0) {
                throw new IllegalArgumentException("history");
            }
            rows = rows == null ? List.of() : List.copyOf(rows);
            selectedId = selectedId == null ? Optional.empty() : selectedId;
        }
    }
    interface Policy {
        List<Feature> group(Group group);
        Summary describe(Tri master, Row row);
        Primary primary(Facts facts);
        Go resolve(String page, Optional<String> feature, Optional<String> scope);
    }
    interface Reader { Facts sample(Tab tab, long revision); }
    interface Settings { Written apply(Change command); }
    interface Sharing {
        Usage current(Media media);
        StopResult stop(SessionKey expected);
    }
    interface Projection {
        Optional<SessionKey> begin(String id, long elapsedMillis);
        boolean attach(SessionKey expected, Runnable release);
        boolean advance(SessionKey expected, Use next, long elapsedMillis);
        boolean detach(SessionKey expected, Runnable release);
    }
    interface HistoryReader {
        History load(long generation, Origin origin, Optional<String> id);
    }

    private static List<Need> copyNeeds(List<Need> missing) {
        if (missing == null || missing.isEmpty()) {
            return List.of();
        }
        return List.copyOf(missing);
    }

    private static Map<Path, Gate> copyPaths(Map<Path, Gate> paths) {
        if (paths == null || paths.isEmpty()) {
            return Map.of();
        }
        return Map.copyOf(new LinkedHashMap<>(paths));
    }

    static Set<Path> paths(Path... values) {
        Set<Path> set = new LinkedHashSet<>();
        if (values != null) {
            for (Path value : values) {
                if (value != null) {
                    set.add(value);
                }
            }
        }
        return Set.copyOf(set);
    }

    static List<Need> needs(Need... values) {
        List<Need> list = new ArrayList<>();
        if (values != null) {
            for (Need value : values) {
                if (value != null) {
                    list.add(value);
                }
            }
        }
        return List.copyOf(list);
    }
}
