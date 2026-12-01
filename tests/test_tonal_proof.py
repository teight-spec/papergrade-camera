"""Analytic tests of reference vs paper-domain samples, independent of app layout."""
import hashlib
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "shared"))
from film_reference import neutral, paired_proof


def neutral_trace():
    values = bytearray()
    for i in range(6144):
        v = i % 256
        group = i // 256
        if group == 0:
            pixel = (v, v, v)
        elif group < 4:
            pixel = tuple(v if c == group - 1 else 0 for c in range(3))
        else:
            pixel = (37*i+11, (17*i) ^ (i>>2), 241-i*i+7*(i>>3))
            pixel = tuple(x % 256 for x in pixel)
        values.append(neutral(*pixel))
    return bytes(values)


class ProofTests(unittest.TestCase):
    @staticmethod
    def proof(w,h,image,paper=0,filt=0,grain=0):
        return paired_proof(w,h,image,paper=paper,filt=filt,grain=grain,seed=0x594C_A261)

    def test_full_end_bins_vs_soft_paper(self):
        # Every input code appears exactly once across the two rows.
        base, soft = self.proof(128, 2, lambda x,y: ((2*x+y),) * 3, paper=1)
        self.assertEqual(base, [8] * 32)
        self.assertEqual(soft[0], 0)
        self.assertEqual(soft[-1], 0)
        base2, hard = self.proof(128, 2, lambda x,y: ((2*x+y),) * 3, paper=2)
        self.assertEqual(base2, base)
        self.assertGreater(hard[0], 8)
        self.assertGreater(hard[-1], 8)

    def test_matching_grid_no_aspect_cover_or_resize(self):
        seen = []
        def pixels(x,y):
            seen.append((x,y))
            return (255,255,255) if x==256 and y==1 else (0,0,0)
        base, printed = self.proof(257,2,pixels,paper=2)
        self.assertEqual(len(seen), 256)
        self.assertEqual(seen[0], (1,0))
        self.assertEqual(seen[-1], (255,1))
        self.assertEqual(len(set(seen)), len(seen))
        self.assertEqual(base[0], 256)
        self.assertEqual(printed[0], 256)
        base2, printed2 = self.proof(1,1,lambda x,y:(255,255,255),paper=2)
        self.assertEqual(base2[-1], 1)
        self.assertEqual(printed2[-1], 1)
        with self.assertRaises(ValueError):
            self.proof(1,0,lambda x,y:(0,0,0))

    def test_square_bound_keeps_exact_stable_coordinates(self):
        seen = []
        def pixels(x,y):
            seen.append((x,y))
            return (x%256, y%256, (x+y)%256)
        base, pale = self.proof(803,933,pixels,grain=2)
        self.assertEqual(len(seen), 16_384)
        self.assertEqual(len(set(seen)), 16_384)
        self.assertEqual(seen[0], (3,3))
        self.assertEqual(seen[-1], (799,929))
        self.assertEqual(sum(base), sum(pale))
        self.assertEqual(sum(base), 16_384)

    def test_filter_and_grain_do_not_touch_negative(self):
        image = lambda x,y: ((248-2*x)%256, y%256, (95+x+y)%256)
        base, red = self.proof(140,83,image,paper=2,filt=2,grain=2)
        base2, green = self.proof(140,83,image,paper=2,filt=3,grain=2)
        base3, none = self.proof(140,83,image,paper=2,filt=2,grain=0)
        self.assertEqual(base,base2)
        self.assertEqual(base,base3)
        self.assertNotEqual(red,green)
        self.assertNotEqual(red,none)

    def test_two_recipe_bin_digest(self):
        # 137 -> 128 centers horizontally; 83 source rows vertically. Symmetric
        # y content lets independently decoded source rows enter the fixture unchanged.
        def pixel(x, y):
            k = min(y, 82-y)
            return ((17*x+3*k)%256, (5*x+9*k)%256, (7*x+190-3*k)%256)
        neutral_counts = None
        known = [
            (1, 0, "41f27b8989899d3e9c058e61cadd4fdb6ce40320c472050c7e1d1bb34697a35d"),
            (2, 3, "a3064de971248ca5f6f48394e5fa3bbfc6f8a6205e200062ab7b1b99a5b72e9e"),
        ]
        for paper, filt, expected in known:
            source, printed = self.proof(137,83,pixel,paper=paper,filt=filt)
            self.assertEqual(sum(source),10_624)
            self.assertEqual(sum(printed),10_624)
            self.assertEqual(source[0],4)
            self.assertEqual(source[-1],4)
            if neutral_counts is not None:
                self.assertEqual(neutral_counts,source)
            neutral_counts = source
            packed = b"".join(n.to_bytes(4,"big") for n in source+printed)
            self.assertEqual(hashlib.sha256(packed).hexdigest(),expected)

    def test_neutral_oracle(self):
        traces = neutral_trace()
        self.assertEqual(len(traces),6144)
        self.assertEqual(max(abs(v-p) for v,p in enumerate(traces[:256])),0)
        self.assertEqual(traces[255],255)
        self.assertLess(traces[1023],traces[511])
        self.assertLess(traces[511],traces[767])
        self.assertEqual(hashlib.sha256(traces).hexdigest(),(ROOT/'tests/neutral-trace.sha256').read_text().split()[0])
