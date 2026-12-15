package dev.phonestation;

/** 首页连接卡不显示设备插画，标题不把最后一个词单独折行，线路行居中。不连接手机。 */
final class HomeHeroLayoutTest {
    public static void main(String[] args) {
        noIllustration();
        glue();
        badgeWhenTitleFits();
        dropBadgeWhenItWouldWrap();
        longTitleMayWrap();
        singleLineKeepsRoom();
        routesStayCentered();
        System.out.println("home hero layout ok");
    }

    private static void noIllustration() {
        check(!HomeHeroLayout.showsIllustration(), "illustration");
        int[] widths = {200, 240, 280, 316, 360, 420};
        int[] titles = {80, 120, 130, 160, 180, 260};
        for (int content : widths) {
            for (int title : titles) {
                HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, title);
                check(plan.titleRoomDp(content) > 0 || content <= HomeHeroLayout.ARROW_DP, "room " + content);
                if (plan.showBadge()) {
                    check(plan.singleLine(), "badge line " + content + " " + title);
                    check(title + HomeHeroLayout.BADGE_DP + HomeHeroLayout.GAP_DP
                            + HomeHeroLayout.ARROW_DP + HomeHeroLayout.SLACK_DP <= content,
                            "badge fits " + content + " " + title);
                }
            }
        }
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

    private static void badgeWhenTitleFits() {
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(316, 130);
        check(plan.showBadge() && plan.singleLine(), "badge stays");
        check(plan.titleRoomDp(316) >= 130, "badge room");
        check(HomeHeroLayout.BADGE_DP == 28, "badge size");
    }

    private static void dropBadgeWhenItWouldWrap() {
        int content = 200;
        int title = content - HomeHeroLayout.BADGE_DP - HomeHeroLayout.GAP_DP
                - HomeHeroLayout.ARROW_DP - HomeHeroLayout.SLACK_DP + 1;
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, title);
        check(!plan.showBadge(), "badge dropped");
        check(plan.singleLine(), "title still one line");
        check(plan.titleRoomDp(content) >= title, "title room without badge");
    }

    private static void longTitleMayWrap() {
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(200, 180);
        check(!plan.showBadge() && !plan.singleLine(), "long wraps");
    }

    private static void singleLineKeepsRoom() {
        int[] widths = {200, 240, 280, 316, 360, 420};
        int[] titles = {80, 120, 130, 160, 180};
        for (int content : widths) {
            for (int title : titles) {
                HomeHeroLayout.Plan plan = HomeHeroLayout.plan(content, title);
                if (plan.singleLine()) {
                    check(plan.titleRoomDp(content) >= title, "line room " + content + " " + title);
                }
            }
        }
    }

    private static void routesStayCentered() {
        check(HomeHeroLayout.routesCentered(), "routes centered");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
