#!/usr/bin/env python3
"""Unit tests for adb_mdns helpers that do not depend on host network interfaces."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import adb_mdns as m


def main() -> None:
    # USB + single wireless on one phone must keep the wireless connection alive (needed for microphone).
    usb_and_wifi = [
        m.Device("USB123", "device", {}),
        m.Device("192.168.1.11:37001", "device", {}),
    ]
    assert m.redundant_wireless(usb_and_wifi) == []

    # USB + two wireless aliases on one phone drops only the redundant wireless entry.
    usb_and_two_wifi = [
        m.Device("USB123", "device", {}),
        m.Device("192.168.1.11:37001", "device", {}),
        m.Device("adb-phone._adb-tls-connect._tcp", "device", {}),
    ]
    assert [d.serial for d in m.redundant_wireless(usb_and_two_wifi)] == ["192.168.1.11:37001"]

    # Two IP:port wireless sessions collapse to one.
    two_ip = [
        m.Device("192.168.1.11:37001", "device", {}),
        m.Device("192.168.1.11:37002", "device", {}),
    ]
    assert [d.serial for d in m.redundant_wireless(two_ip)] == ["192.168.1.11:37002"]

    # Literal IPv4 matching short-circuits without spawning dns-sd.
    assert m.resolve_v4_matches("192.168.1.11", "192.168.1.11", 0.1)
    assert not m.resolve_v4_matches("192.168.1.12", "192.168.1.11", 0.1)
    print("test_adb_mdns ok")


if __name__ == "__main__":
    main()
