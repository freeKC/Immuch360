#!/usr/bin/env python3
"""The receiving library of the light probe, out of a published Immuch360 file (lot QUEST-LIGHT-RX-0).

The probe never builds VORQALUX: it takes libvorqalux_rx.so out of the arm64 APK of release v3.4.11-62 (for the
headset), or out of the Linux .deb of desktop build 43 (for the JVM tests that call the real receiver), both built from
the pin of the app's submodule. The file is downloaded (or given with --file), its SHA-256 checked against
rx-library.lock.json, the library taken out, its ELF header checked (64 bits, the machine of the lock), and its own
SHA-256 checked when the lock has one, then written with a note of both digests:

  fetch_rx_library.py --which android --out DIR   DIR/arm64-v8a/libvorqalux_rx.so and DIR/rx-library.json
  fetch_rx_library.py --which linux --out DIR     DIR/libvorqalux_rx.so and DIR/rx-library.json

Exit 1 on any mismatch, with the reason.
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile

MACHINES = {"aarch64": 183, "x86_64": 62}
LIBRARY = "libvorqalux_rx.so"


class Refused(Exception):
    pass


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def download(url, dest, attempts=4):
    last = None
    for i in range(attempts):
        try:
            with urllib.request.urlopen(url, timeout=120) as r, open(dest, "wb") as f:
                shutil.copyfileobj(r, f, 1 << 20)
            return
        except OSError as e:
            last = e
            time.sleep(5 * (i + 1))
    raise Refused(f"download of {url} failed: {last}")


def check_elf(data, machine):
    if len(data) < 64 or data[:4] != b"\x7fELF":
        raise Refused("not an ELF file")
    if data[4] != 2:
        raise Refused("not a 64 bit ELF file")
    little = data[5] == 1
    e_machine = int.from_bytes(data[18:20], "little" if little else "big")
    if e_machine != MACHINES[machine]:
        raise Refused(f"ELF machine {e_machine}, {MACHINES[machine]} ({machine}) expected")


def member_of_apk(path, member):
    with zipfile.ZipFile(path) as z:
        try:
            return z.read(member)
        except KeyError:
            raise Refused(f"{member} is not in the APK")


def member_of_deb(path, member, work):
    target = os.path.join(work, "deb")
    subprocess.run(["dpkg-deb", "-x", path, target], check=True)
    found = os.path.join(target, member)
    if not os.path.isfile(found):
        raise Refused(f"{member} is not in the .deb")
    with open(found, "rb") as f:
        return f.read()


def fetch(lock, which, out, given=None, work=None):
    entry = lock[which]
    own = work is None
    work = work or tempfile.mkdtemp(prefix="rx-library-")
    try:
        path = given or os.path.join(work, entry["asset"])
        if given is None:
            download(entry["url"], path)
        digest = sha256_of(path)
        if digest != entry["sha256"]:
            raise Refused(f"{entry['asset']}: SHA-256 {digest}, {entry['sha256']} expected")
        if which == "android":
            data = member_of_apk(path, entry["member"])
        else:
            data = member_of_deb(path, entry["member"], work)
        check_elf(data, entry["machine"])
        so_digest = hashlib.sha256(data).hexdigest()
        if entry.get("so_sha256") and so_digest != entry["so_sha256"]:
            raise Refused(f"{LIBRARY}: SHA-256 {so_digest}, {entry['so_sha256']} expected")
        folder = os.path.join(out, "arm64-v8a") if which == "android" else out
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, LIBRARY), "wb") as f:
            f.write(data)
        note = {
            "which": which,
            "release": entry["release"],
            "asset": entry["asset"],
            "asset_sha256": digest,
            "member": entry["member"],
            "so_sha256": so_digest,
            "so_size": len(data),
            "vorqalux_pin": lock.get("vorqalux_pin"),
        }
        with open(os.path.join(out, "rx-library.json"), "w") as f:
            json.dump(note, f, indent=2)
            f.write("\n")
        return note
    finally:
        if own:
            shutil.rmtree(work, ignore_errors=True)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--which", choices=["android", "linux"], required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--lock", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "rx-library.lock.json"))
    p.add_argument("--file", help="the APK or .deb already downloaded")
    a = p.parse_args(argv)
    with open(a.lock) as f:
        lock = json.load(f)
    try:
        note = fetch(lock, a.which, a.out, given=a.file)
    except Refused as e:
        print(f"refused: {e}", file=sys.stderr)
        return 1
    print(json.dumps(note, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
