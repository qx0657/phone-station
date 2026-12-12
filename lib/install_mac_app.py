"""重新打包、归档旧版、替换安装并重启 Mac 手机工位应用。"""
import argparse
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import time
import uuid

import archive_mac_app as archive
from release_manifest import artifact_receipt

DEFAULT_TARGET = Path("/Applications/手机工位.app")
DEFAULT_BACKUP_DIR = Path.home() / "Library/Application Support/Phone Station/Backups"


def repo_root():
    return Path(__file__).resolve().parent.parent


def default_source(root=None):
    return (root or repo_root()) / "build/.phone-station/手机工位.app"


def running_processes(app):
    """返回可执行路径位于目标 .app 目录内的 (pid, comm) 列表。"""
    # comm deliberately excludes command arguments, which can contain credentials.
    output = subprocess.check_output(["ps", "-axo", "pid=,comm="], text=True, errors="replace")
    prefix = str(app.resolve()) + "/"
    current_pid = os.getpid()
    matches = []
    for line in output.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        parts = stripped.split(None, 1)
        if len(parts) != 2:
            continue
        try:
            pid = int(parts[0])
        except ValueError:
            continue
        comm = parts[1].strip()
        if pid != current_pid and comm.startswith(prefix):
            matches.append((pid, comm))
    return matches


def _send_signal(pids, sig):
    for pid in pids:
        try:
            os.kill(pid, sig)
        except ProcessLookupError:
            pass


def _wait_stopped(app, timeout, poll_interval=0.1):
    deadline = time.monotonic() + timeout
    while True:
        remaining = running_processes(app)
        if not remaining:
            return []
        if time.monotonic() >= deadline:
            return remaining
        time.sleep(poll_interval)


def stop_installed(app, app_grace=2.0, helper_grace=3.0, kill_grace=3.0, poll_interval=0.1):
    """按路径前缀退出目标 .app 的主程序与随包进程，不触碰手机端或无关进程。"""
    remaining = running_processes(app)
    if not remaining:
        return []
    stopped = []
    main_exec = str((app.resolve() / "Contents/MacOS/PhoneStation"))
    main_pids = [pid for pid, comm in remaining if comm == main_exec]
    if main_pids:
        _send_signal(main_pids, signal.SIGTERM)
        stopped.extend(main_pids)
        remaining = _wait_stopped(app, app_grace, poll_interval=poll_interval)
    if remaining:
        other_pids = [pid for pid, _ in remaining]
        _send_signal(other_pids, signal.SIGTERM)
        stopped.extend(pid for pid in other_pids if pid not in stopped)
        remaining = _wait_stopped(app, helper_grace, poll_interval=poll_interval)
    if remaining:
        force_pids = [pid for pid, _ in remaining]
        _send_signal(force_pids, signal.SIGKILL)
        stopped.extend(pid for pid in force_pids if pid not in stopped)
        remaining = _wait_stopped(app, kill_grace, poll_interval=poll_interval)
    if remaining:
        names = ", ".join(f"{pid}:{Path(comm).name}" for pid, comm in remaining)
        raise ValueError(f"旧包进程未能退出（{names}），已中止替换")
    return stopped


def bundle_version(app):
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    short = str(info.get("CFBundleShortVersionString", "")).strip()
    build = str(info.get("CFBundleVersion", "")).strip()
    return f"{short} ({build})" if short and build else (short or build or "unknown")


def verify_codesign(app):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)


def install(
    target=DEFAULT_TARGET,
    source=None,
    backup_dir=DEFAULT_BACKUP_DIR,
    skip_build=False,
    launch=True,
    root=None,
):
    root_path = Path(root).resolve() if root is not None else repo_root()
    source_app = Path(source).expanduser().absolute() if source is not None else default_source(root_path)
    target_app = Path(target).expanduser().absolute()
    archive_dir = Path(backup_dir).expanduser().absolute()

    if target_app.suffix != ".app":
        raise ValueError("安装目标必须是 .app 路径：" + str(target_app))
    if target_app.exists():
        archive.validate(target_app)

    if not skip_build:
        subprocess.run([str(root_path / "scripts/build-mac-app.sh")], check=True)

    archive.validate(source_app)
    if target_app.exists() and source_app.resolve() == target_app.resolve():
        raise ValueError("源包与安装目标相同，拒绝覆盖：" + str(target_app))
    if not target_app.exists() and source_app.parent.resolve() == target_app.parent.resolve() and source_app.name == target_app.name:
        raise ValueError("源包与安装目标相同，拒绝覆盖：" + str(target_app))

    verify_codesign(source_app)
    expected = artifact_receipt(source_app)

    target_app.parent.mkdir(parents=True, exist_ok=True)
    # Stage and verify on the target filesystem before stopping or archiving the running bundle.
    # Keep staging directory without .app suffix so no hidden .app ever appears in /Applications.
    stage_dir = target_app.parent / f".phone-station-install-{os.getpid()}-{uuid.uuid4().hex[:8]}"
    stage_dir.mkdir(mode=0o700)
    archived_zip = None
    stopped_pids = []
    try:
        staged_app = stage_dir / target_app.name
        subprocess.run(["ditto", str(source_app), str(staged_app)], check=True)
        verify_codesign(staged_app)
        if artifact_receipt(staged_app) != expected:
            raise ValueError("复制后的应用包摘要与构建产物不一致，已中止安装")

        if target_app.exists():
            stopped_pids = stop_installed(target_app)
            archived_zip = archive.archive(target_app, archive_dir)

        staged_app.rename(target_app)
    finally:
        shutil.rmtree(stage_dir, ignore_errors=True)

    verify_codesign(target_app)
    installed = artifact_receipt(target_app)
    if installed != expected:
        raise ValueError("安装目录整包摘要校验失败：" + str(target_app))

    if launch:
        subprocess.run(["open", str(target_app)], check=True)

    return {
        "version": bundle_version(target_app),
        "source": str(source_app),
        "target": str(target_app),
        "sha256": installed["sha256"],
        "size": installed["size"],
        "archived": str(archived_zip) if archived_zip is not None else "",
        "stopped": stopped_pids,
        "launched": bool(launch),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--target",
        type=Path,
        default=DEFAULT_TARGET,
        help="安装目标路径，默认 /Applications/手机工位.app",
    )
    parser.add_argument(
        "--source",
        type=Path,
        default=None,
        help="构建产物 .app 路径，默认 build/.phone-station/手机工位.app",
    )
    parser.add_argument(
        "--archive-dir",
        type=Path,
        default=DEFAULT_BACKUP_DIR,
        help="旧包归档目录，默认 ~/Library/Application Support/Phone Station/Backups",
    )
    parser.add_argument(
        "--skip-build",
        action="store_true",
        help="跳过重新打包，直接替换安装已有构建产物",
    )
    parser.add_argument(
        "--no-launch",
        action="store_true",
        help="安装并校验完成后不自动启动应用",
    )
    args = parser.parse_args()
    try:
        result = install(
            target=args.target,
            source=args.source,
            backup_dir=args.archive_dir,
            skip_build=args.skip_build,
            launch=not args.no_launch,
        )
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, str(error) + "\n")

    if result["archived"]:
        print("旧包已归档：" + result["archived"], flush=True)
    print(f"已安装：手机工位 {result['version']} -> {result['target']}", flush=True)
    print(f"整包 SHA-256：{result['sha256']}（{result['size']} 字节）", flush=True)
    if result["launched"]:
        print("已重新启动应用。无线 adb 若报 No route to host，下一次 connect.sh 会在设备列表为空时重启 adb 再连。", flush=True)


if __name__ == "__main__":
    main()
