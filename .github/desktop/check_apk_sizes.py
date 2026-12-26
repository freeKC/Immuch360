#!/usr/bin/env python3
"""Gate of Immuch360 Desktop: the phone APKs keep their size (design 8.4 point 4).

The desktop work must not change what the phones ship. Apart from the plugin lists, the size of each APK is the
plainest sign of it: a desktop package that slipped into the Android build, or an asset added for the computers,
shows as growth. This compares release APKs (and the bundle) with those of a published release, kind by kind (each
ABI, the universal APK, the Quest APK, the AAB), and fails when one differs by more than the threshold.

  check_apk_sizes.py --release v3.3.0-rc.0-20 APK ...            sizes of that release of freeKC/Immuch360 (GitHub API)
  check_apk_sizes.py --reference-json FILE APK ...               sizes from a file: {"arm64-v8a": 134198546, ...}
  check_apk_sizes.py --release TAG --reference-json FILE APK ... sizes of the release TAG, from a file (no API call)
  check_apk_sizes.py --release TAG --kind-threshold quest=7 APK ...   one kind with its own threshold

APK names as Flutter writes them (app-arm64-v8a-phone-release.apk) or as the release has them
(Immuch360-v3.3.0-rc.0-20-arm64-v8a-release.apk). A local release build signed with another key differs by a few
kilobytes, far under the default 1 %.

A release that adds a known weight to one kind gets a threshold of its own for that kind, once: in
ONE_TIME_KIND_THRESHOLDS below, keyed by the published release it is compared with (--release), or by hand with
--kind-threshold KIND=PERCENT (repeatable), which wins over the table. Every other kind keeps --threshold. The release
after it compares with that release and the ordinary threshold again.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys
import urllib.request

# The Quest first: its APK is arm64 too
KINDS = ('quest', 'arm64-v8a', 'armeabi-v7a', 'x86_64')
ALL_KINDS = KINDS + ('universal', 'aab')

# One-time thresholds in percent, by the published release the build is compared with: each entry is for the one
# release that adds a known weight, never for the release after it.
ONE_TIME_KIND_THRESHOLDS = {
    # 29 October 2026, for Android build 32, the release of the AI immersive features (phases 1 to 3), compared with
    # release 31. The packages of feat-ai-immersive at 8e50a3a1d (CI run 40783336966, same tree; the same to the byte at
    # 852935654, run 40788776138), against release 31:
    #   The Quest APK, 155,878,518 bytes against 144,411,843, +7.94 %: the AI relief and the 3D scenes first, +6.99 %,
    #   of which LiteRT 2.3.0 is about 9.4 MB of native libraries in the Quest APK alone (design-final 2026-10-26,
    #   section 3.10, the reason for the 7 % first planned); the panoramas next, 65,720 bytes more, a step of 64 KiB
    #   that phase23/lots/integration-vague-5.md puts down to an alignment boundary crossed by the small changes of the
    #   Dart code shared by the phones and the Quest (not verified there), 47,126 bytes over 7 %; then the texts below,
    #   1,310,720 bytes more.
    #   The phone packages, each under 1 % at 0c066ba38 (+0.32 to +0.61 %), then over it: the 257 AI texts in 88
    #   languages, compiled into libapp.so by CodegenLoader, add 1.25 MiB to the library of each ABI (1,310,720 bytes;
    #   1,605,632 for armeabi-v7a), so the AAB 231,967,368 bytes (+2.88 %), armeabi-v7a 86,562,924 (+2.49 %), x86_64
    #   92,618,497 (+1.95 %), the universal APK 291,538,887 (+1.93 %, its three libraries) and arm64-v8a 146,183,068
    #   (+1.23 %).
    # Each threshold leaves at least half a point for the fixes of the headset tests. Once build 32 is published, the
    # next release compares with it, this entry no longer applies, and every kind is back to the ordinary threshold.
    'v3.3.0-rc.0-31': {'quest': 8.5, 'aab': 3.5, 'armeabi-v7a': 3, 'universal': 2.5, 'x86_64': 2.5, 'arm64-v8a': 2},
    # 30 October 2026, for the release that brings the Gaussian splats (lot S5, branch feat-quest-splats), compared
    # with release 35. The Quest APK alone carries the splat module of the Meta Spatial SDK 0.14.0
    # (questImplementation: libMetaSpatialSDKSplat.so and its classes, about 1.1 MB). The packages of the branch at
    # 739dd6bb3 (CI job 124263073041), against release 35:
    #   The Quest APK, 157,873,379 bytes against 156,452,346, +0.908 %: 0.09 point under the ordinary threshold, about
    #   144 KB, so that one more step of 64 KiB of alignment, or a fix of the headset tests, would refuse it.
    #   The phone packages, which do not carry the module, +0.243 to +0.492 %: they keep the ordinary threshold.
    # 1.5 % leaves about half a point for the fixes of the headset tests. Should another release be published before
    # the one with the splats, this entry moves to the tag that release becomes.
    'v3.3.0-rc.0-35': {'quest': 1.5},
    # 31 October 2026, for Android build 38 (Browse a folder, TIFF photos on Android, the watch progress of films),
    # compared with release 37. The packages of integration-38, signed by the release workflow, against release 37:
    #   At 2bcdb08a5, the device folders and the TIFF lots merged (CI run 41201507326): armeabi-v7a 88,656,204 bytes
    #   against 87,738,576, +1.046 %; the AAB 237,196,192 against 235,114,588, +0.885 %; x86_64 94,466,017 against
    #   93,679,465, +0.840 %; the universal APK 296,974,503 against 294,549,551, +0.823 %; arm64-v8a +0.490 % and the
    #   Quest APK +0.456 %.
    #   The watch progress alone, at 407ced352 (CI run 41198434328): +0.125 % (Quest) to +0.187 % (armeabi-v7a).
    #   Their sum, the estimate at the release head: armeabi-v7a +1.233 %, the AAB +1.058 %, universal +0.990 %,
    #   x86_64 +0.980 %, arm64-v8a +0.623 %, the Quest APK +0.581 %.
    # The growth is the Dart code linked into libapp.so: the TIFF decoder of the app and the code of the image package
    # it now uses, the device folders, the watch progress, and the 22 new texts in 89 languages. The TIFF fixtures stay
    # under mobile/test, in no package. 1.5 % for the four kinds near or over 1 % leaves at least a quarter of a point
    # over the estimate; arm64-v8a and the Quest keep the ordinary 1 %. The release after build 38 compares with build
    # 38 and the ordinary threshold again. Should another release be published before build 38, this entry moves to
    # the tag that release becomes.
    'v3.3.0-rc.0-37': {'armeabi-v7a': 1.5, 'aab': 1.5, 'universal': 1.5, 'x86_64': 1.5},
    # 3 November 2026, for Android build 41, compared with release 40: every lot waits for it (FreeKC, 3 November
    # 09:55), so its packages carry the splat viewer of the computers, phones and tablets (feat-splat-viewer), the
    # splat photos (feat-splat-photo), the splat maker (feat-splat-maker), the AV2 videos (feat-av2), the graphics
    # memory of the AI jobs (fix-ai-gpu-budget), the start of the library index (fix-db-startup-busy), the 8K fix and
    # the Play deep links. The first estimate, the sum of each lot's packages (armeabi-v7a +2.791 % to the Quest APK
    # +1.371 %), left out the commits of the lots after their runs: recomputed on 4 November 2026 from the packages of
    # the integration head that holds the eight lots, integration-41 at 0836d0792 (Android release run 41923695671,
    # signed by the release workflow), against the files of release 40:
    #   armeabi-v7a 92,592,753 bytes against 89,016,860, +4.017 %; the AAB 247,028,021 against 238,259,429, +3.680 %;
    #   x86_64 98,042,118 against 94,793,909, +3.427 %; the universal APK 306,350,540 against 298,056,059, +2.783 %;
    #   arm64-v8a 151,606,693 against 148,358,480, +2.189 %; the Quest APK 163,010,674 against 159,762,465, +2.033 %.
    #   Of which the splat maker, against the head before its merge (ca6fe647d, run 41900294278): +851,968 bytes for
    #   arm64-v8a, x86_64 and the Quest APK, +950,272 for armeabi-v7a, the three libraries in the universal APK
    #   +2,654,208, the AAB +2,866,885.
    # The growth is the Dart linked into libapp.so (by steps of 64 KiB) with the 197 new texts in 89 languages, and the
    # splat viewer's assets; the splat maker adds no asset, no package and nothing to the Android sources. Each kind
    # gets the growth measured plus half a point, rounded up to a tenth, for the fixes before the release. Build 42
    # compares with build 41 and the ordinary threshold again.
    'v3.3.0-rc.0-40': {
        'armeabi-v7a': 4.6,
        'aab': 4.2,
        'x86_64': 4.0,
        'universal': 3.3,
        'arm64-v8a': 2.7,
        'quest': 2.6,
    },
    # 11 November 2026, for Android build 45 (Immuch360 3.4.0), compared with release 44. The packages of the release
    # 45 lot with its translations, i18n-45 at 566b3405e (release-45-int at 7f540cb37 and the 157 texts of the lots in
    # 87 more languages; Android release run 43025445051), against the files of release 44:
    #   x86_64 103,011,900 bytes against 98,672,807, +4.397 %; the AAB 261,006,369 against 248,789,996, +4.910 %;
    #   armeabi-v7a 97,036,047 against 93,270,390, +4.037 %; the universal APK 319,954,690 against 308,160,873,
    #   +3.827 %; arm64-v8a 156,110,595 against 152,164,718, +2.593 %; the Quest APK 167,429,950 against 163,568,699,
    #   +2.361 %.
    # Most of it is the Rust core of the upstream v3.4.0 merge, whose JPEG XL decoder takes libnative_core_ffi.so from
    # 446,480 to 2,345,248 bytes on arm64-v8a and from 319,088 to 1,808,580 on armeabi-v7a (feat-jxl-45); then the
    # Dart and Kotlin of the lots (the Plex films page and film page, the download with its service, Play on, the
    # invitation to rate with Play Review in the phone flavour), about 0.8 MB on each ABI at 7f540cb37 (run
    # 43006628395), and the translations, about 0.9 MB more on each. Each kind gets the growth measured plus half a
    # point, rounded up to a tenth. Build 46 compares with build 45 and the ordinary threshold again.
    'v3.3.0-rc.0-44': {
        'aab': 5.5,
        'x86_64': 4.9,
        'armeabi-v7a': 4.6,
        'universal': 4.4,
        'arm64-v8a': 3.1,
        'quest': 2.9,
    },
    # 11 and 12 November 2026, for Android build 46 (Immuch360 3.4.1), compared with release 45. The Quest APK alone
    # carries libmpv (lot feat-plex-mpv-46: the films the headset cannot decode, src/quest and app/build.gradle), the
    # arm64 libraries of media-kit's libmpv-android-video-build v1.1.7 read from default-arm64-v8a.jar (SHA-256
    # 4363dfa5..., licenses/libmpv-android/README.md): libmpv.so 12,369,680 bytes and libmediakitandroidhelper.so
    # 386,696, stored uncompressed and aligned on 16 KiB, about +12.84 MB, +7.67 % on its own. Every package also gets
    # Media3's HLS module and the Dart and Kotlin of the fourteen lots. Measured on the packages of release-46-int at
    # 21e2edc136 (CI run 43138752304), before the translations: arm64-v8a 157,160,071 bytes (+0.672 %), armeabi-v7a
    # 98,151,059 (+1.149 %), the Quest 181,280,798 (+8.273 %), universal 323,035,782 (+0.963 %), x86_64 104,061,376
    # (+1.019 %), the AAB 263,764,778 (+1.057 %). The translations of the 147 new texts in 88 languages come after: in
    # release 45, 157 texts added 0.92 MB to each single ABI APK and the Quest's, 1.06 MB to armeabi-v7a, 2.90 MB to the
    # universal APK and 3.17 MB to the AAB; the English of the 46 texts is 1.16 times as long, so the same growth times
    # 1.16 is counted in. Each kind gets that estimate plus half a point, rounded up to a tenth; the measure of the
    # translation pass's packages confirms it (or moves it, with its reason). Build 47 compares with build 46 and the
    # ordinary threshold again.
    'v3.4.0-45': {
        'quest': 9.5,
        'armeabi-v7a': 3.0,
        'aab': 3.0,
        'universal': 2.6,
        'x86_64': 2.6,
        'arm64-v8a': 1.9,
    },
    # 15 November 2026, for Android build 48 (Immuch360 3.4.3), compared with release 47. No native library added:
    # the Dart of the seven lots (the cameras of other brands over ONVIF and RTSP, the raw files of the 2026 cameras,
    # the Tapo resync, the Plex bridge rate, the TV turn, the server notice, the PC VR headset view, whose Dart is in
    # every build though it runs on Windows only) and their 82 new texts in 89 languages, compiled into libapp.so by
    # CodegenLoader. Measured on the packages of release-48-int at 646cc5043f, the translations in (CI run 43693393664,
    # artifact apks), with this gate: arm64-v8a 159,650,859 bytes (+0.620 %), armeabi-v7a 100,871,223 (+1.084 %), the
    # Quest 183,771,586 (+0.538 %), universal 330,736,682 (+0.930 %), x86_64 106,552,164 (+0.931 %), the AAB 272,329,769
    # (+1.364 %). The commits after it change the README, the user guide and the desktop pin of media_kit_360 only,
    # none of which the phones ship. The two kinds above 1 % get the measure plus half a point, rounded up to a tenth;
    # every other kind keeps 1 %. Build 49 compares with build 48 and the ordinary threshold again.
    'v3.4.2-47': {
        'aab': 1.9,
        'armeabi-v7a': 1.6,
    },
    # 19 November 2026, for Android build 49 (Immuch360 3.4.4), compared with release 48. No native library, asset or
    # desktop package added to a phone build: the Dart of the six lots (Jellyfin and Emby, the Quest gallery, the 360
    # video controls, the Samsung player notice, the engine and the screens of the 3D videos, whose Dart is in every
    # build though they run on computers only) and their 150 new or changed texts in 89 languages (115 of the first
    # translation pass, 35 of the screens), compiled into libapp.so by CodegenLoader. Measured on the packages of
    # release-49-int at 30ddc16547, both translation passes in (CI run 44474693853, artifact apks 14508450526), with
    # this gate: arm64-v8a 160,783,692 bytes (+0.710 %), armeabi-v7a 102,233,432 (+1.350 %), the Quest 184,904,415
    # (+0.616 %), universal 334,392,651 (+1.105 %), x86_64 107,750,533 (+1.125 %), the AAB 276,353,441 (+1.477 %). At
    # 0e4686f770, before the texts, every kind was +0.15 to +0.33 %. The commits after 30ddc16547 change the README, its
    # translations, the user guide and this file only, none of which the phones ship. The four kinds above 1 % get the
    # measure plus half a point, rounded up to a tenth; arm64-v8a and the Quest keep 1 %. Build 50 compares with build
    # 49 and the ordinary threshold again.
    'v3.4.3-48': {
        'aab': 2.0,
        'armeabi-v7a': 1.9,
        'universal': 1.7,
        'x86_64': 1.7,
    },
    # 27 November 2026, for Android build 53, compared with release 52: the 94 new texts of release 53 in 88 languages
    # (Spatial 2.5D on the computers, Enhance (AI) from every source, "Play on…" from the phone, the Quest slideshow),
    # compiled into libapp.so by CodegenLoader, as the texts of earlier releases were. The packages of
    # release-53-candidate at c620438de3 (CI run 45920947685) against release 52: arm64-v8a +0.91 %, the Quest +0.79 %,
    # armeabi-v7a +1.59 %, x86_64 +1.47 %, universal +1.37 %, the AAB +1.63 %. The commits after it change 2 lines of
    # Dart, the README, its translations, the user guide and this file. The four kinds above 1 % get 2 %; arm64-v8a
    # and the Quest keep 1 %. Build 54 compares with build 53 and the ordinary threshold again.
    'v3.4.7-52': {
        'aab': 2.0,
        'armeabi-v7a': 2.0,
        'universal': 2.0,
        'x86_64': 2.0,
    },
    # 19 December 2026, for Android build 61 (3.4.10), compared with release 53, the last one published on Google
    # Play, the Meta Horizon Store and GitHub (59 was iPhone only). The packages of release-61-candidate at e9a80687d8
    # (Android release run 50465817303) against those of v3.4.8-53, by zip entry:
    #   The light transfer (lots VQ2 and VQ1), in the APKs published on GitHub only: libvorqalux_rx.so of each ABI,
    #   stored uncompressed and aligned on 16 KiB (arm64-v8a 2,719,216 bytes, armeabi-v7a 1,961,356, x86_64 3,053,752,
    #   the three in the universal APK 7,734,324), the web sender and its page in flutter_assets (+447,752 bytes
    #   compressed) and its Dart in libapp.so. This entry was first keyed 'v3.4.10-61' by VQ2 (18 December 2026, its
    #   estimate: about +1.7 % arm64-v8a, +1.9 % armeabi-v7a, +2.8 % x86_64, +2.3 % universal); release 61 carries the
    #   lot, so it moved here, as its comment asked, and is added to the growth of the other lots below.
    #   The shared Dart of everything since 53 in libapp.so: the upstream sync on Immich 3.4.3 with 30 upstream mobile
    #   fixes, the other lots of release 61, and its texts (14,816 values in 87 languages: the 39 new texts, and 11,452
    #   app strings that 73 languages showed in English), compiled into libapp.so by CodegenLoader. The Quest APK and
    #   the App Bundle are built without the light transfer (light_link_switch.py): their growth is this part alone,
    #   libapp.so +2,752,512 bytes in the Quest APK, +4,518,906 compressed in the App Bundle (three ABIs), whose debug
    #   symbols in BUNDLE-METADATA (not installed on a device) grow by 4,565,855 bytes more.
    #   Measured at e31c4b8ce5 (Android release run 50483134444; the APKs the same bytes as at e9a80687d8): arm64-v8a
    #   170,416,201 bytes against 164,293,109 (+3.727 %), armeabi-v7a 111,789,583 against 106,054,145 (+5.408 %),
    #   x86_64 117,715,199 against 111,325,486 (+5.740 %), universal 362,560,097 against 345,225,712 (+5.021 %), the
    #   App Bundle 296,398,465 against 287,318,603 (+3.160 %), the Quest APK 191,173,444 against 188,413,800 (+1.465 %,
    #   its one bump of this release). No other native library and no resource changed in any of them. Each kind gets
    #   the measure plus half a point, rounded up to a tenth. Build 62 compares with build 61 and the ordinary threshold
    #   again.
    'v3.4.8-53': {
        'x86_64': 6.3,
        'armeabi-v7a': 6.0,
        'universal': 5.6,
        'arm64-v8a': 4.3,
        'aab': 3.7,
        'quest': 2.0,
    },
    # 26 December 2026, for Android build 62 (3.4.11), compared with release 61. The packages of release-62-candidate
    # at 61f8e16ca1 (Android release run 51964903800) against those of v3.4.10-61, by zip entry: the growth is the
    # compiled Dart in libapp.so and nothing else of weight (dex about +6 to +14 KB, flutter_assets +3,415 bytes in the
    # GitHub APKs and +58 in the Quest APK and the App Bundle, no native library, no resource changed; libvorqalux_rx.so
    # the same bytes as in 61). libapp.so: +1,376,256 bytes arm64-v8a, +1,589,248 armeabi-v7a, +1,441,792 x86_64,
    # +4,407,296 universal (three ABIs), +1,441,792 the Quest APK, +2,247,835 compressed in the App Bundle (three
    # ABIs), whose debug symbols in BUNDLE-METADATA (not installed on a device) grow by about 2,287,910 bytes more. It
    # holds the lots of release 62 (Receive by light, the settings by light, the sync failure notice and its steps,
    # the restored account's sync, the raw 360° videos of iPhone, the TV's 360° video look) and their texts: 105 new
    # and 3 changed in 89 languages, 9,396 strings for the 87 other languages, compiled into libapp.so by
    # CodegenLoader.
    #   Measured: armeabi-v7a 113,398,627 bytes against 111,789,583 (+1.439 %), the App Bundle 300,940,732 against
    #   296,398,465 (+1.532 %), x86_64 119,176,791 against 117,715,199 (+1.242 %), universal 366,987,193 against
    #   362,560,097 (+1.221 %); under 1 %: arm64-v8a 171,812,257 against 170,416,201 (+0.819 %) and the Quest APK
    #   192,615,296 against 191,173,444 (+0.754 %), which keep the ordinary threshold. The four kinds over 1 % get the
    #   measure plus half a point, rounded up to a tenth. Build 63 compares with build 62 and the ordinary threshold
    #   again.
    'v3.4.10-61': {
        'aab': 2.1,
        'armeabi-v7a': 2.0,
        'universal': 1.8,
        'x86_64': 1.8,
    },
}


def kind(name: str) -> str:
    lower = name.lower()
    if lower.endswith('.aab'):
        return 'aab'
    for candidate in KINDS:
        if candidate in lower:
            return candidate
    return 'universal'


def release_sizes(repository: str, tag: str) -> dict:
    url = f'https://api.github.com/repos/{repository}/releases/tags/{tag}'
    request = urllib.request.Request(url, headers={'Accept': 'application/vnd.github+json'})
    with urllib.request.urlopen(request, timeout=30) as response:
        assets = json.load(response)['assets']
    return {kind(a['name']): a['size'] for a in assets if a['name'].lower().endswith(('.apk', '.aab'))}


def kind_threshold(value: str) -> tuple:
    """('quest', 7.0) from 'quest=7'"""
    name, separator, percent = value.partition('=')
    if not separator or name not in ALL_KINDS:
        raise argparse.ArgumentTypeError(f'{value}: KIND=PERCENT with KIND one of {", ".join(ALL_KINDS)}')
    try:
        threshold = float(percent)
    except ValueError:
        raise argparse.ArgumentTypeError(f'{value}: {percent} is not a number') from None
    if threshold < 0:
        raise argparse.ArgumentTypeError(f'{value}: a threshold is not negative')
    return name, threshold


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('apks', nargs='+', type=pathlib.Path)
    parser.add_argument('--release', help='tag of the published release to compare with (its sizes come from '
                        '--reference-json when given)')
    parser.add_argument('--repository', default='freeKC/Immuch360')
    parser.add_argument('--reference-json', type=pathlib.Path, help='sizes by kind instead of a release')
    parser.add_argument('--threshold', type=float, default=1.0, help='percent, default 1')
    parser.add_argument('--kind-threshold', type=kind_threshold, action='append', default=[], metavar='KIND=PERCENT',
                        help='percent for one kind (quest, arm64-v8a, armeabi-v7a, x86_64, universal, aab)')
    args = parser.parse_args(argv)
    # The one-time thresholds of the release compared with, then those given by hand, which win
    one_time = ONE_TIME_KIND_THRESHOLDS.get(args.release, {})
    given = dict(args.kind_threshold)
    thresholds = {**one_time, **given}
    for what, threshold in sorted(one_time.items()):
        if what not in given:
            print(f'{what}: one-time threshold of {threshold:g} % against {args.release} (ONE_TIME_KIND_THRESHOLDS)')

    if args.reference_json:
        reference = json.loads(args.reference_json.read_text(encoding='utf-8'))
    elif args.release:
        try:
            reference = release_sizes(args.repository, args.release)
        except OSError as error:
            print(f'cannot read the release {args.release} of {args.repository}: {error}')
            return 2
    else:
        parser.error('--release or --reference-json is needed')

    failed = False
    for apk in args.apks:
        if not apk.is_file():
            print(f'{apk}: missing')
            failed = True
            continue
        what = kind(apk.name)
        size = apk.stat().st_size
        if what not in reference:
            print(f'{apk.name}: {what}, {size} bytes, nothing to compare with')
            continue
        change = (size - reference[what]) * 100.0 / reference[what]
        threshold = thresholds.get(what, args.threshold)
        verdict = 'ok' if abs(change) <= threshold else f'more than {threshold:g} %'
        if what in thresholds:
            verdict += f' (threshold of the {what} kind: {threshold:g} %)'
        print(f'{apk.name}: {what}, {size} bytes against {reference[what]} ({change:+.3f} %), {verdict}')
        failed = failed or abs(change) > threshold
    if failed:
        print('A phone package changed size: find what the desktop work added to it')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
