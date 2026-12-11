package dev.phonestation.adbkeep;

/** 一次投屏的凭据只留在内存里，取走或超时后不能再用来采集。 */
final class ProjectionHandoff {
    static final long TTL_MS = 60_000L;

    static final class Request {
        final String sessionId;
        final String endpoint;
        final String pin;
        final String token;
        final long offeredAt;

        Request(String sessionId, String endpoint, String pin, String token, long offeredAt) {
            this.sessionId = sessionId;
            this.endpoint = endpoint;
            this.pin = pin;
            this.token = token;
            this.offeredAt = offeredAt;
        }
    }

    private static Request held;

    private ProjectionHandoff() {}

    static synchronized void offer(String sessionId, String endpoint, String pin, String token, long now) {
        held = new Request(sessionId, endpoint, pin, token, now);
    }

    static synchronized boolean pending(String sessionId) {
        return held != null && sessionId != null && sessionId.equals(held.sessionId);
    }

    static synchronized void discard(String sessionId) {
        if (held != null && sessionId != null && sessionId.equals(held.sessionId)) {
            held = null;
        }
    }

    /** 无论是否匹配都清掉当前凭据，避免取消或会话不符时继续留着。 */
    static synchronized Request take(String sessionId, long now) {
        Request current = held;
        held = null;
        if (current == null || sessionId == null || !sessionId.equals(current.sessionId)) {
            return null;
        }
        if (now - current.offeredAt > TTL_MS) {
            return null;
        }
        return current;
    }

    static synchronized void reset() {
        held = null;
    }
}
