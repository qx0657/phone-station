package dev.phonestation;

/**
 * 首页连接卡不放设备插画。标题前的状态徽章只有在不把标题挤折行时才出现。
 * 线路行作为一组居中，不拆成左右两半。
 */
final class HomeHeroLayout {
    static final int BADGE_DP = 28;
    static final int ARROW_DP = 16;
    static final int GAP_DP = 8;
    static final int SLACK_DP = 12;

    record Plan(boolean showBadge, boolean singleLine) {
        int titleRoomDp(int contentWidthDp) {
            int room = contentWidthDp - ARROW_DP;
            if (showBadge) {
                room -= BADGE_DP + GAP_DP;
            }
            return room;
        }
    }

    private HomeHeroLayout() {}

    static boolean showsIllustration() {
        return false;
    }

    static boolean routesCentered() {
        return true;
    }

    /** 最后一个词和它前面的词保持在同一行，避免「Mac」这类词单独折行。 */
    static String glueLastWord(String text) {
        if (text == null || text.isEmpty()) {
            return text == null ? "" : text;
        }
        int split = -1;
        for (int index = 0; index < text.length(); ) {
            int character = text.codePointAt(index);
            if (Character.isWhitespace(character)) {
                split = index;
            }
            index += Character.charCount(character);
        }
        if (split <= 0 || split >= text.length() - 1) {
            return text;
        }
        int next = text.offsetByCodePoints(split, 1);
        if (next >= text.length()) {
            return text;
        }
        return text.substring(0, split) + '\u00A0' + text.substring(next);
    }

    static Plan plan(int contentWidthDp, int titleWidthDp) {
        int content = Math.max(1, contentWidthDp);
        int title = Math.max(0, titleWidthDp);
        boolean showBadge = title <= content - BADGE_DP - GAP_DP - ARROW_DP - SLACK_DP;
        boolean singleLine = showBadge || title <= content - ARROW_DP - SLACK_DP;
        return new Plan(showBadge, singleLine);
    }
}
