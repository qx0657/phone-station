package dev.phonestation;

final class AppGuardTest {
    public static void main(String[] args) {
        expect(AppGuard.reason("com.example.app", "dev.phonestation", false).isEmpty(), "ordinary app");
        expect(AppGuard.reason("android", "dev.phonestation", false).contains("系统核心"), "android");
        expect(AppGuard.reason("com.android.systemui", "dev.phonestation", false).contains("系统界面"), "systemui");
        expect(AppGuard.reason("com.android.settings", "dev.phonestation", false).contains("设置"), "settings");
        expect(AppGuard.reason("com.android.phone", "dev.phonestation", false).contains("电话"), "phone");
        expect(AppGuard.reason("com.android.incallui", "dev.phonestation", false).contains("电话"), "incall");
        expect(AppGuard.reason("com.android.server.telecom", "dev.phonestation", false).contains("电话"), "telecom");
        expect(AppGuard.reason("moe.shizuku.privileged.api", "dev.phonestation", false).contains("Shizuku"), "shizuku");
        expect(AppGuard.reason("dev.phonestation", "com.other", false).contains("手机工位"), "self default");
        expect(AppGuard.reason("com.other.self", "com.other.self", false).contains("手机工位"), "configured self");
        expect(AppGuard.reason("com.hihonor.android.launcher", "dev.phonestation", false).contains("启动器"), "known launcher");
        expect(AppGuard.reason("com.android.launcher3", "dev.phonestation", false).contains("启动器"), "aosp launcher");
        expect(AppGuard.reason("com.fake.home", "dev.phonestation", true).contains("启动器"), "default home");
        expect(AppGuard.reason("com.fake.home", "dev.phonestation", false).isEmpty(), "not the home app");
        expect(AppGuard.reason("", "dev.phonestation", false).contains("应用名"), "blank");
        System.out.println("AppGuardTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
