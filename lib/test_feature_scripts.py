"""Exercise the real adb entry-point guard without contacting a device."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import sys

ROOT = Path(__file__).resolve().parent.parent


class FeatureScriptsTest(unittest.TestCase):
    def test_phone_choices_gate_adb_and_old_phones_remain_compatible(self):
        with tempfile.TemporaryDirectory() as directory:
            adb = Path(directory) / "adb"
            adb.write_text('#!/bin/zsh\n[[ "$TEST_FAIL" == 1 ]] && exit 1\nprint -r -- "$TEST_FLAGS"\n')
            adb.chmod(0o700)
            command = 'source "$1"; require_station_feature "$2" phone screen; print executed'
            for flags, failure, allowed in [("1\n1", "0", True), ("0\n1", "0", False),
                                             ("1\n0", "0", False), ("null\nnull", "0", True),
                                             ("1\n1", "1", False)]:
                result = subprocess.run(["zsh", "-e", "-c", command, "test", str(ROOT / "lib/common.sh"), str(adb)],
                                        env=dict(os.environ, TEST_FLAGS=flags, TEST_FAIL=failure),
                                        text=True, capture_output=True, timeout=5)
                self.assertEqual(result.returncode == 0, allowed, result.stderr)
                self.assertEqual("executed" in result.stdout, allowed)

    def test_switch_revocation_gives_recorder_time_to_finalize(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            flags = base / "flags"
            flags.write_text("1\n1\n")
            adb = base / "adb"
            adb.write_text('#!/bin/zsh\ncat "$TEST_FLAGS_FILE"\n')
            adb.chmod(0o700)
            recorder = base / "recorder.py"
            recorder.write_text('import os, signal, time\nfrom pathlib import Path\n'
                                'if signal.getsignal(signal.SIGINT) == signal.SIG_IGN: raise SystemExit(12)\n'
                                'def finish(signum, frame):\n'
                                '    time.sleep(0.05)\n'
                                '    Path(os.environ["TEST_FINALIZED"]).write_text("finalized")\n'
                                '    raise SystemExit(0)\n'
                                'signal.signal(signal.SIGINT, finish)\n'
                                'Path(os.environ["TEST_FLAGS_FILE"]).write_text("0\\n1\\n")\n'
                                'while True: time.sleep(0.02)\n')
            command = 'source "$1"; ADB="$2"; SERIAL=phone; run_station_screen "$3" "$4"'
            result = subprocess.run(["zsh", "-e", "-c", command, "test", str(ROOT / "lib/common.sh"),
                                     str(adb), sys.executable, str(recorder)],
                                    env=dict(os.environ, TEST_FLAGS_FILE=str(flags), TEST_FINALIZED=str(base / "finalized"),
                                             PHONE_STATION_SCREEN_POLL_SEC="0.05", PHONE_STATION_SCREEN_GRACE_STEP="0.02"),
                                    text=True, capture_output=True, timeout=8)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((base / "finalized").read_text(), "finalized")

    def test_hung_recorder_is_ended_and_does_not_claim_saved_video(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            flags = base / "flags"
            flags.write_text("1\n1\n")
            adb = base / "adb"
            adb.write_text('#!/bin/zsh\ncat "$TEST_FLAGS_FILE"\n')
            adb.chmod(0o700)
            recorder = base / "hung.py"
            recorder.write_text('import os, signal, time\nfrom pathlib import Path\n'
                                'signal.signal(signal.SIGINT, signal.SIG_IGN)\n'
                                'signal.signal(signal.SIGTERM, signal.SIG_IGN)\n'
                                'Path(os.environ["TEST_PID"]).write_text(str(os.getpid()))\n'
                                'Path(os.environ["TEST_FLAGS_FILE"]).write_text("0\\n1\\n")\n'
                                'while True: time.sleep(0.02)\n')
            command = 'source "$1"; ADB="$2"; SERIAL=phone; run_station_screen "$3" "$4"'
            result = subprocess.run(["zsh", "-e", "-c", command, "test", str(ROOT / "lib/common.sh"),
                                     str(adb), sys.executable, str(recorder)],
                                    env=dict(os.environ, TEST_FLAGS_FILE=str(flags), TEST_PID=str(base / "pid"),
                                             PHONE_STATION_SCREEN_POLL_SEC="0.05", PHONE_STATION_SCREEN_GRACE_STEP="0.02",
                                             PHONE_STATION_SCREEN_INT_STEPS="5", PHONE_STATION_SCREEN_TERM_STEPS="3"),
                                    text=True, capture_output=True, timeout=15)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("请检查录像文件是否完整", result.stderr)
            with self.assertRaises(ProcessLookupError): os.kill(int((base / "pid").read_text()), 0)

    def test_lib_dir_keeps_non_ascii_app_path_without_utf8_locale(self):
        with tempfile.TemporaryDirectory() as directory:
            lib = Path(directory) / "手机工位.app" / "Contents" / "Resources" / "phone-station" / "lib"
            lib.mkdir(parents=True)
            script = lib / "common.sh"
            script.write_bytes((ROOT / "lib" / "common.sh").read_bytes())
            marker = lib / "marker.py"
            marker.write_text("print('ok')\n")
            env = {key: value for key, value in os.environ.items()
                   if key not in {"LANG", "LC_ALL", "LC_CTYPE", "LC_MESSAGES", "LC_COLLATE"}}
            command = 'source "$1"; print -r -- "$PHONE_STATION_LIB_DIR"; python3 "$PHONE_STATION_LIB_DIR/marker.py"'
            result = subprocess.run(["zsh", "-f", "-c", command, "test", str(script)],
                                    env=env, text=True, capture_output=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stderr)
            reported, printed = result.stdout.splitlines()
            self.assertEqual(Path(reported), lib.resolve())
            self.assertEqual(printed, "ok")
            self.assertNotIn("\\M-", reported)

    def test_frame_uses_native_and_missing_frame_uses_scrcpy(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            station = base / "station"
            station.write_text("#!/bin/zsh\nprint -r -- native\n")
            station.chmod(0o700)
            scrcpy = base / "scrcpy"
            scrcpy.write_text("#!/bin/zsh\nprint -r -- scrcpy\n")
            scrcpy.chmod(0o700)
            flags = base / "flags"
            flags.write_text("1\n1\n")
            adb = base / "adb"
            adb.write_text('#!/bin/zsh\ncat "$TEST_FLAGS_FILE"\n')
            adb.chmod(0o700)
            native = subprocess.run(["zsh", "-e", "-c", 'source "$1"; STATION_BIN="$2"; STATION_SCREEN_FRAME=frame; launch_screen "$3"',
                                     "test", str(ROOT / "lib/common.sh"), str(station), str(scrcpy)],
                                    text=True, capture_output=True, timeout=5)
            self.assertEqual(native.returncode, 0, native.stderr)
            self.assertIn("native", native.stdout)
            self.assertNotIn("scrcpy", native.stdout)
            fallback = subprocess.run(["zsh", "-e", "-c", 'source "$1"; ADB="$2"; SERIAL=phone; launch_screen "$3"',
                                       "test", str(ROOT / "lib/common.sh"), str(adb), str(scrcpy)],
                                      env=dict(os.environ, TEST_FLAGS_FILE=str(flags), PHONE_STATION_SCREEN_POLL_SEC="0.05"),
                                      text=True, capture_output=True, timeout=8)
            self.assertEqual(fallback.returncode, 0, fallback.stderr)
            self.assertIn("scrcpy", fallback.stdout)
            self.assertNotIn("native", fallback.stdout)

    def test_repeated_stop_reaps_a_helper_without_claiming_success(self):
        helper = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        helper.terminate()
        first = helper.wait(timeout=2)
        helper.terminate()
        second = helper.wait(timeout=2)
        self.assertIsNotNone(first)
        self.assertEqual(second, first)
        self.assertNotEqual(first, 0)
        self.assertIsNotNone(helper.poll())


if __name__ == "__main__":
    unittest.main()
