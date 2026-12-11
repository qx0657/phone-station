package dev.phonestation.adbkeep;

/** 麦克风只有用户点过一次才开始，包头和现有电脑解码一致。 */
final class AppMicTest {
    public static void main(String[] args) {
        AppMic.reset();
        if (AppMic.take()) {
            throw new AssertionError("remote start");
        }
        AppMic.arm();
        if (!AppMic.take() || AppMic.take()) {
            throw new AssertionError("grant reused");
        }
        if (AppMic.HEADER.length != 4 || AppMic.HEADER[0] != 'P' || AppMic.HEADER[1] != 'S'
                || AppMic.HEADER[2] != 'M' || AppMic.HEADER[3] != '1' || AppMic.BLOCK != 1920) {
            throw new AssertionError("format");
        }
        System.out.println("app mic ok");
    }
}
