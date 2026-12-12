package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** 桌面快捷方式只保留 data，不保留 extras。成员放在这个链接里。 */
final class AppFolderLink {
    private AppFolderLink() {}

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
