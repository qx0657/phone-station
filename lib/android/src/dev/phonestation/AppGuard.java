package dev.phonestation;

import java.util.Set;

/** 冻结、卸载、强行停止和清除数据要避开没有它手机会无法操作的包。打开不受限。 */
final class AppGuard {
    private static final Set<String> LAUNCHERS = Set.of(
            "com.hihonor.android.launcher",
            "com.huawei.android.launcher",
            "com.android.launcher",
            "com.android.launcher2",
            "com.android.launcher3",
            "com.google.android.apps.nexuslauncher",
            "com.miui.home",
            "com.sec.android.app.launcher",
            "com.oppo.launcher",
            "com.coloros.launcher",
            "com.bbk.launcher2");

    private AppGuard() {}

    static String reason(String packageName, String selfPackage, boolean launcher) {
        if (packageName == null || packageName.isEmpty()) {
            return "应用名无效";
        }
        switch (packageName) {
            case "android":
                return "不能操作系统核心，手机会无法启动";
            case "com.android.systemui":
                return "不能操作系统界面，手机会无法操作";
            case "com.android.settings":
                return "不能操作系统设置";
            case "com.android.phone":
            case "com.android.incallui":
            case "com.android.server.telecom":
                return "不能操作电话";
            case "moe.shizuku.privileged.api":
                return "不能操作 Shizuku，增强模式会失效";
            default:
                break;
        }
        if (packageName.equals(selfPackage) || "dev.phonestation".equals(packageName)) {
            return "不能操作手机工位自己";
        }
        if (launcher || LAUNCHERS.contains(packageName)) {
            return "不能操作启动器，手机会回不了桌面";
        }
        return "";
    }
}
