"""Independent checks for the cross-platform upright strip-window contract."""
import pathlib
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "shared"))
from strip_geometry import Box, DARK, LIGHT, evaluate, rotate_clockwise, scene, window


class StripGeometryTests(unittest.TestCase):
    def check_inside(self, rect, win):
        x, y, right, bottom = rect
        self.assertLessEqual(win.x, x)
        self.assertLessEqual(win.y, y)
        self.assertGreaterEqual(win.x + win.width, right)
        self.assertGreaterEqual(win.y + win.height, bottom)

    def test_portrait_and_upright_exif_6_target_the_same_subject(self):
        self.assertEqual(window(240, 360, 0), Box(0, 0, 240, 360))
        self.assertEqual(window(240, 360, 1), Box(0, 0, 90, 135))
        self.assertEqual(window(240, 360, 9), Box(150, 225, 90, 135))
        self.assertEqual(window(360, 240, 0), Box(0, 0, 360, 240))
        self.assertEqual(window(360, 240, 3), Box(225, 0, 135, 90))
        self.assertEqual(window(360, 240, 7), Box(0, 150, 135, 90))
        self.check_inside(DARK, window(240, 360, 1))
        self.check_inside(LIGHT, window(240, 360, 9))
        self.check_inside(rotate_clockwise(DARK), window(360, 240, 3))
        self.check_inside(rotate_clockwise(LIGHT), window(360, 240, 7))

    def test_grids_do_not_drop_any_pixel_or_create_empty_windows(self):
        for w, h in [(1, 1), (2, 3), (7, 9), (18, 17), (137, 83), (383, 243)]:
            with self.subTest(w=w, h=h):
                covered = bytearray(w*h)
                for i in range(1, 10):
                    rect = window(w, h, i)
                    self.assertGreater(rect.width, 0)
                    self.assertGreater(rect.height, 0)
                    self.assertGreaterEqual(rect.x, 0)
                    self.assertGreaterEqual(rect.y, 0)
                    self.assertLessEqual(rect.x + rect.width, w)
                    self.assertLessEqual(rect.y + rect.height, h)
                    for y in range(rect.y, rect.y + rect.height):
                        idx = y*w+rect.x
                        covered[idx:idx+rect.width] = b"\1"*rect.width
                self.assertTrue(all(covered))

    def test_odd_sizes_floor_centering_and_anchored_edges(self):
        self.assertEqual(window(137, 83, 5), Box(42, 25, 52, 32))
        self.assertEqual(window(137, 83, 9), Box(85, 51, 52, 32))
        self.assertEqual(window(3, 5, 5), Box(0, 1, 2, 2))
        with self.assertRaises(ValueError):
            window(0, 12, 9)
        with self.assertRaises(ValueError):
            window(3, 5, -1)

    def test_orientation_and_tile_comparison_reproduce_baseline_limitation(self):
        iOS = (59.5, 59.5/1.32)
        projected, shown = evaluate((240, 360), iOS, "fill", (DARK, LIGHT))
        self.assertEqual(shown, (0, 0))
        self.assertAlmostEqual(projected, 1.4875)
        for tile in (iOS, (63,48), (128,96)):
            stripe, visible = evaluate((240,360), tile, "fit", (DARK,LIGHT))
            self.assertEqual(visible, (1,1))
            self.assertLess(stripe, 2)
        for size, r in (((240, 360), 1), ((360, 240), 3)):
            box = window(*size, r)
            self.assertGreaterEqual(6*min(iOS[0]/box.width, iOS[1]/box.height), 2)

    def test_opposed_patches_are_real_texture_in_otherwise_flat_scene(self):
        self.assertEqual({scene(x, 40) for x in range(12, 84)}, {19, 37})
        self.assertEqual({scene(x, 300) for x in range(156, 228)}, {214, 238})
        self.assertEqual({scene(x, y) for x in range(240) for y in range(80, 280)}, {143})


if __name__ == "__main__":
    unittest.main()
