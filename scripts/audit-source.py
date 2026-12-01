#!/usr/bin/env python3
"""Check the staged/tracked publication surface without inspecting user files elsewhere."""
import hashlib,pathlib,plistlib,re,subprocess,sys,xml.etree.ElementTree as ET
root=pathlib.Path(__file__).resolve().parents[1]
files=[p.decode() for p in subprocess.check_output(['git','-C',str(root),'ls-files','-z']).split(b'\0') if p]
risky=re.compile(r'(-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{34,}|AKIA[0-9A-Z]{16}|(?:sk-proj-|sk-live-)[A-Za-z0-9_-]{24,}|/(?:Users|home)/[a-zA-Z0-9_.-]+/(?:\.ssh|Desktop|Developer|Documents))')
for name in files:
    path=root/name
    if not path.is_file(): raise SystemExit(f'index points to missing file: {name}')
    if path.suffix.lower() in ('.jks','.p12','.mobileprovision','.keystore','.ipa','.apk','.aab') or '/xcuserdata/' in name or name.endswith('local.properties'): raise SystemExit(f'private/build artifact: {name}')
    data=path.read_bytes()
    if len(data)>2_000_000: raise SystemExit(f'unexpected large file: {name}')
    if b'\0' not in data and risky.search(data.decode(errors='ignore')): raise SystemExit(f'inspect possible credential or personal path: {name}')
wrapper=root/'android/gradle/wrapper/gradle-wrapper.jar'
assert hashlib.sha256(wrapper.read_bytes()).hexdigest()=='81a82aaea5abcc8ff68b3dfcb58b3c3c429378efd98e7433460610fecd7ae45f','unverified wrapper'
ns='{http://schemas.android.com/apk/res/android}'; tools='{http://schemas.android.com/tools}'
manifest=ET.parse(root/'android/app/src/main/AndroidManifest.xml').getroot()
perms={el.attrib[ns+'name'] for el in manifest.findall('uses-permission') if el.get(tools+'node')!='remove'}
assert perms=={'android.permission.CAMERA'},'unexpected Android permission: '+str(perms)
plist=plistlib.loads((root/'ios/Papergrade/Info.plist').read_bytes())
assert {k for k in plist if k.endswith('UsageDescription')}=={'NSCameraUsageDescription','NSPhotoLibraryAddUsageDescription'},'unexpected Apple permission'
print(f'{len(files)} tracked files inspected. Wrapper hash and application-level permission allowlists pass. Check merged Android manifest in CI as well.')
