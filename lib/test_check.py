"""Unit tests for check.py scope parsing and changed-file routing."""
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import check


class CheckScopeTest(unittest.TestCase):
    def test_parse_scopes_supports_commas_and_repeats(self):
        self.assertEqual(check.parse_scopes(["docs,go", "python"]), {"docs", "go", "python"})
        with self.assertRaises(ValueError):
            check.parse_scopes(["docs,unknown"])

    def test_scopes_for_paths_maps_areas_conservatively(self):
        self.assertEqual(check.scopes_for_paths(["README.md", "docs/validation.md"]), {"docs"})
        self.assertEqual(check.scopes_for_paths(["app/mac/Station.swift"]), {"docs", "mac"})
        self.assertEqual(check.scopes_for_paths(["lib/android/src/Foo.java"]), {"java"})
        self.assertEqual(check.scopes_for_paths(["lib/android/screen/main.go"]), {"go"})
        self.assertEqual(check.scopes_for_paths(["server/relay/main.go"]), {"go", "python"})
        self.assertEqual(check.scopes_for_paths(["app/i18n/en.json"]), {"python", "java", "mac"})
        self.assertEqual(check.scopes_for_paths(["scripts/mcp.sh"]), {"docs", "python"})
        self.assertEqual(check.scopes_for_paths(["scripts/build-mac-app.sh"]), {"docs", "python", "mac"})
        self.assertEqual(
            check.scopes_for_paths(["lib/android/testdata/operation-contract.json"]),
            {"python", "java", "go", "mac"},
        )
        self.assertEqual(
            check.scopes_for_paths(["lib/test_operation_contract.py"]),
            {"python", "java", "go", "mac"},
        )
        self.assertEqual(check.scopes_for_paths(["lib/check.py"]), set(check.ALL_SCOPES))
        self.assertEqual(check.scopes_for_paths(["unknown-root-file.txt"]), set(check.ALL_SCOPES))

    def test_resolve_scopes_validates_combinations(self):
        ns = lambda **kw: SimpleNamespace(**{"core": False, "scope": None, "changed": False, **kw})
        self.assertEqual(check.resolve_scopes(ns()), list(check.ALL_SCOPES))
        self.assertEqual(check.resolve_scopes(ns(core=True)), list(check.CORE_SCOPES))
        self.assertEqual(check.resolve_scopes(ns(scope=["python,docs"])), ["docs", "python"])
        with self.assertRaises(ValueError):
            check.resolve_scopes(ns(core=True, scope=["mac"]))
        with self.assertRaises(ValueError):
            check.resolve_scopes(ns(scope=["docs"], changed=True))
        with patch.object(check, "git_changed_paths", return_value=["app/mac/Station.swift"]):
            self.assertEqual(check.resolve_scopes(ns(changed=True)), ["docs", "mac"])
            self.assertEqual(check.resolve_scopes(ns(changed=True, core=True)), ["docs"])

    def test_git_changed_paths_parses_porcelain_z_with_renames(self):
        payload = b" M docs/validation.md\0R  app/mac/New.swift\0app/mac/Old.swift\0?? lib/\xe6\xb5\x8b\xe8\xaf\x95.py\0"
        fake = SimpleNamespace(stdout=payload)
        with patch.object(check.subprocess, "run", return_value=fake):
            paths = check.git_changed_paths()
        self.assertEqual(paths, ["docs/validation.md", "app/mac/New.swift", "app/mac/Old.swift", "lib/测试.py"])

    def test_mac_inventory_is_stable_and_keeps_the_full_source_test_separate(self):
        first = check.mac_test_inventory()
        second = check.mac_test_inventory()
        self.assertEqual(first, second)
        names = [row["test"] for row in first]
        self.assertEqual(names, [name + "Test.swift" for name in check.MAC_TESTS])
        self.assertNotIn("ConnectionStatusTest.swift", names)
        present = set(names) | {"ConnectionStatusTest.swift"}
        check.require_mac_inventory(first, present)
        with self.assertRaises(ValueError):
            check.require_mac_inventory(first[:-1], present)


if __name__ == "__main__":
    unittest.main()
