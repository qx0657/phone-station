package dev.phonestation.adbkeep;

/** 标准模式麦克风。只有用户在手机上点开始才武装一次，远程调用武装不了。 */
final class AppMic {
    static final byte[] HEADER = new byte[] {'P', 'S', 'M', '1'};
    static final int BLOCK = 480 * 4;

    private static boolean armed;

    private AppMic() {}

    static synchronized void arm() {
        armed = true;
    }

    static synchronized boolean take() {
        boolean value = armed;
        armed = false;
        return value;
    }

    static synchronized void reset() {
        armed = false;
    }
}
