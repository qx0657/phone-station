package dev.phonestation;

import java.io.ByteArrayOutputStream;

/** 与现有屏幕桥相同的二进制包。电脑端按这条布局解码，不另开通道。 */
final class ScreenPackets {
    static final long SESSION = 1L << 63;
    static final long CONFIG = 1L << 62;
    static final long KEY = 1L << 61;
    static final int H264 = 0x68323634;
    static final int MAX_PAYLOAD = 8 * 1024 * 1024;

    private ScreenPackets() {}

    /** 空包是电脑已经接上。其余控制包丢掉，不注入。 */
    static boolean dropControl(int remaining) {
        return remaining > 0;
    }

    static byte[] codec() {
        return new byte[] {0, 0x68, 0x32, 0x36, 0x34};
    }

    static byte[] audioOff() {
        return new byte[] {2, 0, 0, 0, 0};
    }

    /** 13 字节。高位标志在前，宽在标志低 32 位，高在原来的长度字段。 */
    static byte[] session(int width, int height) {
        if (width < 1 || height < 1 || width > 8192 || height > 8192) {
            throw new IllegalArgumentException("size");
        }
        byte[] packet = new byte[13];
        packet[0] = 1;
        packet[1] = (byte) 0x80;
        putInt(packet, 5, width);
        putInt(packet, 9, height);
        return packet;
    }

    static byte[] video(long flags, byte[] payload) {
        if (payload == null) {
            payload = new byte[0];
        }
        if (payload.length > MAX_PAYLOAD || (flags & SESSION) != 0) {
            throw new IllegalArgumentException("frame");
        }
        byte[] packet = new byte[13 + payload.length];
        packet[0] = 1;
        putLong(packet, 1, flags);
        putInt(packet, 9, payload.length);
        System.arraycopy(payload, 0, packet, 13, payload.length);
        return packet;
    }

    static long pictureFlags(long microseconds, boolean key) {
        long pts = microseconds & (KEY - 1);
        return key ? (KEY | pts) : pts;
    }

    /** 编码器可能给出起始码，也可能给出 4 字节长度。统一成起始码，电脑端只认这种。 */
    static byte[] annexB(byte[] data) {
        if (data == null || data.length == 0) {
            throw new IllegalArgumentException("nal");
        }
        if (startsWithCode(data)) {
            return data;
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream(data.length + 16);
        int offset = 0;
        boolean any = false;
        while (offset + 4 <= data.length) {
            int length = ((data[offset] & 0xff) << 24) | ((data[offset + 1] & 0xff) << 16)
                    | ((data[offset + 2] & 0xff) << 8) | (data[offset + 3] & 0xff);
            if (length < 1 || offset + 4 + length > data.length) {
                break;
            }
            out.write(0);
            out.write(0);
            out.write(0);
            out.write(1);
            out.write(data, offset + 4, length);
            offset += 4 + length;
            any = true;
        }
        if (!any || offset != data.length) {
            throw new IllegalArgumentException("nal");
        }
        return out.toByteArray();
    }

    private static boolean startsWithCode(byte[] data) {
        if (data.length >= 3 && data[0] == 0 && data[1] == 0 && data[2] == 1) {
            return true;
        }
        return data.length >= 4 && data[0] == 0 && data[1] == 0 && data[2] == 0 && data[3] == 1;
    }

    private static void putInt(byte[] packet, int offset, int value) {
        packet[offset] = (byte) (value >>> 24);
        packet[offset + 1] = (byte) (value >>> 16);
        packet[offset + 2] = (byte) (value >>> 8);
        packet[offset + 3] = (byte) value;
    }

    private static void putLong(byte[] packet, int offset, long value) {
        for (int i = 7; i >= 0; i--) {
            packet[offset + i] = (byte) value;
            value >>>= 8;
        }
    }
}
