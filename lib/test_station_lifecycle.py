#!/usr/bin/env python3
"""Start, stop, and time out a local helper. Never dials a gateway, adb, or relay."""
import subprocess
import sys


def main() -> None:
    try:
        subprocess.Popen(["/tmp/phone-station-no-such-helper"])
    except FileNotFoundError:
        pass
    else:
        raise SystemExit("missing helper started")

    early = subprocess.Popen([sys.executable, "-c", "raise SystemExit(3)"])
    code = early.wait(timeout=2)
    if code != 3:
        raise SystemExit(f"early helper exit {code}")

    sleeper = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
    sleeper.terminate()
    first = sleeper.wait(timeout=2)
    sleeper.terminate()
    second = sleeper.wait(timeout=2)
    if first is None or second != first or sleeper.poll() is None:
        raise SystemExit("repeated stop leaked the helper")

    hung = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
    try:
        hung.wait(timeout=0.2)
    except subprocess.TimeoutExpired:
        hung.kill()
        reaped = hung.wait(timeout=2)
    else:
        hung.kill()
        raise SystemExit("helper wait did not time out")
    if reaped is None or hung.poll() is None:
        raise SystemExit("timed out helper was not reaped")
    print("test_station_lifecycle ok")


if __name__ == "__main__":
    main()
