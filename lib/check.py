"""Local regressions; all generated products live in a temporary directory."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import os
from pathlib import Path
import platform
import py_compile
import re
import shutil
import subprocess
import sys
import tempfile
import time

from doc_links import check as check_doc_links
from android.websocket_deps import jars as websocket_jars
from android.zxing_deps import jars as zxing_jars

ROOT = Path(__file__).resolve().parent.parent
ALL_SCOPES = ("docs", "go", "python", "java", "mac")
CORE_SCOPES = ("docs", "go", "python", "java")
MAC_TESTS = {
    "StationLocalization": ["StationLocalization"],
    "StationInvite": ["StationInvite"],
    "RemoteEventSession": ["RemoteEventSession"],
    "RemoteScreenSession": ["OperationContract", "ClipboardProtocol", "ScreenVideoProtocol", "RemoteScreenSession"],
    "ScreenVideoProtocol": ["ScreenVideoProtocol"],
    "ReconnectPolicy": ["Reconnect"],
    "AdbCommandLine": ["AdbCommandLine"],
    "CommandSession": ["StationState", "StationRunner", "UsageCounters", "OperationContract", "ClipboardProtocol", "AdbCommandLine", "TerminalLaunch", "CommandSession"],
    "RemoteRelayProfile": ["RemoteRelayProfile", "StationRunner", "UsageCounters"],
    "ClipboardSyncPolicy": ["OperationContract", "ClipboardProtocol"],
    "ClipboardSession": ["OperationContract", "ClipboardProtocol", "ClipboardSession", "UsageCounters"],
    "ClipboardTransport": ["OperationContract", "ClipboardProtocol", "ClipboardSession", "UsageCounters"],
    "DeviceHealthSession": ["OperationContract", "ClipboardProtocol", "DeviceHealthSession"],
    "NotificationSession": ["OperationContract", "ClipboardProtocol", "NotificationProtocol", "NotificationDelivery", "NotificationSession", "NotificationBanner"],
    "NotificationBanner": ["NotificationProtocol", "NotificationBanner"],
    "InstallTask": ["InstallTask"],
    "InstallVerdict": ["OperationContract", "ClipboardProtocol", "InstallVerdict"],
    "StationRunner": ["StationRunner", "UsageCounters"],
    "AdbDeviceStream": ["AdbDeviceStream"],
    "MicrophonePhone": ["MicrophonePhone", "AdbDeviceStream", "PhoneRoster", "StationRunner", "UsageCounters", "OperationContract", "ClipboardProtocol"],
    "MicrophoneSession": ["MicrophoneSession", "MicrophoneAudio", "MicrophonePhone", "AdbDeviceStream", "PhoneRoster", "StationRunner", "UsageCounters", "OperationContract", "ClipboardProtocol"],
    "PairingPrompt": ["PairingPrompt"],
    "UsageCounters": ["UsageCounters", "OperationContract", "ClipboardProtocol"],
    "LocalEventSession": ["OperationContract", "ClipboardProtocol", "LocalEventSession"],
    "DeviceKey": ["DeviceKey", "LocalLinkMac"],
    "PhoneRoster": ["PhoneRoster"],
    "FileShare": ["FileShare"],
    "AdbDirectory": ["AdbDirectory", "AdbDeviceStream", "FileShare"],
    "ScreenRoute": ["ScreenRoute"],
    "ScreenPresentation": ["StationState", "StationRunner", "UsageCounters", "OperationContract", "ClipboardProtocol", "ScreenVideoProtocol", "RemoteScreenSession", "ScreenRoute", "ScreenSession"],
    "CameraSession": ["CameraSession", "StationRunner", "UsageCounters"],
    "PhotoSignals": ["PhotoSignals"],
    "AIProvider": ["OperationContract", "ClipboardProtocol", "AIProvider", "AppClassification", "AISuggestions", "AppGroups"],
    "LibraryStore": ["LibraryStore"],
    "PhotoThumbCache": ["PhotoThumbCache"],
    "PhotoGroups": ["PhotoGroups"],
    "AppIconCache": ["AppIconCache"],
    "FileTransfer": ["FileShare", "FileTransfer"],
    "FileDelivery": ["OperationContract", "FileShare", "FileTransfer", "FileDelivery"],
    "InboxSnapshot": ["OperationContract", "InboxSnapshot"],
    "FolderOpen": ["LibraryStore", "FolderOpen"],
    "FolderCache": ["FolderCache"],
    "FileDrop": ["FileShare", "FileDrop"],
    "PhoneVolume": ["FileShare", "FileDrop", "PhoneVolume"],
    "MtAccess": ["MtAccess"],
    "DesktopPin": ["DesktopPin"],
    "AppUninstall": ["AppUninstall", "AppBatch"],
    "OperationContract": ["OperationContract", "OperationLedger", "PhoneRoster"],
    "OperationEnvelope": ["OperationContract", "ClipboardProtocol"],
    "CleanProtocol": ["OperationContract", "ClipboardProtocol", "CleanProtocol", "CleanSession"],
    "InstallCoordinator": ["OperationContract", "ClipboardProtocol", "FileShare", "InstallVerdict", "InstallCoordinator"],
    # OperationContract supplies FailureLayer, which ClipboardProtocol already uses.
    "GalleryProtocol": ["OperationContract", "GalleryProtocol", "FileShare", "ClipboardProtocol"],
    # OperationContract supplies FailureLayer. ClipboardProtocol is the envelope parser GalleryProtocol calls.
    "GalleryReadState": ["OperationContract", "GalleryProtocol", "GalleryReadState", "FileShare", "ClipboardProtocol", "PhotoGroups"],
}
# Tests with real process/event-loop timers run after heavy compilation finishes
# so CPU saturation does not cause timing jitter.
QUIET_MAC_TESTS = {"MicrophoneSession", "PhoneVolume", "FolderOpen"}
ANDROID_TEST_EXCEPTIONS = (
    {
        "file": "MicrophoneAgentCoreTest.java",
        "reason": "麦克风代理测试在 lib/android/microphone，由独立 javac 编译，不进入平台 APK，也不在 lib/android/test。",
    },
)


def _test_slug(name):
    return re.sub(r"(?<!^)(?=[A-Z])", "-", name).lower()


def mac_test_inventory(tests=None, quiet=None):
    """Files and dependencies for the independent Swift tests. Does not compile."""
    chosen = MAC_TESTS if tests is None else tests
    quiet_names = QUIET_MAC_TESTS if quiet is None else quiet
    mac = ROOT / "app/mac"
    rows = []
    for name, deps in chosen.items():
        files = [item + ".swift" for item in dict.fromkeys(["StationLocalization", *deps, name + "Test"])]
        if tests is None:
            missing = [item for item in files if not (mac / item).is_file()]
            if missing:
                raise ValueError("缺少 Swift 测试依赖：" + " ".join(missing))
        rows.append({
            "name": name,
            "slug": _test_slug(name),
            "test": name + "Test.swift",
            "files": files,
            "quiet": name in quiet_names,
        })
    return rows


def format_mac_inventory(rows=None):
    lines = []
    for row in mac_test_inventory() if rows is None else rows:
        kind = "quiet" if row["quiet"] else "run"
        lines.append(row["slug"] + "\t" + kind + "\t" + " ".join(row["files"]))
    return "\n".join(lines) + "\n"


def require_mac_inventory(rows, present):
    listed = {row["test"] for row in rows} | {"ConnectionStatusTest.swift"}
    actual = set(present)
    if listed != actual:
        raise ValueError("Swift 测试清单未同步：" + " ".join(sorted(listed ^ actual)))


def android_test_inventory(root=None):
    root = ROOT if root is None else Path(root)
    text = (root / "lib/android/build.sh").read_text()
    compiled = re.findall(r'"\$here/test/([A-Za-z0-9]+)\.java"', text)
    ran = re.findall(r"dev\.phonestation\.([A-Za-z0-9]+Test)\b", text)
    discovered = sorted(path.stem for path in (root / "lib/android/test").glob("*Test.java"))
    apk_sources = sorted(
        path.relative_to(root / "lib/android/src").as_posix()
        for path in (root / "lib/android/src").rglob("*.java")
    )
    return {
        "discovered": discovered,
        "compiled": compiled,
        "ran": ran,
        "apkSources": apk_sources,
        "exceptions": [dict(item) for item in ANDROID_TEST_EXCEPTIONS],
    }


def require_android_sets(discovered, compiled, ran, apk_sources, exceptions, microphone_present):
    problems = []
    if list(discovered) != sorted(compiled) or len(compiled) != len(set(compiled)):
        problems.append("编译名单和发现的测试不一致")
    if list(discovered) != sorted(ran) or len(ran) != len(set(ran)):
        problems.append("运行名单和发现的测试不一致")
    leaked = [name for name in apk_sources if name.endswith("Test.java")]
    if leaked:
        problems.append("平台 APK 源码含测试：" + " ".join(leaked))
    if not microphone_present:
        problems.append("缺少麦克风代理测试")
    if any(item.endswith("MicrophoneAgentCoreTest.java") for item in apk_sources):
        problems.append("麦克风代理测试进入了平台源码")
    if not exceptions or any(not item.get("reason") for item in exceptions):
        problems.append("例外没有原因")
    if problems:
        raise ValueError("；".join(problems))


def require_android_inventory(root=None):
    root = ROOT if root is None else Path(root)
    found = android_test_inventory(root)
    require_android_sets(
        found["discovered"], found["compiled"], found["ran"], found["apkSources"],
        found["exceptions"],
        (root / "lib/android/microphone/MicrophoneAgentCoreTest.java").is_file(),
    )
    return found


class CheckFailure(RuntimeError):
    """A failed check step with captured diagnostics."""


def run_step(args, label=None, **kwargs):
    cmd = [str(arg) for arg in args]
    name = label or " ".join(cmd[:4])
    result = subprocess.run(
        cmd,
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=300,
        **kwargs,
    )
    if result.returncode != 0:
        chunks = [part.strip() for part in (result.stdout, result.stderr) if part and part.strip()]
        detail = "\n".join(chunks)
        if len(detail) > 6000:
            detail = detail[-6000:]
        message = f"{name} 失败（退出码 {result.returncode}）"
        if detail:
            message += f"\n{detail}"
        raise CheckFailure(message)
    return result


def agent_docs():
    start, end = "<!-- agent-docs-sync:start -->", "<!-- agent-docs-sync:end -->"
    bodies = []
    for name in ("AGENTS.md", "CLAUDE.md"):
        text = (ROOT / name).read_text()
        if text.count(start) != 1 or text.count(end) != 1 or text.index(start) > text.index(end):
            raise ValueError(f"{name} 的镜像标记不完整")
        bodies.append(text.split(start)[1].split(end)[0])
    if bodies[0] != bodies[1]:
        raise ValueError("AGENTS.md 与 CLAUDE.md 主体不同；先明确方向再同步")
    for skill in (ROOT / ".agents/skills").iterdir():
        if not skill.is_dir():
            continue
        if not (skill / "SKILL.md").is_file():
            raise ValueError(f"缺少 {skill}/SKILL.md")
        for client in (".claude", ".grok"):
            link = ROOT / client / "skills" / skill.name
            if not link.is_symlink() or link.resolve() != skill.resolve():
                raise ValueError(f"{link} 未指向项目 Skill 源码")


def page_subscriptions():
    """每页视图里读到的 station.<会话> 必须出现在该页订阅表或常驻订阅里。

    主窗口看 station.page，设置窗口看 station.settingsPage。bindPage 里两个 switch 的
    observe 按页取并集。菜单栏控制中心和两个窗口的公共外壳只对照常驻订阅。
    """
    mac = ROOT / "app/mac"
    station = (mac / "Station.swift").read_text()
    sessions = set()
    for line in station.splitlines():
        match = re.match(r"\s+(?:let|var) (\w+)\s*(?::\s*([A-Za-z0-9_]+))?(?:\s*=\s*([A-Za-z0-9_]+))?", line)
        if not match:
            continue
        blob = (match.group(2) or "") + (match.group(3) or "")
        if "Session" in blob or blob in {"StationFeedback", "StationAppearance"}:
            sessions.add(match.group(1))
    if not sessions:
        raise ValueError("没有解析到 Station 会话")
    body = station.split("private func bindPage()", 1)[1].split("private func observe", 1)[0]
    switches = list(re.finditer(r"switch (?:page|settingsPage) \{", body))
    if len(switches) != 2:
        raise ValueError("bindPage 应有主窗口和设置窗口两个订阅 switch")
    always = set(re.findall(r"observe\((\w+)\)", body[:switches[0].start()]))
    subscribed = {}
    for index, mark in enumerate(switches):
        end = switches[index + 1].start() if index + 1 < len(switches) else len(body)
        for part in re.split(r"\n\s+case ", body[mark.end():end])[1:]:
            header, _, rest = part.partition(":")
            names = [piece.strip()[1:] for piece in header.split(",") if piece.strip().startswith(".")]
            observed = set(re.findall(r"observe\((\w+)\)", rest))
            for name in names:
                subscribed.setdefault(name, set()).update(observed)
    structs = {}
    for file in mac.glob("*.swift"):
        if file.name.endswith("Test.swift"):
            continue
        text = file.read_text()
        marks = list(re.finditer(r"(?m)^(struct|enum|final class|class|@main|private extension|extension) ([A-Za-z0-9_]+)", text))
        for index, mark in enumerate(marks):
            end = marks[index + 1].start() if index + 1 < len(marks) else len(text)
            structs[mark.group(2)] = text[mark.start():end]

    def reads_of(block):
        seen = []
        reads = set(re.findall(r"station\.([A-Za-z_][A-Za-z0-9_]*)", block)) & sessions
        pending = [name for name in re.findall(r"\b([A-Z][A-Za-z0-9]*)\s*\(", block) if name in structs]
        while pending:
            name = pending.pop()
            if name in seen:
                continue
            seen.append(name)
            chunk = structs[name]
            reads |= set(re.findall(r"station\.([A-Za-z_][A-Za-z0-9_]*)", chunk)) & sessions
            pending.extend(ref for ref in re.findall(r"\b([A-Z][A-Za-z0-9]*)\s*\(", chunk) if ref in structs and ref not in seen)
        return reads

    def without_page_switches(source):
        result = []
        index = 0
        while True:
            start = source.find("switch station.", index)
            if start < 0:
                result.append(source[index:])
                break
            result.append(source[index:start])
            brace = source.find("{", start)
            depth = 0
            cursor = brace
            while cursor < len(source):
                if source[cursor] == "{":
                    depth += 1
                elif source[cursor] == "}":
                    depth -= 1
                    if depth == 0:
                        cursor += 1
                        break
                cursor += 1
            index = cursor
        return "".join(result)

    missing = []
    page_reads = {}
    for file in mac.glob("*.swift"):
        if file.name.endswith("Test.swift"):
            continue
        text = file.read_text()
        for mark in re.finditer(r"switch station\.(?:page|settingsPage)", text):
            for part in re.split(r"\n\s+case ", text[mark.end():])[1:]:
                header, _, rest = part.partition(":")
                pages = [piece.strip()[1:] for piece in header.split(",") if piece.strip().startswith(".")]
                if not pages:
                    continue
                block = rest.split("\n    }", 1)[0]
                found = reads_of(block)
                for page in pages:
                    page_reads.setdefault(page, set()).update(found)
    if set(page_reads) != set(subscribed):
        missing.append("视图与订阅表页面不一致：" + ", ".join(sorted(set(page_reads) ^ set(subscribed))))
    for page, reads in sorted(page_reads.items()):
        gap = reads - always - subscribed.get(page, set())
        if gap:
            missing.append(f"{page} 读了 {', '.join(sorted(gap))}，订阅表没有")
    for name in ("ControlCenter", "StationDialogOverlay"):
        gap = reads_of(structs[name]) - always
        if gap:
            missing.append(f"{name} 读了 {', '.join(sorted(gap))}，常驻订阅没有")
    for name in ("WorkstationView", "SettingsView"):
        gap = (set(re.findall(r"station\.([A-Za-z_][A-Za-z0-9_]*)", without_page_switches(structs[name]))) & sessions) - always
        if gap:
            missing.append(f"{name} 外壳读了 {', '.join(sorted(gap))}，常驻订阅没有")
    if missing:
        raise ValueError("页面订阅表与视图不一致：" + "；".join(missing))
    return len(subscribed)


def parse_scopes(values):
    selected = set()
    for raw in values or []:
        for part in raw.split(","):
            name = part.strip()
            if not name:
                continue
            if name not in ALL_SCOPES:
                raise ValueError(f"未知的 --scope: {name}（可选：{', '.join(ALL_SCOPES)}）")
            selected.add(name)
    return selected


def scopes_for_paths(paths):
    """Map repo-relative changed file paths to affected check scopes conservatively."""
    selected = set()
    for raw in paths:
        path = str(raw).replace("\\", "/").lstrip("./")
        if not path:
            continue
        if path in {
            "lib/android/testdata/operation-contract.json",
            "lib/test_operation_contract.py",
        }:
            selected |= {"python", "java", "go", "mac"}
            continue
        if path in {"lib/check.py", "scripts/check.sh", ".github/workflows/check.yml", "lib/doc_links.py"}:
            return set(ALL_SCOPES)
        if path.startswith("app/i18n/"):
            selected |= {"python", "java", "mac"}
            if path.endswith(".md"):
                selected.add("docs")
            continue
        if path.startswith("app/mac/"):
            selected |= {"docs", "mac"}
            continue
        if path.startswith(("lib/android/src/", "lib/android/test/", "lib/android/microphone/")):
            selected.add("java")
            if path.endswith((".sh", ".py")):
                selected |= {"docs", "python"}
            continue
        if path.startswith(("lib/android/terminal/", "lib/android/screen/")):
            selected.add("go")
            continue
        if path.startswith(("lib/remote-gateway/", "lib/link/", "lib/stationd/", "server/relay/")):
            selected |= {"go", "python"}
            if path.endswith((".md", ".sh", ".py")):
                selected.add("docs")
            continue
        if path.startswith("scripts/"):
            selected |= {"docs", "python"}
            if path in {"scripts/build-mac-app.sh", "scripts/build-microphone-driver.sh"}:
                selected.add("mac")
            continue
        if path.startswith(("lib/", ".agents/", ".claude/", ".grok/")):
            if path.endswith(".md"):
                selected.add("docs")
            else:
                selected |= {"docs", "python"}
                if path.startswith("lib/android/"):
                    selected.add("java")
            continue
        if path.endswith(".md") or path.startswith("docs/"):
            selected.add("docs")
            continue
        return set(ALL_SCOPES)
    return selected


def git_changed_paths(root=ROOT):
    result = subprocess.run(
        ["git", "status", "--porcelain=v1", "-z"],
        cwd=root,
        capture_output=True,
        check=True,
        timeout=30,
    )
    entries = result.stdout.split(b"\0")
    paths = []
    index = 0
    while index < len(entries):
        entry = entries[index]
        index += 1
        if not entry:
            continue
        status = entry[:2].decode("utf-8", errors="replace")
        path = entry[3:].decode("utf-8", errors="surrogateescape")
        paths.append(path)
        if "R" in status or "C" in status:
            if index < len(entries) and entries[index]:
                paths.append(entries[index].decode("utf-8", errors="surrogateescape"))
                index += 1
    return paths


def resolve_scopes(args):
    if args.scope and args.changed:
        raise ValueError("--scope 与 --changed 不能同时使用")
    if args.scope:
        selected = parse_scopes(args.scope)
        if not selected:
            raise ValueError("--scope 不能为空")
        if args.core and "mac" in selected:
            raise ValueError("--core 不能与 --scope mac 同时使用")
        return [s for s in ALL_SCOPES if s in selected]
    if args.changed:
        selected = scopes_for_paths(git_changed_paths())
        if args.core:
            selected.discard("mac")
        return [s for s in ALL_SCOPES if s in selected]
    return list(CORE_SCOPES if args.core else ALL_SCOPES)


def drain_futures(futures):
    """Wait for futures and fail fast with the first error."""
    pending = set(futures)
    try:
        for future in as_completed(pending):
            future.result()
    except Exception:
        for future in pending:
            future.cancel()
        raise


def main():
    started = time.perf_counter()
    parser = argparse.ArgumentParser(description="本机回归检查：文档、语法、Python、Java、Go race、Swift；不操作手机。")
    parser.add_argument("--core", action="store_true", help="仅运行跨平台检查，明确跳过 Swift 编译和测试")
    parser.add_argument("--scope", action="append", help="仅运行指定分层（可逗号分隔或重复）：docs,go,python,java,mac")
    parser.add_argument("--changed", action="store_true", help="按当前 git 工作区改动自动选择受影响的分层（提交前与 CI 仍以全量为准）")
    parser.add_argument("-j", "--jobs", type=int, default=0, help="并发任务数（默认按 CPU 核数自动选择）")
    parser.add_argument("--inventory", action="store_true", help="只打印独立 Swift 测试的文件和依赖，不编译")
    args = parser.parse_args()
    if args.inventory:
        if args.core or args.scope or args.changed:
            parser.error("--inventory 只输出文件和依赖")
        sys.stdout.write(format_mac_inventory())
        return
    if args.jobs < 0:
        parser.error("--jobs 必须为正整数")
    try:
        scopes = resolve_scopes(args)
    except (ValueError, subprocess.SubprocessError) as error:
        parser.error(str(error))

    if not scopes:
        print("工作区无未提交改动；无需增量检查（完整检查请运行 ./scripts/check.sh）。", flush=True)
        return

    scope_set = set(scopes)
    if "mac" in scope_set and platform.system() != "Darwin":
        parser.error("完整检查需要 macOS；其他平台用 --core")

    java_home = os.environ.get("JAVA_HOME")
    if not java_home and Path("/opt/homebrew/opt/openjdk/bin/javac").is_file():
        java_home = "/opt/homebrew/opt/openjdk"
    if java_home:
        os.environ["PATH"] = str(Path(java_home) / "bin") + os.pathsep + os.environ["PATH"]

    required_tools = set()
    if "docs" in scope_set:
        required_tools.add("zsh")
    if "go" in scope_set:
        required_tools.add("go")
    if "python" in scope_set:
        required_tools |= {"zsh", "go", "keytool"}
    if "java" in scope_set:
        required_tools |= {"javac", "java"}
    if "mac" in scope_set:
        required_tools.add("xcrun")
    for tool in ("zsh", "go", "javac", "java", "keytool", "xcrun"):
        if tool in required_tools and not shutil.which(tool):
            parser.error(f"缺少 {tool}，请按 README 的本机检查说明安装")

    swift = ""
    sdk = ""
    if "mac" in scope_set:
        sdk_version = subprocess.check_output(["xcrun", "--show-sdk-version"], text=True).strip()
        if int(sdk_version.split(".")[0]) < 26:
            parser.error("完整 Mac 检查需要 macOS 26 或更新 SDK；用 DEVELOPER_DIR 选择兼容的 Xcode/Command Line Tools，或用 --core 仅验证跨平台部分")
        swift = subprocess.check_output(["xcrun", "--find", "swiftc"], text=True).strip()
        sdk = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()

    cpu_count = os.cpu_count() or 4
    workers = args.jobs if args.jobs > 0 else min(cpu_count, 12)
    full_swift_j = str(max(1, (args.jobs if args.jobs > 0 else cpu_count) // 2))
    if len(scopes) < len(ALL_SCOPES) and not args.core:
        print(f"分层检查：{', '.join(scopes)}（并发 {workers}）", flush=True)

    os.environ["PYTHONDONTWRITEBYTECODE"] = "1"
    with tempfile.TemporaryDirectory(prefix="phone-station-check-") as temp:
        work = Path(temp)

        # Wave 0: fast static & syntax checks (fail fast before heavy builds).
        if "docs" in scope_set:
            agent_docs()
            print(f"页面订阅表 {page_subscriptions()} 页通过", flush=True)
            print(f"Markdown 文件与锚点 {check_doc_links(ROOT)} 份通过", flush=True)
            sh_files = []
            for name in ("scripts", "lib", ".agents", "server"):
                directory = ROOT / name
                sh_files.extend(sorted(directory.rglob("*.sh")))
                for source in sorted(directory.rglob("*.py")):
                    py_compile.compile(str(source), cfile=str(work / "syntax.pyc"), doraise=True)
            with ThreadPoolExecutor(max_workers=workers) as syntax_pool:
                drain_futures([
                    syntax_pool.submit(run_step, ["zsh", "-n", source], f"zsh -n {source.relative_to(ROOT)}")
                    for source in sh_files
                ])
            print("文档镜像、Skill 入口与脚本语法通过", flush=True)

        # Pre-check Swift test manifest before spawning heavy work.
        mac = ROOT / "app/mac"
        expected_mac_tests = set()
        mac_sources = []
        if "mac" in scope_set:
            inventory_rows = mac_test_inventory()
            actual_mac_tests = {file.name for file in mac.glob("*Test.swift")}
            require_mac_inventory(inventory_rows, actual_mac_tests)
            expected_mac_tests = {row["test"] for row in inventory_rows} | {"ConnectionStatusTest.swift"}
            mac_sources = sorted(
                file for file in mac.glob("*.swift")
                if not file.name.endswith("Test.swift") and file.name != "MakeIcon.swift"
            )

        # Wave 1: run Go, Python, Java, C driver, and Swift small test builds/runs in parallel.
        gateway = work / "phone-relay-gateway"
        base_env = dict(os.environ, PHONE_STATION_TEST_GATEWAY=str(gateway), PHONE_TEST_ROOT=str(ROOT))
        go_futures = []
        py_futures = []
        java_futures = []
        swift_small_futures = []
        quiet_binaries = []
        py_tests = []
        java_tests = []

        with ThreadPoolExecutor(max_workers=workers) as pool:
            # Build gateway first when Python tests need it (so test_mcp_pair.py unblocks immediately).
            gateway_future = None
            if "go" in scope_set or "python" in scope_set:
                gateway_future = pool.submit(
                    run_step,
                    ["go", "-C", ROOT / "lib/remote-gateway", "build", "-o", gateway, "."],
                    "go build phone-relay-gateway",
                )
                go_futures.append(gateway_future)

            if "go" in scope_set:
                terminal_env = {**os.environ, "GOOS": "android", "GOARCH": "arm64", "CGO_ENABLED": "0"}
                for mod in ("lib/remote-gateway", "lib/link", "server/relay", "lib/android/terminal", "lib/android/screen", "lib/stationd"):
                    go_futures.append(pool.submit(
                        run_step,
                        ["go", "-C", ROOT / mod, "test", "-race", "./..."],
                        f"go test -race {mod}",
                    ))
                go_futures.append(pool.submit(
                    run_step,
                    ["go", "-C", ROOT / "lib/remote-gateway", "test", "-race", "-tags", "relaycontract",
                     "-run", "^(TestRelayContractHarness|TestRepositoryRelayContract)$", "."],
                    "go test relaycontract",
                ))
                go_futures.append(pool.submit(
                    run_step,
                    ["go", "-C", ROOT / "lib/android/terminal", "build", "-trimpath", "-o", work / "terminal-arm64", "."],
                    "go build terminal-arm64",
                    env=terminal_env,
                ))
                go_futures.append(pool.submit(
                    run_step,
                    ["go", "-C", ROOT / "lib/android/screen", "build", "-trimpath", "-o", work / "screen-arm64", "."],
                    "go build screen-arm64",
                    env=terminal_env,
                ))
                go_futures.append(pool.submit(
                    run_step,
                    ["go", "-C", ROOT / "lib/android/screen", "build", "-trimpath", "-o", work / "microphone-arm64", "./cmd/microphone"],
                    "go build microphone-arm64",
                    env=terminal_env,
                ))

            if "python" in scope_set:
                py_tests = sorted((ROOT / "lib").rglob("test_*.py")) + sorted((ROOT / ".agents").rglob("test_*.py"))

                def run_py(test_path, wait_gateway=False):
                    if wait_gateway and gateway_future is not None:
                        gateway_future.result()
                    run_step([sys.executable, test_path], f"python {test_path.relative_to(ROOT)}", env=base_env)

                for test in py_tests:
                    py_futures.append(pool.submit(run_py, test, test.name == "test_mcp_pair.py"))

            if "java" in scope_set:
                java_cp = os.pathsep.join(str(p) for p in [*websocket_jars(), *zxing_jars()])
                java_tests = sorted((ROOT / "lib/android/test").glob("*Test.java"))
                javac_main = pool.submit(
                    run_step,
                    ["javac", "--release", "17", "-classpath", java_cp, "-sourcepath", ROOT / "lib/android/src", "-d", work / "java", *java_tests],
                    "javac android tests",
                )
                mic_agent = ROOT / "lib/android/microphone"
                javac_mic = pool.submit(
                    run_step,
                    ["javac", "--release", "17", "-d", work / "mic-agent", mic_agent / "MicrophoneAgentCore.java", mic_agent / "MicrophoneAgentCoreTest.java"],
                    "javac MicrophoneAgentCoreTest",
                )

                def run_java_test(test_path):
                    javac_main.result()
                    run_step(
                        ["java", "-cp", str(work / "java") + os.pathsep + java_cp, "dev.phonestation." + test_path.stem],
                        f"java {test_path.stem}",
                    )

                def run_mic_java():
                    javac_mic.result()
                    run_step(["java", "-cp", str(work / "mic-agent"), "MicrophoneAgentCoreTest"], "java MicrophoneAgentCoreTest")

                java_futures.append(javac_main)
                java_futures.append(javac_mic)
                for test in java_tests:
                    java_futures.append(pool.submit(run_java_test, test))
                java_futures.append(pool.submit(run_mic_java))

            if "mac" in scope_set:
                driver = mac / "microphone"
                cs_binary = work / "ConnectionStatusTest"
                full_command = [
                    swift, "-parse-as-library", "-swift-version", "5",
                    "-target", platform.machine() + "-apple-macosx14.0", "-sdk", sdk,
                    "-j", full_swift_j,
                ]
                for framework in ("SwiftUI", "AppKit", "CoreServices", "ServiceManagement", "QuartzCore", "AVFoundation", "ImageIO", "UserNotifications", "Security", "CryptoKit", "CoreAudio"):
                    full_command += ["-framework", framework]

                # Start the two full Mac builds early so they overlap with Go/Python/Java/small tests.
                cs_build = pool.submit(
                    run_step,
                    [*full_command, *[file for file in mac_sources if file.name != "PhoneStationApp.swift"],
                     mac / "ConnectionStatusTest.swift", "-o", cs_binary],
                    "swiftc ConnectionStatusTest",
                )
                swift_small_futures.append(cs_build)
                swift_small_futures.append(pool.submit(
                    run_step,
                    [*full_command, *mac_sources, "-o", work / "PhoneStation"],
                    "swiftc PhoneStation",
                ))
                quiet_binaries.append(("ConnectionStatusTest", cs_build, cs_binary))

                def run_c_driver():
                    run_step(
                        ["xcrun", "clang", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter",
                         "-framework", "CoreFoundation", "-framework", "CoreAudio",
                         driver / "Driver.c", driver / "PCMBuffer.c", driver / "DriverTest.c",
                         "-o", work / "MicrophoneDriverTest"],
                        "clang MicrophoneDriverTest",
                    )
                    run_step([work / "MicrophoneDriverTest"], "MicrophoneDriverTest")

                swift_small_futures.append(pool.submit(run_c_driver))

                swift_base = [
                    swift, "-parse-as-library", "-swift-version", "5",
                    "-target", platform.machine() + "-apple-macosx14.0", "-sdk", sdk,
                ]
                small_frameworks = [
                    "-framework", "AppKit", "-framework", "ImageIO", "-framework", "CoreServices", "-framework", "CoreAudio", "-framework", "UserNotifications",
                    "-framework", "Security", "-framework", "CryptoKit",
                ]

                def build_and_maybe_run_swift(name, dep_sources):
                    binary = work / (name + "Test")
                    run_step(
                        [*swift_base, *small_frameworks,
                         *[mac / (source + ".swift") for source in dict.fromkeys(["StationLocalization", *dep_sources])],
                         mac / (name + "Test.swift"), "-o", binary],
                        f"swiftc {name}Test",
                    )
                    if name not in QUIET_MAC_TESTS:
                        run_step([binary], f"{name}Test")
                    return binary

                for name, dep_sources in MAC_TESTS.items():
                    fut = pool.submit(build_and_maybe_run_swift, name, dep_sources)
                    swift_small_futures.append(fut)
                    if name in QUIET_MAC_TESTS:
                        quiet_binaries.append((f"{name}Test", fut, work / (name + "Test")))

            drain_futures([*go_futures, *py_futures, *java_futures, *swift_small_futures])

        if "go" in scope_set:
            print("Go 6 模块 race、Android 交叉编译与中继合约通过", flush=True)
        if "python" in scope_set:
            print(f"Python 测试 {len(py_tests)} 个通过", flush=True)
        if "java" in scope_set:
            print(f"Java 测试 {len(java_tests) + 1} 个通过", flush=True)

        # Wave 2: run timing-sensitive Mac tests on quiet CPU after all compilations finish.
        if "mac" in scope_set:
            quiet_targets = [(label, binary) for label, _, binary in quiet_binaries]
            with ThreadPoolExecutor(max_workers=min(len(quiet_targets), workers)) as quiet_pool:
                drain_futures([
                    quiet_pool.submit(run_step, [binary], label)
                    for label, binary in quiet_targets
                ])

        elapsed = time.perf_counter() - started
        if "mac" in scope_set and len(scopes) == len(ALL_SCOPES):
            print(f"全部检查通过；Swift 测试 {len(expected_mac_tests)} 个及 Mac 全量源码编译通过（耗时 {elapsed:.1f}s）。", flush=True)
        elif args.core and len(scopes) == len(CORE_SCOPES):
            print(f"跨平台检查通过；--core 未验证 Swift（耗时 {elapsed:.1f}s）。", flush=True)
        else:
            print(f"分层检查通过：{', '.join(scopes)}（耗时 {elapsed:.1f}s）。", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, CheckFailure, py_compile.PyCompileError, subprocess.SubprocessError) as error:
        sys.exit(f"检查失败：{error}")
