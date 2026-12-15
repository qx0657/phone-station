package dev.phonestation;

import java.util.UUID;

final class MicrophoneLeaseTest {
    public static void main(String[] args) {
        MicrophoneLease lease = new MicrophoneLease();
        String id1 = "0123456789abcdef0123456789abcdef";
        String id2 = "fedcba9876543210fedcba9876543210";

        check("ready".equals(lease.status("ready", 1_000L)), "idle ready");
        check("disabled".equals(lease.status("disabled", 1_000L)), "disabled eligibility propagates");
        check("paused".equals(lease.open("paused", id1, 1_000L)), "cannot open while paused");
        check(!lease.hasActive(), "failed open leaves lease idle");

        check("ready".equals(lease.open("ready", id1, 1_000L)), "first lease opens");
        check(lease.hasActive() && !lease.isRecording(), "pending until ready call");
        check("busy".equals(lease.status("ready", 2_000L)), "active lease reports busy");
        check("busy".equals(lease.open("ready", id2, 2_000L)), "second lease blocked while first active");
        check("expired".equals(lease.markReady("ready", id2, 2_000L)), "wrong id cannot ready lease");

        // Half-open lease expires automatically after READY_TIMEOUT_MS
        check("ready".equals(lease.status("ready", 1_000L + MicrophoneLease.READY_TIMEOUT_MS)),
                "stale half-open lease expires");
        check(!lease.hasActive(), "expired pending lease cleared");

        // Full lifecycle: open -> ready -> release -> immediate re-open
        check("ready".equals(lease.open("ready", id1, 20_000L)), "re-open after expiry");
        check("ready".equals(lease.markReady("ready", id1, 20_500L)), "matching id marks recording");
        check(lease.isRecording(), "lease is now recording");
        check(!lease.expireIfPending(20_000L + MicrophoneLease.READY_TIMEOUT_MS * 5),
                "active recording lease never expires as pending");
        check(!lease.release(id2), "wrong id cannot release active lease");
        check(lease.release(id1), "owner id releases active lease immediately");
        check(!lease.hasActive() && !lease.isRecording(), "lease cleared after release");
        check("ready".equals(lease.open("ready", id2, 25_000L)), "next lease acquires immediately after release");
        check(lease.clear(), "revoke clears active lease");
        check(!lease.hasActive(), "cleared lease is empty");
        check("expired".equals(lease.markReady("ready", id2, 26_000L)), "ended lease cannot record");
        check(!lease.isRecording() && !lease.hasActive(), "ended lease stays idle");
        check(!lease.clear(), "clearing an empty lease does not release again");

        // Summary copy and semantic tones
        check("麦克风正在使用".equals(MicrophoneLease.summary("ready", true, true)), "recording summary");
        check(MicrophoneLease.tone("ready", true, true) == MicrophoneLease.Tone.ACTIVE, "recording is active tone");
        check("正在连接手机麦克风…".equals(MicrophoneLease.summary("ready", true, false)), "connecting summary");
        check(MicrophoneLease.tone("ready", true, false) == MicrophoneLease.Tone.NEUTRAL, "connecting is neutral tone");
        check("等待 Mac 应用使用".equals(MicrophoneLease.summary("ready", false, false)), "waiting summary");
        check(MicrophoneLease.tone("ready", false, false) == MicrophoneLease.Tone.NEUTRAL, "waiting is neutral tone");
        check("等待本地无线 adb 连接".equals(MicrophoneLease.summary("wireless", false, false)), "wireless summary");
        check(MicrophoneLease.tone("wireless", false, false) == MicrophoneLease.Tone.ATTENTION, "wireless is attention tone");
        check("请在手机上允许系统使用麦克风".equals(MicrophoneLease.summary("muted", false, false)), "muted summary");
        check(MicrophoneLease.tone("muted", false, false) == MicrophoneLease.Tone.ATTENTION, "muted is attention tone");
        check("手机工位已暂停".equals(MicrophoneLease.summary("paused", false, false)), "paused summary");
        check(MicrophoneLease.tone("paused", false, false) == MicrophoneLease.Tone.ATTENTION, "paused is attention tone");
        check("已关闭".equals(MicrophoneLease.summary("disabled", false, false)), "disabled summary");
        check(MicrophoneLease.tone("disabled", false, false) == MicrophoneLease.Tone.NEUTRAL, "disabled is neutral tone");

        check("ready".equals(lease.open("ready", id1, 30_000L)), "lease A opens");
        check("ready".equals(lease.markReady("ready", id1, 30_100L)), "lease A records");
        MicrophoneLease.Sample first = lease.sample();
        check(lease.release(id1), "lease A ends");
        check("ready".equals(lease.open("ready", id1, 31_000L)), "same id opens a new lease");
        check("ready".equals(lease.markReady("ready", id1, 31_100L)), "new lease records");
        MicrophoneLease.Sample second = lease.sample();
        int[] writes = {0};
        int[] callbacks = {0};
        MicrophoneLease.Stop stale = lease.claimStop(first.id, first.instance, first.epoch);
        if (stale.code == MicrophoneLease.StopCode.ACCEPTED) {
            writes[0]++;
            callbacks[0]++;
        }
        check(stale.code == MicrophoneLease.StopCode.STALE && writes[0] == 0 && callbacks[0] == 0, "old notification writes nothing");
        check(lease.isRecording() && second.instance.equals(lease.instance()), "new writer stays up");
        check("busy".equals(lease.open("ready", id2, 32_000L)), "open while the current lease is up stays busy");
        MicrophoneLease.Stop legal = lease.claimStop(second.id, second.instance, second.epoch);
        check(legal.code == MicrophoneLease.StopCode.ACCEPTED && legal.recording, "legal stop sees recording");
        check(lease.claimStop(second.id, second.instance, second.epoch).code == MicrophoneLease.StopCode.ALREADY_REQUESTED, "second click does not write again");
        check("preference".equals(lease.finishStop(false, true)) && lease.isRecording() && !lease.verifyStop(), "failed save keeps recording");
        legal = lease.claimStop(second.id, second.instance, second.epoch);
        check(legal.code == MicrophoneLease.StopCode.ACCEPTED, "retry after a failed save");
        check("verify".equals(lease.finishStop(true, false)) && lease.verifyStop() && lease.hasActive(), "failed release stays verifiable");
        check(!lease.sample().instance.equals(new UUID(0, 0)) && "busy".equals(lease.open("ready", id2, 33_000L)), "verify does not accept another lease");
        legal = lease.claimStop(lease.activeId(), lease.instance(), lease.epoch());
        writes[0] = legal.code == MicrophoneLease.StopCode.ACCEPTED ? 1 : 0;
        check("closed".equals(lease.finishStop(true, true)) && writes[0] == 1 && !lease.hasActive(), "saved and released closes once");
        System.out.println("MicrophoneLeaseTest ok");
    }

    private static void check(boolean condition, String message) {
        if (!condition) { throw new AssertionError(message); }
    }
}
