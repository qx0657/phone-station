"""Create a release receipt from local artifacts; never queries a device or secrets."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import stat
import subprocess
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent


def digest(file):
    result = hashlib.sha256()
    with file.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def artifact_receipt(artifact):
    if artifact.is_file():
        return {"artifact": artifact.name, "kind": "file", "size": artifact.stat().st_size,
                "sha256": digest(artifact)}
    if not artifact.is_dir() or artifact.suffix != ".app":
        raise ValueError("artifact must be a regular file or a complete .app directory")
    files = []
    for file in sorted(artifact.rglob("*")):
        mode = file.lstat().st_mode
        item = {"path": file.relative_to(artifact).as_posix(), "mode": stat.S_IMODE(mode)}
        if file.is_symlink():
            item.update(kind="symlink", target=str(file.readlink()))
        elif file.is_file():
            item.update(kind="file", size=file.stat().st_size, sha256=digest(file))
        elif file.is_dir():
            continue
        else:
            raise ValueError("unsupported bundle entry: " + item["path"])
        files.append(item)
    if not (artifact / "Contents/MacOS/PhoneStation").is_file():
        raise ValueError("Mac bundle is missing its main program")
    canonical = json.dumps(files, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    return {"artifact": artifact.name, "kind": "bundle-tree", "files": files,
            "size": sum(item.get("size", 0) for item in files),
            "sha256": hashlib.sha256(canonical).hexdigest()}


def source_versions():
    manifest = ET.parse(ROOT / "lib/android/AndroidManifest.xml").getroot()
    android = manifest.attrib["{http://schemas.android.com/apk/res/android}versionName"]
    mac = plistlib.loads((ROOT / "app/mac/Info.plist").read_bytes())
    return {"android": android, "mac": mac["CFBundleShortVersionString"] + " (" + mac["CFBundleVersion"] + ")", "relay": "6"}


def describe_architecture(artifact):
    target = artifact
    if artifact.is_dir():
        target = artifact / "Contents/MacOS/PhoneStation"
        if not target.is_file():
            raise ValueError("Mac bundle is missing its main program")
    described = subprocess.check_output(["file", "-b", str(target)], text=True).strip()
    if not described:
        raise ValueError("读不到架构")
    return described


def receipt_for(component, artifact):
    fresh = artifact_receipt(artifact)
    if component == "mac" and fresh["kind"] != "bundle-tree":
        raise ValueError("Mac releases require the complete .app directory")
    if component != "mac" and fresh["kind"] != "file":
        raise ValueError("Android and relay releases require a regular file")
    return {
        "schemaVersion": 1,
        "component": component,
        "sourceVersions": source_versions(),
        "architecture": describe_architecture(artifact),
        "deployed": False,
        **fresh,
    }


def verify_receipt(receipt, artifact):
    if not isinstance(receipt, dict) or receipt.get("schemaVersion") != 1:
        raise ValueError("清单版本不对")
    if receipt.get("component") not in {"relay", "android", "mac"}:
        raise ValueError("清单组件不对")
    if receipt.get("sourceVersions") != source_versions():
        raise ValueError("版本不一致")
    if receipt.get("architecture") != describe_architecture(artifact):
        raise ValueError("架构不一致")
    if receipt.get("deployed") is not False:
        raise ValueError("这份清单不能标记成已发布")
    fresh = artifact_receipt(artifact)
    if fresh["sha256"] != receipt.get("sha256") or fresh["kind"] != receipt.get("kind"):
        raise ValueError("摘要不一致")
    if receipt.get("component") == "mac" and fresh["kind"] != "bundle-tree":
        raise ValueError("Mac 发布要完整的 .app 目录")
    if receipt.get("component") != "mac" and fresh["kind"] != "file":
        raise ValueError("Android 和中继发布要普通文件")
    return fresh


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", nargs=2, metavar=("RECEIPT", "ARTIFACT"), help="核对清单里的版本、架构和摘要；不一致就失败")
    parser.add_argument("component", nargs="?", choices=["relay", "android", "mac"])
    parser.add_argument("artifact", nargs="?", type=Path)
    parser.add_argument("output", nargs="?", type=Path)
    args = parser.parse_args()
    if args.verify:
        try:
            receipt = json.loads(Path(args.verify[0]).read_text())
            verify_receipt(receipt, Path(args.verify[1]))
        except (OSError, ValueError, json.JSONDecodeError) as error:
            parser.error(str(error))
        return
    if not args.component or args.artifact is None or args.output is None:
        parser.error("需要 component、artifact 和 output，或 --verify")
    try:
        receipt = receipt_for(args.component, args.artifact)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.error(str(error))
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    dirty = bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT, text=True).strip())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps({
        **receipt,
        "sourceCommit": commit,
        "dirtyWorkingTree": dirty,
    }, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
