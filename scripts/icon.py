#!/usr/bin/env python3
"""Author and rasterize the tiny registration print: no downloaded images, fonts or tools."""
import math,pathlib,struct,zlib,json,sys
R=pathlib.Path(__file__).resolve().parents[1]
BG='#191b19'
# Work in an inward-safe 256-unit square for both Android icon masks and iOS squircle.
shapes=[
 ('p','#77796f',[(72,87),(175,54),(202,153),(96,184)]),
 ('p','#b8b9ad',[(62,77),(169,59),(187,170),(80,188)]),
 ('p','#eeecdc',[(53,69),(162,69),(162,190),(53,190)]),
 ('c','#222622',(107.5,123,36)),
 ('p','#676b5e',[(107.5,87),(116,88.1),(90.4,154.7),(83,149.3)]),
 ('p','#acaf9d',[(116,88.1),(124,91),(98.6,158),(90.4,154.7)]),
 ('r','#cf5739',(136,174,151,178))]
def parts():
    for kind,col,data in shapes:
        if kind=='p': yield f'<polygon fill="{col}" points="'+' '.join(f'{a},{b}' for a,b in data)+'"/>'
        elif kind=='c': yield '<circle fill="%s" cx="%s" cy="%s" r="%s"/>' % (col,*data)
        else:
            a,b,c,d=data; yield f'<rect fill="{col}" x="{a}" y="{b}" width="{c-a}" height="{d-b}"/>'
def pixels(s):
    # 4x multisampled polygon edges in a scanline buffer.
    n=s*4; k=n/256; rgba=lambda h:bytes.fromhex(h[1:]); image=bytearray(rgba(BG)*(n*n))
    for kind,col,data in shapes:
        color=rgba(col)
        for iy in range(n):
            y=(iy+.5)/k
            if kind=='p':
                hits=[]
                for a,b in zip(data,data[1:]+data[:1]):
                    if min(a[1],b[1])<=y<max(a[1],b[1]):
                        hits.append(a[0]+(y-a[1])*(b[0]-a[0])/(b[1]-a[1]))
                if len(hits)!=2:continue
                x0,x1=sorted(hits)
            elif kind=='r':
                x0,lo,x1,hi=data
                if not lo<=y<hi:continue
            else:
                cx,cy,r=data
                if abs(y-cy)>=r:continue
                d=math.sqrt(r*r-(y-cy)**2); x0,x1=cx-d,cx+d
            a=max(0,math.ceil(x0*k-.5)); b=min(n,math.ceil(x1*k-.5)); off=(iy*n+a)*3
            image[off:off+(b-a)*3]=color*(b-a)
    rows=[]
    for iy in range(s):
        row=bytearray(s*3)
        # Most output pixels are flat, only average edges.
        for ix in range(s):
            i=(iy*4*n+4*ix)*3; first=image[i:i+3]
            if all(image[i+j:i+j+3]==first for j in (9,9*n,9*n+9)):
                row[ix*3:ix*3+3]=first
            else:
                for c in range(3):
                    row[ix*3+c]=(8+sum(image[i+3*(dy*n+dx)+c] for dy in range(4) for dx in range(4)))//16
        rows.append(bytes(row))
    return rows
def png(path,rows):
    w=len(rows[0])//3; h=len(rows)
    def chunk(t,p):return struct.pack('>I',len(p))+t+p+struct.pack('>I',zlib.crc32(t+p)&0xffffffff)
    out=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',w,h,8,2,0,0,0))+chunk(b'sRGB',bytes([0]))+chunk(b'IDAT',zlib.compress(b''.join(b'\0'+r for r in rows),9))+chunk(b'IEND',b'')
    path.parent.mkdir(parents=True,exist_ok=True); path.write_bytes(out)
def fontless_icon():
    svg=R/'design/icon.svg'
    svg.write_text('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" role="img" aria-label="Papergrade: three print sheets and a registration mark">\n<rect width="256" height="256" fill="'+BG+'"/>\n'+'\n'.join(parts())+'\n</svg>\n')
    cat=R/'ios/Papergrade/Assets.xcassets'; icon=cat/'AppIcon.appiconset'
    icon.mkdir(parents=True,exist_ok=True)
    info={'info':{'author':'xcode','version':1}}
    (cat/'Contents.json').write_text(json.dumps(info,indent=2)+'\n')
    (icon/'Contents.json').write_text(json.dumps({'images':[{'size':'1024x1024','idiom':'universal','platform':'ios','filename':'Papergrade.png'}],**info},indent=2)+'\n')
    png(icon/'Papergrade.png',pixels(1024))
    base=R/'android/app/src/main/res'
    for density,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
        png(base/f'mipmap-{density}/ic_launcher.png',pixels(size))
    fol=base/'drawable'; fol.mkdir(parents=True,exist_ok=True)
    xml=['<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="256" android:viewportHeight="256">']
    for typ,col,d in shapes:
        if typ=='p': path='M'+' L'.join(f'{a},{b}' for a,b in d)+' Z'
        elif typ=='c':
            x,y,r=d;path=f'M{x-r},{y} a{r},{r} 0,1 0,{r*2} 0 a{r},{r} 0,1 0,-{r*2} 0 Z'
        else:
            x,y,xx,yy=d;path=f'M{x},{y} L{xx},{y} L{xx},{yy} L{x},{yy} Z'
        xml.append(f'  <path android:fillColor="{col}" android:pathData="{path}"/>')
    (fol/'papergrade_icon.xml').write_text('\n'.join(xml+['</vector>'])+'\n')
    fol=base/'mipmap-anydpi-v26';fol.mkdir(parents=True,exist_ok=True)
    (fol/'ic_launcher.xml').write_text(f'<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android"><background android:drawable="@color/papergrade_icon_ink"/><foreground android:drawable="@drawable/papergrade_icon"/></adaptive-icon>\n')
    fol=base/'values';fol.mkdir(parents=True,exist_ok=True)
    (fol/'papergrade-icon-colors.xml').write_text(f'<resources><color name="papergrade_icon_ink">{BG}</color></resources>\n')
if __name__=='__main__': fontless_icon()
