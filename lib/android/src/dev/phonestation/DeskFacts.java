package dev.phonestation;

import android.app.Activity;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/** 一轮采样。失败留在对应字段里，不把缺测写成已经就绪。 */
final class DeskFacts implements DeskContract.Reader {
    private final Activity activity;

    DeskFacts(Activity activity) {
        if (activity == null) {
            throw new IllegalArgumentException("facts");
        }
        this.activity = activity;
    }

    @Override
    public DeskContract.Facts sample(DeskContract.Tab tab, long revision) {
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
        DeskContract.Tri paired = host == null ? DeskContract.Tri.UNKNOWN : host.linked ? DeskContract.Tri.YES : DeskContract.Tri.NO;
        DeskContract.Link local = host == null ? DeskContract.Link.UNKNOWN
                : host.localConnected ? DeskContract.Link.ONLINE : DeskContract.Link.OFFLINE;
        DeskContract.Link remote = host == null ? DeskContract.Link.UNKNOWN
                : host.remoteChecking ? DeskContract.Link.CHECKING
                : host.remoteConnected ? DeskContract.Link.ONLINE : DeskContract.Link.OFFLINE;
        List<DeskContract.Usage> usage = new ArrayList<>();
        try {
            DeskContract.Usage screen = ProjectionSessions.usage();
            if (screen.phase() != DeskContract.Use.IDLE && screen.phase() != DeskContract.Use.STOPPED
                    && screen.phase() != DeskContract.Use.DENIED && screen.phase() != DeskContract.Use.EXPIRED
                    && screen.phase() != DeskContract.Use.FAILED) {
                usage.add(screen);
            }
        } catch (RuntimeException ignored) {
            usage.add(new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.empty(),
                    DeskContract.Use.UNKNOWN, Optional.empty(), false));
        }
        try {
            if (MicrophoneProvider.isRecording()) {
                usage.add(new DeskContract.Usage(DeskContract.Media.MICROPHONE, Optional.empty(),
                        DeskContract.Use.ACTIVE, Optional.empty(), true));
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
        try {
            SendContract.Recovery recovery = FileMcpService.sendJournal(activity).read();
            journalStatus = recovery.status();
            if (recovery.status() == SendContract.StoreResult.OK) {
                unresolved = recovery.entries().size();
            }
        } catch (RuntimeException error) {
            journalStatus = SendContract.StoreResult.FAILED;
        }
        Optional<SendContract.State> sending = ShareActivity.inflight(activity);
        List<DeskContract.Row> rows = tab == DeskContract.Tab.CAPABILITIES ? rows(master) : List.of();
        return new DeskContract.Facts(Math.max(0, revision), Math.max(0, System.currentTimeMillis()),
                master, paired, local, remote, usage, rows, targets, sending, journalStatus, unresolved);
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
                rows.add(new DeskContract.Row(feature, 0, selected, java.util.Map.of(),
                        DeskContract.Write.IDLE, DeskContract.Problem.NONE));
            }
        }
        return rows;
    }
}
