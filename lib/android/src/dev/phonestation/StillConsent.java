package dev.phonestation;

import java.util.UUID;

/**
 * 标准模式单帧截图的这一次确认。过期、会话不符或没有允许都不交出画面，也不能留给下一次。
 */
final class StillConsent {
    static final long TTL_MS = 60_000L;

    static final class Outcome {
        final String state;
        final byte[] png;
        final String reason;

        Outcome(String state, byte[] png, String reason) {
            this.state = state;
            this.png = png;
            this.reason = reason;
        }
    }

    private static final class Offer {
        final String requestId;
        final UUID instance;
        final long at;
        boolean claimed;
        boolean begun;

        Offer(String requestId, UUID instance, long at) {
            this.requestId = requestId;
            this.instance = instance;
            this.at = at;
        }
    }

    private static final class Done {
        final String requestId;
        final UUID instance;
        final byte[] png;
        final String reason;

        Done(String requestId, UUID instance, byte[] png, String reason) {
            this.requestId = requestId;
            this.instance = instance;
            this.png = png;
            this.reason = reason;
        }
    }

    private static final Object LOCK = new Object();
    private static Offer offer;
    private static Done done;

    private StillConsent() {}

    static boolean requestId(String id) {
        return id != null && id.matches("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}");
    }

    static synchronized boolean idle() {
        return offer == null;
    }

    static synchronized UUID offer(String requestId, long now) {
        if (!requestId(requestId) || now < 0) {
            throw new IllegalArgumentException("requestId");
        }
        UUID instance = UUID.randomUUID();
        offer = new Offer(requestId, instance, now);
        done = null;
        return instance;
    }

    static synchronized boolean claim(String requestId, UUID instance, long now) {
        if (!live(requestId, instance, now) || offer.claimed) {
            return false;
        }
        offer.claimed = true;
        return true;
    }

    /** 允许才继续取帧。拒绝会记在这一次上，身份不符时不动另一份。 */
    static synchronized boolean begin(String requestId, UUID instance, int resultCode, boolean hasData, long now) {
        if (!live(requestId, instance, now)) {
            return false;
        }
        if (offer.begun) {
            return false;
        }
        if (!ScreenRoute.accepted(resultCode) || !hasData) {
            finish(requestId, instance, null, "没有允许这次截图");
            return false;
        }
        offer.begun = true;
        return true;
    }

    static synchronized void complete(String requestId, UUID instance, byte[] png) {
        if (png == null || png.length < 8) {
            finish(requestId, instance, null, "这一帧没有取到");
            return;
        }
        finish(requestId, instance, png, "");
    }

    static synchronized void deny(String requestId, UUID instance, String reason) {
        finish(requestId, instance, null, reason == null || reason.isEmpty() ? "没有允许这次截图" : reason);
    }

    static synchronized Outcome poll(String requestId, UUID instance, long now) {
        if (done != null && requestId != null && requestId.equals(done.requestId) && instance != null && instance.equals(done.instance)) {
            Outcome outcome = done.png != null
                    ? new Outcome("png", done.png, "")
                    : new Outcome("denied", null, done.reason);
            done = null;
            return outcome;
        }
        if (offer == null || requestId == null || instance == null
                || !requestId.equals(offer.requestId) || !instance.equals(offer.instance)) {
            return new Outcome("mismatch", null, "截图确认已失效");
        }
        if (now < offer.at) {
            return new Outcome("wait", null, "");
        }
        if (now - offer.at > TTL_MS) {
            offer = null;
            return new Outcome("expired", null, "没有在这次确认里开始截图");
        }
        return new Outcome("wait", null, "");
    }

    static synchronized void reset() {
        offer = null;
        done = null;
    }

    private static boolean live(String requestId, UUID instance, long now) {
        if (offer == null || requestId == null || instance == null || now < offer.at
                || !requestId.equals(offer.requestId) || !instance.equals(offer.instance)) {
            return false;
        }
        if (now - offer.at > TTL_MS) {
            offer = null;
            return false;
        }
        return true;
    }

    private static void finish(String requestId, UUID instance, byte[] png, String reason) {
        if (offer == null || requestId == null || instance == null
                || !requestId.equals(offer.requestId) || !instance.equals(offer.instance)) {
            return;
        }
        done = new Done(requestId, instance, png, reason);
        offer = null;
    }
}
