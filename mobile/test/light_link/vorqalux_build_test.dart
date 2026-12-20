// The decisions of the build hook of immuch_vorqalux (lib/src/vorqalux_build.dart): the light transfer's
// library is built only when the app's pubspec turns it on, only for the targets of the lot, with VORQALUX's release
// profile and its lock, stripped through the environment, the NDK's linker of the app's lowest API and the 16 KiB
// pages on Android; the app's pubspec keeps the switch off, and the toolchain is Immuch360's own Rust pin. iPhone and
// iPad (lot VQ5-IOS-SEND): the device or the simulator as the SDK of the build says, iOS 15.0 as the Runner, a cache
// key of its own that leaves the keys of Android and the computers as they were.

import 'dart:io';

// The package of the build hooks, already in the lock through native_core and immuch_vorqalux
// ignore: depend_on_referenced_packages
import 'package:code_assets/code_assets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immuch_vorqalux/src/vorqalux_build.dart';

void main() {
  group('the switch', () {
    test('only true turns it on', () {
      expect(lightLinkOn(true), isTrue);
      expect(lightLinkOn('true'), isTrue);
      for (final off in [null, false, 'false', 'yes', 1, '']) {
        expect(lightLinkOn(off), isFalse, reason: '$off');
      }
    });

    test('off, nothing is built for any target', () {
      for (final os in OS.values) {
        for (final architecture in Architecture.values) {
          expect(plannedTarget(null, os, architecture), isNull);
          expect(plannedTarget(false, os, architecture), isNull);
        }
      }
    });

    test('on, the three Android processors, Linux, Windows, the two Macs and the iPhone', () {
      final built = {
        for (final os in OS.values)
          for (final architecture in Architecture.values) (os, architecture): ?plannedTarget(true, os, architecture),
      };
      expect(built, {
        (OS.android, Architecture.arm): 'armv7-linux-androideabi',
        (OS.android, Architecture.arm64): 'aarch64-linux-android',
        (OS.android, Architecture.x64): 'x86_64-linux-android',
        (OS.linux, Architecture.x64): 'x86_64-unknown-linux-gnu',
        (OS.windows, Architecture.x64): 'x86_64-pc-windows-msvc',
        (OS.macOS, Architecture.arm64): 'aarch64-apple-darwin',
        (OS.macOS, Architecture.x64): 'x86_64-apple-darwin',
        // Without the SDK, a device: the SDK of the build is given by the hook
        (OS.iOS, Architecture.arm64): 'aarch64-apple-ios',
        (OS.iOS, Architecture.x64): 'x86_64-apple-ios',
      });
    });

    test("iOS: the device or the simulator as the build's SDK says, as native_core's hook does", () {
      expect(plannedTarget(true, OS.iOS, Architecture.arm64, iOSSdk: IOSSdk.iPhoneOS), 'aarch64-apple-ios');
      expect(plannedTarget(true, OS.iOS, Architecture.arm64, iOSSdk: IOSSdk.iPhoneSimulator), 'aarch64-apple-ios-sim');
      // An Intel simulator has only the one target
      expect(plannedTarget(true, OS.iOS, Architecture.x64, iOSSdk: IOSSdk.iPhoneSimulator), 'x86_64-apple-ios');
      expect(plannedTarget(false, OS.iOS, Architecture.arm64, iOSSdk: IOSSdk.iPhoneSimulator), isNull);
      // The SDK says nothing to the other systems
      expect(
        plannedTarget(true, OS.android, Architecture.arm64, iOSSdk: IOSSdk.iPhoneSimulator),
        'aarch64-linux-android',
      );
    });

    test("the app's pubspec keeps it off: the store builds never get it by default", () {
      // As committed: the CI turns it on in its working tree for the builds published on GitHub
      final show = Process.runSync('git', ['show', 'HEAD:mobile/pubspec.yaml']);
      expect(show.exitCode, 0, reason: '${show.stderr}');
      final pubspec = '${show.stdout}';
      final block = RegExp(
        r'^hooks:\n  user_defines:\n    immuch_vorqalux:\n      light_link: (\w+)$',
        multiLine: true,
      );
      expect(block.firstMatch(pubspec)?.group(1), 'false');
    });
  });

  test('the file of the library on each system', () {
    expect(libraryFileName(OS.android), 'libvorqalux_rx.so');
    expect(libraryFileName(OS.linux), 'libvorqalux_rx.so');
    expect(libraryFileName(OS.windows), 'vorqalux_rx.dll');
    expect(libraryFileName(OS.macOS), 'libvorqalux_rx.dylib');
    // A dynamic library that Flutter puts in vorqalux_rx.framework, as native_core_ffi (NativeCore.swift L4)
    expect(libraryFileName(OS.iOS), 'libvorqalux_rx.dylib');
  });

  test("the toolchain is Immuch360's Rust pin, read from native/", () {
    final toml = File('packages/immuch_vorqalux/$rustToolchainFile').readAsStringSync();
    expect(toolchainChannel(toml), '1.99.1');
    expect(() => toolchainChannel('[toolchain]\n'), throwsStateError);
  });

  test('a cached library is keyed on the pin, the toolchain, the target and the recipe', () {
    final key = cacheKey(pin: 'a' * 40, toolchain: '1.99.1', target: 'aarch64-linux-android');
    expect(key, 'vorqalux_rx-${'a' * 40}-1.99.1-aarch64-linux-android-r$buildRecipe');
    expect(cacheKey(pin: 'b' * 40, toolchain: '1.99.1', target: 'aarch64-linux-android'), isNot(key));
    expect(cacheKey(pin: 'a' * 40, toolchain: '1.100.0', target: 'aarch64-linux-android'), isNot(key));
    expect(cacheKey(pin: 'a' * 40, toolchain: '1.99.1', target: 'x86_64-linux-android'), isNot(key));
  });

  test('the keys of Android and the computers stay as they were; iOS has its own, with its SDK and its iOS', () {
    // Written out, as the CI's caches hold them since lot VQ2: an iOS lot must not build them again
    expect(buildRecipe, 1);
    expect(
      cacheKey(pin: 'a' * 40, toolchain: '1.99.1', target: 'aarch64-linux-android'),
      'vorqalux_rx-${'a' * 40}-1.99.1-aarch64-linux-android-r1',
    );
    expect(
      cacheKey(pin: 'a' * 40, toolchain: '1.99.1', target: 'aarch64-apple-darwin'),
      'vorqalux_rx-${'a' * 40}-1.99.1-aarch64-apple-darwin-r1',
    );
    final device = cacheKey(pin: 'a' * 40, toolchain: '1.99.1', target: 'aarch64-apple-ios', iOSSdk: IOSSdk.iPhoneOS);
    expect(device, 'vorqalux_rx-${'a' * 40}-1.99.1-aarch64-apple-ios-iphoneos$iosDeploymentTarget-ios$iosBuildRecipe');
    final simulator = cacheKey(
      pin: 'a' * 40,
      toolchain: '1.99.1',
      target: 'aarch64-apple-ios-sim',
      iOSSdk: IOSSdk.iPhoneSimulator,
    );
    expect(simulator, isNot(device));
    expect(simulator, endsWith('-aarch64-apple-ios-sim-iphonesimulator$iosDeploymentTarget-ios$iosBuildRecipe'));
  });

  test('cargo builds the C crate of reception alone, locked, in release, its target folder given', () {
    final arguments = cargoArguments(
      toolchain: '1.99.1',
      manifest: '/m/Cargo.toml',
      target: 'x86_64-unknown-linux-gnu',
      targetDirectory: '/out/cargo',
    );
    expect(arguments, [
      'run',
      '1.99.1',
      'cargo',
      'build',
      '--locked',
      '--release',
      '--package',
      'vorqalux-capi-rx',
      '--manifest-path',
      '/m/Cargo.toml',
      '--target',
      'x86_64-unknown-linux-gnu',
      '--target-dir',
      '/out/cargo',
    ]);
  });

  group('the environment of cargo', () {
    test('every target: no line tables and the symbols stripped, by the environment', () {
      for (final target in ['x86_64-unknown-linux-gnu', 'x86_64-pc-windows-msvc', 'aarch64-apple-darwin']) {
        final environment = cargoEnvironment(target: target, macOSVersion: 13);
        expect(environment['CARGO_PROFILE_RELEASE_DEBUG'], 'false');
        expect(environment['CARGO_PROFILE_RELEASE_STRIP'], 'symbols');
        expect(environment.keys.where((key) => key.contains('ANDROID')), isEmpty);
      }
      expect(cargoEnvironment(target: 'aarch64-apple-darwin', macOSVersion: 13)['MACOSX_DEPLOYMENT_TARGET'], '13.0');
      expect(cargoEnvironment(target: 'x86_64-unknown-linux-gnu').containsKey('MACOSX_DEPLOYMENT_TARGET'), isFalse);
    });

    test("iOS: the Runner's iOS 15.0 for the device and the simulators, stripped as the others", () {
      expect(iosDeploymentTarget, '15.0');
      for (final target in ['aarch64-apple-ios', 'aarch64-apple-ios-sim', 'x86_64-apple-ios']) {
        final environment = cargoEnvironment(target: target);
        expect(environment['IPHONEOS_DEPLOYMENT_TARGET'], '15.0', reason: target);
        expect(environment['CARGO_PROFILE_RELEASE_STRIP'], 'symbols');
        expect(environment.containsKey('MACOSX_DEPLOYMENT_TARGET'), isFalse);
      }
      expect(
        cargoEnvironment(target: 'aarch64-apple-darwin', macOSVersion: 13).containsKey('IPHONEOS_DEPLOYMENT_TARGET'),
        isFalse,
      );
      expect(
        cargoEnvironment(
          target: 'aarch64-linux-android',
          ndkBin: '/ndk/bin',
          androidApi: 26,
        ).containsKey('IPHONEOS_DEPLOYMENT_TARGET'),
        isFalse,
      );
    });

    test("the Runner's iOS is the one the library is built for", () {
      final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      final versions = RegExp(
        r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);',
      ).allMatches(project).map((match) => double.parse(match.group(1)!)).toList()..sort();
      // The Runner at 15.0, its share extension at 16.0 and its widget at 17.0, which load no library
      expect(versions.first, double.parse(iosDeploymentTarget));
    });

    test("Android: the NDK's clang of the app's lowest API, its llvm-ar and the 16 KiB pages", () {
      final environment = cargoEnvironment(target: 'aarch64-linux-android', ndkBin: '/ndk/bin', androidApi: 26);
      expect(environment['CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER'], '/ndk/bin/aarch64-linux-android26-clang');
      expect(environment['CC_aarch64_linux_android'], '/ndk/bin/aarch64-linux-android26-clang');
      expect(environment['AR_aarch64_linux_android'], '/ndk/bin/llvm-ar');
      expect(environment['CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS'], contains('max-page-size=16384'));
      expect(environment['CARGO_PROFILE_RELEASE_STRIP'], 'symbols');
      final armv7 = cargoEnvironment(target: 'armv7-linux-androideabi', ndkBin: '/ndk/bin', androidApi: 26);
      expect(armv7['CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER'], '/ndk/bin/armv7a-linux-androideabi26-clang');
      final windowsHost = cargoEnvironment(
        target: 'x86_64-linux-android',
        ndkBin: '/ndk/bin',
        androidApi: 26,
        windowsHost: true,
      );
      expect(windowsHost['CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER'], '/ndk/bin/x86_64-linux-android26-clang.cmd');
      expect(() => cargoEnvironment(target: 'aarch64-linux-android'), throwsArgumentError);
    });
  });

  test('a build without the sources says how to fetch them', () {
    final message = missingSubmoduleMessage('/x/third_party/vorqalux');
    expect(
      message,
      contains('git submodule update --init --depth 1 mobile/packages/immuch_vorqalux/third_party/vorqalux'),
    );
    expect(message, contains('light_link: false'));
  });
}
