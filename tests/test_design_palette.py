"""Static contrast tripwires for native text roles; not physical a11y certification."""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
SRGB_CONVERSION = (0.2126, 0.7152, 0.0722)


def relative_luminance(rgb):
    # WCAG 2.2 sRGB formula, using color values declared by the native design tokens.
    def transfer(x):
        return x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4
    return sum(weight * transfer(value) for weight, value in zip(SRGB_CONVERSION, rgb))


def contrast(a, b):
    bottom, top = sorted([relative_luminance(a), relative_luminance(b)])
    return (top + 0.05) / (bottom + 0.05)


def ios_palette():
    f = ROOT / "ios/Papergrade/Ink.swift"
    roles = re.findall(
        r"static let (\w+) = Color\(red:\s*([0-9.]+), green:\s*([0-9.]+), blue:\s*([0-9.]+)\)",
        f.read_text(),
    )
    return {name: tuple(map(float, values)) for name, *values in roles}


def android_palette():
    f = ROOT / "android/app/src/main/java/studio/papergrade/camera/StudioUi.java"
    file = f.read_text()
    pairs = re.findall(r"\b([A-Z][A-Z0-9_]*)\s*=\s*0xff([a-fA-F0-9]{6})\b", file)
    return {name: tuple(int(rgb[i:i+2], 16) / 255 for i in (0, 2, 4)) for name, rgb in pairs}


class DesignPaletteTests(unittest.TestCase):
    def test_ios_normal_and_secondary_text(self):
        palette = ios_palette()
        for foreground, background in [
            ("paper", "black"), ("secondary", "black"), ("paper", "panel"),
            ("secondary", "panel"), ("graphite", "paper"), ("darkRed", "paper"),
        ]:
            with self.subTest(foreground=foreground, background=background):
                self.assertGreaterEqual(contrast(palette[foreground], palette[background]), 4.5)

    def test_android_normal_and_secondary_text(self):
        palette = android_palette()
        for foreground, background in [
            ("PAPER", "INK"), ("PAPER", "DARK"), ("SOFT", "INK"),
            ("SOFT", "DARK"), ("SUB", "PAPER"), ("RED", "PAPER"),
        ]:
            with self.subTest(foreground=foreground, background=background):
                self.assertGreaterEqual(contrast(palette[foreground], palette[background]), 4.5)


if __name__ == "__main__":
    unittest.main()
