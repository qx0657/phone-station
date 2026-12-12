package dev.phonestation;

final class FindPhoneSessionTest {
    public static void main(String[] args) {
        long started = 4_200;
        long wallTime = 1_000_000;
        FindPhoneSession first = new FindPhoneSession(started, wallTime);
        check(first.until == wallTime + 30_000, "the published deadline stays in wall time");
        check(first.remaining(started) == 30_000, "the local countdown starts at 30 seconds");
        check(FindPhoneSession.displaySeconds(first.remaining(started + 6_300)) == 24, "returning to a card keeps the current deadline");
        check(FindPhoneSession.displaySeconds(first.remaining(started + 29_999)) == 1, "show one second until the deadline");
        check(first.remaining(started + 30_001) == 0, "expired countdowns stay at zero");

        FindPhoneSession next = new FindPhoneSession(started, wallTime);
        check(first.accepts(first.stopAction), "accept the current card and notification action");
        check(!next.accepts(first.stopAction), "a stale action must not stop the next alarm");
        check(!next.accepts(null), "ignore broadcasts with no stop action");
        System.out.println("FindPhoneSessionTest passed");
    }

    private static void check(boolean condition, String message) {
        if (!condition) { throw new AssertionError(message); }
    }
}
