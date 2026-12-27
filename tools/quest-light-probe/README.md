# The light probe of the Meta Quest 3

Lot QUEST-LIGHT-RX-0, stage 0 of receiving by light on the Quest 3. A small standalone Android app, in Gradle and
Kotlin, that measures what the headset's passthrough camera gives an app and whether VORQALUX's receiving library
reads a TV or a computer that sends by light from those frames. It changes nothing of Immuch360: it lives outside
`mobile/`, has its own application id (`com.aprogsys.immuch360.lightprobe`, and `.required` for its second flavour),
installs beside the app, and is never released. The measures and their protocol are in `measure/`.

## What it is made of

* Plain Android Camera2, no Meta SDK. No code of Meta's samples is copied: the two vendor tags and the permission and
  feature names come from Meta's documentation pages.
* `RxNative.kt`, the JNI declarations of VORQALUX's receiving library, taken at build time from the app's submodule
  `mobile/packages/immuch_vorqalux/third_party/vorqalux` at its pin `1a011c5022d36f3ad4ac734ce37fb318b6c9f8a6` (tag
  web-v0.3.0), never edited. VORQALUX is Apache-2.0 (Copyright 2026 APROGSYS): its `LICENSE` and `NOTICE` go into the
  APK's assets (`assets/vorqalux/`).
* `libvorqalux_rx.so` for arm64-v8a, taken out of the published `Immuch360-v3.4.11-62-arm64-v8a-release.apk` of
  release v3.4.11-62 (built from the same pin), the APK's SHA-256 checked against `rx-library.lock.json`, and the
  library packed byte for byte (the CI compares its SHA-256 with the published one). The JVM tests load the Linux one
  out of the published `.deb` of desktop build 43, also checked. Nothing of VORQALUX is built here.
* No INTERNET permission. What the camera sees leaves the headset only through `adb pull`.

## Build

On the free GitHub runners only, by `.github/workflows/quest-light-probe.yml` (push of the branch
`quest-light-probe`, or by hand once it has run): the JVM tests (with the real receiver on the JVM), then both debug
APKs, their manifests, permissions, features, native code, library and JNI symbols read back, as the artifact
`quest-light-probe-apk` kept 3 days. By hand, with the submodule fetched and the library taken out:

    python3 scripts/fetch_rx_library.py --which android --out /tmp/rx-android
    gradle :app:assembleOptionalDebug :app:assembleRequiredDebug -PrxLibDir=/tmp/rx-android

## Modes

Every mode starts from adb (`am start -n com.aprogsys.immuch360.lightprobe/.LightProbeActivity --es mode <mode> ...`)
or from a button of the 2D panel. The extras:

| Extra | Meaning |
| --- | --- |
| `mode` | `inventory`, `matrix`, `receive`, `save`, `replay`, `verdict`, `ask`, `stop` |
| `run` | the run's name, its folder (letters, digits, `.`, `-`, `_`, 48 at most) |
| `seconds` | receive (120 by default, 900 at most) or save (4, 10 at most) |
| `entry` or `size`, `fps`, `exposure` | the capture of a receive or a save: an entry of the matrix, or `1728x1728`, `60`, `auto` / `compensated_lock` / `manual` |
| `camera`, `camera_id` | `left` (default) or `right` by Meta's vendor tags; an id given by hand, logged as such |
| `sender`, `distance` | `tv`, `computer`, `phone`; metres: for the go rule |
| `sha256` | the original file's SHA-256, compared with the file rebuilt |
| `entry_seconds` | seconds of each matrix entry (20) |
| `save_seconds` | frames saved during a receive, for a replay (0) |
| `second_after`, `second_close_after` | the second activity opened and closed at these seconds of the run |
| `from` | the run whose saved frames a replay reads |
| `with_camera` | `ask` also asks CAMERA |

Each run writes under `Android/data/<package>/files/probe/<run>/`: `inventory.json`, `matrix.json`,
`seconds.jsonl` (one line a second, also in logcat under the tag `Immuch360Probe`), `snapshots.jsonl` (the library's
snapshot each second), `summary.json`, `frames/frames.y8` and `frames/frames.json` (saved luminance), `verdict.json`.
The formats are pinned by `ProbeLogTest` and `FrameFileTest`.

## What the JVM tests cover, and what only the headset shows

The JVM tests: the camera choice by vendor tags from fake characteristics, the plan of the matrix, the frame
statistics, the snapshot parser (on snapshots shaped as the library writes them, and on the library's own on the
JVM), the log formats, the frame file and its replay at three paces, the reception driver, the go rule, the commands.
The headset alone shows the cameras an app is shown, their real sizes, rates and exposure, whether the frames come on
the stand, in a 2D panel, behind a second activity and after a focus loss, and whether the library reads the TV or the
computer from them.
