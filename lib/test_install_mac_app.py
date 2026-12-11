import plistlib
from pathlib import Path
import signal
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import archive_mac_app as archive
import install_mac_app as installer
from release_manifest import artifact_receipt


class InstallMacAppTest(unittest.TestCase):
    def make_app(self, app_path, version, payload):
        mac = app_path / "Contents/MacOS"
        mac.mkdir(parents=True)
        (mac / "PhoneStation").write_bytes(payload)
        (mac / "PhoneStation").chmod(0o755)
        (app_path / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": archive.BUNDLE_ID,
            "CFBundleExecutable": "PhoneStation",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": str(version),
        }))
        return app_path

    def test_running_processes_only_matches_target_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = self.make_app(root / "手机工位.app", 68, b"old")
            resolved = str(target.resolve())
            ps_output = "\n".join([
                f" 101 {resolved}/Contents/MacOS/PhoneStation",
                f" 202 {resolved}/Contents/Resources/phone-station/lib/phone-relay-gateway",
                " 303 /Applications/Other.app/Contents/MacOS/Other",
                f" 404 {resolved}.backup/Contents/MacOS/PhoneStation",
            ]) + "\n"
            with patch.object(installer.subprocess, "check_output", return_value=ps_output):
                matches = installer.running_processes(target)
            self.assertEqual([pid for pid, _ in matches], [101, 202])

    def test_stop_installed_signals_main_then_helper_then_kill(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = self.make_app(root / "手机工位.app", 68, b"old")
            resolved = str(target.resolve())
            main_proc = (101, f"{resolved}/Contents/MacOS/PhoneStation")
            gw_proc = (202, f"{resolved}/Contents/Resources/phone-station/lib/phone-relay-gateway")
            states = [
                [main_proc, gw_proc],  # initial
                [gw_proc],             # after main SIGTERM (grace loop)
                [gw_proc],             # after helper SIGTERM (still alive -> SIGKILL)
                [],                    # after SIGKILL
            ]
            killed = []

            def fake_running(_app):
                return states.pop(0) if len(states) > 1 else states[0]

            with patch.object(installer, "running_processes", side_effect=fake_running), \
                 patch.object(installer.os, "kill", side_effect=lambda pid, sig: killed.append((pid, sig))):
                stopped = installer.stop_installed(target, app_grace=0.0, helper_grace=0.0, kill_grace=0.0, poll_interval=0.0)

            self.assertEqual(stopped, [101, 202])
            self.assertEqual(killed, [
                (101, signal.SIGTERM),
                (202, signal.SIGTERM),
                (202, signal.SIGKILL),
            ])

    @unittest.skipUnless(Path("/usr/bin/ditto").exists(), "Mac bundle installer")
    def test_replace_install_archives_old_verifies_and_launches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = self.make_app(root / "build/.phone-station/手机工位.app", 70, b"new-binary")
            apps_dir = root / "Applications"
            target = self.make_app(apps_dir / "手机工位.app", 69, b"old-binary")
            backups = root / "backups"
            old_receipt = artifact_receipt(target)
            new_receipt = artifact_receipt(source)

            calls = []
            real_run = subprocess.run

            def fake_run(cmd, check=False):
                calls.append(cmd)
                if cmd[0] == "ditto":
                    return real_run(cmd, check=check)
                return subprocess.CompletedProcess(cmd, 0)

            with patch.object(installer.subprocess, "run", side_effect=fake_run), \
                 patch.object(installer, "stop_installed", return_value=[111]) as stop_mock, \
                 patch.object(archive, "require_stopped"):
                result = installer.install(
                    target=target,
                    source=source,
                    backup_dir=backups,
                    skip_build=False,
                    launch=True,
                    root=root,
                )

            stop_mock.assert_called_once_with(target)
            self.assertEqual(calls[0], [str(root.resolve() / "scripts/build-mac-app.sh")])
            self.assertEqual(calls[-1], ["open", str(target)])
            self.assertEqual(result["version"], "0.1.0 (70)")
            self.assertEqual(result["sha256"], new_receipt["sha256"])
            self.assertEqual(artifact_receipt(target), new_receipt)
            self.assertTrue(Path(result["archived"]).is_file())
            # Archived zip must contain the old bundle intact.
            restore = root / "restore"
            subprocess.run(["ditto", "-x", "-k", result["archived"], str(restore)], check=True)
            self.assertEqual(artifact_receipt(restore / target.name), old_receipt)
            # No leftover staging directories in Applications.
            self.assertEqual([item.name for item in apps_dir.iterdir()], ["手机工位.app"])

    def test_refuses_unrelated_target_and_same_path(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = self.make_app(root / "build/.phone-station/手机工位.app", 70, b"new")
            other = root / "Other.app"
            (other / "Contents").mkdir(parents=True)
            (other / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.example.other"}))

            with self.assertRaisesRegex(ValueError, "不是手机工位"):
                installer.install(target=other, source=source, skip_build=True, launch=False)

            with self.assertRaisesRegex(ValueError, "相同"):
                installer.install(target=source, source=source, skip_build=True, launch=False)

    def test_help_flag_exits_zero(self):
        script = installer.repo_root() / "scripts/install-mac-app.sh"
        completed = subprocess.run([str(script), "-h"], text=True, capture_output=True, check=True)
        self.assertIn("install-mac-app.sh", completed.stdout)


if __name__ == "__main__":
    unittest.main()
