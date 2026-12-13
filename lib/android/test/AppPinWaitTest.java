package dev.phonestation;

final class AppPinWaitTest {
    public static void main(String[] args) {
        Clock ready = new Clock();
        boolean done = AppPinWait.until(4_000, ready, () -> ready.now >= 600);
        expect(done && ready.now >= 600 && ready.now <= 4_000, "done at " + ready.now);
        Clock never = new Clock();
        boolean later = AppPinWait.until(4_000, never, () -> false);
        expect(!later && never.now >= 4_000, "timeout at " + never.now);
        System.out.println("AppPinWaitTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static final class Clock implements AppPinWait.Clock {
        long now;

        @Override public long now() { return now; }

        @Override public void sleep(long ms) { now += Math.max(0, ms); }
    }
}
