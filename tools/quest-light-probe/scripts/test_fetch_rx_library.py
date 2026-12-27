"""Tests of fetch_rx_library.py on files made here: the library is taken out only from the file of the lock's digest,
only when it is an ELF of the lock's machine, and only with the library's own digest when the lock has one."""

import hashlib
import importlib.util
import json
import os
import tempfile
import unittest
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("fetch_rx_library", os.path.join(HERE, "fetch_rx_library.py"))
fetch_rx_library = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fetch_rx_library)


def elf(machine):
    header = bytearray(64)
    header[:4] = b"\x7fELF"
    header[4] = 2
    header[5] = 1
    header[18:20] = machine.to_bytes(2, "little")
    return bytes(header) + b"library body"


class FetchTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = self.dir.name

    def tearDown(self):
        self.dir.cleanup()

    def apk(self, library):
        path = os.path.join(self.root, "app.apk")
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("AndroidManifest.xml", b"manifest")
            z.writestr("lib/arm64-v8a/libvorqalux_rx.so", library)
        with open(path, "rb") as f:
            return path, hashlib.sha256(f.read()).hexdigest()

    def lock(self, digest, so_sha256=None):
        return {
            "vorqalux_pin": "1a011c5022d36f3ad4ac734ce37fb318b6c9f8a6",
            "android": {
                "release": "v0",
                "asset": "app.apk",
                "url": "https://example.invalid/app.apk",
                "sha256": digest,
                "member": "lib/arm64-v8a/libvorqalux_rx.so",
                "machine": "aarch64",
                "so_sha256": so_sha256,
            },
        }

    def test_the_library_of_the_locked_apk_is_written_with_both_digests(self):
        library = elf(183)
        path, digest = self.apk(library)
        out = os.path.join(self.root, "out")
        note = fetch_rx_library.fetch(self.lock(digest), "android", out, given=path, work=self.root)
        with open(os.path.join(out, "arm64-v8a", "libvorqalux_rx.so"), "rb") as f:
            self.assertEqual(f.read(), library)
        self.assertEqual(note["asset_sha256"], digest)
        self.assertEqual(note["so_sha256"], hashlib.sha256(library).hexdigest())
        with open(os.path.join(out, "rx-library.json")) as f:
            self.assertEqual(json.load(f)["so_size"], len(library))

    def test_another_apk_is_refused(self):
        path, _ = self.apk(elf(183))
        with self.assertRaisesRegex(fetch_rx_library.Refused, "SHA-256"):
            fetch_rx_library.fetch(self.lock("0" * 64), "android", os.path.join(self.root, "out"), given=path, work=self.root)

    def test_a_library_of_another_machine_is_refused(self):
        path, digest = self.apk(elf(62))
        with self.assertRaisesRegex(fetch_rx_library.Refused, "machine 62"):
            fetch_rx_library.fetch(self.lock(digest), "android", os.path.join(self.root, "out"), given=path, work=self.root)

    def test_a_library_of_another_digest_is_refused_when_the_lock_has_one(self):
        path, digest = self.apk(elf(183))
        with self.assertRaisesRegex(fetch_rx_library.Refused, "libvorqalux_rx.so: SHA-256"):
            fetch_rx_library.fetch(
                self.lock(digest, so_sha256="1" * 64), "android", os.path.join(self.root, "out"), given=path, work=self.root
            )

    def test_not_an_elf_file_is_refused(self):
        path, digest = self.apk(b"not a library at all" * 10)
        with self.assertRaisesRegex(fetch_rx_library.Refused, "not an ELF"):
            fetch_rx_library.fetch(self.lock(digest), "android", os.path.join(self.root, "out"), given=path, work=self.root)


if __name__ == "__main__":
    unittest.main()
