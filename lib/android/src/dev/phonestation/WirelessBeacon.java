package dev.phonestation;

/**
 * 亮屏且无线调试开关已经开着时，要不要再请系统把连接广播应答出去。
 * 不写 {@code adb_wifi_enabled}。开关本来是关的仍交给 {@link KeeperPolicy}。
 */
final class WirelessBeacon {
    static final long COOLDOWN_MS = 20_000L;

    private WirelessBeacon() {}

    /**
     * @param sinceLastMs 距离上次请求的毫秒。还没请求过时用一个很大的数。
     * @return 现在该请求一次
     */
    static boolean pulse(boolean keeperOn, boolean adbOn, boolean wifiAdbOn,
                         boolean wifiConnected, boolean interactive, long sinceLastMs) {
        if (!keeperOn || !adbOn || !wifiAdbOn || !wifiConnected || !interactive) {
            return false;
        }
        return sinceLastMs >= COOLDOWN_MS;
    }
}
