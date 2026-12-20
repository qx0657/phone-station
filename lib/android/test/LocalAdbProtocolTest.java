package dev.phonestation;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.math.BigInteger;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Base64;
import java.util.concurrent.atomic.AtomicReference;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;

final class LocalAdbProtocolTest {
    public static void main(String[] args) throws Exception {
        testEd25519ConstantsAndCurve();
        testSpake2Matrix();
        testHkdfRfc5869();
        testPairingCipher();
        testKeyMaterialAndCertificate();
        testLoopbackTlsPairing();
        testLoopbackAdbStlsShell();
        System.out.println("LocalAdbProtocolTest passed");
    }

    private static void testEd25519ConstantsAndCurve() {
        check("5ada7e4bf6ddd9adb6626d32131c6b5c51a1e347a3478f53cfcf441b88eed12e"
                .equals(hex(LocalAdbSpake2.encodePoint(LocalAdbSpake2.POINT_M))), "BoringSSL point M encoding");
        check("10e3df0ae37d8e7a99b5fe74b44672103dbddcbd06af680d71329a11693bc778"
                .equals(hex(LocalAdbSpake2.encodePoint(LocalAdbSpake2.POINT_N))), "BoringSSL point N encoding");
        byte[] baseEnc = LocalAdbSpake2.encodePoint(LocalAdbSpake2.BASE);
        check("5866666666666666666666666666666666666666666666666666666666666666"
                .equals(hex(baseEnc)), "RFC 8032 Ed25519 base point encoding");
        LocalAdbSpake2.Point orderCheck = LocalAdbSpake2.scalarMult(LocalAdbSpake2.BASE, LocalAdbSpake2.L);
        check(Arrays.equals(
                LocalAdbSpake2.encodePoint(LocalAdbSpake2.IDENTITY),
                LocalAdbSpake2.encodePoint(orderCheck)), "L * B == identity");
        // Reject non-canonical -0 (y=1, xSign=1).
        byte[] badZero = new byte[32];
        badZero[0] = 1;
        badZero[31] = (byte) 0x80;
        check(LocalAdbSpake2.decodePoint(badZero) == null, "reject non-canonical -0");
    }

    private static void testSpake2Matrix() {
        byte[] pw = "123456-test-password".getBytes(StandardCharsets.UTF_8);
        byte[] wrongPw = "654321-test-password".getBytes(StandardCharsets.UTF_8);
        byte[] aliceName = LocalAdbSpake2.ADB_CLIENT_NAME;
        byte[] bobName = LocalAdbSpake2.ADB_SERVER_NAME;
        check(aliceName.length == 16 && aliceName[15] == 0, "ADB client name includes NUL");
        check(bobName.length == 16 && bobName[15] == 0, "ADB server name includes NUL");

        for (int i = 0; i < 4; i++) {
            LocalAdbSpake2 alice = new LocalAdbSpake2(LocalAdbSpake2.Role.ALICE, aliceName, bobName);
            LocalAdbSpake2 bob = new LocalAdbSpake2(LocalAdbSpake2.Role.BOB, bobName, aliceName);
            byte[] aMsg = alice.generateMsg(pw);
            byte[] bMsg = bob.generateMsg(pw);
            byte[] aKey = alice.processMsg(bMsg);
            byte[] bKey = bob.processMsg(aMsg);
            check(aKey != null && bKey != null && aKey.length == 64 && Arrays.equals(aKey, bKey),
                    "Alice and Bob derive identical SPAKE2 key");
        }

        // BoringSSL OldAlice / OldBob cofactor interoperability checks.
        LocalAdbSpake2 oldAlice = new LocalAdbSpake2(LocalAdbSpake2.Role.ALICE, aliceName, bobName, true);
        LocalAdbSpake2 newBob = new LocalAdbSpake2(LocalAdbSpake2.Role.BOB, bobName, aliceName, false);
        byte[] oa = oldAlice.generateMsg(pw);
        byte[] nb = newBob.generateMsg(pw);
        check(Arrays.equals(oldAlice.processMsg(nb), newBob.processMsg(oa)), "OldAlice interoperates with new Bob");

        LocalAdbSpake2 newAlice = new LocalAdbSpake2(LocalAdbSpake2.Role.ALICE, aliceName, bobName, false);
        LocalAdbSpake2 oldBob = new LocalAdbSpake2(LocalAdbSpake2.Role.BOB, bobName, aliceName, true);
        byte[] na = newAlice.generateMsg(pw);
        byte[] ob = oldBob.generateMsg(pw);
        check(Arrays.equals(newAlice.processMsg(ob), oldBob.processMsg(na)), "new Alice interoperates with OldBob");

        // Wrong password yields different keys.
        LocalAdbSpake2 a1 = new LocalAdbSpake2(LocalAdbSpake2.Role.ALICE, aliceName, bobName);
        LocalAdbSpake2 b1 = new LocalAdbSpake2(LocalAdbSpake2.Role.BOB, bobName, aliceName);
        byte[] m1 = a1.generateMsg(pw);
        byte[] m2 = b1.generateMsg(wrongPw);
        check(!Arrays.equals(a1.processMsg(m2), b1.processMsg(m1)), "wrong password diverges");

        // Wrong peer name yields different keys.
        LocalAdbSpake2 a2 = new LocalAdbSpake2(LocalAdbSpake2.Role.ALICE, aliceName, "charlie\0".getBytes(StandardCharsets.US_ASCII));
        LocalAdbSpake2 b2 = new LocalAdbSpake2(LocalAdbSpake2.Role.BOB, bobName, aliceName);
        byte[] n1 = a2.generateMsg(pw);
        byte[] n2 = b2.generateMsg(pw);
        check(!Arrays.equals(a2.processMsg(n2), b2.processMsg(n1)), "wrong names diverge");
    }

    private static void testHkdfRfc5869() {
        // RFC 5869 Appendix A.1 Test Case 1 (SHA-256)
        byte[] ikm = fromHex("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b");
        byte[] salt = fromHex("000102030405060708090a0b0c");
        byte[] info = fromHex("f0f1f2f3f4f5f6f7f8f9");
        byte[] okm = LocalAdbSpake2.hkdfSha256(ikm, salt, info, 42);
        check("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"
                .equals(hex(okm)), "RFC 5869 HKDF-SHA256 vector");
    }

    private static void testPairingCipher() {
        byte[] pw = "987654-secret".getBytes(StandardCharsets.UTF_8);
        LocalAdbSpake2.PairingCipher client = new LocalAdbSpake2.PairingCipher(LocalAdbSpake2.Role.ALICE, pw);
        LocalAdbSpake2.PairingCipher server = new LocalAdbSpake2.PairingCipher(LocalAdbSpake2.Role.BOB, pw);
        check(client.initCipher(server.ourMessage()), "client initCipher");
        check(server.initCipher(client.ourMessage()), "server initCipher");

        byte[] p1 = "hello-adb-peer-info".getBytes(StandardCharsets.UTF_8);
        byte[] c1 = client.encrypt(p1);
        check(Arrays.equals(p1, server.decrypt(c1)), "first GCM frame decrypts");
        byte[] p2 = "second-frame-seq-1".getBytes(StandardCharsets.UTF_8);
        byte[] c2 = client.encrypt(p2);
        check(Arrays.equals(p2, server.decrypt(c2)), "second GCM frame increments nonce sequence");

        // Tampered ciphertext rejected.
        c2[0] ^= 0x01;
        check(server.decrypt(c2) == null, "tampered GCM ciphertext returns null");
    }

    private static void testKeyMaterialAndCertificate() throws Exception {
        LocalAdbKeyMaterial generated = LocalAdbKeyMaterial.generate();
        generated.certificate.verify(generated.publicKey);
        generated.certificate.checkValidity();

        LocalAdbKeyMaterial reloaded = LocalAdbKeyMaterial.fromPkcs8(generated.encodedPkcs8());
        check(generated.publicKey.getModulus().equals(reloaded.publicKey.getModulus()), "PKCS#8 reload preserves modulus");
        check(Arrays.equals(generated.adbPublicKey, reloaded.adbPublicKey), "PKCS#8 reload preserves adbPublicKey");

        String pubText = new String(generated.adbPublicKey, StandardCharsets.UTF_8);
        check(pubText.endsWith(" phonestation@android\0"), "adbPublicKey ends with key name and NUL");
        String b64 = pubText.substring(0, pubText.indexOf(' '));
        byte[] struct = Base64.getDecoder().decode(b64);
        check(struct.length == LocalAdbKeyMaterial.RSA_PUBLIC_KEY_SIZE, "RSAPublicKey struct is 524 bytes");
        ByteBuffer buf = ByteBuffer.wrap(struct).order(ByteOrder.LITTLE_ENDIAN);
        check(buf.getInt() == 64, "modulus_size_words == 64");
        int n0inv = buf.getInt();
        int n0 = buf.getInt();
        long product = ((n0inv & 0xffffffffL) * (n0 & 0xffffffffL)) & 0xffffffffL;
        check(product == 0xffffffffL, "n0inv * N[0] == -1 mod 2^32");
        buf.position(520);
        check(buf.getInt() == 65537, "exponent == 65537");
    }

    private static void testLoopbackTlsPairing() throws Exception {
        LocalAdbKeyMaterial clientKey = LocalAdbKeyMaterial.generate();
        LocalAdbKeyMaterial serverKey = LocalAdbKeyMaterial.generate("adbd@device");
        byte[] fakeExported = new byte[64];
        for (int i = 0; i < 64; i++) { fakeExported[i] = (byte) (i * 3 + 7); }
        LocalAdbWire.KeyingMaterialExporter exporter = (sock, label, ctx, len) -> {
            check(LocalAdbWire.EXPORTED_KEY_LABEL.equals(label) && ctx == null && len == 64, "exporter args");
            return fakeExported.clone();
        };

        // 1. Valid pairing code roundtrip over real TLS 1.3 loopback socket.
        runPairingScenario(clientKey, serverKey, fakeExported, exporter, "482913", "482913", true);
        // 2. Wrong pairing code rejected with PairingRejectedException.
        runPairingScenario(clientKey, serverKey, fakeExported, exporter, "482913", "000000", false);
    }

    private static void runPairingScenario(LocalAdbKeyMaterial clientKey, LocalAdbKeyMaterial serverKey,
                                           byte[] exported, LocalAdbWire.KeyingMaterialExporter exporter,
                                           String serverCode, String clientCode, boolean expectSuccess) throws Exception {
        AtomicReference<byte[]> receivedByServer = new AtomicReference<>();
        try (SSLServerSocket server = (SSLServerSocket) serverKey.sslContext().getServerSocketFactory()
                .createServerSocket(0, 1, InetAddress.getByName(LocalAdbWire.LOOPBACK))) {
            server.setWantClientAuth(true);
            int port = server.getLocalPort();
            Thread peer = new Thread(() -> {
                try (SSLSocket conn = (SSLSocket) server.accept()) {
                    conn.startHandshake();
                    DataInputStream in = new DataInputStream(conn.getInputStream());
                    DataOutputStream out = new DataOutputStream(conn.getOutputStream());
                    byte[] codeBytes = serverCode.getBytes(StandardCharsets.UTF_8);
                    byte[] pw = new byte[codeBytes.length + exported.length];
                    System.arraycopy(codeBytes, 0, pw, 0, codeBytes.length);
                    System.arraycopy(exported, 0, pw, codeBytes.length, exported.length);
                    LocalAdbSpake2.PairingCipher cipher = new LocalAdbSpake2.PairingCipher(LocalAdbSpake2.Role.BOB, pw);

                    byte[] clientMsg = LocalAdbWire.readPairingPacket(in, LocalAdbWire.PAIRING_TYPE_SPAKE2_MSG);
                    LocalAdbWire.writePairingPacket(out, LocalAdbWire.PAIRING_TYPE_SPAKE2_MSG, cipher.ourMessage());
                    if (!cipher.initCipher(clientMsg)) { return; }

                    byte[] encClientPeer = LocalAdbWire.readPairingPacket(in, LocalAdbWire.PAIRING_TYPE_PEER_INFO);
                    byte[] decClientPeer = cipher.decrypt(encClientPeer);
                    receivedByServer.set(decClientPeer);
                    byte[] serverPeer = LocalAdbWire.encodePeerInfo(LocalAdbWire.PEER_INFO_ADB_RSA_PUB_KEY, serverKey.adbPublicKey);
                    LocalAdbWire.writePairingPacket(out, LocalAdbWire.PAIRING_TYPE_PEER_INFO, cipher.encrypt(serverPeer));
                } catch (Exception ignored) {}
            }, "test-pair-server");
            peer.start();

            if (expectSuccess) {
                byte[] theirPeer = LocalAdbWire.pairLoopback(port, clientCode, clientKey, exporter, 5_000);
                peer.join(3_000);
                check(theirPeer.length == LocalAdbWire.PEER_INFO_SIZE && theirPeer[0] == 0, "received server PeerInfo");
                byte[] gotOnServer = receivedByServer.get();
                check(gotOnServer != null && gotOnServer.length == LocalAdbWire.PEER_INFO_SIZE, "server decrypted PeerInfo");
                byte[] prefix = Arrays.copyOfRange(gotOnServer, 1, 1 + clientKey.adbPublicKey.length);
                check(Arrays.equals(prefix, clientKey.adbPublicKey), "server received exact client adbPublicKey");
            } else {
                boolean rejected = false;
                try {
                    LocalAdbWire.pairLoopback(port, clientCode, clientKey, exporter, 5_000);
                } catch (LocalAdbWire.PairingRejectedException expected) {
                    rejected = true;
                }
                peer.join(3_000);
                check(rejected, "wrong pairing code throws PairingRejectedException");
                check(receivedByServer.get() == null, "server fails to decrypt with wrong code");
            }
        }
    }

    private static void testLoopbackAdbStlsShell() throws Exception {
        LocalAdbKeyMaterial clientKey = LocalAdbKeyMaterial.generate();
        LocalAdbKeyMaterial serverKey = LocalAdbKeyMaterial.generate("adbd@device");
        AtomicReference<String> seenCommand = new AtomicReference<>();

        try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getByName(LocalAdbWire.LOOPBACK))) {
            int port = server.getLocalPort();
            Thread peer = new Thread(() -> {
                try (Socket raw = server.accept()) {
                    DataInputStream in = new DataInputStream(raw.getInputStream());
                    DataOutputStream out = new DataOutputStream(raw.getOutputStream());
                    LocalAdbWire.Message cnxn = LocalAdbWire.Message.readFrom(in);
                    check(cnxn.command == LocalAdbWire.A_CNXN, "initial CNXN");
                    out.write(new LocalAdbWire.Message(LocalAdbWire.A_STLS, LocalAdbWire.A_STLS_VERSION, 0, null).encode());
                    out.flush();
                    LocalAdbWire.Message stlsReply = LocalAdbWire.Message.readFrom(in);
                    check(stlsReply.command == LocalAdbWire.A_STLS, "client STLS ack");

                    SSLSocket tls = (SSLSocket) serverKey.sslContext().getSocketFactory()
                            .createSocket(raw, LocalAdbWire.LOOPBACK, raw.getPort(), true);
                    tls.setUseClientMode(false);
                    tls.setNeedClientAuth(true);
                    tls.startHandshake();
                    DataInputStream tin = new DataInputStream(tls.getInputStream());
                    DataOutputStream tout = new DataOutputStream(tls.getOutputStream());

                    tout.write(LocalAdbWire.Message.withCString(LocalAdbWire.A_CNXN, LocalAdbWire.A_VERSION, LocalAdbWire.A_MAXDATA, "device::").encode());
                    tout.flush();

                    LocalAdbWire.Message open = LocalAdbWire.Message.readFrom(tin);
                    check(open.command == LocalAdbWire.A_OPEN, "shell OPEN");
                    String dest = new String(open.data, 0, open.data.length - 1, StandardCharsets.UTF_8);
                    seenCommand.set(dest);
                    int remoteId = 42;
                    int localId = open.arg0;
                    tout.write(new LocalAdbWire.Message(LocalAdbWire.A_OKAY, remoteId, localId, null).encode());
                    tout.write(new LocalAdbWire.Message(LocalAdbWire.A_WRTE, remoteId, localId, "helper-started\n".getBytes(StandardCharsets.UTF_8)).encode());
                    tout.flush();
                    LocalAdbWire.Message okay = LocalAdbWire.Message.readFrom(tin);
                    check(okay.command == LocalAdbWire.A_OKAY, "client WRTE ack");
                    tout.write(new LocalAdbWire.Message(LocalAdbWire.A_CLSE, remoteId, localId, null).encode());
                    tout.flush();
                    LocalAdbWire.Message clse = LocalAdbWire.Message.readFrom(tin);
                    check(clse.command == LocalAdbWire.A_CLSE, "client CLSE ack");
                } catch (Exception error) {
                    error.printStackTrace();
                }
            }, "test-adb-server");
            peer.start();

            try (LocalAdbWire.Client client = LocalAdbWire.Client.connectLoopback(port, clientKey, 5_000)) {
                String out = client.shell("echo ok", 4096);
                check("helper-started\n".equals(out), "shell output matches: " + out);
            }
            peer.join(3_000);
            check("shell:echo ok".equals(seenCommand.get()), "server received exact shell command");
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) {
            sb.append(String.format("%02x", b & 0xff));
        }
        return sb.toString();
    }

    private static byte[] fromHex(String hex) {
        byte[] out = new byte[hex.length() / 2];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(hex.substring(i * 2, i * 2 + 2), 16);
        }
        return out;
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
