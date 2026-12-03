#!/usr/bin/env python3
"""Exercise native pixel emitters against a Python oracle. Missing requested compiler is an error."""
import argparse,hashlib,pathlib,subprocess,sys,tempfile
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'tests'))
from test_film import trace
from test_tonal_proof import neutral_trace
arg=argparse.ArgumentParser()
arg.add_argument('platforms',nargs='+',choices=['swift','java'])
args=arg.parse_args()
ref=[("original recipes",trace(),[]),("neutral reference",neutral_trace(),["--neutral"])]
with tempfile.TemporaryDirectory() as temp:
    td=pathlib.Path(temp)
    for platform in args.platforms:
        if platform=='swift':
            subprocess.run(['swiftc','-module-cache-path',str(td/'module-cache'),'-O',str(root/'ios/Papergrade/PapergradeFilm.swift'),str(root/'tests/FilmTrace.swift'),'-o',str(td/'trace')],check=True)
            command=[str(td/'trace')]
        else:
            subprocess.run(['javac','-d',temp,str(root/'android/app/src/main/java/studio/papergrade/camera/PapergradeFilm.java'),str(root/'tests/FilmTrace.java')],check=True)
            command=['java','-cp',temp,'FilmTrace']
        for name, expected, extra_args in ref:
            native=subprocess.check_output(command+extra_args)
            if native!=expected:
                idx=next((i for i,(a,b) in enumerate(zip(native,expected)) if a!=b),min(len(native),len(expected)))
                raise SystemExit(f'{platform} [{name}] disagrees at output {idx}, got {len(native)} bytes vs {len(expected)}')
            print(f'{platform} [{name}]: {len(expected):,} bytes; SHA256 {hashlib.sha256(expected).hexdigest()}')
