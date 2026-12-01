import hashlib
import json
import pathlib
import sys
import unittest
ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'shared'))
from film_reference import gray, SPEC, PAPER, LINEAR, GAMMA
def trace():
    values = bytearray()
    for p in range(4):
        for f in range(4):
            for g in range(3):
                for s in (0x12345678,0xfffffff1):
                    for i in range(1536):
                        r=(i if i<256 else 37*i+11)&255
                        gg=(i if i<256 else (17*i)^(i>>2))&255
                        b=(i if i<256 else 241-i*i+7*(i>>3))&255
                        values.append(gray(p,f,g,s,r,gg,b,(i*311)%4259,(i*151)%3143))
    return bytes(values)
class FilmTests(unittest.TestCase):
    def test_achromatic_axis(self):
        for p in range(4):
            for v in range(256):
                expected = gray(p,0,0,123,v,v,v,29,10)
                for f in range(1,4): self.assertEqual(gray(p,f,0,199,v,v,v,11,88),expected)
    def test_monotonic_and_endpoints(self):
        for p in range(4):
            t=[gray(p,0,0,5,v,v,v,0,0) for v in range(256)]
            self.assertEqual([t[0],t[-1]],[SPEC['papers'][p]['curve'][0],SPEC['papers'][p]['curve'][-1]])
            self.assertEqual(t,sorted(t))
            self.assertGreaterEqual(len(set(t)),175)
    def test_landmarks(self):
        for t,p in zip(PAPER,SPEC['papers']):
            self.assertEqual([t[x] for x in SPEC['code_range']],p['curve'])
        self.assertEqual(len(set(tuple(a) for a in PAPER)),4)
    def test_curve_does_not_clip_midscale(self):
        self.assertLess(PAPER[2][32],PAPER[0][32]); self.assertGreater(PAPER[2][200],PAPER[0][200])
        self.assertGreater(PAPER[1][32],PAPER[0][32]); self.assertLess(PAPER[1][200],PAPER[0][200])
    def test_linear_mixing_not_encoded_luma(self):
        self.assertGreater(GAMMA[round(LINEAR[255]/2)],180)
        self.assertLessEqual(max(abs(GAMMA[LINEAR[v]]-v) for v in range(256)),1)
        for q in SPEC['filters']: self.assertEqual(sum(q['q10']),1024)
    def test_complementary_filter_response(self):
        for p in range(4):
            red=[gray(p,f,0,0,255,0,0,0,0) for f in range(4)]
            green=[gray(p,f,0,0,0,255,0,0,0) for f in range(4)]
            blue=[gray(p,f,0,0,0,0,255,0,0) for f in range(4)]
            self.assertGreater(red[2],red[1]); self.assertGreater(red[1],red[0]); self.assertGreater(green[3],green[0]); self.assertGreater(blue[0],blue[1])
    def test_repeatable_grain_is_not_an_overlay(self):
        for g in (1,2):
            fn=lambda s: [gray(0,0,g,s,130,130,130,x,y) for x in range(64) for y in range(64)]
            vals=fn(123)
            self.assertEqual(vals,fn(123)); self.assertNotEqual(vals,fn(124))
            base=gray(0,0,0,0,130,130,130,0,0)
            self.assertLess(abs(sum(vals)/len(vals)-base),0.5)
            self.assertGreater(len(set(vals)),9)
    def test_track_highlights(self):
        for g in (1,2):
            for x in range(128):
                self.assertEqual(gray(2,0,g,123,0,0,0,x,1),0)
                self.assertEqual(gray(2,0,g,123,255,255,255,x,1),255)
    def test_grain_off_seed_does_not_matter(self):
        self.assertEqual(gray(0,0,0,11,72,31,88,0,7),gray(0,0,0,99,72,31,88,907,331))
    def test_trace(self):
        buf=trace(); self.assertEqual(len(buf),147456)
        self.assertEqual(hashlib.sha256(buf).hexdigest(),(ROOT/'tests/film-trace.sha256').read_text().split()[0])
if __name__=='__main__': unittest.main()
