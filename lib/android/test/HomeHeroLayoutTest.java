package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;

/** 首页连接区没有卡片底、圆角和阴影，不用旧宽图，标题不把最后一个词单独折行，两条线路居中。不连接手机。 */
final class HomeHeroLayoutTest {
    public static void main(String[] args) throws Exception {
        noCard();
        noLegacyArt();
        glue();
        deviceBesideTitleWhenRoom();
        shrinksBeforeStacking();
        stacksWhenStillTight();
        titleStaysWithArrow();
        routesStayCentered();
        pageMetrics();
        System.out.println("home hero layout ok");
    }

    private static void noCard() throws Exception {
        String pane = source("lib/android/src/dev/phonestation/HomePane.java");
        String layout = source("lib/android/src/dev/phonestation/HomeHeroLayout.java");
        check(pane.contains("paintHero(root, model)"), "hero on the page");
        check(pane.contains("paintActions(root, model, bundle)"), "actions on the page");
        check(!pane.contains("connectionCard"), "card wrapper");
        check(!pane.contains("cardParams"), "card margins");
        check(!pane.contains("setBackground"), "card fill");
        check(!pane.contains("setCornerRadius"), "card radius");
        check(!pane.contains("setElevation"), "card shadow");
        check(!pane.contains("R.color.card"), "card color");
        check(!pane.contains("setMarginStart(-"), "margin cancel");
        check(!layout.contains("CARD_RADIUS"), "radius constant");
        check(!layout.contains("CARD_PAD"), "padding constant");
    }

    private static void noLegacyArt() throws Exception {
        check(!HomeHeroLayout.usesLegacyArt(), "legacy flag");
        check(!HomeHeroLayout.LEGACY_ART.equals(HomeHeroLayout.ART_DRAWABLE), "drawable name");
        check(HomeHeroLayout.ART_WIDTH_DP < HomeHeroLayout.LEGACY_ART_WIDTH_DP, "narrower than wide art");
        check(HomeHeroLayout.ART_WIDTH_DP == 96 && HomeHeroLayout.ART_HEIGHT_DP == 72, "art size");
        String pane = source("lib/android/src/dev/phonestation/HomePane.java");
        String view = source("lib/android/src/dev/phonestation/HomeHeroView.java");
        String art = source("lib/android/res/drawable/" + HomeHeroLayout.ART_DRAWABLE + ".xml");
        check(!pane.contains(HomeHeroLayout.LEGACY_ART), "home still uses wide art");
        check(!view.contains(HomeHeroLayout.LEGACY_ART), "view still uses wide art");
        check(!view.contains("ic_check"), "check stuck on the art");
        check(view.contains(HomeHeroLayout.ART_DRAWABLE), "view drawable");
        check(view.contains("R.color.held") && view.contains("R.color.muted"), "online and secondary ink");
        check(art.contains("@color/leaf") && art.contains("@color/page"), "wash colors");
        check(!art.contains("gradient") && !art.contains("aapt"), "no gradient base");
        check(!Files.exists(repo().resolve("lib/android/res/drawable/" + HomeHeroLayout.LEGACY_ART + ".xml")),
                "old art file");
    }

    private static void glue() {
        check("已连接\u00A0Mac".equals(HomeHeroLayout.glueLastWord("已连接 Mac")), "connected");
        check("配对你的\u00A0Mac".equals(HomeHeroLayout.glueLastWord("配对你的 Mac")), "pair");
        check("工位已暂停".equals(HomeHeroLayout.glueLastWord("工位已暂停")), "paused");
        check("连接已断开".equals(HomeHeroLayout.glueLastWord("连接已断开")), "disconnected");
        check("配对状态待确认".equals(HomeHeroLayout.glueLastWord("配对状态待确认")), "unknown");
        check("正在确认连接".equals(HomeHeroLayout.glueLastWord("正在确认连接")), "checking");
        check("Connected to\u00A0Mac".equals(HomeHeroLayout.glueLastWord("Connected to Mac")), "english connected");
        check("Pair your\u00A0Mac".equals(HomeHeroLayout.glueLastWord("Pair your Mac")), "english pair");
        check("Station\u00A0paused".equals(HomeHeroLayout.glueLastWord("Station paused")), "english paused");
        check("Disconnected".equals(HomeHeroLayout.glueLastWord("Disconnected")), "english off");
        check("Pairing status needs\u00A0verification".equals(
                HomeHeroLayout.glueLastWord("Pairing status needs verification")), "english unknown");
        check("Checking\u00A0connection".equals(HomeHeroLayout.glueLastWord("Checking connection")), "english checking");
        check("已连接\u00A0Mac".equals(HomeHeroLayout.glueLastWord("已连接\u00A0Mac")), "idempotent");
        check("".equals(HomeHeroLayout.glueLastWord("")), "empty");
        check("".equals(HomeHeroLayout.glueLastWord(null)), "null");
    }

    private static void deviceBesideTitleWhenRoom() {
        int content = HomeHeroLayout.contentWidthDp(360);
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, 130, 118);
        check(plan.place() == HomeHeroLayout.Place.BESIDE, "phone row");
        check(plan.artWidthDp() == HomeHeroLayout.ART_WIDTH_DP, "full art");
        check(plan.artHeightDp() == HomeHeroLayout.ART_HEIGHT_DP, "art height");
        check(plan.titleSp() == HomeHeroLayout.TITLE_SP, "title size");
        check(plan.singleLine(), "one line");
        check(plan.titleRoomDp(content) >= 130, "title room");
    }

    private static void shrinksBeforeStacking() {
        int content = 250;
        int title24 = 130;
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, title24, 118);
        check(plan.place() == HomeHeroLayout.Place.BESIDE, "shrunk row");
        check(plan.artWidthDp() == HomeHeroLayout.ART_NARROW_DP, "narrow art");
        check(plan.artHeightDp() == HomeHeroLayout.ART_NARROW_HEIGHT_DP, "narrow height");
        check(plan.titleSp() == HomeHeroLayout.TITLE_SP && plan.singleLine(), "still one line");
        check(title24 > content - HomeHeroLayout.ART_WIDTH_DP - HomeHeroLayout.ART_GAP_DP
                - HomeHeroLayout.ARROW_DP - HomeHeroLayout.SLACK_DP, "full art would not fit");
    }

    private static void stacksWhenStillTight() {
        int content = 200;
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, 130, 118);
        check(plan.place() == HomeHeroLayout.Place.ABOVE, "art above title");
        check(plan.singleLine() && plan.titleSp() == HomeHeroLayout.TITLE_SP, "title keeps its line");
        check(plan.artWidthDp() == HomeHeroLayout.ART_WIDTH_DP, "art stays");
        HomeHeroLayout.Plan wrapped = HomeHeroLayout.plan(120, 140, 130);
        check(wrapped.place() == HomeHeroLayout.Place.ABOVE && !wrapped.singleLine(), "long title may wrap");
        check(wrapped.titleSp() == HomeHeroLayout.TITLE_COMPACT_SP, "compact before wrap");
    }

    private static void titleStaysWithArrow() {
        int[] contents = {160, 200, 220, 240, 250, 280, 292, 324, 360};
        int[] titles = {80, 110, 130, 150, 180, 220};
        for (int content : contents) {
            for (int title24 : titles) {
                int title22 = Math.max(0, title24 - 16);
                HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, title24, title22);
                int used = plan.titleSp() == HomeHeroLayout.TITLE_SP ? title24 : title22;
                check(plan.titleSp() == HomeHeroLayout.TITLE_SP
                        || plan.titleSp() == HomeHeroLayout.TITLE_COMPACT_SP, "sp " + content);
                if (plan.singleLine()) {
                    check(plan.titleRoomDp(content) >= used, "line room " + content + " " + title24);
                }
                if (fitsBeside(content, title24, HomeHeroLayout.ART_WIDTH_DP)) {
                    check(plan.place() == HomeHeroLayout.Place.BESIDE
                            && plan.artWidthDp() == HomeHeroLayout.ART_WIDTH_DP
                            && plan.titleSp() == HomeHeroLayout.TITLE_SP, "full beside " + content);
                } else if (plan.place() == HomeHeroLayout.Place.BESIDE) {
                    check(plan.artWidthDp() == HomeHeroLayout.ART_NARROW_DP
                            || plan.artWidthDp() == HomeHeroLayout.ART_WIDTH_DP, "beside size");
                }
            }
        }
    }

    private static void routesStayCentered() throws Exception {
        check(HomeHeroLayout.routesCentered(), "routes centered");
        String pane = source("lib/android/src/dev/phonestation/HomePane.java");
        check(pane.contains("routesCentered()"), "home uses centered routes");
        check(pane.contains("stackActions("), "home uses the stack rule");
    }

    private static void pageMetrics() {
        check(HomeHeroLayout.LAYER_GAP_DP == 12, "layer gap");
        check(HomeHeroLayout.contentWidthDp(360) == 316, "phone content");
        check(HomeHeroLayout.contentWidthDp(800) == 756, "wide content");
        check(HomeHeroLayout.contentWidthDp(274) == 250, "narrow content");
        check(HomeHeroLayout.contentWidthDp(330) == 298, "mid content");
        check(!HomeHeroLayout.stackActions(360, 1f), "phone stays one row");
        check(HomeHeroLayout.stackActions(339, 1f), "narrow may stack");
        check(!HomeHeroLayout.stackActions(340, 1.3f), "boundary stays one row");
        check(HomeHeroLayout.stackActions(400, 1.31f), "large type may stack");
    }

    private static boolean fitsBeside(int content, int title, int art) {
        return title <= content - art - HomeHeroLayout.ART_GAP_DP
                - HomeHeroLayout.ARROW_DP - HomeHeroLayout.SLACK_DP;
    }

    private static String source(String relative) throws Exception {
        return Files.readString(repo().resolve(relative));
    }

    private static Path repo() {
        Path dir = Path.of("").toAbsolutePath();
        for (int hop = 0; hop < 6 && dir != null; hop++) {
            if (Files.exists(dir.resolve("lib/android/src/dev/phonestation/HomeHeroLayout.java"))) {
                return dir;
            }
            dir = dir.getParent();
        }
        throw new AssertionError("repo");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
