package dev.phonestation;

final class WirelessBeaconTest {
    public static void main(String[] args) {
        check(WirelessBeacon.pulse(true, true, true, true, true, Long.MAX_VALUE));
        check(WirelessBeacon.pulse(true, true, true, true, true, WirelessBeacon.COOLDOWN_MS));
        check(!WirelessBeacon.pulse(true, true, true, true, true, WirelessBeacon.COOLDOWN_MS - 1));
        check(!WirelessBeacon.pulse(false, true, true, true, true, Long.MAX_VALUE));
        check(!WirelessBeacon.pulse(true, false, true, true, true, Long.MAX_VALUE));
        check(!WirelessBeacon.pulse(true, true, false, true, true, Long.MAX_VALUE));
        check(!WirelessBeacon.pulse(true, true, true, false, true, Long.MAX_VALUE));
        check(!WirelessBeacon.pulse(true, true, true, true, false, Long.MAX_VALUE));
        System.out.println("WirelessBeaconTest ok");
    }

    private static void check(boolean value) {
        if (!value) {
            throw new AssertionError("wireless beacon decision");
        }
    }
}
