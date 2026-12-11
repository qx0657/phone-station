package dev.phonestation.adbkeep;

import android.content.Context;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/** 增强模式经 Shizuku 只看缓存大小、只删缓存目录。不把缓存里的文件名带回来。 */
final class CacheCleanHost {
    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+");

    private CacheCleanHost() {}

    static void install(Context context) {
        StorageClean.host = new StorageClean.Host() {
            @Override public boolean shizukuReady() {
                return ShizukuShell.status(context).get("available").boolValue();
            }

            @Override public List<StorageClean.Extra> extras() {
                List<StorageClean.Extra> found = new ArrayList<>();
                if (!shizukuReady()) {
                    return found;
                }
                Json result = ShizukuShell.execute(context, new ShellRequest(listCommand(), 20_000, 65_536));
                String stdout = result.get("stdout") == null ? "" : result.get("stdout").string();
                for (String line : stdout.split("\n")) {
                    String[] parts = line.trim().split(" ");
                    if (parts.length != 2 || !PACKAGE.matcher(parts[0]).matches()) {
                        continue;
                    }
                    long kb;
                    try {
                        kb = Long.parseLong(parts[1]);
                    } catch (NumberFormatException error) {
                        continue;
                    }
                    if (kb < 0) {
                        continue;
                    }
                    found.add(new StorageClean.Extra(parts[0], kb * 1024));
                }
                return found;
            }

            @Override public void clear(String packageName) {
                if (!PACKAGE.matcher(packageName).matches()) {
                    throw new FileFailure("应用名无效");
                }
                ShizukuShell.execute(context, new ShellRequest(clearCommand(packageName), 20_000, 4096));
            }
        };
    }

    private static String listCommand() {
        return "pm list packages 2>/dev/null | while IFS= read -r line; do "
                + "pkg=${line#package:}; "
                + "case \"$pkg\" in *[!A-Za-z0-9._]*|\"\") continue ;; esac; "
                + "cache=\"/data/user/0/$pkg/cache\"; "
                + "if [ -d \"$cache\" ]; then kb=$(du -sk \"$cache\" 2>/dev/null | awk '{print $1}'); "
                + "printf '%s %s\\n' \"$pkg\" \"${kb:-0}\"; fi; done";
    }

    private static String clearCommand(String packageName) {
        return "rm -rf -- \"/data/user/0/" + packageName + "/cache\" \"/data/user/0/" + packageName + "/code_cache\"\n"
                + "mkdir -p \"/data/user/0/" + packageName + "/cache\" \"/data/user/0/" + packageName + "/code_cache\"";
    }
}
