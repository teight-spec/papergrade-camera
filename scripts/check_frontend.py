"""Static UI and accessibility guardrails for Android Java and iOS SwiftUI.

Verifies the native UI invariants documented in docs/FRONTEND.md without requiring
a platform SDK:
  - Android custom View/SurfaceView/ImageView classes declare a content description
    or an explicit decorative flag.
  - Android StudioUi maintains visible keyboard focus states and reduced-motion checks.
  - iOS views respect accessibilityReduceMotion, mark decorative elements hidden from
    VoiceOver, and avoid the deprecated SwiftUI Alert(...) constructor.

    python3 scripts/check_frontend.py
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANDROID_SOURCE = ROOT / "android" / "app" / "src" / "main" / "java"
IOS_SOURCE = ROOT / "ios" / "Papergrade"

# Leaf drawing/display views that do not inherit text from child TextViews.
CUSTOM_VIEW = re.compile(r"class\s+(\w+)\s+extends\s+(View|SurfaceView|ImageView)\b")
DESCRIBED = ("setContentDescription(", "IMPORTANT_FOR_ACCESSIBILITY_NO")
DEPRECATED_ALERT = re.compile(r"\bAlert\s*\(")
ANIMATED_SWIFT = re.compile(r"(?:\.animation\s*\(|\bwithAnimation\b)")


def class_body(text: str, start: int) -> str:
    brace = text.find("{", start)
    if brace == -1:
        return text[start:]
    depth = 0
    for index in range(brace, len(text)):
        char = text[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return text[brace:index + 1]
    return text[brace:]


def check_android(problems: list[str]) -> int:
    checked = 0
    for path in sorted(ANDROID_SOURCE.rglob("*.java")):
        text = path.read_text(encoding="utf-8")
        for match in CUSTOM_VIEW.finditer(text):
            body = class_body(text, match.start())
            checked += 1
            if any(marker in body for marker in DESCRIBED):
                continue
            problems.append(
                f"{path.relative_to(ROOT)}: {match.group(1)} has neither a content description "
                f"nor an explicit decorative flag"
            )

    studio_ui = ANDROID_SOURCE / "studio" / "papergrade" / "camera" / "StudioUi.java"
    if not studio_ui.is_file():
        problems.append(f"{studio_ui.relative_to(ROOT)}: missing Android UI token/control helper")
    else:
        ui_text = studio_ui.read_text(encoding="utf-8")
        if "state_focused" not in ui_text:
            problems.append(f"{studio_ui.relative_to(ROOT)}: missing state_focused visible focus styling")
        if "areAnimatorsEnabled" not in ui_text:
            problems.append(f"{studio_ui.relative_to(ROOT)}: missing reduced-motion check (areAnimatorsEnabled)")

    return checked


def check_ios(problems: list[str]) -> int:
    swift_files = sorted(IOS_SOURCE.glob("*.swift"))
    if not swift_files:
        problems.append("ios/Papergrade: no Swift source files found")
        return 0

    reduce_motion_found = False
    decorative_hidden_found = False
    for path in swift_files:
        text = path.read_text(encoding="utf-8")
        if "accessibilityReduceMotion" in text:
            reduce_motion_found = True
        if ".accessibilityHidden(true)" in text:
            decorative_hidden_found = True
        if DEPRECATED_ALERT.search(text):
            problems.append(
                f"{path.relative_to(ROOT)}: uses deprecated Alert(...) API; use .alert(_:isPresented:presenting:actions:message:)"
            )
        if ANIMATED_SWIFT.search(text) and "accessibilityReduceMotion" not in text:
            problems.append(
                f"{path.relative_to(ROOT)}: animates UI without checking accessibilityReduceMotion"
            )

    if not reduce_motion_found:
        problems.append("ios/Papergrade: no SwiftUI view reads @Environment(\\.accessibilityReduceMotion)")
    if not decorative_hidden_found:
        problems.append("ios/Papergrade: no decorative elements marked .accessibilityHidden(true)")
    return len(swift_files)


def main() -> int:
    problems: list[str] = []
    android_views = check_android(problems)
    ios_files = check_ios(problems)

    if not android_views:
        print("check_frontend: no Android custom views found — is the source path right?", file=sys.stderr)
        return 1
    for problem in problems:
        print(f"check_frontend: {problem}", file=sys.stderr)
    if problems:
        print(f"check_frontend: failed with {len(problems)} issue(s)", file=sys.stderr)
        return 1
    print(
        f"check_frontend: {android_views} Android custom views and {ios_files} iOS Swift files passed checks"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
