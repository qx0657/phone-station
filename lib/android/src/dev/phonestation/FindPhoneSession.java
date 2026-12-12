package dev.phonestation;

import java.util.UUID;

/** One alarm deadline and one stop action shared by every presentation of that alarm. */
final class FindPhoneSession {
    static final long DURATION_MILLIS = 30_000;

    final String stopAction = "dev.phonestation.find_phone.STOP." + UUID.randomUUID();
    final long until;
    private final long deadline;

    FindPhoneSession(long elapsed, long wallTime) {
        deadline = elapsed + DURATION_MILLIS;
        until = wallTime + DURATION_MILLIS;
    }

    long remaining(long elapsed) { return Math.max(0, deadline - elapsed); }

    static int displaySeconds(long remaining) { return (int) ((remaining + 999) / 1_000); }

    boolean accepts(String action) { return stopAction.equals(action); }
}
