package dev.phonestation;

import dev.phonestation.link.LocalLink;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Optional;
import java.util.UUID;

/** 配对三态、投屏停止报告和契约不变量。不连接手机。 */
final class SharingStopBoundaryTest {
    public static void main(String[] args) throws Exception {
        pairing();
        projection();
        invariants();
        System.out.println("sharing stop boundary ok");
    }

    private static void pairing() throws Exception {
        Path dir = Files.createTempDirectory("grants-boundary");
        Path file = dir.resolve("link-grants");
        LinkGrants grants = LinkGrants.open(file);
        SharingStopContract.PairingSnapshot empty = grants.snapshot();
        check(empty.status() == RedesignContract.PairingReadStatus.UNPAIRED && empty.deviceCount() == 0, "empty unpaired");
        LocalLink.Device mac = LocalLink.Device.generate();
        grants.grant(mac.spki);
        SharingStopContract.PairingSnapshot paired = grants.snapshot();
        check(paired.status() == RedesignContract.PairingReadStatus.PAIRED && paired.deviceCount() == 1, "granted paired");
        Files.writeString(file, "!!!!\n");
        SharingStopContract.PairingSnapshot broken = grants.snapshot();
        check(broken.status() == RedesignContract.PairingReadStatus.READ_FAILED
                && "IllegalArgumentException".equals(broken.errorCode().orElse("")), "corrupt base64");
        check(grants.devices().isEmpty(), "devices stay empty on corrupt");
        Files.delete(file);
        SharingStopContract.PairingSnapshot missing = grants.snapshot();
        check(missing.status() == RedesignContract.PairingReadStatus.READ_FAILED
                && missing.errorCode().isPresent() && missing.deviceCount() == 0, "missing file");
    }

    private static void projection() {
        ProjectionSessions.reset();
        String id = "screen-boundary";
        ProjectionSessions.confirming(id);
        DeskContract.SessionKey key = ProjectionSessions.keyFor(id);
        check(key != null, "session key");
        SharingStopContract.ProjectionStopReport first = ProjectionSessions.stopReport(key);
        check(first.result() == DeskContract.StopResult.ACCEPTED, "first stop accepted");
        SharingStopContract.ProjectionStopReport second = ProjectionSessions.stopReport(key);
        check(second.result() == DeskContract.StopResult.ALREADY_REQUESTED, "repeat stop");
        DeskContract.SessionKey other = new DeskContract.SessionKey(
                DeskContract.Media.PROJECTION, id, UUID.randomUUID());
        SharingStopContract.ProjectionStopReport stale = ProjectionSessions.stopReport(other);
        check(stale.result() == DeskContract.StopResult.STALE, "other instance stale");
        SharingStopContract.ProjectionStopReport missing = ProjectionSessions.stopReport(null);
        check(missing.result() == DeskContract.StopResult.STALE, "null lease stale");
        ProjectionSessions.reset();
    }

    private static void invariants() {
        throwsNow(() -> new SharingStopContract.PairingSnapshot(
                RedesignContract.PairingReadStatus.PAIRED, 0, Optional.empty()), "paired_without_devices");
        throwsNow(() -> new SharingStopContract.PairingSnapshot(
                RedesignContract.PairingReadStatus.UNPAIRED, 2, Optional.empty()), "unpaired_with_devices");
        throwsNow(() -> new SharingStopContract.PairingSnapshot(
                RedesignContract.PairingReadStatus.READ_FAILED, 0, Optional.empty()), "missing_error_code");
        new SharingStopContract.PairingSnapshot(
                RedesignContract.PairingReadStatus.READ_FAILED, 0, Optional.of("IOException"));
        throwsNow(() -> new RedesignContract.Viewport(0, 1f), "viewport");
        throwsNow(() -> new RedesignContract.Viewport(320, Float.NaN), "viewport");
        throwsNow(() -> new RedesignContract.Viewport(320, 0f), "viewport");
        RedesignContract.Viewport wide = new RedesignContract.Viewport(400, 1f);
        check(!wide.isUrgentFirst() && !wide.isLargeFont() && wide.horizontalMarginDp() == 22, "wide margin");
        RedesignContract.Viewport mid = new RedesignContract.Viewport(300, 1.4f);
        check(mid.isLargeFont() && mid.horizontalMarginDp() == 16, "mid margin");
        RedesignContract.Viewport narrow = new RedesignContract.Viewport(274, 2f);
        check(narrow.isUrgentFirst() && narrow.horizontalMarginDp() == 12, "narrow urgent");
        throwsNow(() -> new RedesignContract.ActivityRowModel(
                DeskContract.Origin.LOCAL_SEND, "id", RedesignContract.IconKey.CLOCK, "标题", "本地",
                "待核对", RedesignContract.Tone.ATTENTION, true), "resend_forbidden");
        new RedesignContract.ActivityRowModel(
                DeskContract.Origin.LOCAL_SEND, "id", RedesignContract.IconKey.CLOCK, "标题", "本地",
                "待核对", RedesignContract.Tone.ATTENTION, false);
        throwsNow(() -> new SharingStopContract.MicrophoneStopReport(
                false, true, false, RedesignContract.StopFault.NONE, DeskContract.Use.IDLE), "stale_lease_must_not_mutate");
        throwsNow(() -> new SharingStopContract.MicrophoneStopReport(
                false, false, true, RedesignContract.StopFault.NONE, DeskContract.Use.IDLE), "stale_lease_must_not_mutate");
        new SharingStopContract.MicrophoneStopReport(
                false, false, false, RedesignContract.StopFault.STALE, DeskContract.Use.IDLE);
        throwsNow(() -> new RedesignContract.LeaseRef(null, "id", UUID.randomUUID(), 1), "lease");
        throwsNow(() -> new RedesignContract.ActionBarModel(
                RedesignContract.ActionIntent.CHECK_CONNECTION, "检查连接", RedesignContract.IconKey.RETRY,
                true, true, Optional.empty()), "pauseConfirmMessage");
    }

    private static void throwsNow(Runnable action, String token) {
        try {
            action.run();
            check(false, token);
        } catch (IllegalArgumentException error) {
            check(error.getMessage() != null && error.getMessage().contains(token), token + " " + error.getMessage());
        }
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
