#!/usr/bin/env python3
"""A successful Gradle exit is not sufficient if the virtual camera test was skipped."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

required = {
    "VirtualCameraFlowTest.rearCameraFrameThenShutterThenReopenedNegativeThenPrint",
    "NativeDarkroomTest.realDecodedJpegDrivesProofAndPngForAllExifOrientations",
    "NativeDarkroomTest.cancelThenPublishThenRemovePrivateNegative",
    "NativeDarkroomTest.restoreAsShotReprintsOriginalPixelsWithoutInventingMissingCaptureSettings",
    "NativeDarkroomTest.recentUsesCommittedIdentityAndReadOnlyThumbnailWithoutRevivingDeletedPath",
    "NativeDarkroomTest.tonalPairMatchesBitmapsAndKeepsNeutralReferenceAcrossLooks",
    "NativeDarkroomTest.stripRegionsMatchRealUprightJpegPixelsAndFitCenterShowsDetail",
    "NativeNavigationTest.contactSheetIndependentOfCameraPermissionAndBackWorks",
}
if len(sys.argv) != 2:
    sys.exit("usage: verify-instrumentation.py ANDROID_TEST_RESULTS_DIRECTORY")
seen = set()
for p in Path(sys.argv[1]).rglob("*.xml"):
    for case in ET.parse(p).getroot().iter("testcase"):
        name = case.get("classname", "").split(".")[-1] + "." + case.get("name", "")
        if name not in required:
            continue
        markers = {child.tag for child in case}
        if markers & {"skipped", "failure", "error", "ignored"} or case.get("status", "").lower() in {"notrun", "skipped", "ignored"}:
            sys.exit(f"Required real emulator path failed or skipped: {name}")
        seen.add(name)
        print(f"PASS  {name} ({case.get('time', '?')}s)")
if seen != required:
    sys.exit("Missing required executed instrumentation: " + ", ".join(sorted(required - seen)))
