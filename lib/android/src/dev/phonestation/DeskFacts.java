package dev.phonestation;

import android.app.Activity;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

/** 一轮采样。失败留在对应字段里，不把缺测写成已经就绪。 */
final class DeskFacts implements DeskContract.Reader {
    static record SampleBundle(
            DeskContract.Facts facts,
            RedesignContract.PairingReadStatus pairingStatus,
            RedesignContract.LocalTransport localTransport,
            Optional<RedesignContract.LeaseRef> micLease,
            Optional<RedesignContract.LeaseRef> projectionLease,
            boolean micVerifyStop,
            Optional<UUID> firstPendingId,
            int selectedNotifyApps,
            boolean notifyPermissionMissing,
            boolean notifyListenerReady,
            boolean macReady,
            boolean serviceAvailable,
            RedesignContract.ShortcutSummary shortcuts) {}

    private final Activity activity;

    DeskFacts(Activity activity) {
        if (activity == null) {
            throw new IllegalArgumentException("facts");
        }
        this.activity = activity;
    }

    @Override
    public DeskContract.Facts sample(DeskContract.Tab tab, long revision) {
        return sampleBundle(tab, revision).facts();
    }

    SampleBundle sampleBundle(DeskContract.Tab tab, long revision) {
        DeskContract.Tri master;
        try {
            master = StationFeatures.master(activity) ? DeskContract.Tri.YES : DeskContract.Tri.NO;
        } catch (RuntimeException error) {
            master = DeskContract.Tri.UNKNOWN;
        }
        HostProbe host = null;
        try {
            host = HostProbe.current(activity);
        } catch (RuntimeException ignored) {
            host = null;
        }
        SharingStopContract.PairingSnapshot pairing = readPairing();
        DeskContract.Tri paired = pairing.status() == RedesignContract.PairingReadStatus.PAIRED
                ? DeskContract.Tri.YES
                : pairing.status() == RedesignContract.PairingReadStatus.UNPAIRED
                ? DeskContract.Tri.NO
                : DeskContract.Tri.UNKNOWN;
        DeskContract.Link local = host == null ? DeskContract.Link.UNKNOWN
                : host.localConnected ? DeskContract.Link.ONLINE : DeskContract.Link.OFFLINE;
        DeskContract.Link remote = remote(host);
        RedesignContract.LocalTransport transport = transport(host);
        List<DeskContract.Usage> usage = new ArrayList<>();
        Optional<RedesignContract.LeaseRef> projectionLease = Optional.empty();
        try {
            DeskContract.Usage screen = ProjectionSessions.usage();
            if (live(screen.phase()) && screen.key().isPresent()) {
                DeskContract.SessionKey key = screen.key().get();
                projectionLease = Optional.of(new RedesignContract.LeaseRef(
                        DeskContract.Media.PROJECTION, key.id(), key.instance(), 0));
                usage.add(screen);
            }
        } catch (RuntimeException ignored) {
            usage.add(new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.empty(),
                    DeskContract.Use.UNKNOWN, Optional.empty(), false));
        }
        Optional<RedesignContract.LeaseRef> micLease = Optional.empty();
        boolean micVerify = false;
        try {
            micLease = MicrophoneProvider.sampleLease();
            micVerify = MicrophoneProvider.isVerifyStop();
            if (micLease.isPresent() || micVerify || MicrophoneProvider.isRecording()) {
                DeskContract.Use phase = micVerify ? DeskContract.Use.VERIFY_STOP
                        : MicrophoneProvider.isRecording() ? DeskContract.Use.ACTIVE : DeskContract.Use.STOPPING;
                usage.add(new DeskContract.Usage(DeskContract.Media.MICROPHONE,
                        micLease.map(RedesignContract.LeaseRef::toSessionKey),
                        phase, Optional.empty(), micLease.isPresent()));
            }
        } catch (RuntimeException ignored) {
            usage.add(new DeskContract.Usage(DeskContract.Media.MICROPHONE, Optional.empty(),
                    DeskContract.Use.UNKNOWN, Optional.empty(), false));
        }
        SendContract.Targets targets;
        try {
            targets = FileMcpService.delivery().candidates();
        } catch (RuntimeException error) {
            targets = new SendContract.Targets(SendContract.Availability.UNVERIFIED, List.of());
        }
        SendContract.StoreResult journalStatus = SendContract.StoreResult.OK;
        int unresolved = 0;
        Optional<UUID> firstPending = Optional.empty();
        try {
            SendContract.Recovery recovery = FileMcpService.sendJournal(activity).read();
            journalStatus = recovery.status();
            if (recovery.status() == SendContract.StoreResult.OK) {
                unresolved = recovery.entries().size();
                if (!recovery.entries().isEmpty()) {
                    firstPending = Optional.of(recovery.entries().get(0).id());
                }
            }
        } catch (RuntimeException error) {
            journalStatus = SendContract.StoreResult.FAILED;
        }
        Optional<SendContract.State> sending = ShareActivity.inflight(activity);
        List<DeskContract.Row> rows = tab == DeskContract.Tab.CAPABILITIES ? rows(master) : List.of();
        ShortcutRead shortcuts = shortcuts(master);
        DeskContract.Facts facts = new DeskContract.Facts(Math.max(0, revision), Math.max(0, System.currentTimeMillis()),
                master, paired, local, remote, usage, rows, targets, sending, journalStatus, unresolved);
        return new SampleBundle(facts, pairing.status(), transport, micLease, projectionLease, micVerify,
                firstPending, shortcuts.selectedNotifyApps, shortcuts.notifyPermissionMissing,
                shortcuts.notifyListenerReady, shortcuts.macReady, shortcuts.serviceAvailable, shortcuts.summary);
    }

    private SharingStopContract.PairingSnapshot readPairing() {
        try {
            return LinkGrants.open(activity.getFilesDir().toPath().resolve("link-grants")).snapshot();
        } catch (java.io.IOException | RuntimeException error) {
            return new SharingStopContract.PairingSnapshot(
                    RedesignContract.PairingReadStatus.READ_FAILED, 0, Optional.of(error.getClass().getSimpleName()));
        }
    }

    private DeskContract.Link remote(HostProbe host) {
        if (host == null) {
            return DeskContract.Link.UNKNOWN;
        }
        if (host.remoteChecking) {
            return DeskContract.Link.CHECKING;
        }
        if (host.remoteConnected) {
            return DeskContract.Link.ONLINE;
        }
        try {
            if (!RemoteStore.configured(activity)) {
                return DeskContract.Link.UNCONFIGURED;
            }
            if (!RemoteStore.enabled(activity)) {
                return DeskContract.Link.DISABLED;
            }
        } catch (RuntimeException ignored) {
            return DeskContract.Link.OFFLINE;
        }
        return DeskContract.Link.OFFLINE;
    }

    private static RedesignContract.LocalTransport transport(HostProbe host) {
        String raw = host == null || host.localTransport == null ? "" : host.localTransport;
        if ("usb".equals(raw)) {
            return RedesignContract.LocalTransport.USB;
        }
        if ("wireless".equals(raw)) {
            return RedesignContract.LocalTransport.WIFI;
        }
        return RedesignContract.LocalTransport.UNKNOWN;
    }

    private static boolean live(DeskContract.Use phase) {
        return phase != DeskContract.Use.IDLE && phase != DeskContract.Use.STOPPED
                && phase != DeskContract.Use.DENIED && phase != DeskContract.Use.EXPIRED
                && phase != DeskContract.Use.FAILED;
    }

    private List<DeskContract.Row> rows(DeskContract.Tri master) {
        List<DeskContract.Row> rows = new ArrayList<>();
        for (DeskContract.Group group : DeskContract.Group.values()) {
            for (DeskContract.Feature feature : DeskPolicy.INSTANCE.group(group)) {
                String key = DeskPolicy.key(feature);
                DeskContract.Tri selected = DeskContract.Tri.UNKNOWN;
                try {
                    selected = StationFeatures.selected(activity, key) ? DeskContract.Tri.YES : DeskContract.Tri.NO;
                } catch (RuntimeException ignored) {
                    selected = DeskContract.Tri.UNKNOWN;
                }
                rows.add(new DeskContract.Row(feature, 0, selected, gates(key, selected),
                        DeskContract.Write.IDLE, DeskContract.Problem.NONE));
            }
        }
        return rows;
    }

    private java.util.Map<DeskContract.Path, DeskContract.Gate> gates(String key, DeskContract.Tri selected) {
        DeskContract.Path local = new DeskContract.Path(DeskContract.Operation.PRIMARY, DeskContract.Route.LOCAL);
        try {
            List<String> gaps = FeatureReadiness.gaps(activity, key);
            DeskContract.Tri system = DeskContract.Tri.YES;
            DeskContract.Tri configured = DeskContract.Tri.YES;
            DeskContract.Tri service = DeskContract.Tri.YES;
            List<DeskContract.Need> missing = new ArrayList<>();
            for (String gap : gaps) {
                if (gap.contains("未授权") || gap.contains("Shizuku")) {
                    system = DeskContract.Tri.NO;
                    missing.add(DeskContract.Need.ENHANCED);
                } else if (gap.contains("尚未选择") || gap.contains("远程")) {
                    configured = DeskContract.Tri.NO;
                    missing.add(DeskContract.Need.CONFIGURATION);
                } else {
                    service = DeskContract.Tri.NO;
                    missing.add(DeskContract.Need.RECHECK);
                }
            }
            DeskContract.Gate gate = new DeskContract.Gate(
                    system, configured, service, selected, DeskContract.Tri.UNKNOWN, missing);
            return java.util.Map.of(local, gate);
        } catch (RuntimeException error) {
            return java.util.Map.of(local, new DeskContract.Gate(
                    DeskContract.Tri.UNKNOWN, DeskContract.Tri.UNKNOWN, DeskContract.Tri.UNKNOWN,
                    DeskContract.Tri.UNKNOWN, DeskContract.Tri.UNKNOWN, List.of()));
        }
    }

    private ShortcutRead shortcuts(DeskContract.Tri master) {
        String clip = "需检查";
        RedesignContract.Tone clipTone = RedesignContract.Tone.ATTENTION;
        try {
            if (master != DeskContract.Tri.YES) {
                clip = "工位已暂停";
            } else if (StationFeatures.selected(activity, "clipboard")) {
                clip = "同步就绪";
                clipTone = RedesignContract.Tone.POSITIVE;
            } else {
                clip = "已关闭";
                clipTone = RedesignContract.Tone.NEUTRAL;
            }
        } catch (RuntimeException ignored) {
            clip = "需检查";
            clipTone = RedesignContract.Tone.ATTENTION;
        }
        String notify = "需检查";
        RedesignContract.Tone notifyTone = RedesignContract.Tone.ATTENTION;
        int selectedApps = 0;
        boolean permissionMissing = true;
        boolean listenerReady = false;
        boolean macReady = false;
        try {
            Json status = PhoneNotifications.status(activity);
            boolean enabled = bool(status, "enabled");
            boolean access = bool(status, "accessGranted");
            listenerReady = bool(status, "listenerConnected");
            macReady = bool(status, "macOnline");
            permissionMissing = !access;
            if (status.has("selectedCount")) {
                selectedApps = (int) Math.max(0, status.get("selectedCount").longValue());
            }
            if (!enabled || !access) {
                notify = "需处理";
                notifyTone = RedesignContract.Tone.ATTENTION;
            } else if (!macReady) {
                notify = "待 Mac 接收";
                notifyTone = RedesignContract.Tone.ATTENTION;
            } else {
                notify = "均已就绪";
                notifyTone = RedesignContract.Tone.POSITIVE;
            }
        } catch (RuntimeException ignored) {
            notify = "需检查";
            notifyTone = RedesignContract.Tone.ATTENTION;
        }
        String mcp = "需检查";
        RedesignContract.Tone mcpTone = RedesignContract.Tone.ATTENTION;
        boolean service = false;
        try {
            Json status = FileMcpService.status(activity);
            mcp = status.get("label").string();
            service = bool(status, "available");
            boolean attention = bool(status, "attention");
            mcpTone = attention ? RedesignContract.Tone.ATTENTION
                    : service ? RedesignContract.Tone.POSITIVE : RedesignContract.Tone.NEUTRAL;
        } catch (RuntimeException ignored) {
            mcp = "需检查";
            mcpTone = RedesignContract.Tone.ATTENTION;
        }
        return new ShortcutRead(new RedesignContract.ShortcutSummary(clip, clipTone, notify, notifyTone, mcp, mcpTone),
                selectedApps, permissionMissing, listenerReady, macReady, service);
    }

    private static boolean bool(Json json, String key) {
        if (!json.has(key) || json.get(key) == null) {
            return false;
        }
        try {
            return json.get(key).boolValue();
        } catch (RuntimeException error) {
            return false;
        }
    }

    private static final class ShortcutRead {
        final RedesignContract.ShortcutSummary summary;
        final int selectedNotifyApps;
        final boolean notifyPermissionMissing;
        final boolean notifyListenerReady;
        final boolean macReady;
        final boolean serviceAvailable;

        ShortcutRead(RedesignContract.ShortcutSummary summary, int selectedNotifyApps, boolean notifyPermissionMissing,
                     boolean notifyListenerReady, boolean macReady, boolean serviceAvailable) {
            this.summary = summary;
            this.selectedNotifyApps = selectedNotifyApps;
            this.notifyPermissionMissing = notifyPermissionMissing;
            this.notifyListenerReady = notifyListenerReady;
            this.macReady = macReady;
            this.serviceAvailable = serviceAvailable;
        }
    }
}
