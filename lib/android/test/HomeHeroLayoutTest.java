package dev.phonestation;

/** 首页连接标题不把最后一个词单独折行。不连接手机。 */
final class HomeHeroLayoutTest {
    public static void main(String[] args) {
        glue();
        wideStaysBeside();
        narrowShrinksArt();
        tooNarrowGivesTitleTheRow();
        longTitleMayWrapOnItsOwnRow();
        badgeOnly();
        largeFont();
        singleLineKeepsRoom();
        System.out.println("home hero layout ok");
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

    private static void wideStaysBeside() {
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(420, 130, true, false);
        check(plan.place() == HomeHeroLayout.Place.BESIDE, "wide place");
        check(plan.artWidthDp() == HomeHeroLayout.ART_NORMAL_DP, "wide art");
        check(plan.artHeightDp() == HomeHeroLayout.ART_HEIGHT_NORMAL_DP, "wide height");
        check(plan.singleLine(), "wide line");
    }

    private static void narrowShrinksArt() {
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(316, 130, true, false);
        int room = 316 - 130 - HomeHeroLayout.GAP_DP - HomeHeroLayout.ARROW_DP - HomeHeroLayout.SLACK_DP;
        check(plan.place() == HomeHeroLayout.Place.BESIDE, "shrink place");
        check(plan.artWidthDp() == room, "shrink width");
        check(plan.artWidthDp() < HomeHeroLayout.ART_NORMAL_DP, "shrink smaller");
        check(plan.artWidthDp() >= HomeHeroLayout.ART_MIN_DP, "shrink floor");
        check(plan.singleLine(), "shrink line");
        check(plan.titleRoomDp(316) >= 130, "shrink room");
    }

    private static void tooNarrowGivesTitleTheRow() {
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(240, 130, true, false);
        check(plan.place() == HomeHeroLayout.Place.OWN_ROW, "own row");
        check(plan.singleLine(), "own row line");
        check(plan.titleRoomDp(240) >= 130, "own row room");
    }

    private static void longTitleMayWrapOnItsOwnRow() {
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(200, 180, true, false);
        check(plan.place() == HomeHeroLayout.Place.OWN_ROW, "long place");
        check(!plan.singleLine(), "long wraps");
    }

    private static void badgeOnly() {
        HomeHeroLayout.Plan beside = HomeHeroLayout.plan(360, 140, false, true);
        check(beside.place() == HomeHeroLayout.Place.BESIDE && beside.singleLine(), "badge beside");
        check(beside.artWidthDp() == HomeHeroLayout.BADGE_DP, "badge size");
        HomeHeroLayout.Plan own = HomeHeroLayout.plan(200, 180, false, true);
        check(own.place() == HomeHeroLayout.Place.OWN_ROW && !own.singleLine(), "badge own");
    }

    private static void largeFont() {
        HomeHeroLayout.Plan beside = HomeHeroLayout.plan(360, 100, true, true);
        check(beside.place() == HomeHeroLayout.Place.BESIDE, "large beside");
        check(beside.artWidthDp() == HomeHeroLayout.ART_LARGE_DP, "large art");
        check(beside.artHeightDp() == HomeHeroLayout.ART_HEIGHT_LARGE_DP, "large height");
        HomeHeroLayout.Plan own = HomeHeroLayout.plan(280, 160, true, true);
        check(own.place() == HomeHeroLayout.Place.OWN_ROW && own.singleLine(), "large own");
    }

    private static void singleLineKeepsRoom() {
        int[] widths = {200, 240, 280, 316, 360, 420};
        int[] titles = {80, 120, 130, 160, 180};
        for (int content : widths) {
            for (int title : titles) {
                for (boolean art : new boolean[] {true, false}) {
                    for (boolean large : new boolean[] {false, true}) {
                        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, title, art, large);
                        if (plan.singleLine() && plan.place() == HomeHeroLayout.Place.BESIDE) {
                            check(plan.titleRoomDp(content) >= title, "beside room " + content + " " + title);
                        }
                        if (plan.singleLine()) {
                            check(plan.titleRoomDp(content) >= title, "line room " + content + " " + title);
                        }
                        check(plan.artWidthDp() > 0 && plan.artHeightDp() > 0, "art size");
                    }
                }
            }
        }
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
