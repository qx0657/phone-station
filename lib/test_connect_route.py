"""connect.sh restarts a stale adb server once when nothing is online."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent


class ConnectRouteTest(unittest.TestCase):
    def run_connect(self, events: Path, online: Path, iface: str, *args: str) -> subprocess.CompletedProcess[str]:
        fake = events.parent / "bin"
        fake.mkdir()
        adb = fake / "adb"
        adb.write_text(
            "#!/bin/zsh\n"
            "print -r -- \"$*\" >> \"$TEST_EVENTS\"\n"
            "case $1 in\n"
            "  kill-server) exit 0 ;;\n"
            "  devices)\n"
            "    print -r -- \"List of devices attached\"\n"
            "    if [[ -s $TEST_ONLINE ]]; then cat \"$TEST_ONLINE\"; fi\n"
            "    ;;\n"
            "  connect)\n"
            "    if grep -qx kill-server \"$TEST_EVENTS\"; then\n"
            "      print -r -- \"203.0.113.10:9 device\" > \"$TEST_ONLINE\"\n"
            "      print -r -- \"connected to $2\"\n"
            "    else\n"
            "      print -r -- \"failed to connect to '$2': No route to host\"\n"
            "    fi\n"
            "    ;;\n"
            "esac\n"
        )
        adb.chmod(0o700)
        route = fake / "route"
        route.write_text("#!/bin/sh\necho \"  interface: ${TEST_IFACE:-en0}\"\n")
        route.chmod(0o700)
        env = dict(os.environ, TEST_EVENTS=str(events), TEST_ONLINE=str(online), TEST_IFACE=iface,
                   PATH=f"{fake}:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        return subprocess.run(["zsh", str(ROOT / "scripts/connect.sh"), *args],
                              env=env, text=True, capture_output=True, timeout=15)

    def run_hint(self, events: Path, online: Path, iface: str, broadcast: str, *args: str):
        fake = events.parent / "bin"
        fake.mkdir()
        adb = fake / "adb"
        adb.write_text(
            "#!/bin/zsh\n"
            "print -r -- \"$*\" >> \"$TEST_EVENTS\"\n"
            "case $1 in\n"
            "  kill-server) exit 0 ;;\n"
            "  devices)\n"
            "    print -r -- \"List of devices attached\"\n"
            "    if [[ -s $TEST_ONLINE ]]; then cat \"$TEST_ONLINE\"; fi\n"
            "    ;;\n"
            "  connect)\n"
            "    if grep -qx kill-server \"$TEST_EVENTS\"; then\n"
            "      print -r -- \"203.0.113.10:9 device\" > \"$TEST_ONLINE\"\n"
            "      print -r -- \"connected to $2\"\n"
            "    else\n"
            "      print -r -- \"failed to connect to '$2': No route to host\"\n"
            "    fi\n"
            "    ;;\n"
            "esac\n"
        )
        adb.chmod(0o700)
        route = fake / "route"
        route.write_text("#!/bin/sh\necho \"  interface: ${TEST_IFACE:-en0}\"\n")
        route.chmod(0o700)
        env = dict(os.environ, TEST_EVENTS=str(events), TEST_ONLINE=str(online), TEST_IFACE=iface,
                   PHONE_STATION_MDNS_LINES=broadcast,
                   PATH=f"{fake}:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        return subprocess.run(["zsh", str(ROOT / "scripts/connect.sh"), *args],
                              env=env, text=True, capture_output=True, timeout=15)

    def test_empty_list_restarts_adb_once_and_connects(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            events = base / "events"
            result = self.run_connect(events, base / "online", "en0", "203.0.113.10:9")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("connected to 203.0.113.10:9", result.stdout)
            self.assertEqual(events.read_text().splitlines().count("kill-server"), 1)

    def test_online_device_is_not_interrupted(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            events = base / "events"
            online = base / "online"
            online.write_text("203.0.113.10:9 device\n")
            result = self.run_connect(events, online, "en0", "203.0.113.10:9")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("kill-server", events.read_text())

    def test_hint_is_used_when_broadcast_is_empty(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            events = base / "events"
            result = self.run_hint(events, base / "online", "en0", "", "--hint", "203.0.113.10:9")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("connect 203.0.113.10:9", events.read_text())

    def test_broadcast_connects_before_hint(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            events = base / "events"
            broadcast = "use\tadb-phone\t203.0.113.10\t9"
            result = self.run_hint(events, base / "online", "en0", broadcast,
                                   "--hint", "203.0.113.11:9")
            self.assertEqual(result.returncode, 0, result.stderr)
            text = events.read_text()
            self.assertIn("connect 203.0.113.10:9", text)
            self.assertNotIn("connect 203.0.113.11:9", text)

    def test_vpn_hint_is_ignored(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            events = base / "events"
            result = self.run_hint(events, base / "online", "en0", "", "--hint", "172.19.0.1:5555")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("connect ", events.read_text())

    def test_tunnel_route_does_not_restart_adb(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            events = base / "events"
            result = self.run_connect(events, base / "online", "utun0", "203.0.113.10:9")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("utun0", result.stderr)
            text = events.read_text()
            self.assertNotIn("kill-server", text)
            self.assertFalse(any(line.startswith("connect ") for line in text.splitlines()))


if __name__ == "__main__":
    unittest.main()
