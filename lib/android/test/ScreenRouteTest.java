package dev.phonestation.adbkeep;

/** 标准模式的选择、确认和包格式。不连接手机，也不声称已经采到画面。 */
final class ScreenRouteTest {
    public static void main(String[] args) {
        ProjectionHandoff.reset();
        ProjectionSessions.reset();
        route();
        consent();
        packets();
        System.out.println("screen route ok");
    }

    private static void route() {
        if (!"shell".equals(ScreenRoute.path(true)) || !"projection".equals(ScreenRoute.path(false))) {
            throw new AssertionError("path");
        }
        if (!ScreenRoute.available(true, true, true) || ScreenRoute.available(true, true, false)
                || ScreenRoute.available(false, true, true) || ScreenRoute.available(true, false, true)) {
            throw new AssertionError("available");
        }
        if (ScreenRoute.DISPLAY_FLAGS != 16 || (ScreenRoute.DISPLAY_FLAGS & ~16) != 0) {
            throw new AssertionError("flags");
        }
        int[] fitted = ScreenRoute.frameSize(1080, 2400);
        if (fitted[0] != 720 || fitted[1] != 1600) {
            throw new AssertionError("fit");
        }
        int[] even = ScreenRoute.frameSize(801, 600);
        if (even[0] != 800 || even[1] != 600) {
            throw new AssertionError("even");
        }
        String id = "0123456789abcdef0123456789abcdef";
        if (!ScreenRoute.screenUri("https://relay.example", id).equals("wss://relay.example/v1/screen/phone/" + id)) {
            throw new AssertionError("uri");
        }
        expect(() -> ScreenRoute.screenUri("http://relay.example", id));
        expect(() -> ScreenRoute.screenUri("https://user@relay.example", id));
        expect(() -> ScreenRoute.screenUri("https://relay.example/extra", id));
        expect(() -> ScreenRoute.frameSize(1, 1));
    }

    private static void consent() {
        String id = "0123456789abcdef0123456789abcdef";
        String other = "fedcba9876543210fedcba9876543210";
        if (ScreenRoute.accepted(0) || !ScreenRoute.accepted(-1)) {
            throw new AssertionError("result");
        }
        ProjectionHandoff.offer(id, "https://relay.example", "ab", "secret-token", 0);
        ProjectionSessions.confirming(id);
        if (ProjectionHandoff.take(other, 0) != null || ProjectionHandoff.take(id, 0) != null) {
            throw new AssertionError("mismatch kept the grant");
        }
        ProjectionHandoff.offer(id, "https://relay.example", "ab", "secret-token", 0);
        ProjectionHandoff.Request first = ProjectionHandoff.take(id, 0);
        if (first == null || ProjectionHandoff.take(id, 1) != null) {
            throw new AssertionError("grant reused");
        }
        ProjectionHandoff.offer(id, "https://relay.example", "ab", "secret-token", 0);
        if (ProjectionHandoff.take(id, ProjectionHandoff.TTL_MS + 1) != null) {
            throw new AssertionError("grant expired");
        }
        ProjectionSessions.confirming(id);
        String emitted = ProjectionSessions.status(id).emit();
        if (!emitted.contains("confirming") || emitted.contains("secret-token") || emitted.contains("capturing")) {
            throw new AssertionError("status");
        }
        if (ProjectionSessions.stopRequested(id)) {
            throw new AssertionError("confirming is not capture");
        }
        ProjectionSessions.requestStop(id);
        if (!ProjectionSessions.stopRequested(id) || ProjectionSessions.status(id) != null) {
            throw new AssertionError("stopped");
        }
    }

    private static void packets() {
        byte[] session = ScreenPackets.session(720, 1600);
        if (session.length != 13 || session[0] != 1 || session[1] != (byte) 0x80
                || ((session[5] & 0xff) << 24 | (session[6] & 0xff) << 16 | (session[7] & 0xff) << 8 | (session[8] & 0xff)) != 720
                || ((session[9] & 0xff) << 24 | (session[10] & 0xff) << 16 | (session[11] & 0xff) << 8 | (session[12] & 0xff)) != 1600) {
            throw new AssertionError("session");
        }
        byte[] codec = ScreenPackets.codec();
        if (codec.length != 5 || codec[0] != 0 || ((codec[1] & 0xff) << 24 | (codec[2] & 0xff) << 16 | (codec[3] & 0xff) << 8 | (codec[4] & 0xff)) != ScreenPackets.H264) {
            throw new AssertionError("codec");
        }
        byte[] audio = ScreenPackets.audioOff();
        if (audio.length != 5 || audio[0] != 2 || audio[1] != 0 || audio[2] != 0 || audio[3] != 0 || audio[4] != 0) {
            throw new AssertionError("audio");
        }
        byte[] nal = ScreenPackets.annexB(new byte[] {0, 0, 0, 2, 0x67, 0x42});
        if (nal.length != 6 || nal[0] != 0 || nal[1] != 0 || nal[2] != 0 || nal[3] != 1 || nal[4] != 0x67 || nal[5] != 0x42) {
            throw new AssertionError("annex");
        }
        byte[] already = new byte[] {0, 0, 0, 1, 0x65};
        if (ScreenPackets.annexB(already) != already) {
            throw new AssertionError("annex identity");
        }
        byte[] frame = ScreenPackets.video(ScreenPackets.pictureFlags(1234, true), nal);
        if (frame[0] != 1 || frame.length != 13 + nal.length) {
            throw new AssertionError("frame");
        }
        long flags = 0;
        for (int i = 1; i <= 8; i++) {
            flags = (flags << 8) | (frame[i] & 0xffL);
        }
        if ((flags & ScreenPackets.KEY) == 0 || (flags & ScreenPackets.SESSION) != 0 || (flags & ScreenPackets.CONFIG) != 0
                || (flags & (ScreenPackets.KEY - 1)) != 1234) {
            throw new AssertionError("flags");
        }
        expect(() -> ScreenPackets.annexB(new byte[] {1, 2, 3, 4}));
        expect(() -> ScreenPackets.session(0, 10));
    }

    private static void expect(Runnable action) {
        try {
            action.run();
        } catch (IllegalArgumentException error) {
            return;
        }
        throw new AssertionError("accepted");
    }
}
