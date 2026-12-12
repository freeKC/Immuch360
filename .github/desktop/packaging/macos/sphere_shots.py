#!/usr/bin/env python3
"""Takes the screenshots of integration_test/desktop_spherical_macos_test.dart, which runs in the sandbox of the debug
app and cannot run screencapture itself (desktop parity lot S1).

The test writes <name>.request.json ({"name", "pid"}) into immuch360-sphere-macos/ of its temporary folder (the app's
container, ~/Library/Containers/<bundle id>/Data/tmp/); for each request this script writes <name>.window.json (the
window's and the main display's bounds and the window's number, from window_bounds, and "capture": what the picture
holds) and <name>.png, then <name>.done, which the test waits for. The picture is the app's window alone
(screencapture -l <number> -o, without its shadow, "capture": "window"): a window of another process over it, such as
the dialog "Allow "Python" to find devices on local networks?" that the macOS 15.8.3 image of the runners (20261207)
showed in the middle of the screen, is not in it. Only when the window has no number or screencapture -l fails is it
the main display (screencapture -x, "capture": "screen"), said in the log.

Run in the background while the test runs; with --final it copies what the test left (pictures, window bounds,
record.json, progress.txt; not the clips) to --copy-to once and ends. --name names the test's folder:
immuch360-sphere-macos by default, immuch360-raw-stitch for integration_test/desktop_raw_stitch_test.dart (desktop
parity lot S2), which asks for its screenshots the same way.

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


def capture(picture, number):
    """The window [number] alone into [picture], else the main display: (what it holds, screencapture's result)"""
    if number is not None:
        picture.unlink(missing_ok=True)
        shot = subprocess.run(["screencapture", "-x", "-o", f"-l{number}", str(picture)], capture_output=True,
                              text=True, timeout=60)
        if shot.returncode == 0 and picture.exists() and picture.stat().st_size > 0:
            return "window", shot
        print(f"screencapture -l{number} failed (exit {shot.returncode} {shot.stderr.strip()}): the whole screen",
              flush=True)
    shot = subprocess.run(["screencapture", "-x", str(picture)], capture_output=True, text=True, timeout=60)
    return "screen", shot


def take(folder, request, helper):
    data = json.loads(request.read_text())
    name, pid = data["name"], data["pid"]
    bounds = subprocess.run([helper, str(pid)], capture_output=True, text=True, timeout=30)
    try:
        found = json.loads(bounds.stdout)
    except ValueError:
        found = {"error": bounds.stderr or bounds.stdout}
    number = found.get("windowNumber") if "window" in found else None
    kind, shot = capture(folder / f"{name}.png", number)
    found["capture"] = kind
    (folder / f"{name}.window.json").write_text(json.dumps(found, sort_keys=True))
    (folder / f"{name}.done").write_text(f"screencapture ({kind}) exit {shot.returncode} {shot.stderr.strip()}\n")
    print(f"{time.strftime('%H:%M:%S')} {name}: window {json.dumps(found, sort_keys=True)} screencapture ({kind}) "
          f"{shot.returncode}", flush=True)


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
