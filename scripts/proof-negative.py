#!/usr/bin/env python3
"""Original test negative: gradient zones, colored sample paint and fine edges. Never shipped in the app."""
from pathlib import Path
from math import floor
import sys
from icon import png
dest=Path(sys.argv[1])
w,h=256,160
patches=((190,61,50),(82,150,75),(58,101,185),(221,166,45),(107,84,137),(183,141,119),(207,200,173),(80,76,71))
rows=[]
for y in range(h):
    row=bytearray()
    for x in range(w):
        if y<40:
            v=x;rgb=(v,v,v)
        elif y<100:
            base=patches[x//32]
            k=0.55+0.60*((y-40)/59)
            rgb=tuple(min(255,round(q*k)) for q in base)
        elif y<138:
            # Controlled slanted edge and near-black/near-white zone patches.
            c=(x//16)*17
            v=min(255,c+(7 if x>y+30 and (x+y)%3==0 else 0))
            rgb=(v,)*3
        else:
            v=[0,2,6,10,16,245,249,253][x//32];rgb=(v,v,v)
        row.extend(rgb)
    rows.append(bytes(row))
png(dest,rows)
