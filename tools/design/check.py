"""Contrast and distinctness checks for Chroma theme files.

The bars are WCAG 2.x contrast against the terminal background, plus CIELAB
distance so neighboring ANSI colors stay separable. Deuteranopia and
protanopia distances use the Machado 2009 matrices at severity 1.0.
Foreground PSReadLine colors must equal a palette slot or colors.foreground,
unless the token is listed in PALETTE_TOKEN_EXCEPTIONS.
"""

from __future__ import annotations

import json
import math
import pathlib
import re
import sys

# This file lives at tools/design/check.py, so the repository root is parents[2].
REPO = pathlib.Path(__file__).resolve().parents[2]
DEFAULT = sorted((REPO / "themes").glob("*/*.tctheme.json")) + sorted(
    (REPO / "examples").glob("*.tctheme.json")
)
METRICS = pathlib.Path(__file__).resolve().parent / "metrics.json"

# Machado 2009, severity 1.0. Rows map simulated long/medium/short cones.
M_DEU = (
    (0.367322, 0.860646, -0.227968),
    (0.280085, 0.672501, 0.047413),
    (-0.011820, 0.042940, 0.968881),
)
M_PRO = (
    (0.152286, 1.052583, -0.204868),
    (0.114503, 0.786281, 0.099216),
    (-0.003882, -0.048116, 1.051998),
)

HUES = ["red", "green", "yellow", "blue", "purple", "cyan"]

# The module emits these two as background escapes, not as foreground text.
BG_TOKENS = ("Selection", "ListPredictionSelected")

# Foreground tokens must equal one of these slots, or colors.foreground, so a
# numbered SGR can recolor text that is already on screen when the theme changes.
PALETTE_SLOTS = (
    "black",
    "red",
    "green",
    "yellow",
    "blue",
    "purple",
    "cyan",
    "white",
    "brightBlack",
    "brightRed",
    "brightGreen",
    "brightYellow",
    "brightBlue",
    "brightPurple",
    "brightCyan",
    "brightWhite",
)

# (slug, token) pairs that cannot reach 4.5:1 against the terminal background
# on any palette slot or on colors.foreground. Those tokens keep a one-off hex.
# Background tokens are not listed. The set is empty: every checked foreground
# token already lands on a palette color or the foreground.
PALETTE_TOKEN_EXCEPTIONS: frozenset[tuple[str, str]] = frozenset()

# Usually painted with brightBlack. They must clear the same 4.5:1 bar as
# that slot, or a theme could hide a low-contrast comment color in the token.
MUTED_TOKENS = ("Comment", "InlinePrediction", "ContinuationPrompt")

MAIN_TOKENS = (
    "Emphasis",
    "Error",
    "Default",
    "Keyword",
    "String",
    "Operator",
    "Variable",
    "Command",
    "Parameter",
    "Type",
    "Number",
    "Member",
    "ListPrediction",
)

# Advisory notes. They do not fail the run.
WARN: list[str] = []


def canonical_hex(hex_color: str) -> str:
    """#RGB or #RRGGBB as uppercase #RRGGBB. Letter case does not matter."""
    text = hex_color.lstrip("#")
    if len(text) == 3:
        text = "".join(character * 2 for character in text)
    return "#" + text.upper()


def rgb(hex_color: str) -> tuple[float, float, float]:
    """Expand #RGB or #RRGGBB into sRGB channels in 0..1."""
    text = canonical_hex(hex_color).lstrip("#")
    return tuple(int(text[index : index + 2], 16) / 255 for index in (0, 2, 4))


def linearize(channel: float) -> float:
    """sRGB channel to linear light, as WCAG defines it."""
    if channel <= 0.04045:
        return channel / 12.92
    return ((channel + 0.055) / 1.055) ** 2.4


def luminance(hex_color: str) -> float:
    """Relative luminance of a hex color."""
    red, green, blue = (linearize(channel) for channel in rgb(hex_color))
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue


def contrast(first: str, second: str) -> float:
    """WCAG contrast ratio. Order does not matter."""
    lighter, darker = sorted((luminance(first), luminance(second)), reverse=True)
    return (lighter + 0.05) / (darker + 0.05)


def channel_byte(hex_color: str, index: int) -> int:
    """One 0..255 channel. #RGB doubles digits, matching the module."""
    text = hex_color.lstrip("#")
    if len(text) == 3:
        text = "".join(character * 2 for character in text)
    return int(text[index : index + 2], 16)


def mix_toward(background: str, foreground: str, percent: int) -> str:
    """Mix background toward foreground. Same integer formula as WindowTheme.ps1.

    Each channel is (from * (100 - percent) + toward * percent + 50) // 100.
    """
    mixed = []
    for index in (0, 2, 4):
        scaled = (channel_byte(background, index) * (100 - percent)) + (
            channel_byte(foreground, index) * percent
        )
        mixed.append((scaled + 50) // 100)
    return "#" + "".join(f"{value:02X}" for value in mixed)


def lab_from_linear(red: float, green: float, blue: float) -> tuple[float, float, float]:
    """CIELAB from linear sRGB channels."""
    x = (0.4124 * red + 0.3576 * green + 0.1805 * blue) / 0.95047
    y = 0.2126 * red + 0.7152 * green + 0.0722 * blue
    z = (0.0193 * red + 0.1192 * green + 0.9505 * blue) / 1.08883

    def pivot(channel: float) -> float:
        if channel > 0.008856:
            return channel ** (1 / 3)
        return 7.787 * channel + 16 / 116

    return (116 * pivot(y) - 16, 500 * (pivot(x) - pivot(y)), 200 * (pivot(y) - pivot(z)))


def lab(hex_color: str) -> tuple[float, float, float]:
    """CIELAB L*a*b* for a hex color."""
    return lab_from_linear(*(linearize(channel) for channel in rgb(hex_color)))


def delta_e(first: tuple[float, float, float], second: tuple[float, float, float]) -> float:
    """Euclidean distance in CIELAB."""
    return math.dist(first, second)


def simulate(hex_color: str, matrix: tuple[tuple[float, float, float], ...]) -> tuple[float, float, float]:
    """CIELAB of a color after a color-vision simulation matrix."""
    linear = [linearize(channel) for channel in rgb(hex_color)]
    mixed = []
    for row in matrix:
        value = sum(row[index] * linear[index] for index in range(3))
        mixed.append(max(0.0, min(1.0, value)))
    return lab_from_linear(*mixed)


def bright_name(hue: str) -> str:
    """ANSI bright key for a hue name, such as red -> brightRed."""
    return "bright" + hue[0].upper() + hue[1:]


# #RGB or #RRGGBB. #zz and #zzzzzz are not colors, and must not raise.
_HEX_COLOR = re.compile(r"^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$")


def hex_field_failure(slug: str, key: str, value: object) -> str | None:
    """Failure when a theme color is null, not a string, or not hex.

    Invalid hex such as ``#zz`` or ``#zzzzzz`` is a one-line failure. It must
    not reach rgb() and raise ValueError.
    """
    if isinstance(value, str):
        if _HEX_COLOR.fullmatch(value):
            return None
        return f"{slug}: {key} is not a hex color ({value})"
    if value is None:
        return f"{slug}: {key} is null"
    return f"{slug}: {key} is not a string ({type(value).__name__})"


def color_hex_failures(doc: dict) -> list[str]:
    """Invalid palette, background, foreground, and optional color values.

    These are measured with rgb(). A bad value has to fail here, before check(),
    so the process prints the theme and the key and exits 1.
    """
    metadata = doc.get("metadata") if isinstance(doc, dict) else None
    slug = "theme"
    if isinstance(metadata, dict) and metadata.get("slug"):
        slug = str(metadata["slug"])
    colors = doc.get("colors") if isinstance(doc, dict) else None
    if not isinstance(colors, dict):
        return [f"{slug}: colors is not an object"]
    keys = ["background", "foreground", *PALETTE_SLOTS, "selectionBackground", "cursorColor"]
    failures: list[str] = []
    seen: set[str] = set()
    for key in keys:
        if key in seen or key not in colors:
            continue
        seen.add(key)
        failure = hex_field_failure(slug, f"colors.{key}", colors[key])
        if failure:
            failures.append(failure)
    return failures


def token_value_failure(slug: str, name: str, value: object) -> str | None:
    """Failure when a PSReadLine token is null, not a string, or not hex.

    The summary line already leads with the theme slug; the text repeats it so
    a failure still names the theme and the token on its own. Invalid hex such
    as ``#zz`` or ``#zzzzzz`` is a failure, not a traceback.
    """
    if isinstance(value, str):
        if _HEX_COLOR.fullmatch(value):
            return None
        return f"{slug}: token {name} is not a hex color ({value})"
    if value is None:
        return f"{slug}: token {name} is null"
    return f"{slug}: token {name} is not a string ({type(value).__name__})"


def check(doc: dict) -> tuple[list[str], dict]:
    """Measure one theme. Failures are strings; numbers are for the summary."""
    colors = doc["colors"]
    background = colors["background"]
    foreground = colors["foreground"]
    tone = doc["metadata"]["tone"]
    fails: list[str] = []
    numbers: dict = {}

    numbers["fg"] = contrast(foreground, background)
    if numbers["fg"] < 7:
        fails.append(f"fg {numbers['fg']:.2f}<7")

    # black is the dark background slot and white is the light one, so each
    # is exempt on its own tone. The other neutral still has to read as text.
    slots = list(HUES) + [bright_name(hue) for hue in HUES]
    if tone == "light":
        slots.append("black")
    else:
        slots.append("white")

    ansi = {slot: contrast(colors[slot], background) for slot in slots}
    numbers["ansi"] = ansi
    for slot, ratio in ansi.items():
        if ratio < 4.5:
            fails.append(f"{slot} {ratio:.2f}<4.5")

    # brightBlack also paints Comment, ContinuationPrompt, and InlinePrediction.
    numbers["brightBlack"] = contrast(colors["brightBlack"], background)
    if numbers["brightBlack"] < 4.5:
        fails.append(f"brightBlack {numbers['brightBlack']:.2f}<4.5")

    tokens = doc.get("prompt", {}).get("psReadLine", {}).get("colors", {})
    numbers["tok"] = {}
    numbers["bgtok"] = {}
    slug = doc["metadata"]["slug"]
    allowed = {canonical_hex(colors[slot]) for slot in PALETTE_SLOTS}
    allowed.add(canonical_hex(foreground))
    foreground_tokens: dict[str, str] = {}
    for name, color in tokens.items():
        if name in BG_TOKENS:
            continue
        failure = token_value_failure(slug, name, color)
        if failure is not None:
            fails.append(failure)
            continue
        foreground_tokens[name] = color
    for name, color in foreground_tokens.items():
        ratio = contrast(color, background)
        numbers["tok"][name] = ratio
        # Muted tokens use the same 4.5:1 bar as every other text token.
        if ratio < 4.5:
            fails.append(f"token {name} {ratio:.2f}<4.5")
        on_palette = canonical_hex(color) in allowed
        excepted = (slug, name) in PALETTE_TOKEN_EXCEPTIONS
        if not on_palette and not excepted:
            fails.append(
                f"token {name} {canonical_hex(color)} is not a palette color or foreground"
            )
        if excepted and on_palette:
            fails.append(
                f"token {name} matches a palette color and should leave PALETTE_TOKEN_EXCEPTIONS"
            )

    for name in BG_TOKENS:
        if name not in tokens:
            fails.append(f"missing background token {name}")
            continue
        selection = tokens[name]
        failure = token_value_failure(slug, name, selection)
        if failure is not None:
            fails.append(failure)
            continue
        record = {
            "color": selection,
            "vs_bg": contrast(selection, background),
            "fg": contrast(foreground, selection),
        }
        if record["vs_bg"] < 1.3:
            fails.append(f"{name} bg vs terminal bg {record['vs_bg']:.2f}<1.3")
        if record["fg"] < 4.5:
            fails.append(f"fg on {name} {record['fg']:.2f}<4.5")

        mains = {
            token: contrast(color, selection)
            for token, color in foreground_tokens.items()
            if token in MAIN_TOKENS
        }
        muted = {
            token: contrast(color, selection)
            for token, color in foreground_tokens.items()
            if token in MUTED_TOKENS
        }
        record["min_main"] = min(mains.items(), key=lambda item: item[1]) if mains else None
        record["min_muted"] = min(muted.items(), key=lambda item: item[1]) if muted else None
        for token, ratio in mains.items():
            if ratio < 4.5:
                fails.append(f"token {token} on {name} {ratio:.2f}<4.5")
        # Advisory only: a selection fill may soften comments a little.
        for token, ratio in muted.items():
            if ratio < 3:
                WARN.append(f"{doc['metadata']['slug']}: muted {token} on {name} {ratio:.2f}<3")
        numbers["bgtok"][name] = record

    if "selectionBackground" in colors:
        numbers["sel"] = contrast(foreground, colors["selectionBackground"])
        if numbers["sel"] < 4.5:
            fails.append(f"selection fg {numbers['sel']:.2f}<4.5")
        numbers["selvis"] = delta_e(lab(colors["selectionBackground"]), lab(background))
        if numbers["selvis"] < 8:
            fails.append(f"selection barely visible dE {numbers['selvis']:.1f}")

    numbers["cursor"] = contrast(colors.get("cursorColor", foreground), background)
    if numbers["cursor"] < 3:
        fails.append(f"cursor {numbers['cursor']:.2f}<3")

    for pair in (("red", "green"), ("brightRed", "brightGreen")):
        first, second = colors[pair[0]], colors[pair[1]]
        normal = delta_e(lab(first), lab(second))
        deutan = delta_e(simulate(first, M_DEU), simulate(second, M_DEU))
        protan = delta_e(simulate(first, M_PRO), simulate(second, M_PRO))
        deutan_lightness = abs(simulate(first, M_DEU)[0] - simulate(second, M_DEU)[0])
        numbers[f"{pair[0]}/{pair[1]}"] = {
            "dE": normal,
            "deutan_dE": deutan,
            "protan_dE": protan,
            "deutan_dL": deutan_lightness,
        }
        if normal < 40:
            fails.append(f"{pair} normal dE {normal:.1f}<40")
        if deutan < 20:
            fails.append(f"{pair} deutan dE {deutan:.1f}<20")
        if protan < 15:
            fails.append(f"{pair} protan dE {protan:.1f}<15")

    numbers["bright_dE"] = {}
    for hue in HUES + ["black", "white"]:
        bright = bright_name(hue)
        distance = delta_e(lab(colors[hue]), lab(colors[bright]))
        numbers["bright_dE"][hue] = distance
        if distance < 12:
            fails.append(f"{hue}/{bright} dE {distance:.1f}<12")

    for index, first in enumerate(HUES):
        for second in HUES[index + 1 :]:
            distance = delta_e(lab(colors[first]), lab(colors[second]))
            if distance < 20:
                fails.append(f"{first}~{second} dE {distance:.1f}<20")

    # tab.background is the string terminalBackground, so the active tab is
    # colors.background. Inactive tabs (tab.unfocusedBackground) and the tab
    # row use that color mixed 8% toward the foreground. The 3% mix is only
    # the tab row of an unfocused window. Windows Terminal Tab.cpp uses
    # Windows.UI.Colors.Black when the tab color is light and White when it
    # is dark. Chroma follows metadata.tone: light -> #000000, dark -> #FFFFFF.
    tab_row = mix_toward(background, foreground, 8)
    tab_text = "#000000" if tone == "light" else "#FFFFFF"
    numbers["tabRow"] = contrast(background, tab_row)
    numbers["inactiveTab"] = contrast(background, tab_row)
    numbers["tabText"] = contrast(tab_text, tab_row)
    if numbers["tabRow"] < 1.15:
        fails.append(f"tab vs tab row {numbers['tabRow']:.3f}<1.15")
    if numbers["inactiveTab"] < 1.15:
        fails.append(f"active tab vs inactive tab {numbers['inactiveTab']:.3f}<1.15")
    if numbers["tabText"] < 4.5:
        fails.append(f"tab text vs tab row {numbers['tabText']:.2f}<4.5")

    return fails, numbers


def format_ratio(value: float | None) -> str:
    """Print a ratio, or n/a when the theme did not define that color."""
    if value is None:
        return "n/a"
    return f"{value:.2f}"


def format_summary(slug: str, numbers: dict, fails: list[str]) -> str:
    """One status line. A missing main-token pair must not skip PASS/FAIL."""
    worst_name, worst_ratio = min(numbers["ansi"].items(), key=lambda item: item[1])
    token_ratios = list(numbers["tok"].values())
    pieces = [
        f"{slug:12s}",
        f"fg {numbers['fg']:.2f}",
        f"minANSI {worst_ratio:.2f}({worst_name})",
        f"bBlack {numbers['brightBlack']:.2f}",
        f"sel {format_ratio(numbers.get('sel'))}",
        f"minTok {format_ratio(min(token_ratios) if token_ratios else None)}",
        f"RG-deut {numbers['red/green']['deutan_dE']:.1f}",
        f"bRG-deut {numbers['brightRed/brightGreen']['deutan_dE']:.1f}",
        f"minBright {min(numbers['bright_dE'].values()):.1f}",
        f"tab {numbers['tabRow']:.3f}",
        f"inactive {numbers['inactiveTab']:.3f}",
        f"tabText {numbers['tabText']:.2f}",
    ]
    for name, record in numbers["bgtok"].items():
        main = record.get("min_main")
        main_ratio = main[1] if main else None
        pieces.append(
            f"{name[:3]} {record['color']} bg{record['vs_bg']:.2f} "
            f"fg{record['fg']:.2f} main {format_ratio(main_ratio)}"
        )
    status = "PASS" if not fails else "FAIL: " + "; ".join(fails)
    return " ".join(pieces) + "  " + status


def is_full_bundled_run(paths: list[pathlib.Path]) -> bool:
    """True when every bundled theme and example is in the run, and nothing else.

    No arguments selects that set. Passing the same files explicitly, which is
    what CI does, is the same run. A single theme or any other subset is not.
    """
    bundled = {path.resolve() for path in DEFAULT}
    checked = {path.resolve() for path in paths}
    return bool(bundled) and checked == bundled


def main(argv: list[str]) -> int:
    """Check the paths on the command line, or every bundled theme and example.

    metrics.json is rewritten only for a full run over all bundled themes and
    examples. A partial run prints its results and leaves metrics.json untouched.
    """
    WARN.clear()
    paths = [pathlib.Path(argument) for argument in argv] or list(DEFAULT)
    if not paths:
        print("no theme files to check", file=sys.stderr)
        return 1

    all_ok = True
    metrics: dict = {}
    for path in paths:
        document = json.loads(path.read_text(encoding="utf-8"))
        slug = document["metadata"]["slug"]
        hex_fails = color_hex_failures(document)
        if hex_fails:
            for failure in hex_fails:
                print(failure)
            all_ok = False
            continue
        fails, numbers = check(document)
        metrics[slug] = numbers
        print(format_summary(slug, numbers, fails))
        all_ok = all_ok and not fails

    for warning in dict.fromkeys(WARN):
        print("  warn:", warning)

    if is_full_bundled_run(paths):
        with open(METRICS, "w", encoding="utf-8") as handle:
            json.dump(metrics, handle, indent=1)
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
