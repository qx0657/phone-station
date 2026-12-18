package dev.phonestation;

/** 屏幕套接字的设备签名。手机和电脑各自签自己的角色，中继 6 按注册表核对。 */
final class ScreenProof {
    private ScreenProof() {}

    static String bearer(dev.phonestation.link.LocalLink.Device device, String role, String sessionId) throws Exception {
        byte[] message = dev.phonestation.link.LinkAuth.screenMessage(role, sessionId, device.id);
        byte[] signature = device.signer.sign(message);
        return hex(device.id) + "." + hex(signature);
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
}
