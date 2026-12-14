package dev.phonestation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** 通知应用的选择、筛选和分页。勾选按包名保留，一页最多 50 行。 */
final class NotificationAppPage {
    static final int PAGE_SIZE = 50;
    static final int MAX_ICONS = 64;
    static final int MAX_ICON_BYTES = 8 * 1024 * 1024;

    enum Notice { NONE, EMPTY, CLEAR_FILTER, RETRY }

    static final class App {
        final String packageName;
        final String label;

        App(String packageName, String label) {
            this.packageName = packageName;
            this.label = label == null ? "" : label;
        }
    }

    static final class Row {
        final String packageName;
        final String label;
        final boolean selected;
        final int generation;

        Row(String packageName, String label, boolean selected, int generation) {
            this.packageName = packageName;
            this.label = label;
            this.selected = selected;
            this.generation = generation;
        }
    }

    static final class Icon {
        final String packageName;
        final int bytes;
        final boolean failed;

        Icon(String packageName, int bytes, boolean failed) {
            this.packageName = packageName;
            this.bytes = bytes;
            this.failed = failed;
        }
    }

    private final List<App> apps = new ArrayList<>();
    private final Map<String, Boolean> selected = new LinkedHashMap<>();
    private final Map<String, Icon> icons = new LinkedHashMap<>(16, 0.75f, true);
    private String query = "";
    private int page;
    private int generation;
    private boolean failed;
    private boolean ready;
    private boolean cancelled;
    private int iconBytes;

    void setApps(List<App> loaded) {
        apps.clear();
        apps.addAll(normalize(loaded));
        ready = true;
        failed = false;
        page = 0;
    }

    void replace(List<App> loaded) {
        generation++;
        apps.clear();
        apps.addAll(normalize(loaded));
        ready = true;
        failed = false;
        dropAbsentIcons();
        clamp();
    }

    void fail() {
        generation++;
        failed = true;
        ready = true;
        apps.clear();
        page = 0;
    }

    void cancel() {
        generation++;
        cancelled = true;
    }

    boolean cancelled() { return cancelled; }

    void setSelected(Iterable<String> packages) {
        selected.clear();
        if (packages == null) {
            return;
        }
        for (String name : packages) {
            if (name != null && !name.isEmpty()) {
                selected.put(name, true);
            }
        }
    }

    void setFilter(String text) {
        generation++;
        query = text == null ? "" : text.trim().toLowerCase(Locale.ROOT);
        page = 0;
    }

    boolean toggle(String packageName) {
        if (!known(packageName)) {
            return false;
        }
        if (Boolean.TRUE.equals(selected.remove(packageName))) {
            return false;
        }
        selected.put(packageName, true);
        return true;
    }

    boolean selected(String packageName) {
        return Boolean.TRUE.equals(selected.get(packageName));
    }

    int selectedCount() {
        int count = 0;
        for (Boolean on : selected.values()) {
            if (Boolean.TRUE.equals(on)) {
                count++;
            }
        }
        return count;
    }

    void remove(String packageName) {
        generation++;
        apps.removeIf(app -> app.packageName.equals(packageName));
        selected.remove(packageName);
        icons.remove(packageName);
        recountIcons();
        clamp();
    }

    List<Row> rows() {
        List<App> matched = matched();
        int start = page * PAGE_SIZE;
        if (start >= matched.size()) {
            return List.of();
        }
        int end = Math.min(start + PAGE_SIZE, matched.size());
        List<Row> rows = new ArrayList<>(end - start);
        for (int index = start; index < end; index++) {
            App app = matched.get(index);
            rows.add(new Row(app.packageName, app.label, selected(app.packageName), generation));
        }
        return List.copyOf(rows);
    }

    int page() { return page; }
    int generation() { return generation; }

    int pageCount() {
        int count = matched().size();
        if (count == 0) {
            return 0;
        }
        return (count + PAGE_SIZE - 1) / PAGE_SIZE;
    }

    void next() {
        if (page + 1 < pageCount()) {
            page++;
        }
    }

    void previous() {
        if (page > 0) {
            page--;
        }
    }

    Notice notice() {
        if (failed) {
            return Notice.RETRY;
        }
        if (!ready || !rows().isEmpty()) {
            return Notice.NONE;
        }
        return query.isEmpty() ? Notice.EMPTY : Notice.CLEAR_FILTER;
    }

    boolean bind(String packageName, int stamp) {
        if (cancelled || stamp != generation || packageName == null) {
            return false;
        }
        for (Row row : rows()) {
            if (packageName.equals(row.packageName)) {
                return true;
            }
        }
        return false;
    }

    boolean offerIcon(String packageName, int stamp, int bytes) {
        if (!bind(packageName, stamp) || bytes < 0) {
            return false;
        }
        if (bytes > MAX_ICON_BYTES) {
            icons.put(packageName, new Icon(packageName, 0, true));
            recountIcons();
            return false;
        }
        icons.remove(packageName);
        recountIcons();
        while (icons.size() >= MAX_ICONS || iconBytes + bytes > MAX_ICON_BYTES) {
            if (icons.isEmpty()) {
                break;
            }
            String oldest = icons.keySet().iterator().next();
            icons.remove(oldest);
            recountIcons();
        }
        if (icons.size() >= MAX_ICONS || iconBytes + bytes > MAX_ICON_BYTES) {
            icons.put(packageName, new Icon(packageName, 0, true));
            recountIcons();
            return false;
        }
        icons.put(packageName, new Icon(packageName, bytes, false));
        recountIcons();
        return true;
    }

    Icon icon(String packageName) {
        Icon icon = icons.get(packageName);
        if (icon == null || !icon.packageName.equals(packageName)) {
            return null;
        }
        return icon;
    }

    int iconCount() { return icons.size(); }
    int iconBytes() { return iconBytes; }

    private void clamp() {
        int count = pageCount();
        if (count == 0) {
            page = 0;
        } else if (page >= count) {
            page = count - 1;
        }
    }

    private boolean known(String packageName) {
        if (packageName == null) {
            return false;
        }
        for (App app : apps) {
            if (packageName.equals(app.packageName)) {
                return true;
            }
        }
        return false;
    }

    private List<App> matched() {
        if (!ready || failed) {
            return List.of();
        }
        List<App> matched = new ArrayList<>();
        for (App app : apps) {
            String label = app.label.toLowerCase(Locale.ROOT);
            String name = app.packageName.toLowerCase(Locale.ROOT);
            if (query.isEmpty() || label.contains(query) || name.contains(query)) {
                matched.add(app);
            }
        }
        return matched;
    }

    private List<App> normalize(List<App> loaded) {
        Map<String, App> unique = new LinkedHashMap<>();
        if (loaded != null) {
            for (App app : loaded) {
                if (app == null || app.packageName == null || app.packageName.isEmpty()) {
                    continue;
                }
                unique.putIfAbsent(app.packageName, app);
            }
        }
        List<App> sorted = new ArrayList<>(unique.values());
        sorted.sort((left, right) -> {
            int order = left.label.toLowerCase(Locale.ROOT).compareTo(right.label.toLowerCase(Locale.ROOT));
            if (order != 0) {
                return order;
            }
            return left.packageName.compareTo(right.packageName);
        });
        return sorted;
    }

    private void dropAbsentIcons() {
        icons.keySet().removeIf(name -> !known(name));
        recountIcons();
    }

    private void recountIcons() {
        int total = 0;
        for (Icon icon : icons.values()) {
            total += icon.bytes;
        }
        iconBytes = total;
    }
}
