package dev.phonestation;

import dev.phonestation.link.LinkAuth;
import dev.phonestation.link.LocalLink;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** 屏幕签名原文与 Go 的 ScreenAuthMessage 相同。角色对调后签过的证明不能通过。 */
final class ScreenProofTest {
    public static void main(String[] args) throws Exception {
        byte[] id = new byte[16];
        Arrays.fill(id, (byte) 0x11);
        String session = "a".repeat(32);
        byte[] message = LinkAuth.screenMessage("phone", session, id);
        byte[] want = join(
                "phone-station screen-v1".getBytes(StandardCharsets.US_ASCII),
                "phone".getBytes(StandardCharsets.US_ASCII),
                session.getBytes(StandardCharsets.US_ASCII),
                id);
        if (!Arrays.equals(message, want)) {
            throw new AssertionError("bytes");
        }
        try {
            LinkAuth.screenMessage("mac", session, id);
            throw new AssertionError("role");
        } catch (IllegalArgumentException expected) {
        }
        try {
            LinkAuth.screenMessage("phone", "A".repeat(32), id);
            throw new AssertionError("upper");
        } catch (IllegalArgumentException expected) {
        }

        LocalLink.Device device = LocalLink.Device.generate();
        String bearer = ScreenProof.bearer(device, "phone", session);
        int dot = bearer.indexOf('.');
        if (dot != 32 || bearer.contains(" ") || !bearer.equals(bearer.toLowerCase())) {
            throw new AssertionError("bearer");
        }
        byte[] signed = LinkAuth.screenMessage("phone", session, device.id);
        byte[] signature = hex(bearer.substring(dot + 1));
        if (!hex(device.id).equals(bearer.substring(0, dot)) || !LinkAuth.verify(device.spki, signed, signature)) {
            throw new AssertionError("verify");
        }
        byte[] swapped = LinkAuth.screenMessage("desktop", session, device.id);
        if (LinkAuth.verify(device.spki, swapped, signature)) {
            throw new AssertionError("swap");
        }
        System.out.println("screen proof ok");
    }

    private static byte[] join(byte[]... parts) {
        int size = 0;
        for (byte[] part : parts) {
            size += part.length;
        }
        byte[] out = new byte[size];
        int offset = 0;
        for (byte[] part : parts) {
            System.arraycopy(part, 0, out, offset, part.length);
            offset += part.length;
        }
        return out;
    }

    private static String hex(byte[] data) {
        char[] digits = "0123456789abcdef".toCharArray();
        char[] out = new char[data.length * 2];
        for (int i = 0; i < data.length; i++) {
            int value = data[i] & 0xff;
            out[i * 2] = digits[value >>> 4];
            out[i * 2 + 1] = digits[value & 0xf];
        }
        return new String(out);
    }

    private static byte[] hex(String text) {
        byte[] out = new byte[text.length() / 2];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(text.substring(i * 2, i * 2 + 2), 16);
        }
        return out;
    }
}
