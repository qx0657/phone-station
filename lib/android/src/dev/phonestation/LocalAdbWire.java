package dev.phonestation;

import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLSocket;

/**
 * Pure-Java ADB TLS client and Android 11+ wireless debugging pairing client.
 * Loopback-only in production; tests inject a KeyingMaterialExporter for JVM loopback verification.
 */
final class LocalAdbWire {
    static final String LOOPBACK = "127.0.0.1";

    static final int A_CNXN = 0x4e584e43;
    static final int A_AUTH = 0x48545541;
    static final int A_OPEN = 0x4e45504f;
    static final int A_OKAY = 0x59414b4f;
    static final int A_CLSE = 0x45534c43;
    static final int A_WRTE = 0x45545257;
    static final int A_STLS = 0x534c5453;

    static final int A_VERSION = 0x01000000;
    static final int A_MAXDATA = 4096;
    static final int A_STLS_VERSION = 0x01000000;

    static final int ADB_AUTH_TOKEN = 1;
    static final int ADB_AUTH_SIGNATURE = 2;
    static final int ADB_AUTH_RSAPUBLICKEY = 3;

    static final int HEADER_LENGTH = 24;
    static final int MAX_ADB_PAYLOAD = 1024 * 1024;

    static final byte PAIRING_VERSION = 1;
    static final byte PAIRING_TYPE_SPAKE2_MSG = 0;
    static final byte PAIRING_TYPE_PEER_INFO = 1;
    static final int PAIRING_HEADER_SIZE = 6;
    static final int PEER_INFO_SIZE = 8192;
    static final int MAX_PAIRING_PAYLOAD = PEER_INFO_SIZE * 2;
    static final byte PEER_INFO_ADB_RSA_PUB_KEY = 0;
    static final String EXPORTED_KEY_LABEL = "adb-label\0";
    static final int EXPORTED_KEY_SIZE = 64;

    @FunctionalInterface
    interface KeyingMaterialExporter {
        byte[] export(SSLSocket socket, String label, byte[] context, int length) throws SSLException;
    }

    static final class PairingRejectedException extends IOException {
        PairingRejectedException(String message) { super(message); }
    }

    static final class Message {
        final int command;
        final int arg0;
        final int arg1;
        final int dataLength;
        final int dataChecksum;
        final int magic;
        final byte[] data;

        Message(int command, int arg0, int arg1, byte[] data) {
            this.command = command;
            this.arg0 = arg0;
            this.arg1 = arg1;
            this.data = data == null ? new byte[0] : data;
            this.dataLength = this.data.length;
            this.dataChecksum = checksum(this.data);
            this.magic = command ^ 0xffffffff;
        }

        Message(int command, int arg0, int arg1, int dataLength, int dataChecksum, int magic, byte[] data) {
            this.command = command;
            this.arg0 = arg0;
            this.arg1 = arg1;
            this.dataLength = dataLength;
            this.dataChecksum = dataChecksum;
            this.magic = magic;
            this.data = data == null ? new byte[0] : data;
        }

        static Message withCString(int command, int arg0, int arg1, String text) {
            byte[] utf8 = text.getBytes(StandardCharsets.UTF_8);
            byte[] terminated = Arrays.copyOf(utf8, utf8.length + 1);
            terminated[utf8.length] = 0;
            return new Message(command, arg0, arg1, terminated);
        }

        boolean valid() {
            if (command != (magic ^ 0xffffffff)) {
                return false;
            }
            if (dataLength < 0 || dataLength != data.length) {
                return false;
            }
            // Note: Android adbd over TLS may omit payload checksum (0) or include byte-sum.
            return dataLength == 0 || dataChecksum == 0 || dataChecksum == checksum(data);
        }

        byte[] encode() {
            ByteBuffer buffer = ByteBuffer.allocate(HEADER_LENGTH + data.length).order(ByteOrder.LITTLE_ENDIAN);
            buffer.putInt(command);
            buffer.putInt(arg0);
            buffer.putInt(arg1);
            buffer.putInt(dataLength);
            buffer.putInt(dataChecksum);
            buffer.putInt(magic);
            if (data.length > 0) {
                buffer.put(data);
            }
            return buffer.array();
        }

        static Message readFrom(DataInputStream in) throws IOException {
            byte[] header = new byte[HEADER_LENGTH];
            in.readFully(header);
            ByteBuffer buf = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN);
            int command = buf.getInt();
            int arg0 = buf.getInt();
            int arg1 = buf.getInt();
            int length = buf.getInt();
            int sum = buf.getInt();
            int magic = buf.getInt();
            if (command != (magic ^ 0xffffffff) || length < 0 || length > MAX_ADB_PAYLOAD) {
                throw new IOException("Invalid ADB message header");
            }
            byte[] body = new byte[length];
            if (length > 0) {
                in.readFully(body);
            }
            Message msg = new Message(command, arg0, arg1, length, sum, magic, body);
            if (!msg.valid()) {
                throw new IOException("ADB message checksum mismatch");
            }
            return msg;
        }

        static int checksum(byte[] bytes) {
            if (bytes == null) { return 0; }
            int sum = 0;
            for (byte b : bytes) {
                sum += (b & 0xff);
            }
            return sum;
        }
    }

    static byte[] encodePeerInfo(byte type, byte[] payload) {
        byte[] out = new byte[PEER_INFO_SIZE];
        out[0] = type;
        int copy = Math.min(payload.length, PEER_INFO_SIZE - 1);
        System.arraycopy(payload, 0, out, 1, copy);
        return out;
    }

    static void writePairingPacket(DataOutputStream out, byte type, byte[] payload) throws IOException {
        ByteBuffer header = ByteBuffer.allocate(PAIRING_HEADER_SIZE).order(ByteOrder.BIG_ENDIAN);
        header.put(PAIRING_VERSION);
        header.put(type);
        header.putInt(payload.length);
        out.write(header.array());
        out.write(payload);
        out.flush();
    }

    static byte[] readPairingPacket(DataInputStream in, byte expectedType) throws IOException {
        byte[] raw = new byte[PAIRING_HEADER_SIZE];
        in.readFully(raw);
        ByteBuffer header = ByteBuffer.wrap(raw).order(ByteOrder.BIG_ENDIAN);
        byte version = header.get();
        byte type = header.get();
        int payloadLen = header.getInt();
        if (version != PAIRING_VERSION || type != expectedType
                || payloadLen <= 0 || payloadLen > MAX_PAIRING_PAYLOAD) {
            throw new IOException("Invalid pairing packet header");
        }
        byte[] payload = new byte[payloadLen];
        in.readFully(payload);
        return payload;
    }

    /** Executes Android 11+ wireless debugging pairing on loopback 127.0.0.1. */
    static byte[] pairLoopback(int port, String pairingCode, LocalAdbKeyMaterial key,
                               KeyingMaterialExporter exporter, int timeoutMs) throws IOException {
        if (port <= 0 || port > 65535) {
            throw new IllegalArgumentException("无效配对端口");
        }
        if (pairingCode == null || !pairingCode.matches("[0-9]{6}")) {
            throw new IllegalArgumentException("配对码应为 6 位数字");
        }
        try (Socket raw = new Socket()) {
            raw.setTcpNoDelay(true);
            raw.setSoTimeout(timeoutMs);
            raw.connect(new InetSocketAddress(LOOPBACK, port), timeoutMs);
            SSLSocket tls = (SSLSocket) key.sslContext().getSocketFactory()
                    .createSocket(raw, LOOPBACK, port, true);
            tls.setSoTimeout(timeoutMs);
            tls.startHandshake();
            byte[] exported = exporter.export(tls, EXPORTED_KEY_LABEL, null, EXPORTED_KEY_SIZE);
            if (exported == null || exported.length != EXPORTED_KEY_SIZE) {
                throw new IOException("无法导出 TLS 密钥材料");
            }
            byte[] codeBytes = pairingCode.getBytes(StandardCharsets.UTF_8);
            byte[] password = new byte[codeBytes.length + exported.length];
            System.arraycopy(codeBytes, 0, password, 0, codeBytes.length);
            System.arraycopy(exported, 0, password, codeBytes.length, exported.length);
            Arrays.fill(exported, (byte) 0);

            LocalAdbSpake2.PairingCipher cipher = new LocalAdbSpake2.PairingCipher(LocalAdbSpake2.Role.ALICE, password);
            Arrays.fill(password, (byte) 0);

            DataInputStream in = new DataInputStream(tls.getInputStream());
            DataOutputStream out = new DataOutputStream(tls.getOutputStream());

            writePairingPacket(out, PAIRING_TYPE_SPAKE2_MSG, cipher.ourMessage());
            byte[] theirMsg = readPairingPacket(in, PAIRING_TYPE_SPAKE2_MSG);
            if (!cipher.initCipher(theirMsg)) {
                throw new PairingRejectedException("配对协商失败，请核对 6 位配对码后重试");
            }

            byte[] ourPeerInfo = encodePeerInfo(PEER_INFO_ADB_RSA_PUB_KEY, key.adbPublicKey);
            writePairingPacket(out, PAIRING_TYPE_PEER_INFO, cipher.encrypt(ourPeerInfo));

            byte[] theirEncrypted = readPairingPacket(in, PAIRING_TYPE_PEER_INFO);
            byte[] theirPeerInfo = cipher.decrypt(theirEncrypted);
            if (theirPeerInfo == null || theirPeerInfo.length != PEER_INFO_SIZE) {
                throw new PairingRejectedException("配对码不正确或已被系统拒绝");
            }
            return theirPeerInfo;
        }
    }

    static final class Client implements Closeable {
        private final Socket raw;
        private SSLSocket tls;
        private DataInputStream in;
        private DataOutputStream out;
        private int nextLocalId = 1;

        private Client(Socket raw) throws IOException {
            this.raw = raw;
            this.in = new DataInputStream(raw.getInputStream());
            this.out = new DataOutputStream(raw.getOutputStream());
        }

        static Client connectLoopback(int port, LocalAdbKeyMaterial key, int timeoutMs) throws IOException {
            if (port <= 0 || port > 65535) {
                throw new IllegalArgumentException("无效调试端口");
            }
            Socket raw = new Socket();
            try {
                raw.setTcpNoDelay(true);
                raw.setSoTimeout(timeoutMs);
                raw.connect(new InetSocketAddress(LOOPBACK, port), timeoutMs);
                Client client = new Client(raw);
                client.handshake(port, key, timeoutMs);
                return client;
            } catch (IOException | RuntimeException error) {
                try { raw.close(); } catch (IOException ignored) {}
                throw error;
            }
        }

        private void handshake(int port, LocalAdbKeyMaterial key, int timeoutMs) throws IOException {
            write(Message.withCString(A_CNXN, A_VERSION, A_MAXDATA, "host::"));
            Message reply = read();
            if (reply.command == A_STLS) {
                write(new Message(A_STLS, A_STLS_VERSION, 0, null));
                tls = (SSLSocket) key.sslContext().getSocketFactory()
                        .createSocket(raw, LOOPBACK, port, true);
                tls.setSoTimeout(timeoutMs);
                tls.startHandshake();
                in = new DataInputStream(tls.getInputStream());
                out = new DataOutputStream(tls.getOutputStream());
                reply = read();
            } else if (reply.command == A_AUTH && reply.arg0 == ADB_AUTH_TOKEN) {
                write(new Message(A_AUTH, ADB_AUTH_SIGNATURE, 0, key.signLegacyToken(reply.data)));
                reply = read();
                if (reply.command != A_CNXN) {
                    write(new Message(A_AUTH, ADB_AUTH_RSAPUBLICKEY, 0, key.adbPublicKey));
                    reply = read();
                }
            }
            if (reply.command != A_CNXN) {
                throw new IOException("ADB 握手被拒绝，可能尚未配对或已撤销授权");
            }
        }

        String shell(String command, int maxOutputBytes) throws IOException {
            int localId = nextLocalId++;
            write(Message.withCString(A_OPEN, localId, 0, "shell:" + command));
            Message reply = read();
            if (reply.command == A_CLSE) {
                write(new Message(A_CLSE, localId, reply.arg0, null));
                return "";
            }
            if (reply.command != A_OKAY) {
                throw new IOException("ADB shell 通道被拒绝");
            }
            ByteArrayOutputStream collected = new ByteArrayOutputStream();
            while (true) {
                Message packet = read();
                int remoteId = packet.arg0;
                if (packet.command == A_WRTE) {
                    if (packet.dataLength > 0 && collected.size() < maxOutputBytes) {
                        int keep = Math.min(packet.dataLength, maxOutputBytes - collected.size());
                        collected.write(packet.data, 0, keep);
                    }
                    write(new Message(A_OKAY, localId, remoteId, null));
                } else if (packet.command == A_CLSE) {
                    write(new Message(A_CLSE, localId, remoteId, null));
                    break;
                } else if (packet.command == A_OKAY) {
                    // Ignore flow-control acknowledgements.
                } else {
                    throw new IOException("意外的 ADB 帧：" + packet.command);
                }
            }
            return collected.toString(StandardCharsets.UTF_8.name());
        }

        private void write(Message msg) throws IOException {
            out.write(msg.encode());
            out.flush();
        }

        private Message read() throws IOException {
            return Message.readFrom(in);
        }

        @Override public void close() {
            try { if (tls != null) { tls.close(); } } catch (IOException ignored) {}
            try { raw.close(); } catch (IOException ignored) {}
        }
    }

    private LocalAdbWire() {}
}
