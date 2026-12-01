#!/usr/bin/env python3
"""Inspect built packages (not just source manifests). Run after native :assembleRelease / Xcode build."""
import pathlib,plistlib,sys,xml.etree.ElementTree as ET
base=pathlib.Path(sys.argv[2])
mode=sys.argv[1]
if mode=='android':
    # AGP final packaging path includes merged manifest contributed by transitive dependencies.
    paths=[p for p in base.rglob('AndroidManifest.xml') if ('/packaged_manifests/release/' in p.as_posix() or '/merged_manifests/release/' in p.as_posix())]
    if not paths: raise SystemExit(f'No final Android release manifest under {base}')
    ns='{http://schemas.android.com/apk/res/android}'
    for p in paths:
        m=ET.parse(p).getroot(); app=m.find('application'); package=m.get('package')
        assert package=='studio.papergrade.camera' and app is not None,'unexpected application'
        sdk=m.find('uses-sdk'); assert sdk is not None and int(sdk.get(ns+'targetSdkVersion','0'))>=36 and int(sdk.get(ns+'minSdkVersion','0'))==29,'incorrect Android install/target SDK range'
        own=package+'.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'
        perms={el.get(ns+'name') for t in ('uses-permission','uses-permission-sdk-23') for el in m.findall(t)}
        assert 'android.permission.CAMERA' in perms and not (perms-{'android.permission.CAMERA',own}),f'unexpected merged permission: {perms}'
        if own in perms: assert any(el.get(ns+'name')==own and el.get(ns+'protectionLevel') in ('signature','0x2') for el in m.findall('permission')), 'unprotected local receiver'
        assert app.get(ns+'allowBackup')=='false' and app.get(ns+'usesCleartextTraffic')=='false'
    print(f'Android: validated {len(paths)} final manifests. Only external permission: CAMERA.')
elif mode=='apple':
    app=base
    cfg=plistlib.loads((app/'Info.plist').read_bytes())
    assert cfg.get('CFBundlePackageType')=='APPL' and cfg.get('NSCameraUsageDescription')
    assert {k for k in cfg if k.endswith('UsageDescription')}=={'NSCameraUsageDescription','NSPhotoLibraryAddUsageDescription'},'unexpected permission purpose'
    privacy=plistlib.loads((app/'PrivacyInfo.xcprivacy').read_bytes())
    assert privacy.get('NSPrivacyTracking') is False and privacy.get('NSPrivacyCollectedDataTypes')==[]
    reasons=privacy.get('NSPrivacyAccessedAPITypes')
    assert reasons==[{'NSPrivacyAccessedAPIType':'NSPrivacyAccessedAPICategorySystemBootTime','NSPrivacyAccessedAPITypeReasons':['35F9.1']}], 'unexpected required-reason API declaration'
    assert not list(app.rglob('negative.jpg')) and not list(app.rglob('coffee.png'))
    print('Apple: built app includes source privacy manifest and camera / add-only usage purposes.')
else: raise SystemExit('usage: audit-package.py {android RELEASE_BUILD_DIR|apple APP_BUNDLE}')
