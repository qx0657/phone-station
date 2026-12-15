package dev.phonestation;

import java.util.UUID;

/** Pure lease state machine and presentation copy for phone microphone sharing. */
final class MicrophoneLease {
    static final long READY_TIMEOUT_MS = 10_000L;

    enum Tone { ACTIVE, NEUTRAL, ATTENTION }
    enum StopCode { STALE, ALREADY_REQUESTED, ACCEPTED }

    static final class Sample {
        final String id;
        final UUID instance;
        final long epoch;
        final boolean recording;

        Sample(String id, UUID instance, long epoch, boolean recording) {
            this.id = id;
            this.instance = instance;
            this.epoch = epoch;
            this.recording = recording;
        }
    }

    static final class Stop {
        final StopCode code;
        final String id;
        final UUID instance;
        final long epoch;
        final boolean recording;

        Stop(StopCode code, String id, UUID instance, long epoch, boolean recording) {
            this.code = code;
            this.id = id;
            this.instance = instance;
            this.epoch = epoch;
            this.recording = recording;
        }
    }

    private String activeId;
    private UUID instance;
    private long epoch;
    private boolean recording;
    private boolean stopClaimed;
    private boolean verifyStop;
    private long openedAtMs;

    boolean hasActive() { return activeId != null; }
    boolean isRecording() { return activeId != null && recording; }
    String activeId() { return activeId; }
    UUID instance() { return instance; }
    long epoch() { return epoch; }
    boolean verifyStop() { return verifyStop; }

    /** 一次取回当前租约、实例和是否仍在录。 */
    Sample sample() {
        return new Sample(activeId, instance, epoch, isRecording());
    }

    boolean expireIfPending(long nowMs) {
        if (activeId != null && !recording && nowMs - openedAtMs >= READY_TIMEOUT_MS) {
            clear();
            return true;
        }
        return false;
    }

    String status(String eligibility, long nowMs) {
        expireIfPending(nowMs);
        if (!"ready".equals(eligibility)) { return eligibility; }
        return activeId != null ? "busy" : "ready";
    }

    String open(String eligibility, String id, long nowMs) {
        expireIfPending(nowMs);
        if (!"ready".equals(eligibility)) { return eligibility; }
        if (activeId != null) { return "busy"; }
        activeId = id;
        instance = UUID.randomUUID();
        epoch++;
        recording = false;
        stopClaimed = false;
        verifyStop = false;
        openedAtMs = nowMs;
        return "ready";
    }

    /** 缺键、过期或不是当前实例时返回 STALE，调用方不得写偏好。已认领时重复点击不再写。 */
    Stop claimStop(String id, UUID token, long seenEpoch) {
        if (!same(id, token, seenEpoch)) {
            return new Stop(StopCode.STALE, id, token, seenEpoch, false);
        }
        if (stopClaimed) {
            return new Stop(StopCode.ALREADY_REQUESTED, activeId, instance, epoch, recording);
        }
        stopClaimed = true;
        return new Stop(StopCode.ACCEPTED, activeId, instance, epoch, recording);
    }

    boolean same(String id, UUID token, long seenEpoch) {
        return activeId != null && activeId.equals(id) && instance != null && instance.equals(token) && epoch == seenEpoch;
    }

    /** 偏好和释放分开结算。失败时不谎报已关闭，也不永久占住停止标志。 */
    String finishStop(boolean preferenceSaved, boolean released) {
        if (!stopClaimed || activeId == null) {
            return "stale";
        }
        stopClaimed = false;
        if (!preferenceSaved) {
            return "preference";
        }
        if (!released) {
            verifyStop = true;
            return "verify";
        }
        clear();
        return "closed";
    }

    String markReady(String eligibility, String id, long nowMs) {
        expireIfPending(nowMs);
        if (!"ready".equals(eligibility)) { return eligibility; }
        if (activeId != null && activeId.equals(id)) {
            recording = true;
            return "ready";
        }
        return "expired";
    }

    boolean release(String id) {
        if (activeId == null || !activeId.equals(id)) { return false; }
        clear();
        return true;
    }

    boolean clear() {
        if (activeId == null) { return false; }
        activeId = null;
        instance = null;
        recording = false;
        stopClaimed = false;
        verifyStop = false;
        openedAtMs = 0L;
        return true;
    }

    static String summary(String eligibility, boolean hasLease, boolean recording) {
        switch (eligibility) {
            case "unsupported": return "此机型或 Android 版本尚未验证麦克风共享";
            case "paused": return "手机工位已暂停";
            case "wireless": return "等待本地无线 adb 连接";
            case "muted": return "请在手机上允许系统使用麦克风";
            case "ready":
                if (hasLease) { return recording ? "麦克风正在使用" : "正在连接手机麦克风…"; }
                return "等待 Mac 应用使用";
            default: return "已关闭";
        }
    }

    static Tone tone(String eligibility, boolean hasLease, boolean recording) {
        switch (eligibility) {
            case "ready":
                return hasLease && recording ? Tone.ACTIVE : Tone.NEUTRAL;
            case "disabled":
                return Tone.NEUTRAL;
            default:
                return Tone.ATTENTION;
        }
    }
}
