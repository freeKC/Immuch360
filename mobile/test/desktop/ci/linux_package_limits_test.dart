// .github/desktop/packaging/linux/package_limits.sh, which the checks of the Linux packages source in their containers:
// a package manager that never ends is stopped with its last lines shown, and the versions of the libraries of mpv,
// PipeWire and Mesa are said in one line, here with fake managers on the PATH.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

final _limits = p.join(ciScriptsDir, 'packaging', 'linux', 'package_limits.sh');

/// The checks run in the Linux containers of the workflow: GNU timeout and a POSIX sh
final Object _notLinux = Platform.isLinux ? false : 'the checks of the Linux packages run on Linux';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('immuch360_limits_'));
  tearDown(() => root.deleteSync(recursive: true));

  /// A program [name] of the fake PATH, a shell script
  void fake(String name, String script) {
    final file = File(p.join(root.path, 'bin', name))
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\n$script\n');
    Process.runSync('chmod', ['755', file.path]);
  }

  /// [script] run by sh after package_limits.sh, under set -eu as check_appimage.sh and check_package.sh run it, the
  /// fake programs first on the PATH; not blocking, so that the limit of the test stops a script that would wait for
  /// ever
  Future<ProcessResult> run(String script) => Process.run(
    'sh',
    ['-c', 'set -eu; . "$_limits"; $script'],
    environment: {'PATH': '${p.join(root.path, 'bin')}:${Platform.environment['PATH']}'},
  );

  group('bounded', skip: _notLinux, () {
    test('a manager that never ends is stopped at its limit, its last lines shown', () async {
      fake(
        'dnf',
        'echo "Updating and loading repositories:"; echo " fedora-cisco-openh264 0% | 0.0 B/s"; exec sleep 600',
      );
      final watch = Stopwatch()..start();
      final result = await run(
        'status=0; bounded "${p.join(root.path, 'install.log')}" 2 dnf install -y mpv-libs || status=\$?; '
        'echo "status \$status"',
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
      expect(result.stdout, contains(' fedora-cisco-openh264 0% | 0.0 B/s'));
      expect(result.stdout, contains('dnf stopped after 2 seconds without an end'));
      expect(result.stdout, contains('status 1'));
    });

    test('a manager that fails: its last lines and its status', () async {
      fake('zypper', 'echo "Problem: nothing provides libmpv2"; exit 4');
      final result = await run(
        'status=0; bounded "${p.join(root.path, 'install.log')}" 60 zypper install libmpv2 || status=\$?; '
        'echo "status \$status"',
      );
      expect(result.stdout, contains('Problem: nothing provides libmpv2'));
      expect(result.stdout, contains('zypper failed (exit 4)'));
      expect(result.stdout, contains('status 1'));
    });

    test('a manager that ends well says nothing', () async {
      fake('pacman', 'echo "installing mpv..."');
      final result = await run(
        'status=0; bounded "${p.join(root.path, 'install.log')}" 60 pacman -S mpv || status=\$?; echo "status \$status"',
      );
      expect(result.stdout, 'status 0\n');
      expect(File(p.join(root.path, 'install.log')).readAsStringSync(), 'installing mpv...\n');
    });
  });

  group('stack_versions', skip: _notLinux, () {
    test('rpm: the packages installed, on one line', () async {
      fake('rpm', r'''
for name in "$@"; do
  case "$name" in
    -q) ;;
    mpv-libs) echo mpv-libs-0.41.0-5.fc44.x86_64 ;;
    pipewire-libs) echo pipewire-libs-1.4.9-1.fc44.x86_64 ;;
    mesa-dri-drivers) echo mesa-dri-drivers-26.3.2-3.fc44.x86_64 ;;
    *) echo "package $name is not installed" ;;
  esac
done''');
      final result = await run('stack_versions fedora');
      expect(
        result.stdout,
        '  mpv, PipeWire and Mesa: mpv-libs-0.41.0-5.fc44.x86_64 pipewire-libs-1.4.9-1.fc44.x86_64 '
        'mesa-dri-drivers-26.3.2-3.fc44.x86_64\n',
      );
    });

    test('dpkg: the packages installed only', () async {
      fake('dpkg-query', r'''
printf 'ii  libmpv2=0.35.1-4\nii  libpipewire-0.3-0=0.3.65-3\nun  libegl-mesa0=\nii  libgl1-mesa-dri=22.3.6-1\n' ''');
      final result = await run('stack_versions debian');
      expect(
        result.stdout,
        '  mpv, PipeWire and Mesa: libmpv2=0.35.1-4 libpipewire-0.3-0=0.3.65-3 libgl1-mesa-dri=22.3.6-1\n',
      );
    });

    test('pacman, and a container with none of them', () async {
      fake('pacman', r'''echo "mpv 1:0.41.0-2"; echo "libpipewire 1:1.4.9-1"; echo "mesa 1:26.3.2-1"''');
      expect(
        (await run('stack_versions arch')).stdout,
        '  mpv, PipeWire and Mesa: mpv 1:0.41.0-2 libpipewire 1:1.4.9-1 mesa 1:26.3.2-1\n',
      );
      fake('rpm', 'for name in "\$@"; do [ "\$name" = -q ] || echo "package \$name is not installed"; done');
      expect((await run('stack_versions suse')).stdout, '  mpv, PipeWire and Mesa: none of them installed\n');
    });

    test('pacman with one of them missing: the others said, and the check goes on', () async {
      // pacman -Q prints what it has, says the missing one on stderr and ends with status 1
      fake('pacman', r'''
echo "mpv 1:0.41.0-2"
echo "error: package 'libpipewire' was not found" >&2
echo "mesa 1:26.3.2-1"
exit 1''');
      final result = await run('stack_versions arch; echo "the check goes on"');
      expect(result.stdout, '  mpv, PipeWire and Mesa: mpv 1:0.41.0-2 mesa 1:26.3.2-1\nthe check goes on\n');
      expect(result.exitCode, 0);
    });
  });
}
