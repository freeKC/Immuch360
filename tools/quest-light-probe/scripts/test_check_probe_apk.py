"""Tests of check_probe_apk.py on text as aapt and readelf write it: what is read of the badging, of RxNative.kt and of
the dynamic symbols, and what the checks refuse."""

import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("check_probe_apk", os.path.join(HERE, "check_probe_apk.py"))
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

BADGING = """package: name='com.aprogsys.immuch360.lightprobe' versionCode='1' versionName='0.1.0' platformBuildVersionName='14'
sdkVersion:'32'
targetSdkVersion:'34'
uses-permission: name='horizonos.permission.HEADSET_CAMERA'
uses-permission: name='android.permission.CAMERA'
application-label:'Immuch360 light probe'
launchable-activity: name='com.aprogsys.immuch360.lightprobe.LightProbeActivity'  label='' icon=''
feature-group: label=''
  uses-feature-not-required: name='horizonos.feature.HEADSET_CAMERA'
  uses-feature-not-required: name='android.hardware.camera2.any'
  uses-feature-not-required: name='android.hardware.camera'
  uses-feature: name='android.hardware.faketouch'
  uses-implied-feature: name='android.hardware.faketouch' reason='default feature for all apps'
main
supports-screens: 'small' 'normal' 'large' 'xlarge'
native-code: 'arm64-v8a'
"""

READELF = """
Symbol table '.dynsym' contains 4 entries:
   Num:    Value          Size Type    Bind   Vis      Ndx Name
     0: 0000000000000000     0 NOTYPE  LOCAL  DEFAULT  UND
     1: 0000000000000000     0 FUNC    GLOBAL DEFAULT  UND memcpy@LIBC (2)
     2: 00000000000a1b20   120 FUNC    GLOBAL DEFAULT   12 Java_com_vorqalux_sdk_internal_RxNative_nativeOpen
     3: 00000000000a1c20    80 FUNC    GLOBAL DEFAULT   12 Java_com_vorqalux_sdk_internal_RxNative_nativeAbiVersion
"""

RXNATIVE = """internal object RxNative {
    @JvmStatic external fun nativeAbiVersion(): Int
    @JvmStatic external fun nativeOpen(
        storageRoot: String,
    ): Long
}"""


class BadgingTest(unittest.TestCase):
    def test_what_is_read(self):
        b = check.parse_badging(BADGING)
        self.assertEqual(b["package"], "com.aprogsys.immuch360.lightprobe")
        self.assertEqual(b["permissions"], ["horizonos.permission.HEADSET_CAMERA", "android.permission.CAMERA"])
        self.assertEqual(b["features_not_required"], ["horizonos.feature.HEADSET_CAMERA", "android.hardware.camera2.any", "android.hardware.camera"])
        self.assertEqual(b["features_required"], ["android.hardware.faketouch"])
        self.assertEqual(b["features_implied"], ["android.hardware.faketouch"])
        self.assertEqual(b["native_code"], ["arm64-v8a"])
        self.assertEqual(b["launchable"], "com.aprogsys.immuch360.lightprobe.LightProbeActivity")

    def test_the_optional_flavour_passes(self):
        self.assertEqual(check.check_badging(check.parse_badging(BADGING), "com.aprogsys.immuch360.lightprobe", False), [])

    def test_the_required_flavour_needs_the_feature_required(self):
        problems = check.check_badging(check.parse_badging(BADGING), "com.aprogsys.immuch360.lightprobe", True)
        self.assertEqual(len(problems), 1)
        self.assertIn("is not required", problems[0])
        required = BADGING.replace("uses-feature-not-required: name='horizonos.feature.HEADSET_CAMERA'", "uses-feature: name='horizonos.feature.HEADSET_CAMERA'")
        self.assertEqual(check.check_badging(check.parse_badging(required), "com.aprogsys.immuch360.lightprobe", True), [])

    def test_what_is_refused(self):
        bad = (
            BADGING.replace("lightprobe'", "other'", 1)
            .replace("uses-permission: name='android.permission.CAMERA'", "uses-permission: name='android.permission.INTERNET'")
            .replace("uses-feature-not-required: name='android.hardware.camera'", "uses-feature: name='android.hardware.camera'")
            .replace("native-code: 'arm64-v8a'", "native-code: 'arm64-v8a' 'x86_64'")
        )
        problems = check.check_badging(check.parse_badging(bad), "com.aprogsys.immuch360.lightprobe", False)
        text = "\n".join(problems)
        for part in ("package", "android.permission.CAMERA is not asked", "INTERNET", "camera features required", "native code"):
            self.assertIn(part, text)


class SymbolsTest(unittest.TestCase):
    def test_the_external_functions_of_rxnative(self):
        self.assertEqual(check.rxnative_functions(RXNATIVE), ["nativeAbiVersion", "nativeOpen"])

    def test_defined_dynamic_symbols_only(self):
        names = check.exported(READELF)
        self.assertIn("Java_com_vorqalux_sdk_internal_RxNative_nativeOpen", names)
        self.assertIn("Java_com_vorqalux_sdk_internal_RxNative_nativeAbiVersion", names)
        self.assertNotIn("memcpy", names)

    def test_the_real_rxnative_at_the_pin_when_present(self):
        path = os.path.join(HERE, "..", "..", "..", "mobile", "packages", "immuch_vorqalux", "third_party", "vorqalux",
                            "apps", "android", "sdk", "src", "main", "java", "com", "vorqalux", "sdk", "internal", "RxNative.kt")
        if not os.path.isfile(path):
            self.skipTest("the submodule is not fetched")
        with open(path) as f:
            functions = check.rxnative_functions(f.read())
        self.assertEqual(len(functions), 19)
        for f in ("nativeOpen", "nativeSubmitFrame", "nativePendingOffer", "nativeConfirm", "nativeProgress", "nativeFinalize", "nativeSnapshotJson"):
            self.assertIn(f, functions)


if __name__ == "__main__":
    unittest.main()
