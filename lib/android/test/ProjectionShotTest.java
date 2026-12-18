package dev.phonestation;

import java.util.UUID;

/** 三条投屏路径里，标准模式这一支的选择、确认和尺寸。不连接手机，也不声称已经采到画面。 */
final class ProjectionShotTest {
    public static void main(String[] args) {
        route();
        consent();
        size();
        System.out.println("projection shot ok");
    }

    private static void route() {
        if (!ProjectionShot.useShell(true) || ProjectionShot.useShell(false)) {
            throw new AssertionError("shell");
        }
        if (!"shell".equals(ScreenRoute.path(true)) || !"projection".equals(ScreenRoute.path(false))) {
            throw new AssertionError("path");
        }
        if (!ProjectionShot.screenshotAvailable(true, true, true, true)
                || ProjectionShot.screenshotAvailable(true, true, true, false)
                || ProjectionShot.screenshotAvailable(false, true, true, true)
                || ProjectionShot.screenshotAvailable(true, false, true, true)
                || ProjectionShot.screenshotAvailable(true, true, false, true)) {
            throw new AssertionError("available");
        }
        String files = ProjectionShot.screenshotReason(true, "feature", true, "controls", true, "model", false);
        if (!files.contains("所有文件访问")) {
            throw new AssertionError("files");
        }
        if (!"feature".equals(ProjectionShot.screenshotReason(false, "feature", true, "controls", true, "model", true))
                || !"controls".equals(ProjectionShot.screenshotReason(true, "feature", false, "controls", true, "model", true))
                || !"model".equals(ProjectionShot.screenshotReason(true, "feature", true, "controls", false, "model", true))
                || !"".equals(ProjectionShot.screenshotReason(true, "feature", true, "controls", true, "model", true))) {
            throw new AssertionError("reason");
        }
        if (!ScreenPackets.dropControl(1) || ScreenPackets.dropControl(0)) {
            throw new AssertionError("control");
        }
    }

    private static void consent() {
        StillConsent.reset();
        String first = UUID.randomUUID().toString();
        String second = UUID.randomUUID().toString();
        UUID a = StillConsent.offer(first, 1_000);
        UUID b = StillConsent.offer(second, 1_000);
        if (!"mismatch".equals(StillConsent.poll(first, a, 1_000).state) || StillConsent.claim(second, a, 1_000)) {
            throw new AssertionError("replaced");
        }
        if (!StillConsent.claim(second, b, 1_000) || StillConsent.claim(second, b, 1_000)) {
            throw new AssertionError("claim");
        }
        if (StillConsent.begin(second, b, 0, true, 1_000) || !"denied".equals(StillConsent.poll(second, b, 1_000).state)) {
            throw new AssertionError("cancel");
        }
        UUID live = StillConsent.offer(second, 2_000);
        if (StillConsent.begin(second, UUID.randomUUID(), -1, true, 2_000)) {
            throw new AssertionError("instance");
        }
        if (!"wait".equals(StillConsent.poll(second, live, 1_999).state)) {
            throw new AssertionError("clock");
        }
        if (!StillConsent.begin(second, live, -1, true, 2_000)) {
            throw new AssertionError("begin");
        }
        StillConsent.complete(second, live, new byte[] {1, 2});
        if (!"denied".equals(StillConsent.poll(second, live, 2_000).state)) {
            throw new AssertionError("short");
        }
        live = StillConsent.offer(second, 3_000);
        StillConsent.claim(second, live, 3_000);
        if (!StillConsent.begin(second, live, -1, true, 3_000)) {
            throw new AssertionError("again");
        }
        byte[] png = new byte[] {(byte) 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a};
        StillConsent.complete(second, live, png);
        StillConsent.Outcome ready = StillConsent.poll(second, live, 3_000);
        if (!"png".equals(ready.state) || ready.png != png || !"mismatch".equals(StillConsent.poll(second, live, 3_000).state)) {
            throw new AssertionError("once");
        }
        UUID stale = StillConsent.offer(first, 4_000);
        if (!"expired".equals(StillConsent.poll(first, stale, 4_000 + StillConsent.TTL_MS + 1).state)
                || StillConsent.begin(first, stale, -1, true, 4_000 + StillConsent.TTL_MS + 1)) {
            throw new AssertionError("expired");
        }
        if (StillConsent.begin(second, live, -1, true, 5_000)) {
            throw new AssertionError("leftover");
        }
        UUID held = StillConsent.offer(second, 6_000);
        if (!StillConsent.begin(second, held, -1, true, 6_000) || StillConsent.begin(second, held, -1, true, 6_000)) {
            throw new AssertionError("twice");
        }
        if (!"wait".equals(StillConsent.poll(second, held, 6_000).state)) {
            throw new AssertionError("kept");
        }
        UUID newer = StillConsent.offer(first, 7_000);
        StillConsent.complete(second, held, png);
        StillConsent.deny(second, held, "旧确认");
        if (!"wait".equals(StillConsent.poll(first, newer, 7_000).state) || StillConsent.begin(second, held, -1, true, 7_000)) {
            throw new AssertionError("old callback");
        }
    }

    private static void size() {
        int[] portrait = ScreenRoute.frameSize(1080, 2400);
        int[] landscape = ScreenRoute.frameSize(2400, 1080);
        if (!ProjectionShot.sizeChanged(portrait[0], portrait[1], landscape[0], landscape[1])
                || ProjectionShot.sizeChanged(portrait[0], portrait[1], portrait[0], portrait[1])) {
            throw new AssertionError("rotate");
        }
    }
}
