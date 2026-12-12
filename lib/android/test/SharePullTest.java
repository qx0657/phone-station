package dev.phonestation;

import dev.phonestation.link.LocalLink;

import java.io.IOException;
import java.lang.reflect.Proxy;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/** 原图经现有分享流送出。手机不为这条路径监听。 */
final class SharePullTest {
    public static void main(String[] args) throws Exception {
        String named = SharePeer.candidate();
        if (named.isEmpty() || named.indexOf(':') <= 0 || named.startsWith("127.")) {
            throw new AssertionError("candidate " + named);
        }
        Socket held = SharePeer.bindPrivate();
        String heldAddress = SharePeer.endpoint(held);
        try (ServerSocket observed = new ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))) {
            Thread accept = new Thread(() -> {
                try (Socket inbound = observed.accept()) {
                    inbound.close();
                } catch (IOException ignored) {
                    // The attempt below reports a missed connect.
                }
            });
            accept.start();
            SharePeer.attempt("127.0.0.1:" + observed.getLocalPort());
            accept.join(2000);
            if (accept.isAlive()) {
                throw new AssertionError("dial skipped");
            }
        }
        try {
            SharePeer.attempt("");
            throw new AssertionError("empty dial");
        } catch (IOException expected) {
            if (!"peer".equals(expected.getMessage())) {
                throw new AssertionError("empty connected");
            }
        }

        Path home = Files.createTempDirectory("share-pull");
        Path photo = home.resolve("DCIM").resolve("wide.jpg");
        Files.createDirectories(photo.getParent());
        byte[] body = new byte[200 * 1024];
        body[0] = (byte) 0xff;
        body[body.length - 1] = 0x10;
        Files.write(photo, body);
        Path secret = home.resolve("Android").resolve("data").resolve("secret");
        Files.createDirectories(secret.getParent());
        Files.write(secret, new byte[] {1});
        FileOps files = new FileOps(home);
        LocalLink.Device phone = LocalLink.Device.generate();
        LocalLink.Device mac = LocalLink.Device.generate();
        dev.phonestation.link.LinkReceipts receipts =
                new dev.phonestation.link.LinkReceipts(home.resolve("receipts"));
        StationHost host = (StationHost) Proxy.newProxyInstance(StationHost.class.getClassLoader(), new Class<?>[] {StationHost.class},
                (proxy, method, values) -> {
                    if ("noteAuthenticated".equals(method.getName()) || "authorize".equals(method.getName())) {
                        return null;
                    }
                    if (method.getReturnType() == void.class) {
                        return null;
                    }
                    throw new UnsupportedOperationException(method.getName());
                });
        AtomicInteger dials = new AtomicInteger();
        AtomicReference<String> dialed = new AtomicReference<>();
        SharePeer.install(address -> {
            dials.incrementAndGet();
            dialed.set(address);
            throw new IOException("Connection refused");
        });
        LinkPort port = new LinkPort(phone, () -> List.of(new LocalLink.Device(mac.id, mac.spki, null)), receipts, files, host, "test");
        McpHttp http = McpHttp.open(0, "token", files, host, "test", 5000, port);
        try (LocalLink.Session session = LocalLink.dial(mac, phone, "127.0.0.1", http.port())) {
            LocalLink.Result peer = session.call("0123456789abcdef0123456789abcdef", "file.peer",
                    ("{\"path\":\"/storage/emulated/0/DCIM/wide.jpg\",\"address\":\"" + heldAddress + "\"}").getBytes(StandardCharsets.UTF_8));
            String peerText = peer.body == null ? "" : new String(peer.body, StandardCharsets.UTF_8);
            String replied = addressOf(peerText);
            if (!"complete".equals(peer.state) || replied.isEmpty() || replied.equals(heldAddress) || !heldAddress.equals(dialed.get()) || dials.get() != 1) {
                throw new AssertionError("peer " + peer.state + " " + peerText + " dialed " + dialed.get());
            }
            String secretPath = secret.toString().replace("\\", "\\\\").replace("\"", "\\\"");
            LocalLink.Result denied = session.call("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "file.pull",
                    ("{\"path\":\"" + secretPath + "\"}").getBytes(StandardCharsets.UTF_8));
            if (!"failed".equals(denied.state)) {
                throw new AssertionError("android " + denied.state);
            }
            AtomicReference<String> name = new AtomicReference<>();
            AtomicReference<byte[]> saved = new AtomicReference<>();
            session.setShareWriter((written, data) -> {
                name.set(written);
                saved.set(Arrays.copyOf(data, data.length));
            });
            String path = photo.toString().replace("\\", "\\\\").replace("\"", "\\\"");
            LocalLink.Result pulled = session.call("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "file.pull",
                    ("{\"path\":\"" + path + "\"}").getBytes(StandardCharsets.UTF_8));
            if (!"complete".equals(pulled.state) || !"pull.bin".equals(name.get()) || !Arrays.equals(saved.get(), body)) {
                throw new AssertionError("pull " + pulled.state + " " + name.get() + " " + (saved.get() == null ? -1 : saved.get().length));
            }
            if (Thread.holdsLock(FileOps.TRANSACTIONS)) {
                throw new AssertionError("file lock");
            }
        } finally {
            http.close();
            held.close();
            SharePeer.install(null);
        }
        System.out.println("SharePullTest ok");
    }

    private static String addressOf(String json) {
        String key = "\"address\":\"";
        int at = json.indexOf(key);
        if (at < 0) {
            return "";
        }
        int start = at + key.length();
        int end = json.indexOf('"', start);
        if (end < 0) {
            return "";
        }
        return json.substring(start, end);
    }
}
