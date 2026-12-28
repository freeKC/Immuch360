// mac_sign.py, which signs the macOS app of a desktop release with the Developer ID of the project, run on a fake
// bundle with a fake codesign, spctl and security: the signatures it "makes" are kept in a state file, which the fake
// codesign reads back as codesign -dv, --verify and -d --entitlements answer

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

const _identity = 'Developer ID Application: Frédéric RENAUD (667AL77CC2)';
const _team = '667AL77CC2';
const _hash = '0123456789ABCDEF0123456789ABCDEF01234567';

/// codesign for the tests. A signature is the entry of its target in state.json, the arguments of the call in
/// calls.json. As the real one, it refuses to sign a bundle whose nested code is not signed yet by an earlier call
/// (inside out), and --verify --deep fails on a Mach-O file that no Developer ID signature covers. A file is covered
/// by the signature of its own path, or by that of the bundle it is the main executable of: a version folder of a
/// framework (`Versions/A/<name>`) or an app or a bundle (`Contents/MacOS/<CFBundleExecutable>`)
const _fakeCodesign = r'''
import json, os, pathlib, plistlib, sys
HERE = pathlib.Path(__file__).resolve().parent
STATE = HERE / 'state.json'
CALLS = HERE / 'calls.json'
args = sys.argv[1:]
state = json.loads(STATE.read_text(encoding='utf-8')) if STATE.exists() else {}
calls = json.loads(CALLS.read_text(encoding='utf-8')) if CALLS.exists() else []
calls.append(args)
CALLS.write_text(json.dumps(calls), encoding='utf-8')

def macho(path):
    if path.is_symlink() or not path.is_file():
        return False
    head = path.read_bytes()[:8]
    if head[:4] in (b'\xcf\xfa\xed\xfe', b'\xce\xfa\xed\xfe'):
        return True
    return head[:4] == b'\xca\xfe\xba\xbe' and int.from_bytes(head[4:8], 'big') < 45

def main_executable(target):
    if target.parent.name == 'Versions':
        return target / target.parent.parent.name[:-len('.framework')]
    info = target / 'Contents' / 'Info.plist'
    if info.exists():
        return target / 'Contents' / 'MacOS' / plistlib.loads(info.read_bytes())['CFBundleExecutable']
    return None

def covering(path):
    """The signature that covers the file: the innermost signed target that is the file or whose main executable it is"""
    path = pathlib.Path(os.path.abspath(path))
    for target, entry in sorted(state.items(), key=lambda item: -len(item[0])):
        target = pathlib.Path(target)
        if target == path or (target.is_dir() and main_executable(target) == path):
            return entry
    return None

def code_under(target):
    for root, dirs, files in os.walk(target):
        for name in files:
            path = pathlib.Path(root) / name
            if macho(path):
                yield path

if '--sign' in args:
    wanted = ['--force', '--timestamp', '--options']
    missing = [option for option in wanted if option not in args]
    if missing or args[args.index('--options') + 1] != 'runtime':
        print('codesign: missing ' + ' '.join(missing or ['--options runtime']), file=sys.stderr)
        sys.exit(1)
    if '--deep' in args:
        print('codesign: --deep given to sign', file=sys.stderr)
        sys.exit(1)
    target = pathlib.Path(os.path.abspath(args[-1]))
    if target.is_dir():
        main = main_executable(target)
        for path in code_under(target):
            entry = covering(path)
            if path != main and (entry is None or entry['identity'] == 'adhoc'):
                print(f'{target}: code object is not signed at all\nIn subcomponent: {path}', file=sys.stderr)
                sys.exit(1)
    entitlements = None
    if '--entitlements' in args:
        entitlements = pathlib.Path(args[args.index('--entitlements') + 1]).read_text(encoding='utf-8')
    state[str(target)] = {'identity': args[args.index('--sign') + 1], 'entitlements': entitlements,
                          'keychain': args[args.index('--keychain') + 1] if '--keychain' in args else None}
    STATE.write_text(json.dumps(state), encoding='utf-8')
    sys.exit(0)

path = pathlib.Path(os.path.abspath(args[-1]))
entry = covering(path)
if path.is_dir() and str(path) in state:
    entry = state[str(path)]

def devid(entry):
    return entry is not None and entry['identity'] != 'adhoc'

if '--verify' in args:
    if not devid(entry):
        print(f'{path}: code object is not signed at all', file=sys.stderr)
        sys.exit(1)
    if path.is_dir():
        for nested in code_under(path):
            if not devid(covering(nested)):
                print(f'{path}: a sealed resource is missing or invalid\nIn subcomponent: {nested}', file=sys.stderr)
                sys.exit(1)
    print(f'{path}: valid on disk\n{path}: satisfies its Designated Requirement', file=sys.stderr)
    sys.exit(0)

if '--entitlements' in args:
    text = entry['entitlements'] if entry else None
    if text:
        sys.stdout.write(text)
    sys.exit(0)

# -dv --verbose=4
print(f'Executable={path}', file=sys.stderr)
print('Identifier=fixture', file=sys.stderr)
if not devid(entry):
    print('CodeDirectory v=20400 size=100 flags=0x2(adhoc) hashes=1+7 location=embedded', file=sys.stderr)
    print('Signature=adhoc', file=sys.stderr)
    print('TeamIdentifier=not set', file=sys.stderr)
    sys.exit(0)
broken = os.environ.get('FAKE_CODESIGN_BROKEN', '')
flags = '0x0(none)' if broken == 'runtime' else '0x10000(runtime)'
print(f'CodeDirectory v=20500 size=100 flags={flags} hashes=1+7 location=embedded', file=sys.stderr)
print('Authority=Developer ID Application: Frédéric RENAUD (667AL77CC2)', file=sys.stderr)
print('Authority=Developer ID Certification Authority', file=sys.stderr)
print('Authority=Apple Root CA', file=sys.stderr)
if broken != 'timestamp':
    print('Timestamp=28 Dec 2026 at 15:00:00', file=sys.stderr)
else:
    print('Signed Time=28 Dec 2026 at 15:00:00', file=sys.stderr)
print('TeamIdentifier=667AL77CC2', file=sys.stderr)
''';

/// spctl -a for the tests: FAKE_SPCTL says what Gatekeeper answers (notarized, unnotarized, disabled)
const _fakeSpctl = r'''
import os, sys
path = sys.argv[-1]
answer = os.environ.get('FAKE_SPCTL', 'unnotarized')
if answer == 'disabled':
    print(f'{path}: accepted\noverride=security disabled', file=sys.stderr)
    sys.exit(0)
if answer == 'notarized':
    print(f'{path}: accepted\nsource=Notarized Developer ID\norigin=Developer ID Application: Frédéric RENAUD (667AL77CC2)', file=sys.stderr)
    sys.exit(0)
print(f'{path}: rejected\nsource=Unnotarized Developer ID\norigin=Developer ID Application: Frédéric RENAUD (667AL77CC2)', file=sys.stderr)
sys.exit(3)
''';

/// security find-identity -v -p codesigning for the tests: FAKE_IDENTITIES holds the lines it prints
const _fakeSecurity = r'''
import os, sys
for line in os.environ.get('FAKE_IDENTITIES', '').split('|'):
    if line:
        print(line)
print('     %d valid identities found' % len([l for l in os.environ.get('FAKE_IDENTITIES', '').split('|') if l]))
''';

/// The app as Flutter builds it, reduced to its kinds of code: the executable and the launcher in Contents/MacOS,
/// frameworks with their links (one holding a framework and a helper of its own), a lone dylib, a code bundle, a
/// resource bundle and a Java class (CAFEBABE too, not a Mach-O file), all ad hoc signed as the build leaves them
const _makeApp = r'''
import os, pathlib, plistlib, sys
app = pathlib.Path(sys.argv[1])
FAT = b'\xca\xfe\xba\xbe\x00\x00\x00\x02' + bytes(56)
THIN = b'\xcf\xfa\xed\xfe' + bytes(60)
def put(relative, data):
    path = app / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
def framework(base, name, extra=()):
    root = app / base / f'{name}.framework'
    put(f'{base}/{name}.framework/Versions/A/{name}', FAT)
    put(f'{base}/{name}.framework/Versions/A/Resources/Info.plist',
        plistlib.dumps({'CFBundleExecutable': name, 'CFBundleIdentifier': f'fixture.{name}'}))
    os.symlink('A', root / 'Versions' / 'Current')
    os.symlink(f'Versions/Current/{name}', root / name)
    os.symlink('Versions/Current/Resources', root / 'Resources')
put('Contents/Info.plist', plistlib.dumps({'CFBundleExecutable': 'Immuch360 Desktop',
                                           'CFBundleIdentifier': 'com.aprogsys.immuch360.desktop'}))
put('Contents/MacOS/Immuch360 Desktop', FAT)
put('Contents/MacOS/immuch360-run', THIN)
framework('Contents/Frameworks', 'Mpv')
framework('Contents/Frameworks', 'App')
put('Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/AssetManifest.bin', b'assets')
framework('Contents/Frameworks', 'Outer')
framework('Contents/Frameworks/Outer.framework/Versions/A/Frameworks', 'Inner')
put('Contents/Frameworks/Outer.framework/Versions/A/Helpers/tool', THIN)
put('Contents/Frameworks/libextra.dylib', THIN)
put('Contents/Resources/Plugin.bundle/Contents/Info.plist', plistlib.dumps({'CFBundleExecutable': 'Plugin'}))
put('Contents/Resources/Plugin.bundle/Contents/MacOS/Plugin', THIN)
put('Contents/Resources/media.bundle/Contents/Info.plist', plistlib.dumps({'CFBundleIdentifier': 'fixture.media'}))
put('Contents/Resources/media.bundle/Contents/Resources/NOTICES.md', b'notices')
put('Contents/Resources/Classes.class', b'\xca\xfe\xba\xbe\x00\x00\x00\x34' + bytes(8))
put('Contents/Resources/readme.txt', b'text')
''';

/// The entitlements of mobile/macos/Runner/Release.entitlements, as the build's signature carries them
const _releaseEntitlements = '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<false/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.security.device.camera</key>
	<true/>
</dict>
</plist>
''';

/// The entitlements the build's ad hoc signature carries (build 43): those of Release.entitlements and the
/// get-task-allow that Xcode adds to an app signed to run locally, which a Developer ID signature drops (the notary
/// service refuses it)
final _builtEntitlements = _releaseEntitlements.replaceFirst(
  '</dict>',
  '\t<key>com.apple.security.get-task-allow</key>\n\t<true/>\n</dict>',
);

/// The order of the signatures for the fixture: the deepest code first, the app last
const _plan = [
  'framework\tContents/Frameworks/Outer.framework/Versions/A/Frameworks/Inner.framework/Versions/A',
  'file\tContents/Frameworks/Outer.framework/Versions/A/Helpers/tool',
  'framework\tContents/Frameworks/App.framework/Versions/A',
  'framework\tContents/Frameworks/Mpv.framework/Versions/A',
  'framework\tContents/Frameworks/Outer.framework/Versions/A',
  'file\tContents/Frameworks/libextra.dylib',
  'file\tContents/MacOS/immuch360-run',
  'bundle\tContents/Resources/Plugin.bundle',
  'app\t.',
];

void main() {
  final folders = <Directory>[];

  tearDown(() {
    for (final folder in folders) {
      if (folder.existsSync()) {
        folder.deleteSync(recursive: true);
      }
    }
    folders.clear();
  });

  /// A folder with the fake tools and tools.json, the app of [_makeApp] (its signature ad hoc with the entitlements of
  /// Release.entitlements, or [entitlements]) and Release.entitlements
  ({Directory root, String app, String tools}) fixture({String? entitlements}) {
    // The temporary folder of macOS is behind a link (/var to /private/var): the paths of the fixture are its own
    final folder = fixtureTree({
      'fake_codesign.py': _fakeCodesign,
      'fake_spctl.py': _fakeSpctl,
      'fake_security.py': _fakeSecurity,
      'Release.entitlements': _releaseEntitlements,
    });
    folders.add(folder);
    final root = Directory(folder.resolveSymbolicLinksSync());
    final app = p.join(root.path, 'Immuch360 Desktop.app');
    final made = Process.runSync(python!.first, [...python!.skip(1), '-c', _makeApp, app]);
    expect(made.exitCode, 0, reason: '${made.stdout}${made.stderr}');
    File(p.join(root.path, 'state.json')).writeAsStringSync(
      jsonEncode({
        p.absolute(app): {'identity': 'adhoc', 'entitlements': entitlements ?? _builtEntitlements, 'keychain': null},
      }),
    );
    final tools = p.join(root.path, 'tools.json');
    File(tools).writeAsStringSync(
      jsonEncode({
        'codesign': [...python!, p.join(root.path, 'fake_codesign.py')],
        'spctl': [...python!, p.join(root.path, 'fake_spctl.py')],
        'security': [...python!, p.join(root.path, 'fake_security.py')],
      }),
    );
    return (root: root, app: app, tools: tools);
  }

  List<List<String>> calls(Directory root) {
    final file = File(p.join(root.path, 'calls.json'));
    if (!file.existsSync()) {
      return [];
    }
    return [
      for (final call in jsonDecode(file.readAsStringSync()) as List) [for (final arg in call as List) '$arg'],
    ];
  }

  ScriptRun sign(({Directory root, String app, String tools}) f, {String? entitlements}) {
    final file = entitlements ?? p.join(f.root.path, 'signing.entitlements');
    if (entitlements == null) {
      final made = runCiScript('packaging/macos/mac_sign.py', [
        'entitlements',
        '--tools',
        f.tools,
        '--app',
        f.app,
        '--release',
        p.join(f.root.path, 'Release.entitlements'),
        '--out',
        file,
      ]);
      expect(made.exitCode, 0, reason: '$made');
    }
    return runCiScript('packaging/macos/mac_sign.py', [
      'sign',
      '--tools',
      f.tools,
      '--app',
      f.app,
      '--identity',
      _hash,
      '--keychain',
      '/tmp/signing.keychain-db',
      '--entitlements',
      file,
    ]);
  }

  ScriptRun check(
    ({Directory root, String app, String tools}) f, {
    bool notarized = false,
    String spctl = 'unnotarized',
    String broken = '',
    String? dmg,
  }) => runCiScript(
    'packaging/macos/mac_sign.py',
    [
      'check',
      '--tools',
      f.tools,
      '--app',
      f.app,
      '--team',
      _team,
      '--identity-name',
      _identity,
      if (notarized) '--notarized',
      if (dmg != null) ...['--dmg', dmg],
    ],
    environment: {'FAKE_SPCTL': spctl, 'FAKE_CODESIGN_BROKEN': broken},
  );

  group('mac_sign.py', () {
    test('plans every Mach-O of the bundle inside out: the deepest code first, the app last', () {
      final f = fixture();
      final run = runCiScript('packaging/macos/mac_sign.py', ['plan', '--app', f.app]);
      expect(run.exitCode, 0, reason: '$run');
      expect(const LineSplitter().convert(run.output.trim()), _plan);
    });

    test('signs each item of the plan in its order with the hardened runtime and a timestamp, never with --deep', () {
      final f = fixture();
      final run = sign(f);
      expect(run.exitCode, 0, reason: '$run');
      final signs = calls(f.root).where((call) => call.contains('--sign')).toList();
      expect(signs.map((call) => call.last), [
        for (final line in _plan)
          line.endsWith('\t.') ? p.absolute(f.app) : p.join(p.absolute(f.app), line.split('\t').last),
      ]);
      for (final call in signs) {
        expect(call, containsAllInOrder(['--force', '--timestamp', '--options', 'runtime', '--sign', _hash]));
        expect(call, containsAllInOrder(['--keychain', '/tmp/signing.keychain-db']));
        expect(call, isNot(contains('--deep')));
        // The entitlements go to the app alone
        expect(call.contains('--entitlements'), call.last == p.absolute(f.app), reason: call.last);
      }
      expect(run.output, contains('9 signatures'));
    });

    test('the entitlements of the app are those of its build and Release.entitlements, with the proven exception', () {
      final f = fixture();
      final out = p.join(f.root.path, 'signing.entitlements');
      final plain = p.join(f.root.path, 'without-exceptions.entitlements');
      final run = runCiScript('packaging/macos/mac_sign.py', [
        'entitlements',
        '--tools',
        f.tools,
        '--app',
        f.app,
        '--release',
        p.join(f.root.path, 'Release.entitlements'),
        '--out',
        out,
        '--out-without-exceptions',
        plain,
      ]);
      expect(run.exitCode, 0, reason: '$run');
      final signed = File(out).readAsStringSync();
      for (final key in [
        'com.apple.security.app-sandbox',
        'com.apple.security.network.client',
        'com.apple.security.device.camera',
        'com.apple.security.cs.disable-library-validation',
      ]) {
        expect(signed, contains('<key>$key</key>'));
      }
      expect(File(plain).readAsStringSync(), isNot(contains('disable-library-validation')));
      expect(File(plain).readAsStringSync(), contains('com.apple.security.device.camera'));
      expect(run.output, contains('com.apple.security.cs.disable-library-validation'));
      // Never the debugging entitlement of a local build, and no other exception of the hardened runtime
      expect(signed, isNot(contains('get-task-allow')));
      expect(File(plain).readAsStringSync(), isNot(contains('get-task-allow')));
      expect(run.output, contains('com.apple.security.get-task-allow dropped'));
      expect(signed, isNot(contains('allow-jit')));
      expect(signed, isNot(contains('allow-unsigned-executable-memory')));
      expect(signed, isNot(contains('allow-dyld-environment-variables')));

      // A build whose signature carries other entitlements than Release.entitlements stops the signing
      final other = fixture(
        entitlements: _builtEntitlements.replaceFirst(RegExp(r'\s*<key>[^<]*camera</key>\s*<true/>'), ''),
      );
      final refused = runCiScript('packaging/macos/mac_sign.py', [
        'entitlements',
        '--tools',
        other.tools,
        '--app',
        other.app,
        '--release',
        p.join(other.root.path, 'Release.entitlements'),
        '--out',
        p.join(other.root.path, 'out.entitlements'),
      ]);
      expect(refused.exitCode, 1, reason: '$refused');
      expect(refused.output, contains('com.apple.security.device.camera'));
    });

    test('the Release.entitlements of the repository is what the app is signed with, the camera included', () {
      final release = File(
        p.join(repositoryRoot, 'mobile', 'macos', 'Runner', 'Release.entitlements'),
      ).readAsStringSync().replaceAll('\r\n', '\n');
      expect(release, contains('<key>com.apple.security.device.camera</key>\n\t<true/>'));
      expect(release, contains('<key>com.apple.security.app-sandbox</key>\n\t<false/>'));
      expect(release, isNot(contains('com.apple.security.cs.')));
    });

    test('signs an app bundle only', () {
      final f = fixture();
      final entitlements = p.join(f.root.path, 'signing.entitlements');
      File(entitlements).writeAsStringSync(_releaseEntitlements);
      final framework = runCiScript('packaging/macos/mac_sign.py', [
        'sign',
        '--tools',
        f.tools,
        '--app',
        p.join(f.app, 'Contents', 'Frameworks', 'Mpv.framework'),
        '--identity',
        _hash,
        '--entitlements',
        entitlements,
      ]);
      expect(framework.exitCode, 2, reason: '$framework');
      expect(calls(f.root), isEmpty);
    });

    test('checks the signed app: Developer ID chain, team, runtime and timestamp, every Mach-O, Gatekeeper', () {
      final f = fixture();
      expect(sign(f).exitCode, 0);
      final run = check(f);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('Authority: $_identity'));
      expect(run.output, contains('TeamIdentifier: $_team'));
      expect(run.output, contains('9 Mach-O files, each with TeamIdentifier $_team and the hardened runtime'));
      expect(run.output, contains('rejected, source=Unnotarized Developer ID, as expected without notarisation'));
    });

    test('fails on a Mach-O file left unsigned, without the runtime or the timestamp', () {
      final f = fixture();
      expect(sign(f).exitCode, 0);
      // A library added after the signing: neither codesign --verify --deep nor the loop let it through
      File(
        p.join(f.app, 'Contents', 'Frameworks', 'late.dylib'),
      ).writeAsBytesSync([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 0]);
      final late = check(f);
      expect(late.exitCode, 1, reason: '$late');
      expect(late.output, contains('Contents/Frameworks/late.dylib: TeamIdentifier not set'));

      final g = fixture();
      expect(sign(g).exitCode, 0);
      final runtime = check(g, broken: 'runtime');
      expect(runtime.exitCode, 1, reason: '$runtime');
      expect(runtime.output, contains('no hardened runtime'));
      final timestamp = check(g, broken: 'timestamp');
      expect(timestamp.exitCode, 1, reason: '$timestamp');
      expect(timestamp.output, contains('no secure timestamp'));
    });

    test('the DMG is signed by the identity; its Gatekeeper answer must be accepted once notarised, said before', () {
      final f = fixture();
      expect(sign(f).exitCode, 0);
      final dmg = p.join(f.root.path, 'Immuch360-Desktop-test-macos.dmg');
      File(dmg).writeAsStringSync('a disk image');
      // Not signed: refused
      final unsigned = check(f, dmg: dmg);
      expect(unsigned.exitCode, 1, reason: '$unsigned');
      expect(unsigned.output, contains('the DMG is signed by nobody'));
      final signed = Process.runSync(python!.first, [
        ...python!.skip(1),
        p.join(f.root.path, 'fake_codesign.py'),
        '--force',
        '--timestamp',
        '--options',
        'runtime',
        '--sign',
        _hash,
        dmg,
      ]);
      expect(signed.exitCode, 0, reason: '${signed.stderr}');
      // Without notarisation the answer of Gatekeeper on a disk image is said, not held to a value
      final said = check(f, dmg: dmg);
      expect(said.exitCode, 0, reason: '$said');
      expect(said.output, contains('DMG: signed by $_identity, TeamIdentifier $_team'));
      expect(said.output, contains('spctl -a -t open (DMG): rejected, source=Unnotarized Developer ID, said'));
      // Notarised: accepted as Notarized Developer ID, or the check fails
      final notarized = check(f, dmg: dmg, notarized: true, spctl: 'notarized');
      expect(notarized.exitCode, 0, reason: '$notarized');
      expect(notarized.output, contains('spctl -a -t open (DMG): accepted, source=Notarized Developer ID'));
    });

    test('Gatekeeper must answer as the case of the run says: notarised or not', () {
      final f = fixture();
      expect(sign(f).exitCode, 0);
      // Notarised: accepted as Notarized Developer ID, and nothing else
      final notarized = check(f, notarized: true, spctl: 'notarized');
      expect(notarized.exitCode, 0, reason: '$notarized');
      expect(notarized.output, contains('accepted, source=Notarized Developer ID'));
      final rejected = check(f, notarized: true);
      expect(rejected.exitCode, 1, reason: '$rejected');
      expect(rejected.output, contains('source=Unnotarized Developer ID'));
      // Not notarised: an acceptance would be a surprise worth stopping for
      final surprise = check(f, spctl: 'notarized');
      expect(surprise.exitCode, 1, reason: '$surprise');
      // Assessments disabled on the runner: no answer at all, which is not a pass
      final disabled = check(f, spctl: 'disabled');
      expect(disabled.exitCode, 1, reason: '$disabled');
      expect(disabled.output, contains('Gatekeeper assessments are disabled'));
    });

    test('the identity is the one Developer ID Application certificate of the keychain, by its SHA-1', () {
      final f = fixture();
      ScriptRun identity(String lines) => runCiScript(
        'packaging/macos/mac_sign.py',
        ['identity', '--tools', f.tools, '--keychain', '/tmp/signing.keychain-db', '--name', _identity],
        environment: {'FAKE_IDENTITIES': lines},
      );
      final one = identity('  1) $_hash "$_identity"');
      expect(one.exitCode, 0, reason: '$one');
      expect(one.output.trim(), _hash);
      // The name as security may print it, its accented letters in octal escapes or decomposed
      final escaped = identity('  1) $_hash "${_identity.replaceAll('é', r'\303\251')}"');
      expect(escaped.exitCode, 0, reason: '$escaped');
      expect(identity('  1) $_hash "${_identity.replaceAll('é', 'e\u0301')}"').exitCode, 0);
      expect(identity('').exitCode, 1);
      expect(identity('  1) $_hash "Apple Development: Someone (ABCDE12345)"').exitCode, 1);
      final two = identity('  1) $_hash "$_identity"|  2) ${'F' * 40} "$_identity"');
      expect(two.exitCode, 1, reason: '$two');
    });
  }, skip: Platform.isWindows ? 'the fixture app holds symbolic links' : skipCiScripts);

  group('the macOS signing of the release workflow', () {
    late String release;
    late String build;

    setUpAll(() {
      String read(String name) =>
          File(p.join(repositoryRoot, '.github', 'workflows', name)).readAsStringSync().replaceAll('\r\n', '\n');
      release = read('immuch360-desktop-release.yml');
      build = read('immuch360-desktop.yml');
    });

    String job(String workflow, String name) {
      final start = workflow.indexOf('\n  $name:\n');
      expect(start, isNot(-1), reason: 'no job $name');
      final end = workflow.indexOf(RegExp(r'\n  [a-z0-9-]+:\n'), start + 1);
      return workflow.substring(start, end == -1 ? workflow.length : end);
    }

    /// The steps of a job, each with the comment above it, from its "- " line to the next comment or step
    List<String> steps(String body) => body
        .split(RegExp(r'\n(?=(?:      #.*\n)*      - )'))
        .where((step) => RegExp(r'^(?:      #.*\n)*      - ').hasMatch(step))
        .toList();

    test('sign-macos signs the app of the build on a standard macOS runner, without writing', () {
      final body = job(release, 'sign-macos');
      expect(body, contains('    needs: build\n'));
      expect(body, contains('    runs-on: macos-15\n'));
      expect(body, contains('    permissions:\n      contents: read\n'));
      expect(body, isNot(matches(RegExp(r'^\s+[\w-]+:\s*write\s*$|write-all', multiLine: true))));
      expect(body, contains('pattern: Immuch360-Desktop-*-macos.*'));
    });

    test('the certificate steps run only when its secrets exist, the notary steps only when the key exists', () {
      final body = job(release, 'sign-macos');
      final all = steps(body);
      for (final step in all) {
        final secrets = RegExp(r'secrets\.(\w+)').allMatches(step).map((m) => m.group(1)).toSet();
        if (step.contains("id: available\n")) {
          continue;
        }
        if (secrets.any((name) => name!.startsWith('APPLE_NOTARY_'))) {
          expect(step, contains("steps.available.outputs.notary == 'true'"), reason: step);
        } else if (secrets.isNotEmpty) {
          expect(step, contains("steps.available.outputs.certificate == 'true'"), reason: step);
        }
      }
      final notary = all.where((step) => step.contains('notarize.sh') || step.contains('stapler')).toList();
      expect(notary, hasLength(2));
      for (final step in notary) {
        expect(step, contains("steps.available.outputs.notary == 'true'"), reason: step);
        expect(step, contains('xcrun stapler staple'), reason: step);
        expect(step, contains('xcrun stapler validate'), reason: step);
      }
      final script = File(p.join(ciScriptsDir, 'packaging', 'macos', 'notarize.sh')).readAsStringSync();
      expect(script, contains('xcrun notarytool submit'));
      expect(script, contains('--wait'));
      expect(script, contains('--key "\$key" --key-id "\$APPLE_NOTARY_KEY_ID" --issuer "\$APPLE_NOTARY_ISSUER_ID"'));
      // Nothing of the notary service runs without its key, and nothing says notarized then
      final summary = all.singleWhere((step) => step.contains('id: files\n'));
      expect(summary, contains("NOTARIZED: \${{ steps.available.outputs.notary == 'true' && '--notarized' || '' }}"));
      expect(
        RegExp(
          r'if \[ -n "\$NOTARIZED" \]; then\n\s+what="[^"]*notarized[^"]*"\n\s+else\n\s+what="([^"]*)"',
        ).firstMatch(summary)?.group(1),
        isNot(contains('notari')),
      );
      // The signed files replace those of the build only when the app was signed
      for (final step in all.where((step) => step.contains('overwrite: true'))) {
        expect(step, contains("steps.available.outputs.certificate == 'true'"), reason: step);
      }
    });

    test('the keychain and the decoded secrets go at the end even after a failure, nothing is printed', () {
      final body = job(release, 'sign-macos');
      final cleanup = steps(body).where((step) => step.contains('security delete-keychain')).toList();
      expect(cleanup, hasLength(1));
      expect(cleanup.single, contains('if: always()'));
      expect(body, isNot(contains('set -x')));
      for (final line in body.split('\n')) {
        // A secret is never the argument of a command that prints
        if (RegExp(r'\b(echo|printf|cat|tee)\b').hasMatch(line)) {
          expect(line, isNot(matches(RegExp(r'\$\{?APPLE_\w+'))), reason: line);
        }
      }
      // Decoded into the runner's temporary folder only, never into the workspace or an artifact
      expect(body, contains('base64 --decode'));
      for (final line in body.split('\n').where((line) => line.contains('base64 --decode'))) {
        expect(line, contains(r'$RUNNER_TEMP'), reason: line);
      }
      // The intermediate of Apple from its own page, by its SHA-256
      expect(body, contains('https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer'));
      expect(body, contains('f16cd3c54c7f83cea4bf1a3e6a0819c8aaa8e4a1528fd144715f350643d2df3a'));
    });

    test('the signed app runs the first start of the build, its launcher check and the ONNX Runtime probe', () {
      final body = job(release, 'sign-macos');
      expect(body, contains('bash .github/desktop/packaging/macos/first_start.sh'));
      expect(body, contains('self_check_summary.py first-start --strict'));
      expect(body, contains('bash .github/desktop/packaging/macos/check_launcher.sh'));
      expect(body, contains('mac_sign.py probe'));
      expect(body, contains('mac_sign.py check'));
      // The build runs the same first start on the app it made
      final macos = job(build, 'macos');
      expect(macos, contains('bash .github/desktop/packaging/macos/first_start.sh'));
      expect(macos, contains('self_check_summary.py first-start --strict'));
    });

    test(
      'the release job attaches the signed macOS files, checked by their SHA-256, and never runs with sign_test',
      () {
        final body = job(release, 'release');
        expect(body, contains('needs: [build, sign-windows, sign-macos]'));
        expect(body, contains('needs.sign-macos.outputs.zip_sha256'));
        expect(body, contains('needs.sign-macos.outputs.dmg_sha256'));
        expect(body, contains("needs.sign-macos.outputs.signed == 'true'"));
        expect(body, contains('!inputs.sign_test'));
      },
    );

    test('the build workflow stays without any secret and its macOS summary as before', () {
      expect(build, isNot(contains('secrets.')));
      expect(job(build, 'macos'), contains('### Immuch360 Desktop for macOS (universal, unsigned, not notarized)'));
    });
  }, skip: skipCiScripts);
}
