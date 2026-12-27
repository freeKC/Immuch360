#!/usr/bin/env python3
"""Read back what the light probe's APK (or a libvorqalux_rx.so) holds, for the CI (lot QUEST-LIGHT-RX-0).

  check_probe_apk.py apk --apk FILE --aapt AAPT --package NAME --feature-required true|false \
      --rxnative RxNative.kt --so-sha256 HEX --out DIR
  check_probe_apk.py library --so FILE --machine aarch64|x86_64 --rxnative RxNative.kt

The APK: its package, the permissions (HEADSET_CAMERA and CAMERA asked, INTERNET not), the HEADSET_CAMERA feature
required or not as its flavour says, no camera feature required, arm64-v8a native code only, libvorqalux_rx.so with
the SHA-256 of the published one, VORQALUX's LICENSE and NOTICE in its assets; then the library itself. The library: an
ELF of the machine, exporting the JNI function of every external fun of RxNative.kt. The dumps (aapt badging, the
manifest tree, the dynamic symbols) are written to DIR. Exit 1 with ::error:: lines on any finding.
"""

import argparse
import hashlib
import os
import re
import subprocess
import sys
import tempfile
import zipfile

LIBRARY = "lib/arm64-v8a/libvorqalux_rx.so"
JNI_PREFIX = "Java_com_vorqalux_sdk_internal_RxNative_"
HEADSET_CAMERA = "horizonos.permission.HEADSET_CAMERA"
HEADSET_FEATURE = "horizonos.feature.HEADSET_CAMERA"


def parse_badging(text):
    """The parts of `aapt dump badging` the checks read"""
    out = {
        "package": None,
        "permissions": [],
        "features_required": [],
        "features_not_required": [],
        "features_implied": [],
        "native_code": [],
        "launchable": None,
    }
    for raw in text.splitlines():
        line = raw.strip()
        m = re.match(r"package: name='([^']*)'", line)
        if m:
            out["package"] = m.group(1)
            continue
        m = re.match(r"uses-permission: name='([^']*)'", line)
        if m:
            out["permissions"].append(m.group(1))
            continue
        m = re.match(r"uses-feature-not-required: name='([^']*)'", line)
        if m:
            out["features_not_required"].append(m.group(1))
            continue
        m = re.match(r"uses-implied-feature: name='([^']*)'", line)
        if m:
            out["features_implied"].append(m.group(1))
            continue
        m = re.match(r"uses-feature: name='([^']*)'", line)
        if m:
            out["features_required"].append(m.group(1))
            continue
        m = re.match(r"native-code: (.*)", line)
        if m:
            out["native_code"] = re.findall(r"'([^']*)'", m.group(1))
            continue
        m = re.match(r"launchable-activity: name='([^']*)'", line)
        if m:
            out["launchable"] = m.group(1)
    return out


def rxnative_functions(kotlin_text):
    """The names of the external functions RxNative.kt declares"""
    return re.findall(r"external\s+fun\s+(\w+)\s*\(", kotlin_text)


def exported(readelf_text):
    """The defined dynamic symbols of `readelf --dyn-syms -W`"""
    names = set()
    for line in readelf_text.splitlines():
        parts = line.split()
        # Num: Value Size Type Bind Vis Ndx Name
        if len(parts) >= 8 and parts[0].endswith(":") and parts[6] != "UND":
            names.add(parts[7].split("@")[0])
    return names


def check_badging(b, package, feature_required):
    problems = []
    if b["package"] != package:
        problems.append(f"package {b['package']}, {package} expected")
    for p in (HEADSET_CAMERA, "android.permission.CAMERA"):
        if p not in b["permissions"]:
            problems.append(f"{p} is not asked")
    if "android.permission.INTERNET" in b["permissions"]:
        problems.append("INTERNET is asked: the probe must have no network")
    if feature_required:
        if HEADSET_FEATURE not in b["features_required"]:
            problems.append(f"{HEADSET_FEATURE} is not required in the required flavour")
    else:
        if HEADSET_FEATURE not in b["features_not_required"]:
            problems.append(f"{HEADSET_FEATURE} is not declared required=false")
    cameras = [f for f in b["features_required"] if f.startswith("android.hardware.camera")]
    if cameras:
        problems.append(f"camera features required: {cameras}")
    if b["native_code"] != ["arm64-v8a"]:
        problems.append(f"native code {b['native_code']}, arm64-v8a only expected")
    return problems


def check_library(path, machine, functions, readelf="readelf", out=None):
    problems = []
    header = subprocess.run([readelf, "-h", path], capture_output=True, text=True, check=True).stdout
    want = {"aarch64": "AArch64", "x86_64": "X86-64"}[machine]
    if want not in header:
        problems.append(f"{path}: not an {want} library")
    syms = subprocess.run([readelf, "--dyn-syms", "-W", path], capture_output=True, text=True, check=True).stdout
    dynamic = subprocess.run([readelf, "-d", "-W", path], capture_output=True, text=True, check=True).stdout
    if out:
        with open(os.path.join(out, "libvorqalux_rx.dyn-syms.txt"), "w") as f:
            f.write(syms)
        with open(os.path.join(out, "libvorqalux_rx.dynamic.txt"), "w") as f:
            f.write(dynamic)
    names = exported(syms)
    missing = [f for f in functions if JNI_PREFIX + f not in names]
    if missing:
        problems.append(f"JNI functions missing from the library: {missing}")
    needed = re.findall(r"\(NEEDED\)\s+Shared library: \[([^\]]+)\]", dynamic)
    print(f"{os.path.basename(path)}: {len(functions) - len(missing)} of {len(functions)} JNI functions, NEEDED {needed}")
    return problems


def run_apk(a):
    problems = []
    os.makedirs(a.out, exist_ok=True)
    badging = subprocess.run([a.aapt, "dump", "badging", a.apk], capture_output=True, text=True, check=True).stdout
    tree = subprocess.run([a.aapt, "dump", "xmltree", a.apk, "AndroidManifest.xml"], capture_output=True, text=True, check=True).stdout
    with open(os.path.join(a.out, "badging.txt"), "w") as f:
        f.write(badging)
    with open(os.path.join(a.out, "manifest-tree.txt"), "w") as f:
        f.write(tree)
    b = parse_badging(badging)
    print(f"package {b['package']}, launchable {b['launchable']}")
    print(f"permissions {b['permissions']}")
    print(f"features required {b['features_required']}, not required {b['features_not_required']}, implied {b['features_implied']}")
    print(f"native code {b['native_code']}")
    problems += check_badging(b, a.package, a.feature_required == "true")
    with zipfile.ZipFile(a.apk) as z:
        names = z.namelist()
        for asset in ("assets/vorqalux/LICENSE", "assets/vorqalux/NOTICE"):
            if asset not in names:
                problems.append(f"{asset} is not in the APK")
        if LIBRARY not in names:
            problems.append(f"{LIBRARY} is not in the APK")
            return problems
        data = z.read(LIBRARY)
    digest = hashlib.sha256(data).hexdigest()
    print(f"{LIBRARY}: {len(data)} bytes, SHA-256 {digest}")
    if a.so_sha256 and digest != a.so_sha256:
        problems.append(f"{LIBRARY}: SHA-256 {digest}, the published one is {a.so_sha256}")
    with open(a.rxnative) as f:
        functions = rxnative_functions(f.read())
    with tempfile.TemporaryDirectory() as tmp:
        so = os.path.join(tmp, "libvorqalux_rx.so")
        with open(so, "wb") as f:
            f.write(data)
        problems += check_library(so, "aarch64", functions, out=a.out)
    return problems


def run_library(a):
    with open(a.rxnative) as f:
        functions = rxnative_functions(f.read())
    return check_library(a.so, a.machine, functions)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = p.add_subparsers(dest="what", required=True)
    apk = sub.add_parser("apk")
    apk.add_argument("--apk", required=True)
    apk.add_argument("--aapt", required=True)
    apk.add_argument("--package", required=True)
    apk.add_argument("--feature-required", choices=["true", "false"], required=True)
    apk.add_argument("--rxnative", required=True)
    apk.add_argument("--so-sha256", default="")
    apk.add_argument("--out", required=True)
    lib = sub.add_parser("library")
    lib.add_argument("--so", required=True)
    lib.add_argument("--machine", choices=["aarch64", "x86_64"], required=True)
    lib.add_argument("--rxnative", required=True)
    a = p.parse_args(argv)
    problems = run_apk(a) if a.what == "apk" else run_library(a)
    for problem in problems:
        print(f"::error::{problem}")
    if not problems:
        print("all checks passed")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
