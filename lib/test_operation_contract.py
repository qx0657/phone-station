"""冻结跨端操作金样：只检查夹具本身和旧成功回执的字段，不执行产品动作。"""
import json
import os
from pathlib import Path
import tempfile
import unittest


REQUIRED_KEYS = (
    "id",
    "tool",
    "inputText",
    "replyText",
    "phase",
    "expectedLayer",
    "expectedState",
    "expectedCode",
    "expectedDispatches",
)
PHASES = {"queued", "dispatched", "replied"}
LAYERS = {"local", "transport", "rpc", "tool", "payload"}
STATES = {"completed", "rejected", "uncertain", "failed"}
CODES = {
    "invalid",
    "unsupported",
    "targetChanged",
    "denied",
    "busy",
    "timedOut",
    "badReply",
    "conflict",
    "notFound",
    "expired",
    "unavailable",
    "incomplete",
    "diskFull",
    "cancelled",
    "partial",
    "unknown",
}
REQUIRED_IDS = {
    "clean-interrupt-two",
    "clean-duplicate-packages",
    "clean-old-receipt",
    "install-exit-zero",
    "install-exit-nonzero",
    "install-empty",
    "install-null-timeout",
    "install-zero-timeout",
    "install-bool-exit",
    "tool-error-unsupported",
    "rpc-error-unsupported",
    "move-trash-lost",
    "unknown-response-code",
    "gallery-version-rejected",
    "audit-c-control-deadline",
    "malformed-reply",
}
OLD_RECEIPT_KEYS = {
    "mode",
    "shizuku",
    "undoable",
    "bytes",
    "packages",
    "impact",
    "action",
    "id",
}
AUDIT_B_REPLIES = {
    "install-exit-zero": '{"exitCode":0,"timedOut":false}',
    "install-exit-nonzero": '{"exitCode":1}',
    "install-empty": "{}",
    "install-null-timeout": '{"exitCode":null,"timedOut":true}',
    "install-zero-timeout": '{"exitCode":0,"timedOut":true}',
    "install-bool-exit": '{"exitCode":false}',
}


def repo_root():
    env = os.environ.get("PHONE_TEST_ROOT")
    if env:
        return Path(env)
    return Path(__file__).resolve().parents[1]


def fixture_path(root=None):
    return (root or repo_root()) / "lib/android/testdata/operation-contract.json"


def load_document(path):
    file = Path(path)
    if not file.is_file():
        raise ValueError(f"夹具不存在：{file}")
    try:
        text = file.read_text(encoding="utf-8")
        document = json.loads(text)
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise ValueError(f"夹具无法按 UTF-8 JSON 读取：{error}") from error
    return validate_document(document)


def validate_document(document):
    if not isinstance(document, dict):
        raise ValueError("夹具根必须是对象")
    unknown = set(document) - {"schema", "cases"}
    if unknown:
        raise ValueError(f"夹具根有未识别键：{sorted(unknown)}")
    if document.get("schema") != 1 or isinstance(document.get("schema"), bool):
        raise ValueError("夹具 schema 必须为 1")
    cases = document.get("cases")
    if not isinstance(cases, list) or not cases:
        raise ValueError("夹具 cases 必须是非空数组")
    seen = set()
    for index, item in enumerate(cases):
        validate_case(item, index, seen)
    if seen != REQUIRED_IDS:
        missing = sorted(REQUIRED_IDS - seen)
        extra = sorted(seen - REQUIRED_IDS)
        raise ValueError(f"案例覆盖不符，缺少 {missing}，多余 {extra}")
    return document


def validate_case(item, index, seen):
    if not isinstance(item, dict):
        raise ValueError(f"案例 {index} 必须是对象")
    unknown = set(item) - set(REQUIRED_KEYS)
    if unknown:
        raise ValueError(f"案例 {index} 有未识别键：{sorted(unknown)}")
    missing = [key for key in REQUIRED_KEYS if key not in item]
    if missing:
        raise ValueError(f"案例 {index} 缺少必填键：{missing}")
    case_id = item["id"]
    if not isinstance(case_id, str) or not case_id:
        raise ValueError(f"案例 {index} 的 id 无效")
    if case_id in seen:
        raise ValueError(f"案例 id 重复：{case_id}")
    seen.add(case_id)
    if not isinstance(item["tool"], str) or not item["tool"]:
        raise ValueError(f"{case_id} 的 tool 无效")
    if not isinstance(item["inputText"], str):
        raise ValueError(f"{case_id} 的 inputText 必须是字符串")
    reply = item["replyText"]
    if reply is not None and not isinstance(reply, str):
        raise ValueError(f"{case_id} 的 replyText 必须是字符串或 null")
    if item["phase"] not in PHASES:
        raise ValueError(f"{case_id} 的 phase 无效")
    layer = item["expectedLayer"]
    if layer is not None and layer not in LAYERS:
        raise ValueError(f"{case_id} 的 expectedLayer 无效")
    state = item["expectedState"]
    if state not in STATES:
        raise ValueError(f"{case_id} 的 expectedState 无效")
    code = item["expectedCode"]
    if code is not None and code not in CODES:
        raise ValueError(f"{case_id} 的 expectedCode 无效")
    dispatches = item["expectedDispatches"]
    if isinstance(dispatches, bool) or not isinstance(dispatches, int) or dispatches < 0:
        raise ValueError(f"{case_id} 的 expectedDispatches 必须是非负整数")
    if state == "completed" and (layer is not None or code is not None):
        raise ValueError(f"{case_id} 成功时不能带层级或错误码")
    if state == "failed" and (layer != "payload" or code is not None):
        raise ValueError(f"{case_id} 的明确失败只属于已返回的业务载荷")


class OperationContractFixtureTest(unittest.TestCase):
    def test_fixture_schema_coverage_and_old_success_shape(self):
        document = load_document(fixture_path())
        by_id = {}
        for item in document["cases"]:
            self.assertNotIn(item["id"], by_id)
            by_id[item["id"]] = item
        self.assertEqual(set(by_id), REQUIRED_IDS)
        receipt = json.loads(by_id["clean-old-receipt"]["replyText"])
        self.assertEqual(set(receipt), OLD_RECEIPT_KEYS)
        self.assertEqual(receipt["action"], "execute")
        self.assertIs(receipt["undoable"], False)
        self.assertIs(receipt["shizuku"], True)
        self.assertEqual(receipt["mode"], "enhanced")
        self.assertEqual(receipt["bytes"], 4)
        self.assertEqual(receipt["id"], "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        self.assertEqual(receipt["packages"][0]["package"], "example.first")
        completed = {item_id for item_id, item in by_id.items() if item["expectedState"] == "completed"}
        self.assertEqual(completed, {"clean-old-receipt", "install-exit-zero"})
        for item_id, reply in AUDIT_B_REPLIES.items():
            self.assertEqual(by_id[item_id]["replyText"], reply)
            self.assertEqual(by_id[item_id]["tool"], "app_install")
        self.assertEqual(
            json.loads(by_id["clean-interrupt-two"]["inputText"])["packages"],
            ["example.first", "example.second"],
        )
        self.assertEqual(
            json.loads(by_id["clean-duplicate-packages"]["inputText"])["packages"],
            ["example.first", "example.first"],
        )
        self.assertIsNone(by_id["audit-c-control-deadline"]["replyText"])
        self.assertEqual(by_id["audit-c-control-deadline"]["expectedDispatches"], 0)
        self.assertEqual(by_id["tool-error-unsupported"]["expectedLayer"], "tool")
        self.assertEqual(by_id["rpc-error-unsupported"]["expectedLayer"], "rpc")
        self.assertEqual(by_id["tool-error-unsupported"]["expectedCode"], "unsupported")
        self.assertEqual(by_id["rpc-error-unsupported"]["expectedCode"], "unsupported")
        self.assertIsNone(by_id["unknown-response-code"]["expectedCode"])
        unknown = json.loads(json.loads(by_id["unknown-response-code"]["replyText"])["content"][0]["text"])
        self.assertNotIn(unknown["code"], CODES)
        self.assertEqual(by_id["gallery-version-rejected"]["tool"], "media_albums")
        self.assertIn("UNSUPPORTED_GALLERY_VERSION", by_id["gallery-version-rejected"]["replyText"])
        self.assertEqual(by_id["move-trash-lost"]["expectedState"], "uncertain")
        self.assertEqual(by_id["malformed-reply"]["replyText"], '{"exitCode":')
        with self.assertRaises(json.JSONDecodeError):
            json.loads(by_id["malformed-reply"]["replyText"])

    def test_missing_file_and_broken_json_fail(self):
        with self.assertRaises(ValueError):
            load_document(repo_root() / "lib/android/testdata/missing-operation-contract.json")
        with tempfile.TemporaryDirectory() as folder:
            broken = Path(folder) / "operation-contract.json"
            broken.write_text("{", encoding="utf-8")
            with self.assertRaises(ValueError):
                load_document(broken)
            broken.write_bytes(b"\xff")
            with self.assertRaises(ValueError):
                load_document(broken)

    def test_missing_required_key_or_duplicate_id_is_rejected(self):
        document = load_document(fixture_path())
        for index, item in enumerate(document["cases"]):
            for key in REQUIRED_KEYS:
                mutated = json.loads(json.dumps(document))
                del mutated["cases"][index][key]
                with self.assertRaises(ValueError):
                    validate_document(mutated)
        duplicated = json.loads(json.dumps(document))
        duplicated["cases"].append(dict(duplicated["cases"][0]))
        with self.assertRaises(ValueError):
            validate_document(duplicated)
        extra = json.loads(json.dumps(document))
        extra["cases"][0]["note"] = "no"
        with self.assertRaises(ValueError):
            validate_document(extra)


if __name__ == "__main__":
    unittest.main()
