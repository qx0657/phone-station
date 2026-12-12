package dev.phonestation;

import java.util.List;

final class AppFolderLayoutTest {
    public static void main(String[] args) {
        expect(AppFolderLayout.columns(0) == 1 && AppFolderLayout.columns(1) == 1, "one column");
        expect(AppFolderLayout.columns(2) == 2 && AppFolderLayout.columns(4) == 2, "two columns");
        expect(AppFolderLayout.columns(5) == 3 && AppFolderLayout.columns(9) == 3 && AppFolderLayout.columns(12) == 3, "three columns");
        expect(AppFolderLayout.place(0, 1000).isEmpty(), "empty");

        List<AppFolderLayout.Cell> one = AppFolderLayout.place(1, 1000);
        expect(one.size() == 1 && centered(one.get(0), 1000), "single icon centered");

        List<AppFolderLayout.Cell> four = AppFolderLayout.place(4, 900);
        expect(four.size() == 4, "four icons");
        expect(four.get(0).row == 0 && four.get(1).column == 1 && four.get(2).row == 1 && four.get(3).column == 1, "two by two");
        expect(four.get(0).left == four.get(2).left && four.get(0).left < four.get(1).left, "full rows share the left edge");

        List<AppFolderLayout.Cell> three = AppFolderLayout.place(3, 1000);
        expect(three.get(2).row == 1 && centered(three.get(2), 1000), "last of three is centered");

        List<AppFolderLayout.Cell> five = AppFolderLayout.place(5, 1000);
        expect(five.get(3).row == 1 && five.get(4).row == 1, "five uses two rows");
        int pairRight = five.get(4).left + five.get(4).size;
        int pairMid = (five.get(3).left + pairRight) / 2;
        expect(Math.abs(pairMid - 500) <= 1, "last pair is centered");

        List<AppFolderLayout.Cell> preview = AppFolderLayout.preview(12, 192);
        expect(preview.size() == 9 && preview.get(8).row == 2 && preview.get(8).column == 2, "preview stops at nine");
        for (AppFolderLayout.Cell cell : five) {
            expect(cell.size > 0 && cell.left >= 0 && cell.top >= 0, "inside");
            expect(cell.left + cell.size <= 1000 && cell.top + cell.size <= 1000, "inside box");
        }
        System.out.println("AppFolderLayoutTest ok");
    }

    private static boolean centered(AppFolderLayout.Cell cell, int box) {
        return Math.abs(cell.left + cell.size / 2 - box / 2) <= 1;
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
