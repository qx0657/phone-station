package dev.phonestation;

import java.util.ArrayList;
import java.util.List;

/** 桌面分组预览和悬浮面板共用的格子。最后一行不足时居中。预览最多 9 个。 */
final class AppFolderLayout {
    static final class Cell {
        final int index;
        final int column;
        final int row;
        final int left;
        final int top;
        final int size;

        Cell(int index, int column, int row, int left, int top, int size) {
            this.index = index;
            this.column = column;
            this.row = row;
            this.left = left;
            this.top = top;
            this.size = size;
        }
    }

    private AppFolderLayout() {}

    static int columns(int count) {
        if (count <= 1) {
            return 1;
        }
        if (count <= 4) {
            return 2;
        }
        return 3;
    }

    static List<Cell> preview(int count, int box) {
        return place(Math.min(Math.max(count, 0), 9), box);
    }

    static List<Cell> place(int count, int box) {
        List<Cell> cells = new ArrayList<>();
        if (count <= 0 || box <= 0) {
            return cells;
        }
        int cols = columns(count);
        int rows = (count + cols - 1) / cols;
        int gap = Math.max(1, box / 18);
        int pad = Math.max(gap, box / 10);
        int inner = Math.max(1, box - pad * 2);
        int cell = (inner - gap * (cols - 1)) / cols;
        if (cell < 1) {
            cell = 1;
        }
        int gridHeight = rows * cell + (rows - 1) * gap;
        int topOrigin = Math.max(0, (box - gridHeight) / 2);
        for (int i = 0; i < count; i++) {
            int row = i / cols;
            int column = i % cols;
            int inRow = row == rows - 1 ? count - row * cols : cols;
            int rowWidth = inRow * cell + (inRow - 1) * gap;
            int leftOrigin = Math.max(0, (box - rowWidth) / 2);
            cells.add(new Cell(i, column, row, leftOrigin + column * (cell + gap), topOrigin + row * (cell + gap), cell));
        }
        return cells;
    }
}
