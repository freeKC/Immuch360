// The build of libvorqalux_rx for the hook of immuch_vorqalux (hook/build.dart), in lib/ so that its decisions are unit
// tested (mobile/test/light_link/vorqalux_build_test.dart). The app never imports it.
//
// RustBuilder of native_toolchain_rust cannot build VORQALUX's C crates (it refuses a crate without a staticlib and
// without a rust-toolchain.toml of its own), so this runs cargo itself, inside VORQALUX's own workspace, with its
// Cargo.lock (--locked) and its release profile untouched. Two settings of that profile are overridden through the
// environment, never by an edit of the submodule: no line tables and the symbols stripped (16.5 MB against 3.0 MB on
// Linux, build-probe.md). The cargo target folder is in the shared output folder of the hook, outside the submodule,
// whose git status stays clean. The toolchain is Immuch360's own pin, the channel of
// native/crates/native_core_ffi/rust-toolchain.toml.
//
// A built library is kept in a cache folder under the home folder, keyed on the pin, the toolchain, the target and
// [buildRecipe] (for iOS also the SDK, the iOS it is built for and [iosBuildRecipe]): a later build with the same key
// copies it and runs no cargo (the CI keeps that folder between runs).
//
// iPhone and iPad (lot VQ5-IOS-SEND, plan of 20 December 2026, M6): a dynamic library for the device
// (aarch64-apple-ios) or the simulator (aarch64-apple-ios-sim, x86_64-apple-ios) as the SDK of the build says, built
// for iOS 15.0 as the Runner; Flutter puts it in vorqalux_rx.framework, as it does native_core_ffi, whose own Rust
// standard library stays apart from this one.

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

/// The user-define of the app's pubspec that turns the light transfer on (hooks: user_defines: immuch_vorqalux:)
const lightLinkDefine = 'light_link';

/// The name of the code asset, so its id is package:immuch_vorqalux/vorqalux_rx
const vorqaluxAssetName = 'vorqalux_rx';

/// The crate of VORQALUX's C interface of reception, and the name of its library
const vorqaluxRxCrate = 'vorqalux-capi-rx';
const vorqaluxRxLibrary = 'vorqalux_rx';

/// Where the submodule is, from the root of the package
const vorqaluxSubmodule = 'third_party/vorqalux';

/// Immuch360's Rust pin, from the root of the package
const rustToolchainFile = '../../../native/crates/native_core_ffi/rust-toolchain.toml';

/// Raised by hand when a change of this file changes the library it builds, so that a cached library built the old
/// way is never taken. Also at a change of what the key does not hold: the NDK, the app's lowest Android API, the
/// macOS deployment target. The iOS builds of lot VQ5-IOS-SEND changed nothing of the others: their keys stay
const buildRecipe = 1;

/// [buildRecipe] of the iOS builds, which have keys of their own
const iosBuildRecipe = 1;

/// The iOS the library is built for: the Runner's IPHONEOS_DEPLOYMENT_TARGET (ios/Runner.xcodeproj)
const iosDeploymentTarget = '15.0';

/// The flags of 16 KiB pages that Google Play asks of 64 bit libraries since Android 15, as VORQALUX's own
/// tools/build-android-libs.sh and native/.cargo/config.toml
const androidPageFlags = '-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-z,common-page-size=16384';

/// Whether the user-define [value] turns the light transfer on
bool lightLinkOn(Object? value) => value == true || value == 'true';

/// The Rust target of a build, or null where nothing is built (other processors have no build of the app). On iOS
/// [iOSSdk] tells the device from the simulator, as native_core's hook does (native/native_core/hook/build.dart);
/// without it, the device. An Intel simulator has its one target
String? rustTargetOf(OS os, Architecture architecture, {IOSSdk? iOSSdk}) => switch ((os, architecture)) {
  (OS.android, Architecture.arm) => 'armv7-linux-androideabi',
  (OS.android, Architecture.arm64) => 'aarch64-linux-android',
  (OS.android, Architecture.x64) => 'x86_64-linux-android',
  (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
  (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
  (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
  (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
  (OS.iOS, Architecture.arm64) when iOSSdk == IOSSdk.iPhoneSimulator => 'aarch64-apple-ios-sim',
  (OS.iOS, Architecture.arm64) => 'aarch64-apple-ios',
  (OS.iOS, Architecture.x64) => 'x86_64-apple-ios',
  _ => null,
};

/// The target the hook builds for a user-define [define] on [os] and [architecture] ([iOSSdk] on iOS), or null when it
/// builds nothing: the switch off, or a target without the light transfer
String? plannedTarget(Object? define, OS os, Architecture architecture, {IOSSdk? iOSSdk}) =>
    lightLinkOn(define) ? rustTargetOf(os, architecture, iOSSdk: iOSSdk) : null;

/// The file name cargo gives the library on [os]
String libraryFileName(OS os) => switch (os) {
  OS.windows => '$vorqaluxRxLibrary.dll',
  OS.macOS || OS.iOS => 'lib$vorqaluxRxLibrary.dylib',
  _ => 'lib$vorqaluxRxLibrary.so',
};

/// The key of a built library in the cache; an iOS build ([iOSSdk] given) adds its SDK, its iOS and [iosBuildRecipe],
/// so that the keys of the other targets stay as they were
String cacheKey({required String pin, required String toolchain, required String target, IOSSdk? iOSSdk}) =>
    iOSSdk == null
    ? '$vorqaluxRxLibrary-$pin-$toolchain-$target-r$buildRecipe'
    : '$vorqaluxRxLibrary-$pin-$toolchain-$target-${iOSSdk.type}$iosDeploymentTarget-ios$iosBuildRecipe';

/// The channel of a rust-toolchain.toml
String toolchainChannel(String toml) {
  final match = RegExp(r'^channel = "([^"]+)"', multiLine: true).firstMatch(toml);
  if (match == null) {
    throw StateError('no channel in $rustToolchainFile');
  }
  return match.group(1)!;
}

/// The NDK's name of an Android target where it differs from Rust's
String _ndkTriple(String target) => target == 'armv7-linux-androideabi' ? 'armv7a-linux-androideabi' : target;

/// The environment of cargo: the release profile without line tables and stripped; for Android the NDK's clang of the
/// app's lowest API as linker and C compiler, its llvm-ar and the 16 KiB page flags; for macOS the lowest version of
/// the app; for iOS (device and simulators) the Runner's [iosDeploymentTarget]. [ndkBin] is the folder of the NDK's
/// clang, [windowsHost] adds the .cmd of the NDK's scripts on Windows.
Map<String, String> cargoEnvironment({
  required String target,
  String? ndkBin,
  int? androidApi,
  int? macOSVersion,
  bool windowsHost = false,
}) {
  final environment = {
    'CARGO_PROFILE_RELEASE_DEBUG': 'false',
    'CARGO_PROFILE_RELEASE_STRIP': 'symbols',
    'CARGO_TERM_COLOR': 'never',
  };
  final lower = target.replaceAll('-', '_');
  final upper = lower.toUpperCase();
  if (target.endsWith('-android') || target.endsWith('-androideabi')) {
    if (ndkBin == null || androidApi == null) {
      throw ArgumentError('an Android build needs the NDK and the API level');
    }
    final clang = '$ndkBin/${_ndkTriple(target)}$androidApi-clang${windowsHost ? '.cmd' : ''}';
    environment.addAll({
      'CARGO_TARGET_${upper}_LINKER': clang,
      'CARGO_TARGET_${upper}_RUSTFLAGS': androidPageFlags,
      'CC_$lower': clang,
      'AR_$lower': '$ndkBin/llvm-ar${windowsHost ? '.exe' : ''}',
    });
  }
  if (target.endsWith('-apple-darwin') && macOSVersion != null) {
    environment['MACOSX_DEPLOYMENT_TARGET'] = '$macOSVersion.0';
  }
  if (target.contains('-apple-ios')) {
    environment['IPHONEOS_DEPLOYMENT_TARGET'] = iosDeploymentTarget;
  }
  return environment;
}

/// The arguments of rustup that build the library
List<String> cargoArguments({
  required String toolchain,
  required String manifest,
  required String target,
  required String targetDirectory,
}) => [
  'run',
  toolchain,
  'cargo',
  'build',
  '--locked',
  '--release',
  '--package',
  vorqaluxRxCrate,
  '--manifest-path',
  manifest,
  '--target',
  target,
  '--target-dir',
  targetDirectory,
];

/// The message of a build without the sources of VORQALUX
String missingSubmoduleMessage(String folder) =>
    'The sources of VORQALUX are missing in $folder, and the app\'s pubspec turns the light transfer on '
    '(hooks: user_defines: immuch_vorqalux: light_link: true). Fetch them with:\n'
    '  git submodule update --init --depth 1 mobile/packages/immuch_vorqalux/third_party/vorqalux\n'
    'or turn the light transfer off (light_link: false).';

/// The hook's body
Future<void> buildVorqaluxRx(BuildInput input, BuildOutputBuilder output) async {
  if (!input.config.buildCodeAssets) {
    return;
  }
  // The switch is read first: a build without the light transfer needs neither the submodule nor Rust
  final code = input.config.code;
  final iOSSdk = code.targetOS == OS.iOS ? code.iOS.targetSdk : null;
  final target = plannedTarget(
    input.userDefines[lightLinkDefine],
    code.targetOS,
    code.targetArchitecture,
    iOSSdk: iOSSdk,
  );
  if (target == null) {
    return;
  }
  final root = input.packageRoot;
  final submodule = Directory.fromUri(root.resolve('$vorqaluxSubmodule/'));
  final manifest = File.fromUri(root.resolve('$vorqaluxSubmodule/Cargo.toml'));
  final header = File.fromUri(root.resolve('$vorqaluxSubmodule/crates/capi/include/vorqalux.h'));
  if (!manifest.existsSync() || !header.existsSync()) {
    throw StateError(missingSubmoduleMessage(submodule.path));
  }
  final toolchainToml = File.fromUri(root.resolve(rustToolchainFile));
  output.dependencies.addAll([
    toolchainToml.uri,
    manifest.uri,
    File.fromUri(root.resolve('$vorqaluxSubmodule/Cargo.lock')).uri,
    header.uri,
  ]);
  final toolchain = toolchainChannel(await toolchainToml.readAsString());
  final pin = await _pinOf(submodule);
  // The submodule's HEAD, where git keeps its commit: a move of the pin runs the hook again, also when the library
  // then comes from the cache and cargo lists no source
  final pinFile = await _pinFileOf(submodule);
  if (pinFile != null) {
    output.dependencies.add(pinFile.uri);
  }
  final fileName = libraryFileName(code.targetOS);
  final key = cacheKey(pin: pin, toolchain: toolchain, target: target, iOSSdk: iOSSdk);
  final cached = _cacheFolder() == null ? null : File('${_cacheFolder()}/$key/$fileName');
  final built = File.fromUri(input.outputDirectory.resolve(fileName));

  if (cached != null && cached.existsSync()) {
    await cached.copy(built.path);
  } else {
    final ndkBin = code.targetOS == OS.android ? File.fromUri(code.cCompiler!.compiler).parent.path : null;
    final targetDirectory = Directory.fromUri(input.outputDirectoryShared.resolve('cargo/'));
    final rustup = await _rustup();
    await _run(rustup, ['toolchain', 'install', toolchain, '--profile', 'minimal', '--no-self-update']);
    await _run(rustup, ['target', 'add', '--toolchain', toolchain, target]);
    await _run(
      rustup,
      cargoArguments(
        toolchain: toolchain,
        manifest: manifest.path,
        target: target,
        targetDirectory: targetDirectory.path,
      ),
      environment: cargoEnvironment(
        target: target,
        ndkBin: ndkBin,
        androidApi: code.targetOS == OS.android ? code.android.targetNdkApi : null,
        macOSVersion: code.targetOS == OS.macOS ? code.macOS.targetVersion : null,
        windowsHost: Platform.isWindows,
      ),
    );
    final fromCargo = File('${targetDirectory.path}/$target/release/$fileName');
    // Cargo's dep-info lists the sources the library was built from: a change of one of them builds it again
    final depInfo = File('${targetDirectory.path}/$target/release/$vorqaluxRxLibrary.d');
    if (depInfo.existsSync()) {
      output.dependencies.addAll(_depInfoFiles(await depInfo.readAsString()).map(Uri.file));
    }
    if (ndkBin != null) {
      // The library is already stripped of its symbols by the profile; llvm-strip --strip-unneeded as VORQALUX's
      // tools/build-android-libs.sh, for the same bytes as its own Android libraries
      final strip = '$ndkBin/llvm-strip${Platform.isWindows ? '.exe' : ''}';
      await _run(strip, ['--strip-unneeded', fromCargo.path, '-o', built.path]);
    } else {
      await fromCargo.copy(built.path);
    }
    if (cached != null) {
      await _keep(built, cached);
    }
  }
  output.assets.code.add(
    CodeAsset(package: input.packageName, name: vorqaluxAssetName, linkMode: DynamicLoadingBundled(), file: built.uri),
  );
}

/// The paths a dep-info file of cargo lists after "<output>:", with its escaped spaces
List<String> _depInfoFiles(String depInfo) {
  final line = depInfo.split('\n').firstWhere((line) => line.contains(': '), orElse: () => '');
  final colon = line.indexOf(': ');
  if (colon < 0) {
    return const [];
  }
  return line
      .substring(colon + 2)
      .replaceAll(r'\ ', '\u0000')
      .split(' ')
      .where((path) => path.isNotEmpty)
      .map((path) => path.replaceAll('\u0000', ' '))
      .toList();
}

/// The commit of the submodule, which keys the cache
Future<String> _pinOf(Directory submodule) async {
  final result = await Process.run('git', ['-C', submodule.path, 'rev-parse', 'HEAD']);
  final pin = '${result.stdout}'.trim();
  if (result.exitCode != 0 || !RegExp(r'^[0-9a-f]{40}$').hasMatch(pin)) {
    throw StateError('${missingSubmoduleMessage(submodule.path)}\n(git rev-parse: ${result.stderr})');
  }
  return pin;
}

/// The HEAD file of the submodule's git folder (under the app's .git/modules), or null when git does not say
Future<File?> _pinFileOf(Directory submodule) async {
  final result = await Process.run('git', ['-C', submodule.path, 'rev-parse', '--absolute-git-dir']);
  final head = File('${'${result.stdout}'.trim()}/HEAD');
  return result.exitCode == 0 && head.existsSync() ? head : null;
}

/// The cache folder of built libraries, under the home folder, or null without one
String? _cacheFolder() {
  final home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  return home == null ? null : '$home/.cache/immuch-vorqalux';
}

/// [file] copied into the cache under a temporary name, then renamed, so that a build stopped half way leaves no
/// half library under the key
Future<void> _keep(File file, File cached) async {
  await cached.parent.create(recursive: true);
  final part = File('${cached.path}.part$pid');
  await file.copy(part.path);
  await part.rename(cached.path);
}

/// rustup on the PATH, or the one rustup installs in the home folder (a PATH whose rustup refuses to run, as mise's
/// shim outside a folder of the project, counts as none)
Future<String> _rustup() async {
  final home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final candidates = ['rustup', if (home != null) '$home/.cargo/bin/rustup${Platform.isWindows ? '.exe' : ''}'];
  for (final candidate in candidates) {
    try {
      final result = await Process.run(candidate, ['--version']);
      if (result.exitCode == 0) {
        return candidate;
      }
    } on ProcessException {
      // the next one
    }
  }
  throw StateError('rustup is needed to build the light transfer (https://rustup.rs); tried ${candidates.join(', ')}');
}

Future<void> _run(String executable, List<String> arguments, {Map<String, String>? environment}) async {
  final result = await Process.run(
    executable,
    arguments,
    environment: environment,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      executable,
      arguments,
      'exit ${result.exitCode}\n${result.stdout}\n${result.stderr}',
      result.exitCode,
    );
  }
}
