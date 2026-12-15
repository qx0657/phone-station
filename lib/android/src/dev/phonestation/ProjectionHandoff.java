package dev.phonestation;

import java.util.UUID;

/** 一次投屏的凭据只留在内存里。先核对身份，匹配后才取走；过期只清这一份。 */
final class ProjectionHandoff {
    static final long TTL_MS = 60_000L;

    static final class Request {
        final String sessionId;
        final UUID instance;
        final String endpoint;
        final String pin;
        final String token;
        final long offeredAt;

        Request(String sessionId, UUID instance, String endpoint, String pin, String token, long offeredAt) {
            this.sessionId = sessionId;
            this.instance = instance;
            this.endpoint = endpoint;
            this.pin = pin;
            this.token = token;
            this.offeredAt = offeredAt;
        }
    }

    private static Request held;

    private ProjectionHandoff() {}

    static synchronized void offer(String sessionId, String endpoint, String pin, String token, long now) {
        offer(sessionId, UUID.randomUUID(), endpoint, pin, token, now);
    }

    static synchronized void offer(String sessionId, UUID instance, String endpoint, String pin, String token, long now) {
        if (sessionId == null || sessionId.isEmpty() || instance == null || now < 0) {
            throw new IllegalArgumentException("handoff");
        }
        held = new Request(sessionId, instance, endpoint, pin, token, now);
    }

    static synchronized UUID instanceFor(String sessionId) {
        if (held != null && sessionId != null && sessionId.equals(held.sessionId)) {
            return held.instance;
        }
        return null;
    }

    static synchronized boolean pending(String sessionId) {
        return held != null && sessionId != null && sessionId.equals(held.sessionId);
    }

    static synchronized void discard(String sessionId) {
        if (held != null && sessionId != null && sessionId.equals(held.sessionId)) {
            held = null;
        }
    }

    static synchronized void discard(String sessionId, UUID instance) {
        if (held != null && sessionId != null && instance != null
                && sessionId.equals(held.sessionId) && instance.equals(held.instance)) {
            held = null;
        }
    }

    /** 身份不符或时间倒退时原样留下。超过 60 秒才清掉这一份。 */
    static synchronized Request take(String sessionId, long now) {
        Request current = held;
        if (current == null || sessionId == null || !sessionId.equals(current.sessionId)) {
            return null;
        }
        if (now < current.offeredAt) {
            return null;
        }
        if (now - current.offeredAt > TTL_MS) {
            held = null;
            return null;
        }
        held = null;
        return current;
    }

    static synchronized Request take(String sessionId, UUID instance, long now) {
        Request current = held;
        if (current == null || instance == null || !instance.equals(current.instance)) {
            return null;
        }
        return take(sessionId, now);
    }

    static synchronized void reset() {
        held = null;
    }
}
