package dev.phonestation;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.AccessDeniedException;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;

/**
 * 一层目录的名字、类型和文件大小。不跟随链接。目录不带大小。
 * 编码给助手进程的应答分页用，主机测试不经过 Binder。
 */
final class DirectoryListing {
    static final int MAX_ENTRIES = 100_000;
    static final int PAGE = 400;
    static final long SNAPSHOT_MS = 30_000L;
    /** 测试注入。负数表示用当前时间。 */
    static volatile long nowOverride = -1;
    /** 测试用来确认同一层没有被重复读取。 */
    static int reads;
    private static final byte[] MAGIC = {'P', 'S', 'D', '1'};
    private static final LinkOption NOFOLLOW = LinkOption.NOFOLLOW_LINKS;

    private DirectoryListing() {}

    static long now() {
        return nowOverride >= 0 ? nowOverride : System.currentTimeMillis();
    }

    static boolean nameAllowed(String name) {
        return name != null && !name.isEmpty() && !".".equals(name) && !"..".equals(name)
                && name.indexOf('/') < 0 && name.indexOf('\0') < 0;
    }

    static Item item(String name, BasicFileAttributes attrs) {
        String type;
        Long size = null;
        if (attrs.isSymbolicLink()) {
            type = "symlink";
        } else if (attrs.isDirectory()) {
            type = "directory";
        } else if (attrs.isRegularFile()) {
            type = "file";
        } else {
            type = "other";
        }
        if (!"directory".equals(type)) {
            size = attrs.size();
        }
        return new Item(name, type, size, attrs.lastModifiedTime().toMillis());
    }

    static Item unknown(String name) {
        return new Item(name, "other", null, null);
    }

    /** 读这一层。Android 和回收站直接拒绝，回收站里的孩子不出现。 */
    static List<Item> read(FilePolicy policy, Path dir) {
        reads++;
        Path normal = policy.lexical(dir.toString());
        rejectPrivate(policy, normal);
        BasicFileAttributes dirAttrs = attributes(normal);
        if (dirAttrs.isSymbolicLink() || !dirAttrs.isDirectory()) {
            throw new FileFailure("这不是目录");
        }
        List<Item> items = new ArrayList<Item>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(normal)) {
            for (Path child : stream) {
                if (items.size() >= MAX_ENTRIES) {
                    throw new FileFailure("目录太大");
                }
                Path leaf = child.getFileName();
                if (leaf == null) {
                    continue;
                }
                String name = leaf.toString();
                if (!nameAllowed(name)) {
                    continue;
                }
                Path resolved = normal.resolve(name);
                if (inTrash(policy.home, resolved)) {
                    continue;
                }
                try {
                    items.add(item(name, Files.readAttributes(resolved, BasicFileAttributes.class, NOFOLLOW)));
                } catch (IOException denied) {
                    items.add(unknown(name));
                }
            }
        } catch (AccessDeniedException error) {
            throw new FileFailure("系统不允许访问这个路径");
        } catch (IOException error) {
            throw new FileFailure("文件操作失败");
        }
        items.sort(Comparator.comparing(item -> item.name));
        return items;
    }

    static void rejectPrivate(FilePolicy policy, Path normal) {
        String rel = policy.home.relativize(normal).toString().replace('\\', '/');
        if ("Android".equals(rel) || rel.startsWith("Android/")) {
            throw new FileFailure("这条路径不开放");
        }
        if (inTrash(policy.home, normal)) {
            throw new FileFailure("回收站不从这里打开");
        }
    }

    static boolean inTrash(Path home, Path child) {
        Path root = home.resolve(FileOps.TRASH_DIR).normalize();
        Path normal = child.toAbsolutePath().normalize();
        return normal.equals(root) || normal.startsWith(root);
    }

    static byte[] encode(List<Item> all, int offset, int limit) {
        if (all == null || offset < 0 || limit < 1 || limit > PAGE || offset > all.size()) {
            throw new FileFailure("分页范围无效");
        }
        int end = offset + Math.min(limit, all.size() - offset);
        byte[][] names = new byte[end - offset][];
        int bytes = 16;
        for (int i = offset; i < end; i++) {
            byte[] name = all.get(i).name.getBytes(StandardCharsets.UTF_8);
            if (name.length < 1 || name.length > 1024) {
                throw new FileFailure("文件名太长");
            }
            names[i - offset] = name;
            bytes += 4 + name.length;
            if (all.get(i).mtime != null) {
                bytes += 8;
            }
            if (all.get(i).size != null && !"directory".equals(all.get(i).type)) {
                bytes += 8;
            }
        }
        ByteBuffer buf = ByteBuffer.allocate(bytes).order(ByteOrder.LITTLE_ENDIAN);
        buf.put(MAGIC);
        buf.putInt(all.size());
        buf.putInt(offset);
        buf.putInt(end - offset);
        for (int i = offset; i < end; i++) {
            Item item = all.get(i);
            buf.put(typeCode(item.type));
            boolean sized = item.size != null && !"directory".equals(item.type);
            int flags = (item.mtime != null ? 2 : 0) | (sized ? 1 : 0);
            buf.put((byte) flags);
            if (item.mtime != null) {
                buf.putLong(item.mtime);
            }
            if (sized) {
                buf.putLong(item.size);
            }
            buf.putShort((short) names[i - offset].length);
            buf.put(names[i - offset]);
        }
        if (buf.hasRemaining()) {
            throw new IllegalStateException("page");
        }
        return buf.array();
    }

    static Page decode(byte[] body) {
        if (body == null || body.length < 16) {
            throw new FileFailure("目录列表损坏");
        }
        ByteBuffer buf = ByteBuffer.wrap(body).order(ByteOrder.LITTLE_ENDIAN);
        byte[] magic = new byte[4];
        buf.get(magic);
        if (!Arrays.equals(magic, MAGIC)) {
            throw new FileFailure("目录列表损坏");
        }
        int total = buf.getInt();
        int offset = buf.getInt();
        int count = buf.getInt();
        if (total < 0 || offset < 0 || count < 0 || count > PAGE || offset > total || offset + count > total) {
            throw new FileFailure("目录列表损坏");
        }
        List<Item> items = new ArrayList<Item>();
        for (int i = 0; i < count; i++) {
            if (buf.remaining() < 2) {
                throw new FileFailure("目录列表损坏");
            }
            String type = typeName(buf.get());
            int flags = buf.get() & 0xff;
            if ((flags & ~3) != 0) {
                throw new FileFailure("目录列表损坏");
            }
            Long mtime = null;
            Long size = null;
            if ((flags & 2) != 0) {
                if (buf.remaining() < 8) {
                    throw new FileFailure("目录列表损坏");
                }
                mtime = buf.getLong();
            }
            if ((flags & 1) != 0) {
                if ("directory".equals(type) || buf.remaining() < 8) {
                    throw new FileFailure("目录列表损坏");
                }
                size = buf.getLong();
            }
            if (buf.remaining() < 2) {
                throw new FileFailure("目录列表损坏");
            }
            int length = buf.getShort() & 0xffff;
            if (length < 1 || length > 1024 || buf.remaining() < length) {
                throw new FileFailure("目录列表损坏");
            }
            byte[] nameBytes = new byte[length];
            buf.get(nameBytes);
            String name = new String(nameBytes, StandardCharsets.UTF_8);
            if (!nameAllowed(name) || name.getBytes(StandardCharsets.UTF_8).length != length) {
                throw new FileFailure("目录列表损坏");
            }
            items.add(new Item(name, type, size, mtime));
        }
        if (buf.hasRemaining()) {
            throw new FileFailure("目录列表损坏");
        }
        return new Page(total, offset, items);
    }

    private static BasicFileAttributes attributes(Path path) {
        try {
            return Files.readAttributes(path, BasicFileAttributes.class, NOFOLLOW);
        } catch (AccessDeniedException error) {
            throw new FileFailure("系统不允许访问这个路径");
        } catch (NoSuchFileException error) {
            throw new FileFailure("没有这个文件");
        } catch (IOException error) {
            throw new FileFailure("文件操作失败");
        }
    }

    private static byte typeCode(String type) {
        if ("directory".equals(type)) {
            return 1;
        }
        if ("file".equals(type)) {
            return 2;
        }
        if ("symlink".equals(type)) {
            return 3;
        }
        if ("other".equals(type)) {
            return 4;
        }
        throw new FileFailure("目录列表损坏");
    }

    private static String typeName(byte code) {
        switch (code) {
            case 1: return "directory";
            case 2: return "file";
            case 3: return "symlink";
            case 4: return "other";
            default: throw new FileFailure("目录列表损坏");
        }
    }

    static final class Item {
        final String name;
        final String type;
        final Long size;
        final Long mtime;

        Item(String name, String type, Long size, Long mtime) {
            this.name = name;
            this.type = type;
            this.size = size;
            this.mtime = mtime;
        }

        Json toJson() {
            Json json = Json.obj().put("name", name).put("type", type);
            if (mtime != null) {
                json.put("mtime", mtime);
            }
            if (size != null && !"directory".equals(type)) {
                json.put("size", size);
            }
            return json;
        }
    }

    static final class Page {
        final int total;
        final int offset;
        final List<Item> items;

        Page(int total, int offset, List<Item> items) {
            this.total = total;
            this.offset = offset;
            this.items = items;
        }
    }

    /** 助手进程里记住刚读过的一层，分页应答不再逐页 lstat。 */
    static final class Snapshot {
        private String path;
        private long stamp;
        private long at;
        private List<Item> items;

        synchronized byte[] page(FilePolicy policy, String raw, int offset, int limit) {
            if (raw == null || raw.isEmpty()) {
                throw new FileFailure("路径不在内部存储里");
            }
            Path normal = policy.lexical(raw);
            rejectPrivate(policy, normal);
            BasicFileAttributes attrs = attributes(normal);
            if (attrs.isSymbolicLink() || !attrs.isDirectory()) {
                throw new FileFailure("这不是目录");
            }
            long modified = attrs.lastModifiedTime().toMillis();
            long now = now();
            boolean hit = items != null && normal.toString().equals(path) && modified == stamp
                    && now >= at && now - at < SNAPSHOT_MS;
            List<Item> rows = hit ? items : read(policy, normal);
            if (!hit) {
                items = rows;
                path = normal.toString();
                stamp = modified;
                at = now;
            }
            return encode(rows, offset, limit);
        }
    }
}
