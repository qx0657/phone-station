package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** 桌面快捷方式只保留 data，不保留 extras。成员放在这个链接里。 */
final class AppFolderLink {
    private AppFolderLink() {}

    /**
     * 快捷方式意图和预览图走同一次调用。链接留在这个长度内，超过 32 个应用仍能有桌面入口；
     * 再长就只保留前面装得下的包名。
     */
    static final int MAX_BYTES = 48 * 1024;

    static String data(String title, List<String> packages) {
        StringBuilder packed = new StringBuilder();
        for (int i = 0; i < packages.size(); i++) {
            if (i > 0) {
                packed.append(',');
            }
            packed.append(packages.get(i));
        }
        return "phonestation://group?title=" + encode(title) + "&packages=" + encode(packed.toString());
    }

    /** 按原顺序保留前缀，直到再加一个包名就会超过 maxBytes。一个都装不下时返回空列表。 */
    static List<String> fit(String title, List<String> packages, int maxBytes) {
        List<String> kept = new ArrayList<>();
        if (title == null || packages == null || maxBytes < 1) {
            return kept;
        }
        for (String name : packages) {
            if (name == null || name.isEmpty()) {
                break;
            }
            List<String> next = new ArrayList<>(kept);
            next.add(name);
            if (data(title, next).getBytes(StandardCharsets.UTF_8).length > maxBytes) {
                break;
            }
            kept = next;
        }
        return kept;
    }

    static String title(String data) {
        return query(data, "title");
    }

    static List<String> packages(String data) {
        String packed = query(data, "packages");
        if (packed == null || packed.isEmpty()) {
            return null;
        }
        List<String> names = new ArrayList<>();
        int start = 0;
        for (int i = 0; i <= packed.length(); i++) {
            if (i == packed.length() || packed.charAt(i) == ',') {
                if (i == start) {
                    return null;
                }
                names.add(packed.substring(start, i));
                start = i + 1;
            }
        }
        return names;
    }

    private static String query(String data, String key) {
        String prefix = "phonestation://group?";
        if (data == null || !data.startsWith(prefix)) {
            return null;
        }
        String query = data.substring(prefix.length());
        int cursor = 0;
        while (cursor <= query.length()) {
            int amp = query.indexOf('&', cursor);
            if (amp < 0) {
                amp = query.length();
            }
            String pair = query.substring(cursor, amp);
            int eq = pair.indexOf('=');
            if (eq > 0 && key.equals(decode(pair.substring(0, eq)))) {
                return decode(pair.substring(eq + 1));
            }
            if (amp == query.length()) {
                break;
            }
            cursor = amp + 1;
        }
        return null;
    }

    private static String encode(String value) {
        StringBuilder out = new StringBuilder(value.length());
        byte[] bytes = value.getBytes(StandardCharsets.UTF_8);
        for (byte item : bytes) {
            int b = item & 0xff;
            if ((b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9')
                    || b == '-' || b == '.' || b == '_' || b == '~') {
                out.append((char) b);
            } else {
                out.append('%');
                out.append(Character.toUpperCase(Character.forDigit(b >>> 4, 16)));
                out.append(Character.toUpperCase(Character.forDigit(b & 0xf, 16)));
            }
        }
        return out.toString();
    }

    private static String decode(String value) {
        byte[] bytes = new byte[value.length()];
        int n = 0;
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c == '%' && i + 2 < value.length()) {
                int hi = Character.digit(value.charAt(i + 1), 16);
                int lo = Character.digit(value.charAt(i + 2), 16);
                if (hi >= 0 && lo >= 0) {
                    bytes[n++] = (byte) ((hi << 4) + lo);
                    i += 2;
                    continue;
                }
            }
            if (c > 0x7f) {
                return null;
            }
            bytes[n++] = (byte) c;
        }
        return new String(bytes, 0, n, StandardCharsets.UTF_8);
    }
}
