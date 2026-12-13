"""Unit tests for scripts/check_frontend.py guardrails."""

import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def load_check_frontend():
    spec = importlib.util.spec_from_file_location(
        "papergrade_check_frontend", ROOT / "scripts" / "check_frontend.py"
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class FrontendScriptTests(unittest.TestCase):
    def test_current_repository_passes_all_guardrails(self):
        mod = load_check_frontend()
        problems = []
        android_views = mod.check_android(problems)
        ios_files = mod.check_ios(problems)
        self.assertGreaterEqual(android_views, 4)
        self.assertGreaterEqual(ios_files, 20)
        self.assertEqual(problems, [])

    def test_flags_animated_swift_view_missing_reduce_motion(self):
        mod = load_check_frontend()
        with tempfile.TemporaryDirectory() as tmp:
            ios_dir = Path(tmp)
            (ios_dir / "Demo.swift").write_text(
                "struct Demo: View {\n"
                "  var body: some View { Text(\"x\").animation(.default, value: 1).accessibilityHidden(true) }\n"
                "}\n",
                encoding="utf-8",
            )
            old_ios, old_root = mod.IOS_SOURCE, mod.ROOT
            try:
                mod.IOS_SOURCE = ios_dir
                mod.ROOT = ios_dir
                problems = []
                mod.check_ios(problems)
            finally:
                mod.IOS_SOURCE = old_ios
                mod.ROOT = old_root
            self.assertTrue(
                any("accessibilityReduceMotion" in item for item in problems),
                f"expected reduced-motion failure, got: {problems}",
            )

    def test_print_room_progressive_disclosure_and_linear_pipelines(self):
        ios_print = (ROOT / "ios" / "Papergrade" / "PrintRoom.swift").read_text(encoding="utf-8")
        ios_tonal = (ROOT / "ios" / "Papergrade" / "TonalProofPanel.swift").read_text(encoding="utf-8")
        android_activity = (
            ROOT / "android" / "app" / "src" / "main" / "java" / "studio" / "papergrade" / "camera" / "CameraActivity.java"
        ).read_text(encoding="utf-8")

        self.assertIn("enum PrintExportPipeline", ios_print)
        self.assertIn("拍摄原配方", ios_print)
        self.assertIn("已改自拍摄配方", ios_print)
        self.assertIn("对比底片与印相明暗分布", ios_tonal)

        self.assertIn("buildCameraRecipeRow", android_activity)
        self.assertIn("formatPrintRecipeProvenance", android_activity)
        self.assertIn("deliverProofSuccess", android_activity)
        self.assertIn("对比底片灰阶与成片明暗分布", android_activity)


if __name__ == "__main__":
    unittest.main()
