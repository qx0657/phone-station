package dev.phonestation.adbkeep.link;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.ArrayList;
import java.util.List;

/** 手机记住的 Mac 局域网地址。端口来自发现，不写死。 */
public final class DirectAddress {
    public static final String SERVICE = "_phonestation._tcp.";

    public final String host;
    public final int port;
    public final String deviceId;

    private DirectAddress(String host, int port, String deviceId) {
        this.host = host;
        this.port = port;
        this.deviceId = deviceId;
    }

    public static DirectAddress discovered(String host, int port, String deviceId) {
        if (!numericHost(host) || port < 1 || port > 65535 || !deviceIdOk(deviceId)) {
            throw new IllegalArgumentException("address");
        }
        return new DirectAddress(host, port, deviceId.toLowerCase());
    }

    public static boolean shouldDial(DirectAddress address, List<String> grantedIds) {
        if (address == null || grantedIds == null) {
            return false;
        }
        for (String id : grantedIds) {
            if (address.deviceId.equals(id)) {
                return true;
            }
        }
        return false;
    }

    public static List<String> ids(List<LocalLink.Device> devices) {
        List<String> ids = new ArrayList<>();
        if (devices == null) {
            return ids;
        }
        for (LocalLink.Device device : devices) {
            if (device == null) {
                continue;
            }
            String id = deviceId(device.id);
            if (!id.isEmpty()) {
                ids.add(id);
            }
        }
        return ids;
    }

    public static String deviceId(byte[] id) {
        if (id == null || id.length != 16) {
            return "";
        }
        StringBuilder out = new StringBuilder(32);
        for (byte value : id) {
            out.append(Character.forDigit((value >> 4) & 0xf, 16));
            out.append(Character.forDigit(value & 0xf, 16));
        }
        return out.toString();
    }

    /** 和 Mac 侧 DirectDelay 相同：失败 1 次等 5 秒，然后 15、30，之后 60。 */
    public static long delayMillis(int failures) {
        if (failures <= 0) {
            return 0;
        }
        if (failures == 1) {
            return 5_000;
        }
        if (failures == 2) {
            return 15_000;
        }
        if (failures == 3) {
            return 30_000;
        }
        return 60_000;
    }

    public String text() {
        return "v1\n" + host + "\n" + port + "\n" + deviceId + "\n";
    }

    public static DirectAddress parse(String text) {
        if (text == null) {
            throw new IllegalArgumentException("address");
        }
        String[] lines = text.split("\n", -1);
        if (lines.length < 4 || !"v1".equals(lines[0])) {
            throw new IllegalArgumentException("address");
        }
        int port;
        try {
            port = Integer.parseInt(lines[2]);
        } catch (NumberFormatException error) {
            throw new IllegalArgumentException("address");
        }
        return discovered(lines[1], port, lines[3]);
    }

    public static void save(Path file, DirectAddress address) throws IOException {
        if (file == null || address == null) {
            throw new IllegalArgumentException("address");
        }
        Path parent = file.getParent();
        if (parent != null) {
            Files.createDirectories(parent);
        }
        Path temp = file.resolveSibling(file.getFileName().toString() + ".tmp");
        Files.write(temp, address.text().getBytes(StandardCharsets.US_ASCII), StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING);
        try {
            Files.setPosixFilePermissions(temp, PosixFilePermissions.fromString("rw-------"));
        } catch (UnsupportedOperationException ignored) {
            // 非 POSIX 的测试目录仍保留地址内容。
        }
        Files.move(temp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    }

    public static DirectAddress load(Path file) {
        try {
            return parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
        } catch (IOException | IllegalArgumentException | UnsupportedOperationException error) {
            return null;
        }
    }

    private static boolean deviceIdOk(String id) {
        if (id == null || id.length() != 32) {
            return false;
        }
        for (int i = 0; i < id.length(); i++) {
            char c = id.charAt(i);
            if ((c < '0' || c > '9') && (c < 'a' || c > 'f') && (c < 'A' || c > 'F')) {
                return false;
            }
        }
        return true;
    }

    private static boolean numericHost(String host) {
        if (host == null || host.isEmpty()) {
            return false;
        }
        boolean mark = false;
        for (int i = 0; i < host.length(); i++) {
            char c = host.charAt(i);
            if (c == '.' || c == ':') {
                mark = true;
                continue;
            }
            if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
                continue;
            }
            return false;
        }
        return mark;
    }
}
