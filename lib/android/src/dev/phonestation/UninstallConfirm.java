package dev.phonestation;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** 只认卸载确认窗里的「卸载」「确定」或 Uninstall，不点屏幕上别的确定。 */
final class UninstallConfirm {
    static final class Bounds {
        final int left;
        final int top;
        final int right;
        final int bottom;

        Bounds(int left, int top, int right, int bottom) {
            this.left = left;
            this.top = top;
            this.right = right;
            this.bottom = bottom;
        }

        int centerX() {
            return left + (right - left) / 2;
        }

        int centerY() {
            return top + (bottom - top) / 2;
        }

        boolean valid() {
            return right > left && bottom > top;
        }
    }

    private static final class Node {
        final String text;
        final String description;
        final boolean clickable;
        final boolean enabled;
        final Bounds bounds;
        final List<Node> children = new ArrayList<>();

        Node(String text, String description, boolean clickable, boolean enabled, Bounds bounds) {
            this.text = text;
            this.description = description;
            this.clickable = clickable;
            this.enabled = enabled;
            this.bounds = bounds;
        }

        List<Node> walk() {
            List<Node> all = new ArrayList<>();
            walk(all);
            return all;
        }

        private void walk(List<Node> all) {
            all.add(this);
            for (Node child : children) {
                child.walk(all);
            }
        }
    }

    private static final class Cursor {
        final String text;
        int index;

        Cursor(String text) {
            this.text = text;
        }

        boolean startsWith(String prefix) {
            return text.startsWith(prefix, index);
        }

        void skip() {
            while (index < text.length() && text.charAt(index) <= ' ') {
                index++;
            }
        }
    }

    private static final class Pick {
        final Bounds bounds;
        final boolean ambiguous;

        Pick(Bounds bounds, boolean ambiguous) {
            this.bounds = bounds;
            this.ambiguous = ambiguous;
        }

        static Pick none() {
            return new Pick(null, false);
        }

        static Pick ambiguous() {
            return new Pick(null, true);
        }
    }

    private UninstallConfirm() {}

    static Bounds find(String xml) {
        Node root = root(xml);
        if (root == null) {
            return null;
        }
        Node best = null;
        int bestCount = Integer.MAX_VALUE;
        for (Node node : root.walk()) {
            if (confirm(node) == null || !dismiss(node) || !phrase(node)) {
                continue;
            }
            int count = node.walk().size();
            if (count < bestCount) {
                best = node;
                bestCount = count;
            }
        }
        return best == null ? null : confirm(best);
    }

    /** 确认窗还在，即使暂时点不到唯一按钮。 */
    static boolean present(String xml) {
        Node root = root(xml);
        if (root == null) {
            return false;
        }
        for (Node node : root.walk()) {
            if (dismiss(node) && phrase(node)) {
                return true;
            }
        }
        return false;
    }

    private static Node root(String xml) {
        if (xml == null || xml.isEmpty() || xml.length() > 2_000_000) {
            return null;
        }
        return parse(new Cursor(xml));
    }

    private static Bounds confirm(Node node) {
        Pick uninstall = single(node, true);
        if (uninstall.ambiguous) {
            return null;
        }
        if (uninstall.bounds != null) {
            return uninstall.bounds;
        }
        Pick accept = single(node, false);
        if (accept.ambiguous) {
            return null;
        }
        return accept.bounds;
    }

    private static Pick single(Node node, boolean uninstallButton) {
        Bounds found = null;
        for (Node item : node.walk()) {
            if (!item.clickable || !item.enabled) {
                continue;
            }
            String label = label(item);
            boolean match = uninstallButton
                    ? "卸载".equals(label) || "uninstall".equalsIgnoreCase(label)
                    : "确定".equals(label);
            if (!match) {
                continue;
            }
            if (item.bounds == null || !item.bounds.valid()) {
                return Pick.ambiguous();
            }
            if (found != null) {
                return Pick.ambiguous();
            }
            found = item.bounds;
        }
        return found == null ? Pick.none() : new Pick(found, false);
    }

    private static boolean dismiss(Node node) {
        for (Node item : node.walk()) {
            if (!item.clickable || !item.enabled) {
                continue;
            }
            String label = label(item);
            if ("取消".equals(label) || "cancel".equalsIgnoreCase(label)) {
                return true;
            }
        }
        return false;
    }

    private static boolean phrase(Node node) {
        for (Node item : node.walk()) {
            String blob = (item.text + " " + item.description).toLowerCase(Locale.ROOT);
            if (blob.contains("卸载") || blob.contains("uninstall")) {
                return true;
            }
        }
        return false;
    }

    private static String label(Node node) {
        if (node.text != null && !node.text.trim().isEmpty()) {
            return node.text.trim();
        }
        return node.description == null ? "" : node.description.trim();
    }

    private static Node parse(Cursor cursor) {
        cursor.skip();
        if (cursor.index >= cursor.text.length() || cursor.text.charAt(cursor.index) != '<') {
            return null;
        }
        if (cursor.startsWith("</")) {
            return null;
        }
        if (cursor.startsWith("<?") || cursor.startsWith("<!")) {
            int end = cursor.text.indexOf('>', cursor.index);
            if (end < 0) {
                return null;
            }
            cursor.index = end + 1;
            return parse(cursor);
        }
        cursor.index++;
        int nameStart = cursor.index;
        while (cursor.index < cursor.text.length() && isName(cursor.text.charAt(cursor.index))) {
            cursor.index++;
        }
        if (nameStart == cursor.index) {
            return null;
        }
        String text = "";
        String description = "";
        String clickable = "false";
        String enabled = "true";
        String bounds = "";
        boolean self = false;
        while (cursor.index < cursor.text.length()) {
            cursor.skip();
            if (cursor.startsWith("/>")) {
                cursor.index += 2;
                self = true;
                break;
            }
            if (cursor.text.charAt(cursor.index) == '>') {
                cursor.index++;
                break;
            }
            int name = cursor.index;
            while (cursor.index < cursor.text.length() && isName(cursor.text.charAt(cursor.index))) {
                cursor.index++;
            }
            int nameEnd = cursor.index;
            if (name == nameEnd || nameEnd >= cursor.text.length() || cursor.text.charAt(nameEnd) != '=') {
                return null;
            }
            cursor.index = nameEnd + 1;
            if (cursor.index >= cursor.text.length() || cursor.text.charAt(cursor.index) != '"') {
                return null;
            }
            int valueStart = ++cursor.index;
            int valueEnd = cursor.text.indexOf('"', valueStart);
            if (valueEnd < 0) {
                return null;
            }
            String key = cursor.text.substring(name, nameEnd);
            String value = unescape(cursor.text.substring(valueStart, valueEnd));
            cursor.index = valueEnd + 1;
            if ("text".equals(key)) {
                text = value;
            } else if ("content-desc".equals(key)) {
                description = value;
            } else if ("clickable".equals(key)) {
                clickable = value;
            } else if ("enabled".equals(key)) {
                enabled = value;
            } else if ("bounds".equals(key)) {
                bounds = value;
            }
        }
        Node node = new Node(text, description, "true".equals(clickable), !"false".equals(enabled), bounds(bounds));
        if (!self) {
            while (cursor.index < cursor.text.length()) {
                cursor.skip();
                if (cursor.startsWith("</")) {
                    int end = cursor.text.indexOf('>', cursor.index);
                    cursor.index = end < 0 ? cursor.text.length() : end + 1;
                    break;
                }
                Node child = parse(cursor);
                if (child == null) {
                    break;
                }
                node.children.add(child);
            }
        }
        return node;
    }

    private static boolean isName(char c) {
        return c == '-' || c == ':' || c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
                || (c >= '0' && c <= '9');
    }

    private static Bounds bounds(String raw) {
        if (raw == null || raw.isEmpty()) {
            return null;
        }
        int openLeft = raw.indexOf('[');
        int closeLeft = raw.indexOf(']', openLeft + 1);
        int openRight = raw.indexOf('[', closeLeft + 1);
        int closeRight = raw.indexOf(']', openRight + 1);
        if (openLeft < 0 || closeLeft < 0 || openRight < 0 || closeRight < 0) {
            return null;
        }
        String[] left = raw.substring(openLeft + 1, closeLeft).split(",");
        String[] right = raw.substring(openRight + 1, closeRight).split(",");
        if (left.length != 2 || right.length != 2) {
            return null;
        }
        try {
            return new Bounds(Integer.parseInt(left[0].trim()), Integer.parseInt(left[1].trim()),
                    Integer.parseInt(right[0].trim()), Integer.parseInt(right[1].trim()));
        } catch (NumberFormatException invalid) {
            return null;
        }
    }

    private static String unescape(String value) {
        return value.replace("&amp;", "&").replace("&quot;", "\"").replace("&apos;", "'")
                .replace("&lt;", "<").replace("&gt;", ">");
    }
}
