// The build hook of immuch_vorqalux: VORQALUX's receiving library (libvorqalux_rx) built from the submodule
// third_party/vorqalux for Android (armv7, arm64, x86_64), Linux x64, Windows x64, macOS (arm64 and x86_64) and iOS
// (the device, and the simulators of Apple silicon and Intel), only when the app's pubspec turns the light transfer on.
// Off, it builds nothing and needs neither the submodule nor Rust. The steps are in lib/src/vorqalux_build.dart, where
// they are tested.

import 'package:hooks/hooks.dart';
import 'package:immuch_vorqalux/src/vorqalux_build.dart';

void main(List<String> args) async {
  await build(args, buildVorqaluxRx);
}
