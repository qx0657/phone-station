package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

final class AppCatalogTest {
    public static void main(String[] args) throws Exception {
        AppCatalog.Source previous = AppCatalog.source;
        Path receipts = AppCatalog.receiptDir;
        Path root = Files.createTempDirectory("station-apps");
        try {
            Json empty = AppCatalog.list();
            expect(!empty.get("listed").boolValue() && empty.get("apps").array().isEmpty(), "no source");
            expect(empty.emit().contains("用量统计"), "usage note");
            List<String> requested = new ArrayList<>();
            List<String> removed = new ArrayList<>();
            List<String> enabled = new ArrayList<>();
            List<String> pinned = new ArrayList<>();
            AppCatalog.source = new AppCatalog.Source() {
                public List<AppCatalog.Row> list(boolean icons, List<String> packages) {
                    return List.of(
                            new AppCatalog.Row("com.example.app", "示例", false, 12, -1, null, true),
                            new AppCatalog.Row("android", "系统", true, 40, 1_700_000_000_000L, "aWNvbg==", true));
                }
                public String pin(String title, List<String> packages) {
                    pinned.add(title + ":" + packages.size());
                    return pinned.size() == 1 ? "requested" : "updated";
                }
                public void requestUninstall(String packageName) { requested.add(packageName); }
                public void uninstall(String packageName) { removed.add(packageName); }
                public void setEnabled(String packageName, boolean on) { enabled.add(packageName + ":" + on); }
            };
            Json page = AppCatalog.list("none", List.of(), 0, 1);
            expect(page.get("hasMore").boolValue() && page.get("apps").array().size() == 1, "paged list");
            expect(AppCatalog.list("all", List.of("com.example.app"), 0, 5).get("count").longValue() == 1, "only requested icon");
            Json listed = AppCatalog.list();
            expect(listed.get("apps").array().size() == 2, "two apps");
            Json user = listed.get("apps").array().get(0);
            expect(user.get("bytes").longValue() == 12 && user.get("lastUsed").isNull() && user.get("icon").isNull(), "usage empty");
            expect(listed.get("apps").array().get(1).get("system").boolValue(), "system flag");
            expect(!listed.get("usageKnown").boolValue(), "missing usage");

            mustThrow(() -> AppCatalog.uninstall("com.example.app", "standard", false), "再次确认");
            expect(requested.isEmpty() && removed.isEmpty(), "confirm before any uninstall");
            mustThrow(() -> AppCatalog.uninstall("android", "enhanced", true), "系统应用只读");
            expect(removed.isEmpty(), "system stays");
            AppCatalog.receiptDir = root.resolve("receipts");
            Json standard = AppCatalog.uninstall("com.example.app", "standard", true);
            expect(requested.size() == 1 && removed.isEmpty() && !standard.get("silent").boolValue(), "system dialog");
            expect(standard.get("id").string().matches("[0-9a-f]{32}"), "receipt");
            expect(AppCatalog.status(standard.get("id").string()).get("id").string().equals(standard.get("id").string()), "status");
            Json silent = AppCatalog.uninstall("com.example.app", "enhanced", true);
            expect(removed.size() == 1 && silent.get("silent").boolValue() && !silent.get("undoable").boolValue(), "silent");
            mustThrow(() -> AppCatalog.setEnabled("com.example.app", false, "standard", true), "标准模式不能停用");
            expect(enabled.isEmpty(), "standard does not disable");
            Json disabled = AppCatalog.setEnabled("com.example.app", false, "enhanced", true);
            expect(enabled.get(0).equals("com.example.app:false") && disabled.get("id").string().matches("[0-9a-f]{32}"), "disable receipt");
            mustThrow(() -> AppCatalog.setEnabled("android", false, "enhanced", true), "系统应用只读");
            mustThrow(() -> AppCatalog.uninstall("com.missing.app", "standard", true), "没有这个应用");
            mustThrow(() -> AppCatalog.pin("  ", List.of("com.example.app")), "分组需要名称");
            mustThrow(() -> AppCatalog.pin("工具", List.of()), "分组需要名称");
            mustThrow(() -> AppCatalog.pin("工具", List.of("bad package")), "应用名无效");
            Json pinFirst = AppCatalog.pin(" 常用工具 ", List.of("com.example.app"));
            expect("requested".equals(pinFirst.get("state").string()) && pinned.get(0).equals("常用工具:1"), "first pin requested");
            Json pinSecond = AppCatalog.pin("常用工具", List.of("com.example.app"));
            expect("updated".equals(pinSecond.get("state").string()), "second pin updated");
            System.out.println("AppCatalogTest ok");
        } finally {
            AppCatalog.source = previous;
            AppCatalog.receiptDir = receipts;
            delete(root);
        }
    }

    private static void mustThrow(Thunk call, String part) {
        try {
            call.run();
        } catch (FileFailure error) {
            if (error.getMessage().contains(part)) {
                return;
            }
            throw new AssertionError(error.getMessage());
        } catch (Exception error) {
            throw new AssertionError(error);
        }
        throw new AssertionError("expected " + part);
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static void delete(Path root) throws Exception {
        if (root == null || !Files.exists(root)) {
            return;
        }
        try (var walk = Files.walk(root)) {
            walk.sorted(java.util.Comparator.reverseOrder()).forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (Exception error) {
                    throw new RuntimeException(error);
                }
            });
        }
    }

    private interface Thunk { void run() throws Exception; }
}
