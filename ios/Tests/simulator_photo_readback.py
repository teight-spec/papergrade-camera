#!/usr/bin/env python3
"""Optional read-back of one generated asset in a freshly created hosted CI Simulator.

No Photos APIs or database access. The test's own cache receipt identifies the exact fixture.
A runtime that does not expose the PNG original in its DCIM files yields no read-back claim.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time
import uuid


BUNDLE = "studio.papergrade.camera"
DEVICE_PREFIX = "Papergrade acceptance "
PNG = b"\x89PNG\r\n\x1a\n"
FIXTURE_LIMIT = 256 * 1024


def simulator_data(device_id):
    device = Path.home().resolve() / "Library/Developer/CoreSimulator/Devices" / device_id
    if not device.is_dir():
        return None  # Unknown simulator layout; do not look elsewhere.
    if device.resolve() != device:
        raise ValueError("refusing a symlinked simulator device")
    info = device / "device.plist"
    if info.is_symlink() or not info.is_file():
        raise ValueError("simulator identity could not be verified")
    with info.open("rb") as file:
        if plistlib.load(file).get("name") != DEVICE_PREFIX + os.environ["GITHUB_RUN_ID"]:
            raise ValueError("not the fresh Papergrade simulator named for this hosted run")
    data = device / "data"
    if data.resolve() != data:
        raise ValueError("refusing a symlinked simulator data root")
    return data if data.is_dir() else None


def pngs(data):
    dcim = data / "Media/DCIM"
    if dcim.resolve() != dcim:
        raise ValueError("refusing a symlinked DCIM root")
    files = {}
    for directory, _, names in os.walk(dcim, followlinks=False):
        for name in names:
            path = Path(directory) / name
            if path.suffix.lower() == ".png" and not path.is_symlink() and path.is_file():
                files[str(path.relative_to(dcim))] = path
    return files


def receipt_for(data, device_id):
    path = subprocess.check_output(
        ["xcrun", "simctl", "get_app_container", device_id, BUNDLE, "data"], text=True
    ).strip()
    container = Path(path).resolve(strict=True)
    expected_parent = data / "Containers/Data/Application"
    if container.parent != expected_parent:
        raise ValueError("app container is outside the freshly created simulator")
    receipt = container / "Library/Caches" / f"Papergrade-CI-Photos-{device_id}.sha256"
    if receipt.resolve() != receipt or not receipt.is_file() or receipt.stat().st_size > 65:
        raise ValueError("missing or malformed simulator PhotoKit receipt")
    digest = receipt.read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise ValueError("invalid simulator PhotoKit receipt")
    return digest


def verify(data, before, digest):
    for _ in range(24):
        current = pngs(data)
        created = [path for name, path in current.items() if name not in before]
        if created:
            if len(created) != 1:
                raise ValueError(f"expected just one new system PNG, found {len(created)}")
            with created[0].open("rb") as file:
                payload = file.read(FIXTURE_LIMIT + 1)
            if not payload.startswith(PNG) or len(payload) > FIXTURE_LIMIT:
                raise ValueError("unexpected system image format or size")
            if hashlib.sha256(payload).hexdigest() != digest:
                raise ValueError("system PNG does not match the fixture passed to PhotoKit")
            print("PASS  one new system PNG read back from only the disposable simulator DCIM, byte-identical to the committed fixture")
            return
        time.sleep(0.25)
    print("UNVERIFIED READ-BACK  No new PNG original exposed in simulator DCIM; only the add-only PhotoKit acknowledgment was verified")


def main():
    if sys.platform != "darwin" or not (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
        and re.fullmatch(r"[0-9]+", os.environ.get("GITHUB_RUN_ID", ""))
    ):
        raise ValueError("disposable GitHub-hosted Mac runner required")
    cli = argparse.ArgumentParser(description=__doc__)
    sub = cli.add_subparsers(dest="command", required=True)
    sub.add_parser("snapshot").add_argument("simulator_uuid")
    read = sub.add_parser("verify")
    read.add_argument("simulator_uuid")
    read.add_argument("bundle_id", choices=[BUNDLE])
    read.add_argument("snapshot", type=Path)
    args = cli.parse_args()
    device_id = str(uuid.UUID(args.simulator_uuid)).upper()
    data = simulator_data(device_id)
    if args.command == "snapshot":
        json.dump({"id": device_id, "pngs": sorted(pngs(data)) if data else None}, sys.stdout)
    else:
        baseline = json.loads(args.snapshot.read_text(encoding="utf-8"))
        if baseline["id"] != device_id:
            raise ValueError("snapshot is from another simulator")
        if data is None or baseline["pngs"] is None:
            print("UNVERIFIED READ-BACK  Simulator private layout not exposed; only the add-only PhotoKit acknowledgment was verified")
            return
        verify(data, set(baseline["pngs"]), receipt_for(data, device_id))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        raise SystemExit(f"Simulator Photos check: {exc}") from exc
