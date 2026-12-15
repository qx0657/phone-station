package dev.phonestation;

/**
 * 首页连接区把插画和标题排在同一行时，窄列会把最后一个词单独折下去。
 * 放得下就并排；并排放不下就缩小插画；再放不下就让标题独占整行。
 */
final class HomeHeroLayout {
    static final int ART_NORMAL_DP = 207;
    static final int ART_LARGE_DP = 125;
    static final int ART_MIN_DP = 96;
    static final int ART_HEIGHT_NORMAL_DP = 112;
    static final int ART_HEIGHT_LARGE_DP = 78;
    static final int BADGE_DP = 36;
    static final int ARROW_DP = 16;
    static final int GAP_DP = 8;
    static final int SLACK_DP = 12;

    enum Place { BESIDE, OWN_ROW }

    record Plan(Place place, int artWidthDp, int artHeightDp, boolean singleLine) {
        int titleRoomDp(int contentWidthDp) {
            int room = contentWidthDp - ARROW_DP;
            if (place == Place.BESIDE) {
                room -= artWidthDp + GAP_DP;
            }
            return room;
        }
    }

    private HomeHeroLayout() {}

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

    static Plan plan(int contentWidthDp, int titleWidthDp, boolean artVisible, boolean largeFont) {
        int content = Math.max(1, contentWidthDp);
        int title = Math.max(0, titleWidthDp);
        int preferredWidth = largeFont ? ART_LARGE_DP : ART_NORMAL_DP;
        int preferredHeight = largeFont ? ART_HEIGHT_LARGE_DP : ART_HEIGHT_NORMAL_DP;
        boolean fitsOwnRow = title <= content - ARROW_DP - SLACK_DP;
        if (!artVisible) {
            int besideRoom = content - BADGE_DP - GAP_DP - ARROW_DP - SLACK_DP;
            if (title <= besideRoom) {
                return new Plan(Place.BESIDE, BADGE_DP, BADGE_DP, true);
            }
            return new Plan(Place.OWN_ROW, BADGE_DP, BADGE_DP, fitsOwnRow);
        }
        int besideAtPreferred = content - preferredWidth - GAP_DP - ARROW_DP - SLACK_DP;
        if (title <= besideAtPreferred) {
            return new Plan(Place.BESIDE, preferredWidth, preferredHeight, true);
        }
        int roomForArt = content - title - GAP_DP - ARROW_DP - SLACK_DP;
        if (roomForArt >= ART_MIN_DP) {
            int width = Math.min(preferredWidth, roomForArt);
            int height = Math.max(52, Math.round(preferredHeight * (width / (float) preferredWidth)));
            return new Plan(Place.BESIDE, width, height, true);
        }
        int shown = Math.min(preferredWidth, content);
        int height = Math.max(52, Math.round(preferredHeight * (shown / (float) preferredWidth)));
        return new Plan(Place.OWN_ROW, shown, height, fitsOwnRow);
    }
}
