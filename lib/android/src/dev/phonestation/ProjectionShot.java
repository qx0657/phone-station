package dev.phonestation;

/** 没有 Shell 时走标准模式。Shell 可用时仍用原来的 screencap，不把两条路径留成开关。 */
final class ProjectionShot {
    private ProjectionShot() {}

    static boolean useShell(boolean shellAvailable) {
        return shellAvailable;
    }

    static boolean screenshotAvailable(boolean featureOn, boolean controls, boolean verified, boolean storage) {
        return featureOn && controls && verified && storage;
    }

    static String screenshotReason(boolean featureOn, String featureDenied, boolean controls, String controlsDenied,
            boolean verified, String unverified, boolean storage) {
        if (!featureOn) {
            return featureDenied == null ? "" : featureDenied;
        }
        if (!controls) {
            return controlsDenied == null ? "" : controlsDenied;
        }
        if (!verified) {
            return unverified == null ? "" : unverified;
        }
        if (!storage) {
            return "请在手机权限页允许所有文件访问";
        }
        return "";
    }

    static boolean sizeChanged(int oldWidth, int oldHeight, int newWidth, int newHeight) {
        return oldWidth != newWidth || oldHeight != newHeight;
    }
}
