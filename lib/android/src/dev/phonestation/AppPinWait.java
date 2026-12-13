package dev.phonestation;

import java.util.function.BooleanSupplier;

/** 点过添加之后，等到快捷方式出现或确认窗消失，最多大约 4 秒。 */
final class AppPinWait {
    static final long LIMIT_MS = 4_000;

    interface Clock {
        long now();

        void sleep(long ms);
    }

    private AppPinWait() {}

    static Clock system() {
        return new Clock() {
            @Override public long now() {
                return System.currentTimeMillis();
            }

            @Override public void sleep(long ms) {
                try {
                    Thread.sleep(Math.max(0, ms));
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                }
            }
        };
    }

    static boolean until(long deadlineMs, Clock clock, BooleanSupplier done) {
        while (clock.now() < deadlineMs) {
            if (Thread.currentThread().isInterrupted()) {
                return false;
            }
            if (done.getAsBoolean()) {
                return true;
            }
            long remain = deadlineMs - clock.now();
            if (remain <= 0) {
                break;
            }
            clock.sleep(Math.min(200, remain));
        }
        return !Thread.currentThread().isInterrupted() && done.getAsBoolean();
    }
}
