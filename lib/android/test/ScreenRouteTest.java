package dev.phonestation;

import java.util.UUID;

/** 标准模式的选择、确认和包格式。不连接手机，也不声称已经采到画面。 */
final class ScreenRouteTest {
    public static void main(String[] args) {
        ProjectionHandoff.reset();
        ProjectionSessions.reset();
        route();
        consent();
        staleStop();
        ownership();
        rounds();
        packets();
        System.out.println("screen route ok");
    }

    /** 旧 Intent、旧 onStop、B 采集中重复的 A 通知都不能碰到 B。没有释放证据时关闭不报 stopped。 */
    private static void rounds() {
        String first = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        String second = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        UUID old = UUID.randomUUID();
        UUID live = UUID.randomUUID();
        ProjectionSessions.reset();
        ProjectionHandoff.reset();
        ProjectionHandoff.offer(first, old, "https://relay.example", "ab", "secret-token", 1_000);
        ProjectionSessions.confirming(first);
        if (!ProjectionSessions.claimConsent(first, old) || ProjectionSessions.claimConsent(first, old)) {
            throw new AssertionError("consent claim");
        }
        if (ProjectionSessions.acceptStart(first, old) != ProjectionSessions.Arrival.BEGIN) {
            throw new AssertionError("start");
        }
        ProjectionHandoff.offer(second, live, "https://relay.example", "ab", "secret-token", 1_000);
        ProjectionSessions.confirming(second);
        ProjectionSessions.capturing(second);
        int[] hits = {0};
        ProjectionSessions.hook(() -> hits[0]++);
        String staleData = ProjectionSessions.intentData(old);
        if (ProjectionSessions.parseInstance(staleData) == null || ProjectionSessions.parseInstance(null) != null
                || ProjectionSessions.parseInstance("phonestation://projection/nope") != null) {
            throw new AssertionError("intent data");
        }
        if (ProjectionSessions.acceptStart(first, old) != ProjectionSessions.Arrival.IGNORE
                || ProjectionSessions.acceptOwnerStop(first, old)
                || ProjectionSessions.claimConsent(first, old)
                || ProjectionSessions.claimConsent(first, ProjectionSessions.parseInstance(staleData))) {
            throw new AssertionError("stale round changed B");
        }
        if (!"".equals(ProjectionSessions.closeNow(first)) || hits[0] != 0 || !"capturing".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("old close hit B " + hits[0] + " " + ProjectionSessions.activeState());
        }
        if (!ProjectionSessions.acceptOwnerStop(second, live)) {
            throw new AssertionError("owner stop");
        }
        if (!"stopping".equals(ProjectionSessions.closeNow(second)) || hits[0] != 1
                || ProjectionSessions.status(second) == null || !"stopping".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("close without release " + ProjectionSessions.activeState() + " hits " + hits[0]);
        }
        ProjectionSessions.stopped(second);
        if (!"stopped".equals(ProjectionSessions.closeNow(second)) || hits[0] != 1) {
            throw new AssertionError("released close");
        }
    }

    /** 旧请求打到当前会话。修复前 B 的停止回调是 1，修复后必须是 0。 */
    private static void staleStop() {
        ProjectionSessions.reset();
        String first = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        String second = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        int[] hits = {0};
        ProjectionSessions.confirming(first);
        ProjectionSessions.confirming(second);
        ProjectionSessions.capturing(second);
        ProjectionSessions.hook(() -> hits[0]++);
        ProjectionSessions.requestStop(first);
        if (hits[0] != 0 || !"capturing".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("stale A stop hit B " + hits[0] + " state " + ProjectionSessions.activeState());
        }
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
        if (ProjectionHandoff.take(other, 0) != null) {
            throw new AssertionError("mismatch cleared the grant");
        }
        ProjectionHandoff.Request kept = ProjectionHandoff.take(id, 0);
        if (kept == null || ProjectionHandoff.take(id, 1) != null) {
            throw new AssertionError("matching grant was not single use");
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

    /** 旧授权、旧停止、旧释放、同号新实例、重复停止、到期边界和回调重入。 */
    private static void ownership() {
        String first = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        String second = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        ProjectionSessions.reset();
        ProjectionHandoff.reset();
        if (ProjectionSessions.projection().begin(first, -1).isPresent()) {
            throw new AssertionError("negative clock");
        }
        ProjectionHandoff.offer(first, "https://relay.example", "ab", "secret-token", 5_000);
        if (ProjectionHandoff.take(first, 4_999) != null || !ProjectionHandoff.pending(first)) {
            throw new AssertionError("negative delta cleared the grant");
        }
        if (ProjectionHandoff.take(first, 5_000) == null) {
            throw new AssertionError("grant rejected at its own time");
        }
        ProjectionHandoff.offer(first, "https://relay.example", "ab", "secret-token", 0);
        if (ProjectionHandoff.take(first, 59_999) == null) {
            throw new AssertionError("59999");
        }
        ProjectionHandoff.offer(first, "https://relay.example", "ab", "secret-token", 0);
        if (ProjectionHandoff.take(first, 60_000) == null) {
            throw new AssertionError("60000");
        }
        ProjectionHandoff.offer(first, "https://relay.example", "ab", "secret-token", 0);
        ProjectionHandoff.offer(second, "https://relay.example", "ab", "secret-token", 0);
        if (ProjectionHandoff.take(first, 60_001) != null || ProjectionHandoff.take(second, 0) == null) {
            throw new AssertionError("expired A cleared B");
        }
        ProjectionHandoff.offer(second, "https://relay.example", "cd", "secret-token", 0);
        ProjectionHandoff.Request live = ProjectionHandoff.take(second, java.util.UUID.randomUUID(), 0);
        if (live != null || !ProjectionHandoff.pending(second)) {
            throw new AssertionError("wrong instance cleared the grant");
        }

        ProjectionSessions.reset();
        ProjectionSessions.confirming(first);
        ProjectionSessions.confirming(second);
        ProjectionSessions.capturing(second);
        int[] hits = {0};
        ProjectionSessions.hook(() -> hits[0]++);
        ProjectionSessions.stopped(first);
        ProjectionHandoff.offer(second, "https://relay.example", "cd", "secret-token", 10);
        if (ProjectionHandoff.take(first, 10) != null || hits[0] != 0 || !"capturing".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("stale release or grant hit B " + hits[0]);
        }
        DeskContract.SessionKey owner = ProjectionSessions.keyFor(second);
        long[] now = {1_000};
        ProjectionSessions.clock(() -> now[0]);
        DeskContract.StopResult firstStop = ProjectionSessions.stop(owner);
        DeskContract.StopResult secondStop = ProjectionSessions.stop(owner);
        if (firstStop != DeskContract.StopResult.ACCEPTED || secondStop != DeskContract.StopResult.ALREADY_REQUESTED || hits[0] != 1) {
            throw new AssertionError("double stop " + firstStop + " " + secondStop + " hits " + hits[0]);
        }
        if (!"stopping".equals(ProjectionSessions.activeState()) || ProjectionSessions.status(second) == null) {
            throw new AssertionError("stopped before release");
        }
        now[0] = 3_999;
        ProjectionSessions.poll();
        if (!"stopping".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("verify early");
        }
        now[0] = 4_000;
        ProjectionSessions.poll();
        if (!"verify".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("verify late");
        }
        if (!ProjectionSessions.projection().detach(owner, () -> { })) {
            throw new AssertionError("release");
        }
        if (ProjectionSessions.status(second) != null || !"stopped".equals(legacyQuiet())) {
            throw new AssertionError("not stopped after release");
        }

        ProjectionSessions.reset();
        ProjectionSessions.confirming(first);
        ProjectionSessions.capturing(first);
        DeskContract.SessionKey oldKey = ProjectionSessions.keyFor(first);
        ProjectionSessions.requestStop(first);
        ProjectionSessions.stopped(first);
        ProjectionSessions.confirming(first);
        DeskContract.SessionKey fresh = ProjectionSessions.keyFor(first);
        ProjectionSessions.capturing(first);
        int[] again = {0};
        ProjectionSessions.hook(() -> again[0]++);
        if (oldKey.instance().equals(fresh.instance()) || ProjectionSessions.stop(oldKey) != DeskContract.StopResult.STALE || again[0] != 0) {
            throw new AssertionError("old instance hit the new one");
        }
        if (!"capturing".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("new instance was replaced");
        }
        int[] nested = {0};
        ProjectionSessions.hook(() -> {
            nested[0]++;
            ProjectionSessions.requestStop(first);
        });
        ProjectionSessions.requestStop(first);
        if (nested[0] != 1 || !"stopping".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("reentrant stop " + nested[0] + " " + ProjectionSessions.activeState());
        }
        ProjectionSessions.hook(() -> { throw new IllegalStateException("stop failed"); });
        ProjectionSessions.reset();
        ProjectionSessions.confirming(second);
        ProjectionSessions.capturing(second);
        ProjectionSessions.hook(() -> { throw new IllegalStateException("stop failed"); });
        if (ProjectionSessions.stop(ProjectionSessions.keyFor(second)) != DeskContract.StopResult.UNVERIFIED) {
            throw new AssertionError("hook failure");
        }
        if (!"verify".equals(ProjectionSessions.activeState())) {
            throw new AssertionError("hook failure cleared the session");
        }
    }

    private static String legacyQuiet() {
        return ProjectionSessions.activeId().isEmpty() ? "stopped" : ProjectionSessions.activeState();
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
