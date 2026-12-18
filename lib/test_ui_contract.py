"""Check declared UI copy and solid color pairs.

This does not open a window, start VoiceOver or TalkBack, or talk to a phone.
A label in source is not a screen-reader pass.
"""
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parent.parent

PAGES = (
    "overview", "screen", "files", "relay",
    "peripherals", "ai", "commands", "activity", "discover", "editCommand",
    "connection", "stationPair", "remoteRelay", "features", "remotePermissions",
    "settingsGeneral", "about",
)
LABELS = {
    "complete": "已完成",
    "failed": "失败",
    "running": "进行中",
    "unknown": "结果未知",
    "requested": "已请求",
    "partial": "部分完成",
    "canceled": "已取消",
    "expired": "已过期",
}
ANDROID_SURFACES = (
    "首页页签", "能力页签", "活动页签", "侧边栏", "通知选择", "权限", "分享", "活动详情", "确认弹窗",
    "发送确认", "配对", "应用选择", "快捷操作", "活动返回",
)


def linear(channel):
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def contrast(foreground, background):
    def luminance(color):
        red, green, blue = color
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)

    light, dark = sorted((luminance(foreground), luminance(background)))
    return (dark + 0.05) / (light + 0.05)


def component(text):
    text = text.replace(" ", "")
    if "/" in text:
        left, right = text.split("/", 1)
        return float(left) / float(right)
    return float(text)


def rgb(match):
    return tuple(component(match.group(index)) for index in range(1, 4))


COLOR = re.compile(
    r"srgbRed:\s*([0-9.]+(?:\s*/\s*[0-9.]+)?)\s*,\s*green:\s*([0-9.]+(?:\s*/\s*[0-9.]+)?)\s*,\s*blue:\s*([0-9.]+(?:\s*/\s*[0-9.]+)?)"
)


def palette():
    source = (ROOT / "app/mac/StationWidgets.swift").read_text()
    body = source.split("enum StationPalette {", 1)[1].split("private static func dynamic", 1)[0]
    found = {}
    for name, block in re.findall(r"static let (\w+) = (.*?)(?=\n    static let |\Z)", body, re.S):
        colors = [rgb(item) for item in COLOR.finditer(block)]
        if len(colors) >= 2:
            found[name] = {"dark": colors[0], "light": colors[1]}
        elif "Color(white:" in block:
            white = float(re.search(r"Color\(white:\s*([0-9.]+)\)", block).group(1))
            found[name] = {"dark": (white, white, white), "light": (white, white, white)}
    return found


def android_colors(path):
    text = (ROOT / path).read_text()
    return {
        name: tuple(int(hex_color[index:index + 2], 16) / 255 for index in (0, 2, 4))
        for name, hex_color in re.findall(r'<color name="(\w+)">#(?:[0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})</color>', text)
    }


class UiContractTests(unittest.TestCase):
    def test_catalog_slots_and_state_words(self):
        seen = set()
        catalog = json.loads((ROOT / "app/i18n/en.json").read_text(), object_pairs_hook=lambda pairs: pairs)
        entries = {}
        for key, value in catalog:
            self.assertNotIn(key, seen, key)
            seen.add(key)
            self.assertTrue(key and value, key)
            slots = set(re.findall(r"\{(\d+)\}", key))
            self.assertEqual(slots, set(re.findall(r"\{(\d+)\}", value)), key)
            self.assertEqual(slots, {str(index) for index in range(len(slots))}, key)
            entries[key] = value
        for label in (*LABELS.values(), "待核实", "未执行", "核对", "取消"):
            self.assertIn(label, entries)
            self.assertNotEqual(entries[label].lower(), "retry")
        self.assertNotIn("retry", entries["结果未知"].lower())
        self.assertNotIn("retry", entries["待核实"].lower())
        self.assertNotEqual(entries["核对"], "Retry")

    def test_state_actions_do_not_retry_unknown_work(self):
        activity = (ROOT / "app/mac/ActivityList.swift").read_text()
        for code, label in LABELS.items():
            self.assertIn(f'case "{code}": state = "{label}"', activity)
        self.assertNotIn("重试", activity)

    def test_declared_solid_pairs_meet_text_contrast(self):
        colors = palette()
        mac_pairs = (
            ("primaryActionForeground", "primaryActionBackground"),
            ("secondaryInk", "tile"),
            ("caution", "tile"),
            ("recording", "tile"),
            ("deviceInk", "deviceSurface"),
        )
        for foreground, background in mac_pairs:
            for theme in ("dark", "light"):
                ratio = contrast(colors[foreground][theme], colors[background][theme])
                self.assertGreaterEqual(ratio, 4.5, f"{foreground} on {background} {theme} {ratio:.2f}")
        dialog = (ROOT / "app/mac/StationDialog.swift").read_text()
        found = COLOR.search(dialog)
        self.assertIsNotNone(found)
        dark_ink = rgb(found)
        self.assertGreaterEqual(contrast(dark_ink, colors["recording"]["dark"]), 4.5)
        self.assertGreaterEqual(contrast((1, 1, 1), colors["recording"]["light"]), 4.5)
        named = (
            ("note_text", "card"), ("note_text", "page"), ("note_text", "connection_strip"),
            ("muted", "card"), ("muted", "page"), ("note_muted", "card"),
            ("error", "card"), ("error", "page"), ("waiting", "card"), ("waiting", "page"),
            ("on_held", "held"), ("emphasis", "card"), ("emphasis", "page"),
        )
        blank = (
            ("error", "rose"), ("waiting", "soft"), ("emphasis", "leaf"),
            ("note_text", "well"), ("note_text", "lift"), ("muted", "nav"),
            ("emphasis", "nav"), ("note_text", "rose"), ("muted", "rose"),
        )
        for path in ("lib/android/res/values/colors.xml", "lib/android/res/values-night/colors.xml"):
            theme = android_colors(path)
            self.assertGreaterEqual(contrast(theme["muted"], theme["page"]), 3.0, f"{path} outline")
            self.assertGreaterEqual(contrast(theme["track"], theme["page"]), 3.0, f"{path} track")
            for foreground, background in named + blank:
                ratio = contrast(theme[foreground], theme[background])
                self.assertGreaterEqual(ratio, 4.5, f"{path} {foreground} on {background} {ratio:.2f}")

    def test_acceptance_lists_pages_without_calling_a_walk_passed(self):
        source = (ROOT / "app/mac/StationState.swift").read_text()
        body = source.split("enum StationPage", 1)[1].split("var title", 1)[0]
        pages = re.findall(r"case (\w+)", body)
        self.assertEqual(pages, list(PAGES))
        document = (ROOT / "docs/ui-acceptance.md").read_text()
        for page in pages:
            self.assertIn(f"`{page}`", document)
        for surface in ANDROID_SURFACES:
            self.assertIn(surface, document)
        self.assertIn("读屏结论：未验证", document)
        self.assertIn("没有打开应用窗口", document)
        for phrase in ("VoiceOver 通过", "TalkBack 通过"):
            for match in re.finditer(re.escape(phrase), document):
                window = document[max(0, match.start() - 40):match.end()]
                self.assertRegex(window, r"不能|未验证|没有|不得|不可", phrase)
        chrome = (ROOT / "lib/android/src/dev/phonestation/StationChrome.java").read_text()
        self.assertIn("static final int touch = 48", chrome)
        dialog = (ROOT / "app/mac/StationDialog.swift").read_text()
        self.assertIn('focused = choices.isEmpty ? "cancel" : selected', dialog)

    def test_shared_mac_design_scale(self):
        design = (ROOT / "app/mac/StationDesign.swift").read_text()
        for expected in (
            "case .deviceTitle: return 28",
            "case .pageTitle: return 24",
            "case .subpageTitle: return 18",
            "case .sectionTitle: return 15",
            "case .body, .bodyMedium, .bodyStrong, .codeAddress: return 13",
            "case .label, .caption, .code: return 12",
            "case .micro, .microStrong: return 11",
            "static let pageHorizontal: CGFloat = 28",
            "static let rowMinHeight: CGFloat = 40",
            "static let rowInsetLeading: CGFloat = 44",
            "static let controlCenterWidth: CGFloat = 360",
        ):
            self.assertIn(expected, design)
        raw_text_font = re.compile(
            r"\.font\(\.(?:largeTitle|title2|title3|title|headline|subheadline|body|callout|footnote|caption2|caption)\b"
        )
        skip = {"StationDesign.swift", "MakeIcon.swift", "FileDrag.swift"}
        for path in sorted((ROOT / "app/mac").glob("*.swift")):
            if path.name in skip or path.name.endswith("Test.swift"):
                continue
            text = path.read_text()
            self.assertNotIn(".stationFont(", text, f"{path.name} bypasses StationType")
            self.assertIsNone(raw_text_font.search(text), f"{path.name} uses raw SwiftUI text font")
            lines = text.splitlines()
            for index, line in enumerate(lines):
                if ".font(.system(" not in line:
                    continue
                context = "\n".join(lines[max(0, index - 2):index + 1])
                self.assertIn("Image(systemName:", context, f"{path.name}:{index + 1} uses raw .font(.system) outside SF Symbol")

    def test_shared_android_chrome_metrics(self):
        chrome = (ROOT / "lib/android/src/dev/phonestation/StationChrome.java").read_text()
        for expected in (
            "static final int pagePad = 18;",
            "static final int cardGap = 12;",
            "static final int cardPad = 16;",
            "static final int dialogPad = 20;",
            "static final int heroSp = 26;",
            "static final int pageTitleSp = 22;",
            "static final int titleSp = 20;",
            "static final int bodySp = 16;",
            "static final int captionSp = 14;",
            "static final int codeSp = 13;",
            "static final int microSp = 12;",
            "static final int touch = 48;",
            "static final int factMin = 48;",
            "static final int primaryButton = 52;",
            "static final int rowMin = 56;",
            "static final int listRowMin = 60;",
            "static final int tallRowMin = 68;",
            "static final int cardRadius = 16;",
            "static final int controlRadius = 12;",
            "static final int chipRadius = 10;",
        ):
            self.assertIn(expected, chrome)
        raw_text_sp = re.compile(r"\btext\(\s*\d+\s*\)|setTextSize\([^)]*\b\d+\b")
        surfaces = (
            "StationChrome.java", "StationDialog.java", "FindPhoneCard.java", "StationDrawer.java",
            "MainActivity.java", "HomePane.java", "CapabilityPane.java", "HistoryPane.java",
            "ConnectionActivity.java", "McpHelpActivity.java", "PermissionActivity.java", "AlertToneActivity.java",
        )
        for name in surfaces:
            source = (ROOT / "lib/android/src/dev/phonestation" / name).read_text()
            self.assertIsNone(raw_text_sp.search(source), f"{name} hardcodes text sp instead of StationChrome.Metrics")


if __name__ == "__main__":
    unittest.main()
