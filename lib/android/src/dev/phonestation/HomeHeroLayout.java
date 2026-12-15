package dev.phonestation;

/**
 * 首页连接卡的三层排法。设备图只说明电脑和手机，连接状态由标题承担。
 * 空间够时图和标题同一行；先把图缩到窄宽，再不够才把图放到标题上面。
 */
final class HomeHeroLayout {
    static final int PAGE_SIDE_DP = 18;
    static final int CARD_RADIUS_DP = 20;
    static final int CARD_PAD_DP = 16;
    static final int LAYER_GAP_DP = 12;
    static final int ART_WIDTH_DP = 96;
    static final int ART_HEIGHT_DP = 72;
    static final int ART_NARROW_DP = 72;
    static final int ART_NARROW_HEIGHT_DP = 54;
    static final int ART_GAP_DP = 12;
    static final int ARROW_DP = 16;
    static final int SLACK_DP = 12;
    static final int TITLE_SP = 24;
    static final int TITLE_COMPACT_SP = 22;
    static final int STACK_BELOW_DP = 340;
    static final int ROUTE_GAP_DP = 16;
    static final String ART_DRAWABLE = "bg_home_devices";
    static final String LEGACY_ART = "bg_home_hero_art";
    static final int LEGACY_ART_WIDTH_DP = 242;

    enum Place { BESIDE, ABOVE }

    record Plan(Place place, int artWidthDp, int artHeightDp, int titleSp, boolean singleLine) {
        int titleRoomDp(int contentWidthDp) {
            int room = contentWidthDp - ARROW_DP - SLACK_DP;
            if (place == Place.BESIDE) {
                room -= artWidthDp + ART_GAP_DP;
            }
            return room;
        }
    }

    private HomeHeroLayout() {}

    static boolean usesLegacyArt() {
        return false;
    }

    static boolean routesCentered() {
        return true;
    }

    /** 大字或不足约 340dp 时，发送和暂停可以上下排。 */
    static boolean stackActions(int screenWidthDp, float fontScale) {
        float font = Float.isFinite(fontScale) && fontScale > 0f ? fontScale : 1f;
        return font > 1.3f || screenWidthDp < STACK_BELOW_DP;
    }

    /** 卡片内容宽。页面侧边距沿用 18dp，宽屏仍按现有页面居中。 */
    static int cardContentWidthDp(int screenWidthDp) {
        int width = Math.max(1, screenWidthDp);
        int side = PAGE_SIDE_DP;
        if (width > 600) {
            side = Math.max(side, (width - 600) / 2);
        }
        return Math.max(1, width - 2 * side - 2 * CARD_PAD_DP);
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

    static Plan plan(int contentWidthDp, int titleAt24Dp, int titleAt22Dp) {
        int content = Math.max(1, contentWidthDp);
        int title24 = Math.max(0, titleAt24Dp);
        int title22 = Math.max(0, titleAt22Dp);
        if (fitsBeside(content, title24, ART_WIDTH_DP)) {
            return beside(ART_WIDTH_DP, ART_HEIGHT_DP, TITLE_SP);
        }
        if (fitsBeside(content, title24, ART_NARROW_DP)) {
            return beside(ART_NARROW_DP, ART_NARROW_HEIGHT_DP, TITLE_SP);
        }
        if (fitsBeside(content, title22, ART_WIDTH_DP)) {
            return beside(ART_WIDTH_DP, ART_HEIGHT_DP, TITLE_COMPACT_SP);
        }
        if (fitsBeside(content, title22, ART_NARROW_DP)) {
            return beside(ART_NARROW_DP, ART_NARROW_HEIGHT_DP, TITLE_COMPACT_SP);
        }
        int artWidth = Math.min(ART_WIDTH_DP, content);
        int artHeight = artHeight(artWidth);
        if (fitsLine(content, title24)) {
            return new Plan(Place.ABOVE, artWidth, artHeight, TITLE_SP, true);
        }
        if (fitsLine(content, title22)) {
            return new Plan(Place.ABOVE, artWidth, artHeight, TITLE_COMPACT_SP, true);
        }
        return new Plan(Place.ABOVE, artWidth, artHeight, TITLE_COMPACT_SP, false);
    }

    private static Plan beside(int width, int height, int titleSp) {
        return new Plan(Place.BESIDE, width, height, titleSp, true);
    }

    private static int artHeight(int width) {
        if (width == ART_WIDTH_DP) {
            return ART_HEIGHT_DP;
        }
        if (width == ART_NARROW_DP) {
            return ART_NARROW_HEIGHT_DP;
        }
        return Math.max(1, Math.round(ART_HEIGHT_DP * (width / (float) ART_WIDTH_DP)));
    }

    private static boolean fitsBeside(int content, int title, int art) {
        return title <= content - art - ART_GAP_DP - ARROW_DP - SLACK_DP;
    }

    private static boolean fitsLine(int content, int title) {
        return title <= content - ARROW_DP - SLACK_DP;
    }
}
