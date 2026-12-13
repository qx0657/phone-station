package dev.phonestation;

import java.util.List;
import java.util.Locale;

/**
 * 用现有 shell 身份试探荣耀桌面（com.hihonor.android.launcher）能不能直接收下快捷方式。
 * 不提权，不改「添加前询问」，也不安装辅助功能。这些命令本身不写入桌面。
 */
final class AppPinSilent {
    private AppPinSilent() {}

    static List<String> commands() {
        return List.of(
                "content query --uri content://com.hihonor.android.launcher.settings/favorites --projection _id --where \"_id=-1\"",
                "content query --uri content://com.hihonor.launcher.provider.itemoperationsprovider.ItemOperationsProvider/probe",
                "cmd shortcut");
    }

    static boolean useProbes(String identity) {
        return "shell".equals(identity);
    }

    static boolean allowed(String command) {
        if (command == null || command.isEmpty()) {
            return false;
        }
        String lower = command.toLowerCase(Locale.ROOT);
        if (lower.equals("su") || lower.startsWith("su ") || lower.contains(" settings put")
                || lower.startsWith("settings put") || lower.contains("settings delete")
                || lower.contains("appops") || lower.contains("pm grant") || lower.contains("accessibility")
                || lower.contains("cmd shortcut clear") || lower.contains("cmd shortcut reset")) {
            return false;
        }
        return lower.startsWith("content query --uri content://com.hihonor.")
                || "cmd shortcut".equals(command);
    }

    static String note(String command, String output) {
        String body = output == null ? "" : output;
        if (command != null && command.contains("settings/favorites")) {
            return "荣耀桌面收藏夹：" + brief(body);
        }
        if (command != null && command.contains("ItemOperationsProvider")) {
            return "荣耀桌面项目接口：" + brief(body);
        }
        if ("cmd shortcut".equals(command)) {
            boolean pinCommand = body.contains("\n  cmd shortcut pin") || body.contains("\ncmd shortcut pin")
                    || body.contains("add-shortcut");
            return pinCommand ? "cmd shortcut 提到了固定子命令，这次没有放进桌面" : "cmd shortcut 没有不弹窗的固定子命令";
        }
        return "未识别的静默试探";
    }

    private static String brief(String body) {
        if (body.contains("SecurityException") || body.contains("Permission Denial")) {
            return "shell 没有写入权限";
        }
        String flat = body.replace('\n', ' ').trim();
        if (flat.isEmpty()) {
            return "没有输出";
        }
        return "没有放进桌面";
    }
}
