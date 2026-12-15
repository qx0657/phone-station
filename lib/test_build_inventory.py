"""Build inventory negatives and the closed-switch rollback fixture.

This does not sign a release, install an app, or talk to a phone.
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import check
from release_manifest import receipt_for, verify_receipt

ROOT = Path(__file__).resolve().parent.parent
CLOSED_WRITES = {
    "cleanBatchEnabled": False,
    "managedInstallEnabled": False,
    "writesEnabled": False,
}


def query_after_close(record, switches, local_copy):
    if any(switches.values()):
        raise ValueError("回退夹具要求写入开关全部关闭")
    if record.get("state") not in {"complete", "unknown", "partial", "failed"}:
        raise ValueError("回退夹具不接受缺状态的记录")
    return {"record": dict(record), "copy": bytes(local_copy)}


class BuildInventoryTest(unittest.TestCase):
    def test_inventory_entry_only_prints_files(self):
        result = subprocess.run(
            [sys.executable, str(ROOT / "lib/check.py"), "--inventory"],
            cwd=ROOT, capture_output=True, text=True, timeout=30, check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, check.format_mac_inventory())
        self.assertNotIn("swiftc", result.stdout)
        rows = check.mac_test_inventory()
        self.assertEqual([row["test"] for row in rows], [name + "Test.swift" for name in check.MAC_TESTS])
        self.assertEqual(len({row["slug"] for row in rows}), len(rows))
        self.assertTrue({"MicrophoneSession", "PhoneVolume", "FolderOpen"} <= {row["name"] for row in rows if row["quiet"]})

    def test_dropping_one_swift_test_fails(self):
        rows = check.mac_test_inventory()
        present = {row["test"] for row in rows} | {"ConnectionStatusTest.swift"}
        check.require_mac_inventory(rows, present)
        with self.assertRaises(ValueError):
            check.require_mac_inventory(rows[:-1], present)

    def test_android_lists_match_and_a_dropped_name_fails(self):
        found = check.require_android_inventory()
        self.assertFalse(any(name.endswith("Test.java") for name in found["apkSources"]))
        self.assertEqual(found["exceptions"][0]["file"], "MicrophoneAgentCoreTest.java")
        self.assertIn("lib/android/microphone", found["exceptions"][0]["reason"])
        with self.assertRaises(ValueError):
            check.require_android_sets(
                found["discovered"], found["compiled"][:-1], found["ran"],
                found["apkSources"], found["exceptions"], True,
            )

    def test_replaced_artifact_fails_verification(self):
        with tempfile.TemporaryDirectory() as directory:
            artifact = Path(directory) / "phone-relay"
            artifact.write_bytes(b"relay-one")
            receipt = receipt_for("relay", artifact)
            verify_receipt(receipt, artifact)
            changed = dict(receipt)
            changed["architecture"] = "not-this-file"
            with self.assertRaises(ValueError):
                verify_receipt(changed, artifact)
            published = dict(receipt)
            published["deployed"] = True
            with self.assertRaises(ValueError):
                verify_receipt(published, artifact)
            artifact.write_bytes(b"relay-two")
            with self.assertRaises(ValueError):
                verify_receipt(receipt, artifact)

    def test_closed_switches_keep_unknown_and_the_local_copy(self):
        unknown = {"id": "b" * 32, "state": "unknown"}
        copy = b"local-copy"
        kept = query_after_close(unknown, CLOSED_WRITES, copy)
        self.assertEqual(kept["record"], unknown)
        self.assertEqual(kept["copy"], copy)
        complete = query_after_close({"id": "a" * 32, "state": "complete"}, CLOSED_WRITES, copy)
        self.assertEqual(complete["record"]["state"], "complete")
        with self.assertRaises(ValueError):
            query_after_close(unknown, {**CLOSED_WRITES, "writesEnabled": True}, copy)

    def test_documented_switches_match_source(self):
        clean = (ROOT / "app/mac/CleanSession.swift").read_text()
        install = (ROOT / "app/mac/InstallCoordinator.swift").read_text()
        storage = (ROOT / "lib/android/src/dev/phonestation/StorageClean.java").read_text()
        self.assertIn("let batch = enabled ?? true", clean)
        self.assertIn("batchEnabled = batch", clean)
        self.assertNotIn("cleanBatchEnabled", clean)
        self.assertIn("self.enabled = enabled ?? true", install)
        self.assertNotIn("managedInstallEnabled", install)
        self.assertIn("static volatile boolean writesEnabled = true;", storage)
        self.assertIn(
            "PRODUCTION_MODE = GalleryContract.Mode.SHARED",
            (ROOT / "lib/android/src/dev/phonestation/GalleryWire.java").read_text(),
        )
        self.assertIn(
            "toolMode = GalleryContract.Mode.SHARED",
            (ROOT / "lib/android/src/dev/phonestation/MediaLibrary.java").read_text(),
        )
        self.assertIn(
            "preference: GalleryPreference = .preferV2",
            (ROOT / "app/mac/PhotoLibrary.swift").read_text(),
        )
        gateway = "\n".join(path.read_text() for path in (ROOT / "lib/remote-gateway").glob("*.go"))
        self.assertNotIn("fileBackedDownloadEnabled", gateway)
        notes = (ROOT / "docs/releases.md").read_text()
        for phrase in (
            "cleanBatchEnabled", "managedInstallEnabled", "writesEnabled",
            "cleanBatchWritesEnabled", "fileBackedDownloadEnabled",
            "SHARED", "preferV2", "LEGACY_ONLY", "待验", "没有发布",
        ):
            self.assertIn(phrase, notes)
        self.assertNotIn("写入开关默认关", notes)
        self.assertNotIn("defaults write", notes)
        self.assertNotIn("只有字符串 `true` 才打开", notes)


if __name__ == "__main__":
    unittest.main()
