"""Papergrade's independent, readable print recipe. No camera image leaves the device."""
import functools
import json
import math
import pathlib
import struct
ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = json.loads((ROOT / "shared/spec/film.json").read_text())
MAX = 0xFFFFFFFF

def clamp(n, lo=0, hi=255): return max(lo, min(hi, n))
def rounded(x): return math.floor(x + 0.5)
def decode(v):
    c = v / 255
    return rounded(4095 * (c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4))
def encode(n):
    v = n / 4095
    return rounded(255 * (12.92 * v if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055))

def curve(values):
    """Monotone shape-preserving cubic through measured design points (not a spline overshoot)."""
    x = SPEC["code_range"]
    dx = [b-a for a,b in zip(x,x[1:])]
    d = [(b-a)/h for a,b,h in zip(values, values[1:], dx)]
    m = [d[0]]
    for i in range(1,len(x)-1):
        a,b = d[i-1], d[i]
        w1,w2=2*dx[i]+dx[i-1], dx[i]+2*dx[i-1]
        m.append((w1+w2)/(w1/a+w2/b) if a*b>0 else 0)
    m.append(d[-1])
    out=[]
    for y in range(256):
        i = next(i for i in range(len(d)) if y <= x[i+1])
        t = (y-x[i])/dx[i]
        h01 = t*t*(3-2*t)
        y1 = values[i]*(1-h01)+values[i+1]*h01 + dx[i]*(m[i]*t*(1-t)**2 + m[i+1]*t*t*(t-1))
        out.append(clamp(rounded(y1)))
    assert all(a <= b for a,b in zip(out, out[1:]))
    return out

LINEAR = [decode(v) for v in range(256)]
GAMMA = [encode(v) for v in range(4096)]
PAPER = [curve(p["curve"]) for p in SPEC["papers"]]
def hash32(x,y,seed):
    a = ((x*0x1f123bb5) ^ (y*0x5f356495) ^ seed) & MAX
    a ^= a >> 16
    a = (a * 0x7feb352d) & MAX
    a ^= a >> 15
    a = (a * 0x846ca68b) & MAX
    return (a ^ (a >> 16)) & MAX
def noise(x,y,seed):
    h=hash32(x,y,seed)
    return (h>>24) + ((h>>8)&255) - 255

def gray(paper, filt, grain, seed, r,g,b,x,y):
    w = SPEC["filters"][clamp(filt,0,3)]["q10"]
    lin = (sum(a*LINEAR[c] for a,c in zip(w,(r,g,b)))+512)>>10
    t=PAPER[clamp(paper,0,3)][GAMMA[lin]]
    grain=clamp(grain,0,2)
    if not grain: return t
    n=noise(x,y,seed)
    if grain==2:
        # A coherent 2x2 cluster plus independent small grains, not a repeated texture tile.
        n=math.trunc((n+2*noise(x>>1,y>>1,seed^0xd1b54a35))/3)
    envelope=min(128,2*min(t,255-t))
    amp=SPEC["grain"][grain]["amplitude"]*envelope//128
    return clamp(t+math.trunc(n*amp/255))


def neutral(r, g, b):
    """Reference tone of the decoded exposure. Not a sensor reading or a paper choice."""
    weights = SPEC["filters"][0]["q10"]
    value = (sum(weight * decode(chan) for weight, chan in zip(weights, (r,g,b))) + 512) // 1024
    return encode(value)

def paired_proof(width, height, pixel, *, paper, filt, grain, seed):
    """Offline spatial oracle. `pixel` takes upright x/y and returns an sRGB triplet."""
    if width < 1 or height < 1:
        raise ValueError("a proof requires a nonempty upright frame")
    rows, columns = min(128, height), min(128, width)
    negative, positive = [0] * 32, [0] * 32
    for iy in range(rows):
        y = (2*iy + 1)*height // (2*rows)
        for ix in range(columns):
            x = (2*ix + 1)*width // (2*columns)
            r,g,b = pixel(x,y)
            negative[neutral(r,g,b) // 8] += 1
            positive[gray(paper,filt,grain,seed,r,g,b,x,y) // 8] += 1
    return negative, positive
