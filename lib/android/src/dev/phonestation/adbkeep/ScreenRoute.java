package dev.phonestation.adbkeep;

import java.net.URI;

/** 增强模式继续走 Shell。标准模式每次都要手机上的系统确认，确认不能留给下一次。 */
final class ScreenRoute {
    /** DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR。不含 SECURE，也不包含任何会绕过 FLAG_SECURE 的标志。 */
    static final int DISPLAY_FLAGS = 16;
    static final int RESULT_OK = -1;

    private ScreenRoute() {}

    static String path(boolean shellAvailable) {
        return shellAvailable ? "shell" : "projection";
    }

    static boolean available(boolean screenAllowed, boolean verified, boolean remoteReady) {
        return screenAllowed && verified && remoteReady;
    }

    static boolean sessionOk(String id) {
        return id != null && id.matches("[0-9a-f]{32}");
    }

    static boolean accepted(int resultCode) {
        return resultCode == RESULT_OK;
    }

    static int[] frameSize(int width, int height) {
        if (width < 2 || height < 2) {
            throw new IllegalArgumentException("size");
        }
        int longSide = Math.max(width, height);
        if (longSide > 1600) {
            width = width * 1600 / longSide;
            height = height * 1600 / longSide;
        }
        width &= ~1;
        height &= ~1;
        if (width < 2 || height < 2) {
            throw new IllegalArgumentException("size");
        }
        return new int[] {width, height};
    }

    static String screenUri(String endpoint, String sessionId) {
        if (!sessionOk(sessionId) || endpoint == null) {
            throw new IllegalArgumentException("session");
        }
        URI base = URI.create(endpoint);
        String path = base.getPath();
        if (!"https".equals(base.getScheme()) || base.getHost() == null || base.getUserInfo() != null
                || base.getRawQuery() != null || base.getFragment() != null
                || (path != null && !path.isEmpty() && !"/".equals(path))) {
            throw new IllegalArgumentException("endpoint");
        }
        return "wss://" + base.getHost() + (base.getPort() == -1 ? "" : ":" + base.getPort())
                + "/v1/screen/phone/" + sessionId;
    }
}
