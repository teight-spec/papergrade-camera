#!/bin/bash
# Package and inspect only. No key, store, remote upload, or device is used.
set -euo pipefail
cd "$(dirname "$0")/../android"
./gradlew --no-daemon :app:bundleRelease
python3 - <<'PY'
from pathlib import Path
from zipfile import ZipFile
bundle=Path('app/build/outputs/bundle/release/app-release.aab')
with ZipFile(bundle) as z:
    files=set(z.namelist()); assert z.testzip() is None,'invalid archive'
    assert {'BundleConfig.pb','base/manifest/AndroidManifest.xml','base/dex/classes.dex'}<=files,'missing module'
    assert not [n for n in files if n.startswith('META-INF/') and n.endswith(('.SF','.RSA','.DSA','.EC'))], 'release unexpectedly signed'
print('Unsigned App Bundle verified; no signing, installation or Play publication.')
PY
