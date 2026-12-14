package dev.phonestation.link;

import java.util.Base64;

/** 唯一的 v1 制表回执读取。活动投影只看元数据，正文留在 link 包内。 */
public final class ReceiptReader {
    public static final class Fields {
        public final String version;
        public final String macId;
        public final String op;
        public final String method;
        public final String digest;
        public final String state;
        public final boolean applied;
        public final String boot;
        public final long elapsed;
        public final long finished;
        public final int columns;
        public final boolean bodyStored;
        final byte[] body;

        Fields(String version, String macId, String op, String method, String digest, String state,
               boolean applied, String boot, long elapsed, long finished, int columns, boolean bodyStored, byte[] body) {
            this.version = version;
            this.macId = macId;
            this.op = op;
            this.method = method;
            this.digest = digest;
            this.state = state;
            this.applied = applied;
            this.boot = boot;
            this.elapsed = elapsed;
            this.finished = finished;
            this.columns = columns;
            this.bodyStored = bodyStored;
            this.body = body;
        }
    }

    private ReceiptReader() {}

    /** 10 列是旧行：正文在最后一列，完成时间等于 elapsed。11 与 12 列的正文在第 11 列，第 12 列忽略。损坏返回 null。 */
    public static Fields parse(String text) {
        if (text == null || text.isEmpty()) {
            return null;
        }
        String[] parts = text.split("\t", -1);
        if ((parts.length != 10 && parts.length != 11 && parts.length != 12) || !"v1".equals(parts[0])) {
            return null;
        }
        try {
            long elapsed = Long.parseLong(parts[8]);
            final long finished;
            final byte[] body;
            if (parts.length == 10) {
                finished = elapsed;
                body = decode(parts[9]);
            } else {
                finished = Long.parseLong(parts[9]);
                body = decode(parts[10]);
            }
            return new Fields(parts[0], parts[1], parts[2], parts[3], parts[4], parts[5], "1".equals(parts[6]), parts[7],
                    elapsed, finished, parts.length, body != null, body);
        } catch (IllegalArgumentException error) {
            return null;
        }
    }

    private static byte[] decode(String field) {
        if (field == null || "-".equals(field)) {
            return null;
        }
        return Base64.getDecoder().decode(field);
    }
}
