package dev.phonestation;

import java.util.ArrayList;
import java.util.List;

final class NotificationAppPageTest {
    public static void main(String[] args) {
        lengths();
        sameTitleUsesPackageOrder();
        selectionStaysOnPackage();
        rapidFiltersKeepOnlyTheLast();
        lastPageDelete();
        externalChangeDoesNotMoveChecksOrIcons();
        slowIconUsesGeneration();
        iconBudget();
        System.out.println("NotificationAppPageTest ok");
    }

    private static void lengths() {
        for (int count : new int[] {0, 1, 49, 50, 51, 1000}) {
            NotificationAppPage page = new NotificationAppPage();
            page.setApps(apps(count));
            int shown = 0;
            int pages = page.pageCount();
            if (count == 0) {
                expect(0, pages);
                expect(NotificationAppPage.Notice.EMPTY, page.notice());
            }
            for (int index = 0; index < pages; index++) {
                List<NotificationAppPage.Row> rows = page.rows();
                expect(true, rows.size() <= NotificationAppPage.PAGE_SIZE);
                expect(true, rows.size() > 0);
                shown += rows.size();
                page.next();
            }
            expect(count, shown);
            if (count == 49 || count == 50) {
                expect(1, pages);
            }
            if (count == 51) {
                expect(2, pages);
            }
            if (count == 1000) {
                expect(20, pages);
            }
        }
    }

    private static void sameTitleUsesPackageOrder() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(List.of(
                new NotificationAppPage.App("z.second", "Same"),
                new NotificationAppPage.App("a.first", "Same"),
                new NotificationAppPage.App("m.other", "Other")));
        List<NotificationAppPage.Row> rows = page.rows();
        expect("m.other", rows.get(0).packageName);
        expect("a.first", rows.get(1).packageName);
        expect("z.second", rows.get(2).packageName);
    }

    private static void selectionStaysOnPackage() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(apps(3));
        expect(true, page.toggle("app.p0000"));
        expect(false, page.selected("app.p0001"));
        page.setFilter("0001");
        expect(false, page.rows().get(0).selected);
        expect("app.p0001", page.rows().get(0).packageName);
        page.setFilter("");
        expect(true, page.rows().get(0).selected);
        expect("app.p0000", page.rows().get(0).packageName);
        expect(false, page.toggle("missing.app"));
        expect(1, page.selectedCount());
    }

    private static void rapidFiltersKeepOnlyTheLast() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(List.of(
                new NotificationAppPage.App("app.alpha", "Alpha"),
                new NotificationAppPage.App("app.beta", "Beta")));
        page.setFilter("a");
        page.setFilter("al");
        page.setFilter("beta");
        expect(3, page.generation());
        expect(1, page.rows().size());
        expect("app.beta", page.rows().get(0).packageName);
        expect(3, page.rows().get(0).generation);
        page.setFilter("missing");
        expect(NotificationAppPage.Notice.CLEAR_FILTER, page.notice());
        page.fail();
        expect(NotificationAppPage.Notice.RETRY, page.notice());
        expect(0, page.rows().size());
    }

    private static void lastPageDelete() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(apps(51));
        page.next();
        expect(1, page.page());
        expect(1, page.rows().size());
        expect("app.p0050", page.rows().get(0).packageName);
        page.remove("app.p0050");
        expect(0, page.page());
        expect(50, page.rows().size());
        expect(1, page.pageCount());
    }

    private static void externalChangeDoesNotMoveChecksOrIcons() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(List.of(
                new NotificationAppPage.App("app.a", "A"),
                new NotificationAppPage.App("app.b", "B")));
        page.toggle("app.a");
        int stamp = page.generation();
        expect(true, page.offerIcon("app.a", stamp, 32));
        page.replace(List.of(
                new NotificationAppPage.App("app.b", "B"),
                new NotificationAppPage.App("app.c", "C")));
        expect(false, page.selected("app.b"));
        expect(false, page.selected("app.c"));
        expect(null, page.icon("app.b"));
        expect(null, page.icon("app.c"));
        expect(false, page.bind("app.a", stamp));
        expect(false, page.offerIcon("app.b", stamp, 4));
    }

    private static void slowIconUsesGeneration() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(List.of(new NotificationAppPage.App("app.keep", "Keep")));
        int stamp = page.generation();
        page.setFilter("keep");
        page.setFilter("keep");
        expect(false, page.offerIcon("app.keep", stamp, 8));
        expect(null, page.icon("app.keep"));
        expect(true, page.offerIcon("app.keep", page.generation(), 8));
        expect(false, page.icon("app.keep").failed);
        expect("app.keep", page.icon("app.keep").packageName);
        page.cancel();
        expect(false, page.bind("app.keep", page.generation()));
    }

    private static void iconBudget() {
        NotificationAppPage page = new NotificationAppPage();
        page.setApps(apps(70));
        int stamp = page.generation();
        for (NotificationAppPage.Row row : page.rows()) {
            expect(true, page.offerIcon(row.packageName, stamp, 1));
        }
        expect(50, page.iconCount());
        page.next();
        for (int index = 0; index < 14; index++) {
            expect(true, page.offerIcon(page.rows().get(index).packageName, stamp, 1));
        }
        expect(64, page.iconCount());
        expect(true, page.offerIcon(page.rows().get(14).packageName, stamp, 1));
        expect(64, page.iconCount());
        expect(64, page.iconBytes());

        NotificationAppPage huge = new NotificationAppPage();
        huge.setApps(List.of(new NotificationAppPage.App("app.big", "Big")));
        expect(false, huge.offerIcon("app.big", huge.generation(), NotificationAppPage.MAX_ICON_BYTES + 1));
        expect(true, huge.icon("app.big").failed);
        expect(0, huge.iconBytes());
        expect(true, huge.offerIcon("app.big", huge.generation(), NotificationAppPage.MAX_ICON_BYTES));
        expect(NotificationAppPage.MAX_ICON_BYTES, huge.iconBytes());
        expect(null, huge.icon("app.other"));
    }

    private static List<NotificationAppPage.App> apps(int count) {
        List<NotificationAppPage.App> apps = new ArrayList<>();
        for (int index = 0; index < count; index++) {
            apps.add(new NotificationAppPage.App(String.format("app.p%04d", index), String.format("App %04d", index)));
        }
        return apps;
    }

    private static void expect(Object want, Object got) {
        if (want instanceof Number && got instanceof Number) {
            if (((Number) want).longValue() != ((Number) got).longValue()) {
                throw new AssertionError("want " + want + " got " + got);
            }
            return;
        }
        if (want == null ? got != null : !want.equals(got)) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }
}
