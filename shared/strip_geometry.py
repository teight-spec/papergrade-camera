"""Independent upright proof-window oracle and procedural detail fixture.

No photograph, device access, or production crop/edit data. Coordinates are
integer pixel edges and a window is never an export setting.
"""
from dataclasses import dataclass

LABELS = ("整张", "左上", "上方", "右上", "左侧", "中央", "右侧", "左下", "下方", "右下")
DARK = (12, 14, 84, 68)
LIGHT = (156, 292, 228, 346)


@dataclass(frozen=True)
class Box:
    x: int
    y: int
    width: int
    height: int


def window(width, height, region):
    if width < 1 or height < 1 or not 0 <= region < len(LABELS):
        raise ValueError("invalid upright image or region")
    if region == 0:
        return Box(0, 0, width, height)
    col = (region - 1) % 3
    row = (region - 1) // 3

    def side(n, spot):
        span = (3 * n + 7) // 8
        return (n - span) * spot // 2, span

    x, w = side(width, col)
    y, h = side(height, row)
    return Box(x, y, w, h)


def scene(x, y):
    """240×360 neutral JPEG precursor: solid center; two opposite detail patches."""
    if DARK[0] <= x < DARK[2] and DARK[1] <= y < DARK[3]:
        return 19 if ((x - DARK[0]) // 6) % 2 == 0 else 37
    if LIGHT[0] <= x < LIGHT[2] and LIGHT[1] <= y < LIGHT[3]:
        return 214 if ((x - LIGHT[0]) // 6) % 2 == 0 else 238
    return 143


def rotate_clockwise(rect):
    x0, y0, x1, y1 = rect
    return 360 - y1, x0, 360 - y0, x1


def evaluate(source, tile, mode, details):
    w,h = source
    tw,th = tile
    scale = (max if mode == "fill" else min)(tw/w, th/h)
    shown_x, shown_y = min(w,tw/scale), min(h,th/scale)
    x0,y0 = (w-shown_x)/2, (h-shown_y)/2
    def included(rect):
        l,t,r,b=rect
        actual=max(0,min(r,x0+shown_x)-max(l,x0))*max(0,min(b,y0+shown_y)-max(t,y0))
        return actual/((r-l)*(b-t))
    return 6*scale,tuple(included(rect) for rect in details)


def report():
    for name,source,details,spot in [
        ("portrait",(240,360),(DARK,LIGHT),1),
        ("rotated",(360,240),tuple(map(rotate_clockwise,(DARK,LIGHT))),3),
    ]:
        for ui,tile,mode in [
            ("iOS baseline", (59.5,59.5/1.32), "fill"),
            ("Android baseline", (63,48), "fit"),
            ("iOS full fit", (59.5,59.5/1.32), "fit"),
            ("Two columns (generous)", (128,96), "fit"),
        ]:
            projected,coverage=evaluate(source,tile,mode,details)
            print(f"{name:8} {ui:24} width={projected:.2f} dark={coverage[0]:.1%} light={coverage[1]:.1%}")
        crop=window(*source,spot)
        projected=min(59.5/crop.width,(59.5/1.32)/crop.height)*6
        print(f"{name:8} {'Proposed detail window':24} width={projected:.2f} ({crop.width}×{crop.height})")


if __name__ == "__main__":
    report()
