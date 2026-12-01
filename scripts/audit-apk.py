#!/usr/bin/env python3
"""Validate 16-KiB page alignment of our APK's native 64-bit packaged libraries, if present."""
import pathlib,struct,sys,zipfile
def alignments(elf):
    if len(elf)<64 or elf[:4]!=b'\x7fELF' or elf[4:6]!=bytes((2,1)): raise ValueError('expected a 64-bit little-endian Android ELF')
    off=struct.unpack_from('<Q',elf,32)[0]
    ents,num=struct.unpack_from('<HH',elf,54)
    if ents<56 or not num or off+num*ents>len(elf): raise ValueError('unreadable program headers')
    for i in range(num):
        at=off+i*ents
        if struct.unpack_from('<I',elf,at)[0]==1:
            yield struct.unpack_from('<Q',elf,at+48)[0]
def main(path):
    count=0
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():
            if not n.startswith(('lib/arm64-v8a/','lib/x86_64/')) or not n.endswith('.so'):continue
            a=list(alignments(z.read(n)))
            if not a or any(v<16384 or v&(v-1) for v in a):raise SystemExit(f'{n}: unsupported LOAD alignment {a}')
            print(f'{n}: {min(a)} minimum PT_LOAD alignment');count+=1
    print(f'{count} packaged 64-bit shared libraries inspected. Alignment alone is not physical 16-KiB hardware testing.')
if __name__=='__main__': main(pathlib.Path(sys.argv[1]))
