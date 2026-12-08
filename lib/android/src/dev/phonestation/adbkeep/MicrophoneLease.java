package dev.phonestation.adbkeep;

/** Pure lease state machine and presentation copy for phone microphone sharing. */
final class MicrophoneLease {
    static final long READY_TIMEOUT_MS = 10_000L;

    enum Tone { ACTIVE, NEUTRAL, ATTENTION }

    private String activeId;
    private boolean recording;
    private long openedAtMs;

    boolean hasActive() { return activeId != null; }
    boolean isRecording() { return activeId != null && recording; }
    String activeId() { return activeId; }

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
        recording = false;
        openedAtMs = nowMs;
        return "ready";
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
        recording = false;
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
