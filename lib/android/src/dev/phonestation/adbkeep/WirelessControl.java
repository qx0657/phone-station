package dev.phonestation.adbkeep;

/** 手动操作与自动保持共用的规则；调用方与保持 tick 使用同一把锁。 */
final class WirelessControl {
    interface Backend {
        boolean canWrite();
        boolean adbEnabled();
        boolean wifiConnected();
        boolean keeping();
        boolean setKeeping(boolean enabled);
        boolean writeWireless(boolean enabled);
        void recordAttempt(boolean enabled);
    }

    interface PauseBackend {
        boolean canWrite();
        boolean adbEnabled();
        boolean wifiConnected();
        boolean wirelessOn();
        boolean pausedWireless();
        boolean setPausedWireless(boolean value);
        boolean writeWireless(boolean enabled);
        void recordAttempt(boolean enabled);
    }

    enum Result { APPLIED, UNCHANGED, NO_PERMISSION, ADB_OFF, NO_WIFI, STORE_FAILED, WRITE_FAILED }

    static Result change(Backend backend, boolean enabled) {
        if (!backend.canWrite()) { return Result.NO_PERMISSION; }
        if (enabled && !backend.adbEnabled()) { return Result.ADB_OFF; }
        if (enabled && !backend.wifiConnected()) { return Result.NO_WIFI; }
        boolean wasKeeping = backend.keeping();
        // 先保存停用，再写系统开关；设置观察者被唤醒时不能把它重新打开。
        if (!enabled && !backend.setKeeping(false)) { return Result.STORE_FAILED; }
        backend.recordAttempt(enabled);
        if (!backend.writeWireless(enabled)) {
            if (!enabled && wasKeeping) { backend.setKeeping(true); }
            return Result.WRITE_FAILED;
        }
        return Result.APPLIED;
    }

    /** 暂停手机工位时关闭无线调试，但保留自动保持和 USB 调试选择。 */
    static Result pause(PauseBackend backend) {
        if (!backend.wirelessOn()) { return Result.UNCHANGED; }
        if (!backend.canWrite()) { return Result.NO_PERMISSION; }
        boolean previous = backend.pausedWireless();
        if (!backend.setPausedWireless(true)) { return Result.STORE_FAILED; }
        backend.recordAttempt(false);
        if (!backend.writeWireless(false)) {
            backend.setPausedWireless(previous);
            return Result.WRITE_FAILED;
        }
        return Result.APPLIED;
    }

    /** 恢复手机工位时只还原暂停前原本开着的无线调试，不打开原本关闭的开关。 */
    static Result resume(PauseBackend backend) {
        if (!backend.pausedWireless()) { return Result.UNCHANGED; }
        if (!backend.setPausedWireless(false)) { return Result.STORE_FAILED; }
        if (backend.wirelessOn()) { return Result.UNCHANGED; }
        if (!backend.canWrite()) { return Result.NO_PERMISSION; }
        if (!backend.adbEnabled()) { return Result.ADB_OFF; }
        if (!backend.wifiConnected()) { return Result.NO_WIFI; }
        backend.recordAttempt(true);
        return backend.writeWireless(true) ? Result.APPLIED : Result.WRITE_FAILED;
    }

    private WirelessControl() {}
}
