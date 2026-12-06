#!/usr/bin/env python3
"""Takes the screenshots of integration_test/desktop_spherical_macos_test.dart, which runs in the sandbox of the debug
app and cannot run screencapture itself (desktop parity lot S1).

The test writes <name>.request.json ({"name", "pid"}) into immuch360-sphere-macos/ of its temporary folder (the app's
container, ~/Library/Containers/<bundle id>/Data/tmp/); for each request this script writes <name>.window.json (the
window's and the main display's bounds, from window_bounds) and <name>.png (screencapture -x, the main display), then
<name>.done, which the test waits for. Run in the background while the test runs; with --final it copies what the test
left (pictures, window bounds, record.json, progress.txt; not the clips) to --copy-to once and ends. --name names the
test's folder: immuch360-sphere-macos by default, immuch360-raw-stitch for integration_test/desktop_raw_stitch_test.dart
(desktop parity lot S2), which asks for its screenshots the same way.

Usage: sphere_shots.py --helper <window_bounds> --copy-to <folder> [--name NAME] [--final] [--seconds N]
"""

import argparse
import glob
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

NAME = "immuch360-sphere-macos"


def find_folder(name=NAME):
    patterns = [
        os.path.expanduser(f"~/Library/Containers/*/Data/tmp/{name}"),
        f"/private/var/folders/*/*/T/{name}",
        f"/tmp/{name}",
    ]
    for pattern in patterns:
        found = sorted(glob.glob(pattern), key=os.path.getmtime)
        if found:
            return Path(found[-1])
    return None


def take(folder, request, helper):
    data = json.loads(request.read_text())
    name, pid = data["name"], data["pid"]
    bounds = subprocess.run([helper, str(pid)], capture_output=True, text=True, timeout=30)
    (folder / f"{name}.window.json").write_text(bounds.stdout or json.dumps({"error": bounds.stderr}))
    shot = subprocess.run(["screencapture", "-x", str(folder / f"{name}.png")], capture_output=True, text=True,
                          timeout=60)
    (folder / f"{name}.done").write_text(f"screencapture exit {shot.returncode} {shot.stderr.strip()}\n")
    print(f"{time.strftime('%H:%M:%S')} {name}: window {bounds.stdout.strip()} screencapture {shot.returncode}",
          flush=True)


def copy(folder, destination):
    destination.mkdir(parents=True, exist_ok=True)
    for path in folder.iterdir():
        if path.is_file() and path.suffix in (".png", ".json", ".txt", ".done"):
            shutil.copy2(path, destination / path.name)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--helper", required=True)
    parser.add_argument("--copy-to", required=True)
    parser.add_argument("--final", action="store_true")
    parser.add_argument("--seconds", type=int, default=1500)
    parser.add_argument("--name", default=NAME)
    args = parser.parse_args()
    destination = Path(args.copy_to)
    if args.final:
        folder = find_folder(args.name)
        if folder is None:
            print(f"no {args.name} folder found")
            return 1
        copy(folder, destination)
        print(f"copied {folder} to {destination}")
        return 0
    end = time.time() + args.seconds
    folder = None
    while time.time() < end:
        folder = folder or find_folder(args.name)
        if folder is not None:
            if folder.exists():
                for request in sorted(folder.glob("*.request.json")):
                    name = request.name[: -len(".request.json")]
                    if not (folder / f"{name}.done").exists():
                        try:
                            take(folder, request, args.helper)
                        except Exception as error:  # the test waits for .done: say why there is no picture
                            (folder / f"{name}.done").write_text(f"failed: {error}\n")
                            print(f"{name}: failed: {error}", flush=True)
            if (folder / "record.done").exists():
                copy(folder, destination)
                print("the test wrote its record", flush=True)
                return 0
        time.sleep(0.3)
    print("timed out", flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
