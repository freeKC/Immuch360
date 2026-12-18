# immuch_vorqalux

The receiving core of the light transfer of Immuch360: VORQALUX's C library of reception, `libvorqalux_rx` (ABI 3.0),
built from VORQALUX's own sources at a pinned tag and called through dart:ffi. Nothing a user sees comes from this
package yet: it lets the later lots receive a file filmed from a screen (Android's camera, the computers' webcam, the
iPhone) and makes a move of VORQALUX safe to check.

- `third_party/vorqalux`: VORQALUX (https://github.com/freeKC/VORQALUX, Apache-2.0, Copyright 2026 APROGSYS), a
  shallow git submodule pinned to the tag `web-v0.3.0` (1a011c5022), the snapshot of the web sender of the same release.
  Never edited: its files, its `Cargo.lock` and its release profile are used as they are. Fetch it with
  `git submodule update --init --depth 1 mobile/packages/immuch_vorqalux/third_party/vorqalux` (no credentials; on
  Windows add `-c core.autocrlf=false` before `submodule`, so that its line endings stay as they are).
- `hook/build.dart` and `lib/src/vorqalux_build.dart`: the build hook. RustBuilder of native_toolchain_rust
  refuses VORQALUX's C crates (cdylib only, no rust-toolchain.toml of theirs), so the hook runs
  `rustup run <channel> cargo build --locked --release -p vorqalux-capi-rx` inside VORQALUX's workspace, with
  Immuch360's Rust pin (the channel of `native/crates/native_core_ffi/rust-toolchain.toml`), the cargo target folder in
  the hook's shared output folder (outside the submodule, whose `git status` stays clean), and the release profile
  without line tables and stripped through the environment (`CARGO_PROFILE_RELEASE_DEBUG=false`,
  `CARGO_PROFILE_RELEASE_STRIP=symbols`). Android: the NDK's clang of the app's lowest API as linker, its llvm-ar, the
  16 KiB page flags, then `llvm-strip --strip-unneeded`. Targets: Android armv7, arm64 and x86_64, Linux x64,
  Windows x64, macOS arm64 and x86_64; nothing for iOS (its own lot). A built library is kept in
  `~/.cache/immuch-vorqalux/<pin>-<toolchain>-<target>-r<recipe>/`, which a later build copies instead of running cargo
  (the CI keeps that folder between runs, keyed the same way). The key holds neither the NDK nor the app's lowest
  Android API nor the macOS deployment target: raise `buildRecipe` in `lib/src/vorqalux_build.dart` when one of them
  changes. The hook declares the submodule's git HEAD among its inputs, so a move of the pin runs it again.
- `lib/src/bindings.g.dart`: the ffigen bindings of `crates/capi/include/vorqalux.h` of the pin (`ffigen.yaml`, the
  `vqrx_` half only), committed. At a move of the pin: `flutter pub get && dart run ffigen --config ffigen.yaml` in
  this folder, then `dart format` from `mobile/` (move this folder's own `.dart_tool` and `pubspec.lock` aside first:
  with them, the formatter misses the app's page width of 120).
- `lib/src/light_link.dart`: the only file that sees the bindings. `LightReceiver` opens a store with a maximum file
  size that is always passed (100 MiB, never 0, which would be the engine's 100 GiB) and a disk budget (by default
  what VORQALUX checks at the consent for a file of that size: the file, 1.5 times it and 64 MiB, 314 MiB for
  100 MiB); then frames, the offer, the consent, the progress, the end, the published file, the sessions of a store.
  The calls the header says block (`vqrx_open`, `vqrx_pause`, `vqrx_finalize`, `vqrx_destroy`) and the store's list
  and deletion run on one long lived worker isolate; a receiver crosses isolates and threads as its integer handle.
  `lightLinkStatus()` checks `vqrx_check_abi(3, 0)`: a library that is missing, does not load or has another ABI is
  `notLoaded` or `abiMismatch`, never a crash.
- `lib/src/light_link_android.dart`: the channel `immuch360/light_link` of the app's Kotlin
  (`android/app/src/lightlink/kotlin/app/alextran/immich/lightlink/LightLink.kt`), which loads the same library with
  `System.loadLibrary("vorqalux_rx")` and compiles the one file `RxNative.kt` of VORQALUX's Android tree, copied from
  the pin at each build (an include filter in `android/app/build.gradle`, an R8 keep rule). Its JNI functions work on
  the same handles as the C functions: Android's camera thread hands its frames straight to a receiver Dart opened
  (`integration_test/light_link_android_test.dart` proves the one instance on an emulator).
- `lib/src/vorqalux_licenses.dart`: the licence page entry, written by `tool/vorqalux_licenses.py` from the dependency
  closure of `vorqalux-capi-rx` at the pin (the normal dependencies of the seven targets, procedural macros left out):
  VORQALUX's NOTICE and Apache License, then 45 crates with the licence files of their packages, 48 distinct texts
  (`jni` 0.22.4 carries none: its Cargo.toml's "MIT OR Apache-2.0", taken under Apache-2.0). Run it again at each move
  of the pin; `--check` says whether the committed file is what the pin gives.
- `tool/vorqalux_interop.sh <old ref> <new ref> <work folder>`: each pin's `send_states` example against each pin's
  `receive_states`, four crossings, SHA-256 equal; run at each move of the pin.

## The switch: GitHub builds only

The light transfer ships in the builds published on GitHub, not in the store builds (Google Play, the Meta Horizon
Store, the App Store), until VORQALUX has answered on the RaptorQ IPR disclosures (FreeKC's decision of 17 December
2026). Off by default; two halves, which `.github/desktop/light_link_switch.py on|off` moves together:

- `light_link` under `hooks: user_defines: immuch_vorqalux:` of `mobile/pubspec.yaml` (false in git): the build hook
  builds the library only when it is true, and needs neither the submodule nor Rust otherwise;
- `--dart-define=IMMUCH360_LIGHT_LINK=true`: `lightLinkBuilt` in Dart (every entry of `light_link.dart` and the licence
  page entry of `main.dart` stop at it, so that the compiler leaves the bindings, their loading and the licence texts
  out of a build without it), and, read by `android/app/build.gradle` from the Flutter tool's `dart-defines`, the
  Kotlin side of the phone flavour (`src/lightlink`, else the stub of `src/nolightlink`) and the library in the APK
  (excluded from every variant without it, and from the quest flavour always).

Which job builds what (at the head of 17 December 2026):

| Build | Where it goes | Job | Light transfer |
| --- | --- | --- | --- |
| Universal and split phone APKs | GitHub release | `immuch360-release.yml`, job `android` | on |
| App Bundle (`Immuch360-<tag>.aab`) | Google Play (uploaded from the release) | same job | off |
| Quest APK | Meta Horizon Store | same job | off (and excluded by the quest flavour) |
| Windows ZIP and installer, Linux .deb, .rpm and AppImage, macOS ZIP and DMG | GitHub release (and AUR, winget, which take those files) | `immuch360-desktop.yml`, jobs `windows`, `linux`, `macos`, called by `immuch360-desktop-release.yml` | on |
| iPhone and iPad | App Store, TestFlight | `codemagic.yaml`, workflow `ios-testflight` | off (iOS builds nothing in this lot) |
| iOS compile check, Android lab, Kotlin unit tests | none | `immuch360-ios-check.yml`, `immuch360-android-lab.yml`, `immuch360-release.yml` job `unit-tests` | off |

`light_link_switch.py check --expect on|off <APK, AAB, ZIP or folder>` proves each build both ways: with it, the
library's files and the compiled Dart that carries the licence entry; without it, neither.

## Tests

- `mobile/test/light_link/vorqalux_build_test.dart`, `light_link_test.dart`: the hook's decisions, the switch off in
  git, the status, the configuration, the bindings against the header, the licence entry against the pin; no library
  needed.
- `mobile/test/light_link/light_link_states_test.dart`: VORQALUX's `send_states` example at the pin writes the states
  of a 20 KiB file, a 1 MiB file and the sealed settings fixture; the test feeds them to a receiver through
  `vqrx_submit_frame`, consents, finalizes: SHA-256 equal, also with one state in ten dropped (at another place each lap
  of the carousel); nothing in the store before the consent; a file above the maximum never offered; the states scaled
  to 0.7 and blurred are printed as a signal. With the switch on and
  `IMMUCH360_VQ_SEND_STATES=<send_states>`, `--dart-define=IMMUCH360_LIGHT_LINK=true`; `IMMUCH360_REQUIRE_LIGHT_LINK=1`
  (the CI) fails rather than skips. The desktop CI runs it on Linux, Windows and macOS.
- `mobile/test/desktop/ci/light_link_switch_test.dart`: the switch and its check on fixtures.
- `mobile/integration_test/light_link_android_test.dart`: on an Android emulator, Dart opens a receiver, Kotlin feeds it
  through `RxNative.nativeSubmitFrame`, the files come back (its head says how to run it).

Never run VORQALUX's own test suite here: its C interface tests fail on gcc and clang, and its vq-ffi tests write under
a relative Windows path (build-probe of 17 December 2026).
