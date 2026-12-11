package dev.phonestation.adbkeep;

import dev.phonestation.adbkeep.link.DirectAddress;
import dev.phonestation.adbkeep.link.LinkReceipts;
import dev.phonestation.adbkeep.link.LocalLink;

import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;

/** 局域网地址来自发现，拨号走已有设备密钥。不连接正在运行的手机。 */
final class DirectAddressTest {
    public static void main(String[] args) throws Exception {
        address();
        backoff();
        dial();
        System.out.println("direct address ok");
    }

    private static void address() throws Exception {
        String id = "0123456789abcdef0123456789abcdef";
        DirectAddress found = DirectAddress.discovered("192.168.1.20", 54321, id);
        if (found.port != 54321 || !"192.168.1.20".equals(found.host) || found.text().contains("\n8765\n")) {
            throw new AssertionError("port");
        }
        if (!DirectAddress.SERVICE.contains("_phonestation._tcp")) {
            throw new AssertionError("service");
        }
        expect(() -> DirectAddress.discovered("mac.local", 54321, id));
        expect(() -> DirectAddress.discovered("192.168.1.20", 0, id));
        Path file = Files.createTempDirectory("direct-address").resolve("link-direct");
        try {
            DirectAddress.save(file, found);
            DirectAddress loaded = DirectAddress.load(file);
            if (loaded == null || loaded.port != 54321 || !id.equals(loaded.deviceId)) {
                throw new AssertionError("saved");
            }
            if (!DirectAddress.shouldDial(loaded, List.of(id)) || DirectAddress.shouldDial(loaded, List.of("ffffffffffffffffffffffffffffffff"))) {
                throw new AssertionError("grant");
            }
        } finally {
            Files.deleteIfExists(file);
            Files.deleteIfExists(file.getParent());
        }
    }

    private static void backoff() {
        if (DirectAddress.delayMillis(0) != 0 || DirectAddress.delayMillis(1) != 5000
                || DirectAddress.delayMillis(2) != 15000 || DirectAddress.delayMillis(3) != 30000
                || DirectAddress.delayMillis(4) != 60000) {
            throw new AssertionError("delay");
        }
    }

    private static void dial() throws Exception {
        LocalLink.Device phone = LocalLink.Device.generate();
        LocalLink.Device mac = LocalLink.Device.generate();
        Path root = Files.createTempDirectory("direct-dial");
        try (LinkReceipts receipts = new LinkReceipts(root, clock());
                ServerSocket server = new ServerSocket()) {
            server.bind(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0));
            AtomicReference<LocalLink.Result> result = new AtomicReference<>();
            AtomicReference<Exception> failure = new AtomicReference<>();
            byte[] params = "same".getBytes(StandardCharsets.UTF_8);
            Thread side = new Thread(() -> {
                try {
                    LocalLink.Session session = LocalLink.acceptDirect(server.accept(), mac, List.of(phone));
                    try {
                        result.set(session.call("0123456789abcdef0123456789abcdef", "clipboard.set", params));
                    } finally {
                        session.close();
                    }
                } catch (Exception error) {
                    failure.set(error);
                }
            });
            side.start();
            LocalLink.Session dialed = LocalLink.dialDirect(phone, List.of(mac), "127.0.0.1", server.getLocalPort(),
                    receipts, (method, body) -> "saved".getBytes(StandardCharsets.UTF_8));
            try {
                side.join(5000);
            } finally {
                dialed.close();
            }
            if (failure.get() != null || result.get() == null || !"complete".equals(result.get().state)
                    || !"saved".equals(new String(result.get().body, StandardCharsets.UTF_8))) {
                throw new AssertionError(failure.get() == null ? "call" : failure.get().getMessage());
            }
            if (server.getLocalPort() == 8765) {
                throw new AssertionError("fixed port");
            }
        } finally {
            delete(root);
        }
    }

    private static LinkReceipts.Clock clock() {
        return new LinkReceipts.Clock() {
            public String bootId() { return "boot"; }
            public long elapsedMillis() { return 1; }
        };
    }

    private static void expect(Runnable action) {
        try {
            action.run();
        } catch (IllegalArgumentException error) {
            return;
        }
        throw new AssertionError("accepted");
    }

    private static void delete(Path root) throws Exception {
        try (var stream = Files.walk(root)) {
            stream.sorted((left, right) -> right.compareTo(left)).forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (Exception ignored) {
                    // 测试目录清不掉不影响断言。
                }
            });
        }
    }
}
