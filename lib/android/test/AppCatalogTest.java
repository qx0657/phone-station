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
            List<String> opened = new ArrayList<>();
            List<String> updates = new ArrayList<>();
            List<String> stopped = new ArrayList<>();
            List<String> cleared = new ArrayList<>();
            boolean[] hold = { false };
            AppCatalog.source = new AppCatalog.Source() {
                public List<AppCatalog.Row> list(boolean icons, List<String> packages) {
                    return List.of(
                            new AppCatalog.Row("com.example.app", "示例", false, 12, -1, null, true),
                            new AppCatalog.Row("android", "系统", true, 40, 1_700_000_000_000L, "aWNvbg==", true),
                            new AppCatalog.Row("com.vendor.widget", "小组件", true, 8, -1, null, true, 4, true),
                            new AppCatalog.Row("com.vendor.plain", "普通系统", true, 3, -1, null, true, 2, false),
                            new AppCatalog.Row("com.hihonor.android.launcher", "桌面", true, 9, -1, null, true),
                            new AppCatalog.Row("dev.phonestation", "工位", false, 1, -1, null, true),
                            new AppCatalog.Row("com.fake.home", "假桌面", false, 1, -1, null, true),
                            new AppCatalog.Row("com.example.frozen", "已冻", false, 2, -1, null, false));
                }
                public boolean launcher(String packageName) { return "com.fake.home".equals(packageName); }
                public Json pin(String title, List<String> packages) {
                    pinned.add(title + ":" + packages.size());
                    return Json.obj().put("state", pinned.size() == 1 ? "requested" : "updated");
                }
                public void open(String packageName) { opened.add(packageName); }
                public void requestUninstall(String packageName) { requested.add(packageName); }
                public Json uninstall(String packageName) {
                    removed.add(packageName);
                    if (hold[0]) {
                        return Json.obj().put("state", "waiting").put("removed", false).put("impact", "手机还在等确认。");
                    }
                    return Json.obj().put("state", "removed").put("removed", true).put("impact", "已卸载。");
                }
                public void uninstallUpdates(String packageName) { updates.add(packageName); }
                public void setEnabled(String packageName, boolean on) { enabled.add(packageName + ":" + on); }
                public void forceStop(String packageName) { stopped.add(packageName); }
                public void clearData(String packageName) { cleared.add(packageName); }
            };
            Json page = AppCatalog.list("none", List.of(), 0, 1);
            expect(page.get("hasMore").boolValue() && page.get("apps").array().size() == 1, "paged list");
            expect(AppCatalog.list("all", List.of("com.example.app"), 0, 5).get("count").longValue() == 1, "only requested icon");
            Json listed = AppCatalog.list();
            expect(listed.get("apps").array().size() == 8, "eight apps");
            expect(listed.get("apps").array().get(1).get("guardReason").string().contains("系统核心"), "android guard");
            expect(listed.get("apps").array().get(2).get("updated").boolValue() && listed.get("apps").array().get(2).get("version").longValue() == 4, "updated system");
            Json user = listed.get("apps").array().get(0);
            expect(user.get("bytes").longValue() == 12 && user.get("lastUsed").isNull() && user.get("icon").isNull(), "usage empty");
            expect(listed.get("apps").array().get(1).get("system").boolValue(), "system flag");
            expect(!listed.get("usageKnown").boolValue(), "missing usage");

            mustThrow(() -> AppCatalog.uninstall("com.example.app", "standard", false), "再次确认");
            expect(requested.isEmpty() && removed.isEmpty(), "confirm before any uninstall");
            mustThrow(() -> AppCatalog.uninstall("android", "enhanced", true), "系统核心");
            mustThrow(() -> AppCatalog.uninstall("dev.phonestation", "enhanced", true), "手机工位");
            mustThrow(() -> AppCatalog.uninstall("com.hihonor.android.launcher", "enhanced", true), "启动器");
            mustThrow(() -> AppCatalog.uninstall("com.fake.home", "enhanced", true), "启动器");
            expect(removed.isEmpty() && requested.isEmpty(), "critical stays");
            AppCatalog.receiptDir = root.resolve("receipts");
            Json standard = AppCatalog.uninstall("com.example.app", "standard", true);
            expect(requested.size() == 1 && removed.isEmpty() && !standard.get("silent").boolValue() && !standard.get("removed").boolValue(), "system dialog");
            expect(standard.get("id").string().matches("[0-9a-f]{32}"), "receipt");
            expect(AppCatalog.status(standard.get("id").string()).get("id").string().equals(standard.get("id").string()), "status");
            Json silent = AppCatalog.uninstall("com.example.app", "enhanced", true);
            expect(removed.size() == 1 && silent.get("silent").boolValue() && silent.get("removed").boolValue()
                    && "已卸载。".equals(silent.get("impact").string()) && !silent.get("undoable").boolValue(), "silent");
            hold[0] = true;
            Json waiting = AppCatalog.uninstall("com.example.app", "enhanced", true);
            expect(removed.size() == 2 && requested.size() == 1 && !waiting.get("removed").boolValue()
                    && !waiting.get("silent").boolValue() && waiting.get("impact").string().contains("手机还在等确认"), "still waiting");
            hold[0] = false;
            mustThrow(() -> AppCatalog.setEnabled("com.example.app", false, "standard", true), "标准模式不能停用");
            expect(enabled.isEmpty(), "standard does not disable");
            Json disabled = AppCatalog.setEnabled("com.example.app", false, "enhanced", true);
            expect(enabled.get(0).equals("com.example.app:false") && disabled.get("id").string().matches("[0-9a-f]{32}"), "disable receipt");
            mustThrow(() -> AppCatalog.setEnabled("android", false, "enhanced", true), "系统核心");
            expect(enabled.size() == 1, "critical freeze does not call the phone");
            mustThrow(() -> AppCatalog.uninstall("com.missing.app", "standard", true), "没有这个应用");
            mustThrow(() -> AppCatalog.pin("  ", List.of("com.example.app")), "分组需要名称");
            mustThrow(() -> AppCatalog.pin("工具", List.of()), "分组需要名称");
            mustThrow(() -> AppCatalog.pin("工具", List.of("bad package")), "应用名无效");
            Json pinFirst = AppCatalog.pin(" 常用工具 ", List.of("com.example.app"));
            expect("requested".equals(pinFirst.get("state").string()) && pinned.get(0).equals("常用工具:1"), "first pin requested");
            expect(!pinFirst.get("proceed").boolValue() && !pinFirst.get("clicked").boolValue(), "first pin waits");
            expect(pinFirst.get("kept").longValue() == 1 && pinFirst.get("total").longValue() == 1, "first pin size");
            Json pinSecond = AppCatalog.pin("常用工具", List.of("com.example.app"));
            expect("updated".equals(pinSecond.get("state").string()) && pinSecond.get("proceed").boolValue(), "second pin updated");
            List<String> many = new ArrayList<>();
            for (int i = 0; i < 33; i++) { many.add("com.example.tool" + i); }
            Json pinMany = AppCatalog.pin("工具", many);
            expect("updated".equals(pinMany.get("state").string()) && "工具:33".equals(pinned.get(2)), "thirty three still pins");
            expect(pinMany.get("kept").longValue() == 33 && pinMany.get("total").longValue() == 33, "thirty three kept");

            Json plainFreeze = AppCatalog.setEnabled("com.vendor.plain", false, "enhanced", true);
            expect(plainFreeze.get("impact").string().contains("已冻结") && enabled.get(enabled.size() - 1).equals("com.vendor.plain:false"), "non-critical system freeze");
            Json thawCore = AppCatalog.setEnabled("android", true, "enhanced", true);
            expect(thawCore.get("impact").string().contains("已解冻") && enabled.get(enabled.size() - 1).equals("android:true"), "critical unfreeze");
            mustThrow(() -> AppCatalog.uninstall("com.vendor.plain", "enhanced", true, false), "系统应用不能整包卸载");
            expect(removed.size() == 2, "system package stays installed");
            mustThrow(() -> AppCatalog.uninstall("com.example.app", "enhanced", true, true), "这不是系统应用的更新");
            mustThrow(() -> AppCatalog.uninstall("com.vendor.plain", "enhanced", true, true), "没有可卸载的更新");
            Json updated = AppCatalog.uninstall("com.vendor.widget", "enhanced", true, true);
            expect(updates.size() == 1 && updated.get("silent").boolValue() && updated.get("impact").string().contains("卸载更新"), "silent update removal");
            Json asked = AppCatalog.uninstall("com.vendor.widget", "standard", true, true);
            expect(requested.size() == 2 && !asked.get("silent").boolValue() && updates.size() == 1, "standard update removal asks");
            mustThrow(() -> AppCatalog.setEnabled("com.hihonor.android.launcher", false, "enhanced", true), "启动器");
            mustThrow(() -> AppCatalog.setEnabled("dev.phonestation", false, "enhanced", true), "手机工位");
            mustThrow(() -> AppCatalog.forceStop("com.fake.home", "enhanced", true), "启动器");
            Json openedApp = AppCatalog.open("android");
            expect(opened.size() == 1 && openedApp.get("impact").string().contains("已请求打开"), "open critical app");
            mustThrow(() -> AppCatalog.open("com.example.frozen"), "已冻结");
            expect(opened.size() == 1, "frozen app is not launched");
            mustThrow(() -> AppCatalog.forceStop("com.example.app", "standard", true), "标准模式不能强行停止");
            expect(stopped.isEmpty(), "standard does not force-stop");
            mustThrow(() -> AppCatalog.forceStop("android", "enhanced", true), "系统核心");
            expect(stopped.isEmpty(), "critical force-stop refused");
            Json stoppedApp = AppCatalog.forceStop("com.example.app", "enhanced", true);
            expect(stopped.size() == 1 && stoppedApp.get("impact").string().contains("已强行停止"), "force-stop");
            mustThrow(() -> AppCatalog.clear("com.example.app", "standard", true), "标准模式不能清除数据");
            expect(cleared.isEmpty(), "standard does not clear");
            mustThrow(() -> AppCatalog.clear("android", "enhanced", true), "系统核心");
            Json clearedApp = AppCatalog.clear("com.example.app", "enhanced", true);
            expect(cleared.size() == 1 && clearedApp.get("impact").string().contains("已清除数据"), "clear data");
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
