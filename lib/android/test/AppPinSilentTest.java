package dev.phonestation;

final class AppPinSilentTest {
    public static void main(String[] args) {
        for (String command : AppPinSilent.commands()) {
            expect(AppPinSilent.allowed(command), command);
        }
        expect(!AppPinSilent.allowed("su"), "su");
        expect(!AppPinSilent.allowed("settings put secure x 1"), "settings put");
        expect(!AppPinSilent.allowed("settings delete global x"), "settings delete");
        expect(!AppPinSilent.allowed("pm grant a b"), "grant");
        expect(!AppPinSilent.allowed("appops set a b allow"), "appops");
        expect(!AppPinSilent.allowed("cmd shortcut clear-shortcuts"), "clear");
        expect(!AppPinSilent.allowed("cmd shortcut reset-throttling"), "reset");
        expect(!AppPinSilent.allowed("content insert --uri content://com.hihonor.android.launcher.settings/favorites"), "insert");
        String denial = AppPinSilent.note(AppPinSilent.commands().get(0),
                "java.lang.SecurityException: Permission Denial: reading favorites");
        expect(denial.equals("荣耀桌面收藏夹：shell 没有写入权限"), denial);
        expect(!denial.contains("favorites") && !denial.contains("Permission Denial"), "no raw denial");
        String usage = "usage: cmd shortcut\n  cmd shortcut get-shortcuts\n  clear-shortcuts [--user USER_ID] [--pinned]\n";
        String shortcut = AppPinSilent.note("cmd shortcut", usage);
        expect(shortcut.equals("cmd shortcut 没有不弹窗的固定子命令"), shortcut);
        expect(AppPinSilent.note("cmd shortcut", "").equals("cmd shortcut 没有不弹窗的固定子命令"), "empty usage");
        expect(AppPinSilent.useProbes("shell"), "shell");
        expect(!AppPinSilent.useProbes("root") && !AppPinSilent.useProbes(null) && !AppPinSilent.useProbes(""), "not shell");
        System.out.println("AppPinSilentTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
