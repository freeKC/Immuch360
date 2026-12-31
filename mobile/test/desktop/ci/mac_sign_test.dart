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

if '--sign' in args and args[args.index('--sign') + 1] == '-':
    state[str(pathlib.Path(os.path.abspath(args[-1])))] = {'identity': 'adhoc', 'entitlements': None, 'keychain': None}
    STATE.write_text(json.dumps(state), encoding='utf-8')
    sys.exit(0)

if '--sign' in args:
    wanted = ['--force', '--timestamp', '--options']
    missing = [option for option in wanted if option not in args]
    if missing or args[args.index('--options') + 1] not in ('runtime', 'runtime,library'):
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
                          'keychain': args[args.index('--keychain') + 1] if '--keychain' in args else None,
                          'options': args[args.index('--options') + 1]}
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
if entry.get('options') == 'runtime,library':
    flags = '0x12000(library-validation,runtime)'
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

/// clang for the tests of the probe: a file where it is told to write the program
const _fakeClang = r'''
import pathlib, sys
pathlib.Path(sys.argv[sys.argv.index('-o') + 1]).write_bytes(b'\xcf\xfa\xed\xfe' + bytes(60))
''';

/// csrutil status for the tests: FAKE_SIP (disabled, enabled)
const _fakeCsrutil = r'''
import os
print(f"System Integrity Protection status: {os.environ.get('FAKE_SIP', 'disabled')}.")
''';

/// arch -<arch> <dlopen_probe> <library> for the tests: dlopen_probe as the macos-15 images answered the probe of 31
/// Dec 2026, by the signatures fake_codesign.py keeps. FAKE_IMAGE says what library validation does there:
///   open       the images of GitHub (System Integrity Protection disabled): the hardened runtime alone brings no
///              library validation, whatever the entitlements; a signature that asks for it (--options runtime,library)
///              gets it, and the exception does not lift it
///   enforcing  a Mac as Apple documents it: the hardened runtime brings it, the exception lifts it
///   accepting  the same, but a library of another team with a Developer ID is accepted, an ad hoc one refused
///   broken     the library does not load at all
const _fakeArch = r'''
import json, os, pathlib, plistlib, sys
HERE = pathlib.Path(__file__).resolve().parent
state = json.loads((HERE / 'state.json').read_text(encoding='utf-8'))
image = os.environ.get('FAKE_IMAGE', 'open')
program, library = (os.path.abspath(path) for path in sys.argv[2:4])
signed = state[program]
lifted = plistlib.loads(signed['entitlements'].strip().encode()).get('com.apple.security.cs.disable-library-validation')
asked = signed['options'] == 'runtime,library'
required = asked or (image != 'open' and not lifted)
adhoc = state.get(library, {}).get('identity') == 'adhoc'
print(f'library validation required by the kernel: {"yes" if required else "no"}')
if image == 'broken':
    print(f'refused: dlopen({library}, 0x0006): symbol not found')
    sys.exit(1)
if required and (adhoc or image != 'accepting'):
    print(f'refused: dlopen({library}, 0x0006): code signature not valid for use in process: mapping process and '
          'mapped file (non-platform) have different Team IDs')
    sys.exit(1)
print('loaded: ONNX Runtime 1.31.0')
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

/// The openssl of the machine, which mac_sign.py container uses as it is (OpenSSL 1.1 on the macOS runners, 3 on
/// Linux), or null when there is none
final String? _openssl = () {
  try {
    final result = Process.runSync('openssl', ['version']);
    return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
  } on ProcessException {
    return null;
  }
}();

/// A PKCS#12 container made again with an item of it twice, as the macOS keychain refuses it: the unencrypted
/// ContentInfos of FIRST (its key bag) once more, or those of a second container (another key bag) given as third
/// argument, its MAC computed again with the password of P12_PASSWORD (RFC 7292, appendix B, SHA-1)
const _addKeyBag = r'''
import hashlib, hmac, os, sys

def tlv(data, i):
    tag, length = data[i], data[i + 1]
    i += 2
    if length & 0x80:
        n = length & 0x7f
        length, i = int.from_bytes(data[i:i + n], 'big'), i + n
    return tag, i, i + length

def children(data, start, end):
    found = []
    while start < end:
        tag, value, stop = tlv(data, start)
        found.append((tag, data[start:stop], data[value:stop]))
        start = stop
    return found

def enc(tag, value):
    n = len(value)
    width = (n.bit_length() + 7) // 8
    return bytes([tag]) + (bytes([n]) if n < 0x80 else bytes([0x80 | width]) + n.to_bytes(width, 'big')) + value

def kdf(password, salt, iterations, purpose, size):
    v = 64
    def stretch(b):
        n = v * ((len(b) + v - 1) // v)
        return (b * (n // len(b) + 1))[:n] if b else b''
    i = bytearray(stretch(salt) + stretch(password.encode('utf-16-be') + b'\0\0'))
    out = b''
    while len(out) < size:
        a = hashlib.sha1(bytes([purpose]) * v + bytes(i)).digest()
        for _ in range(iterations - 1):
            a = hashlib.sha1(a).digest()
        out += a
        b = int.from_bytes((a * 4)[:v], 'big')
        for j in range(0, len(i), v):
            i[j:j + v] = ((int.from_bytes(i[j:j + v], 'big') + b + 1) % (1 << (v * 8))).to_bytes(v, 'big')
    return out[:size]

def parts(path):
    pfx = open(path, 'rb').read()
    version, info, mac = children(pfx, *tlv(pfx, 0)[1:])
    oid, wrapped = children(info[2], 0, len(info[2]))
    safe = children(wrapped[2], 0, len(wrapped[2]))[0][2]
    return version, oid, mac, children(safe, *tlv(safe, 0)[1:])

version, oid, mac, infos = parts(sys.argv[1])
extra = parts(sys.argv[3] if len(sys.argv) > 3 else sys.argv[1])[3]
data = bytes.fromhex('06092a864886f70d010701')
safe = enc(0x30, b''.join([raw for _, raw, _ in infos] + [raw for _, raw, value in extra if value.startswith(data)]))
digest, salt, rounds = children(mac[2], 0, len(mac[2]))
algorithm = children(digest[2], 0, len(digest[2]))[0][1]
key = kdf(os.environ['P12_PASSWORD'], salt[2], int.from_bytes(rounds[2], 'big'), 3, 20)
mac = enc(0x30, enc(0x30, algorithm + enc(0x04, hmac.new(key, safe, hashlib.sha1).digest())) + salt[1] + rounds[1])
open(sys.argv[2], 'wb').write(enc(0x30, version[1] + enc(0x30, oid[1] + enc(0xa0, enc(0x04, safe))) + mac))
''';

/// security for the test of the keychain step of sign-macos, as the macos-15 images answered the probe of 30 Dec
/// 2026 (the Intel and the arm64 image, macOS 15.8.3, Security 61439.140.12): `import -f pkcs12` of the Developer ID
/// container takes the identity, adds the chain of its certificate (Developer ID Certification Authority G2 and
/// Apple Root CA, which the System keychain holds) to the keychain with it and says nothing; an import without -f says
/// "1 identity imported." and adds the certificate alone (FAKE_IMAGE=no-chain: an image that never adds the chain);
/// a certificate imported into a keychain that holds it already is refused, as on the image. The keychains, the
/// search list and the calls are kept beside it
const _fakeKeychainSecurity = r'''
import json, os, pathlib, sys
HERE = pathlib.Path(__file__).resolve().parent
STATE, CALLS = HERE / 'keychains.json', HERE / 'security-calls.json'
SYSTEM = '/Library/Keychains/System.keychain'
args = sys.argv[1:]
state = json.loads(STATE.read_text()) if STATE.exists() else {'keychains': {}, 'search': [os.environ['FAKE_LOGIN']]}
calls = json.loads(CALLS.read_text()) if CALLS.exists() else []
calls.append(args)
CALLS.write_text(json.dumps(calls))
LEAF = {'name': os.environ['FAKE_IDENTITY_NAME'], 'sha1': os.environ['FAKE_LEAF_SHA1'], 'sha256': 'AB' * 32}
G2 = {'name': 'Developer ID Certification Authority', 'sha1': '5B45F61068B29FCC8FFFF1A7E99B78DA9E9C4635',
      'sha256': os.environ['FAKE_G2_SHA256'].upper()}
ROOT = {'name': 'Apple Root CA', 'sha1': '611E5B662C593A08FF58D14AE22452D198DF6C60', 'sha256': 'B0' * 32}

def save():
    STATE.write_text(json.dumps(state))

def fail(message, code=1):
    print(f'security: {message}', file=sys.stderr)
    sys.exit(code)

def keychain(path):
    if path not in state['keychains']:
        fail('The specified keychain could not be found.', 50)
    return state['keychains'][path]

command = args[0]
if command == 'create-keychain':
    if args[-1] in state['keychains'] or os.path.exists(args[-1]):
        fail('SecKeychainCreate: A keychain with the same name already exists.', 48)
    state['keychains'][args[-1]] = {'certificates': [], 'keys': 0}
    pathlib.Path(args[-1]).write_text('keychain')
elif command in ('set-keychain-settings', 'unlock-keychain'):
    keychain(args[-1])
elif command == 'import':
    held = keychain(args[args.index('-k') + 1])
    def add(certificate):
        if any(other['sha1'] == certificate['sha1'] for other in held['certificates']):
            fail('SecKeychainItemImport: The specified item already exists in the keychain.')
        held['certificates'].append(certificate)
    if args[1].endswith('.p12'):
        if '-P' not in args:
            fail('SecKeychainItemImport: MAC verification failed during PKCS12 import (wrong password?)')
        if held['keys']:
            fail('SecKeychainItemImport: The specified item already exists in the keychain.')
        add(LEAF)
        held['keys'] = 1
        if '-f' in args and args[args.index('-f') + 1] == 'pkcs12' and os.environ.get('FAKE_IMAGE') != 'no-chain':
            for certificate in (G2, ROOT):
                if certificate not in held['certificates']:
                    held['certificates'].append(certificate)
        else:
            print('1 identity imported.')
    else:
        add(G2)
        print('1 certificate imported.')
elif command == 'set-key-partition-list':
    keychain(args[-1])
    print('attributes:\n    "labl"<blob>=0x00')
elif command == 'find-certificate':
    found = [G2, ROOT] if args[-1] == SYSTEM else keychain(args[-1])['certificates']
    if '-c' in args:
        found = [certificate for certificate in found if args[args.index('-c') + 1] in certificate['name']]
    if not found:
        fail('SecKeychainSearchCopyNext: The specified item could not be found in the keychain.', 44)
    for certificate in found:
        print(f'SHA-256 hash: {certificate["sha256"]}\nSHA-1 hash: {certificate["sha1"]}\nkeychain: "{args[-1]}"\n'
              f'attributes:\n    "alis"<blob>="{certificate["name"]}"')
elif command == 'find-identity':
    held = keychain(args[-1])
    if held['keys'] and LEAF in held['certificates']:
        print(f'  1) {LEAF["sha1"]} "{LEAF["name"]}"\n     1 valid identities found')
    else:
        print('     0 valid identities found')
elif command == 'list-keychains':
    if '-s' in args:
        state['search'] = args[args.index('-s') + 1:]
    else:
        for path in state['search']:
            print(f'    "{path}"')
elif command not in ('delete-keychain', 'default-keychain'):
    fail(f'no fake for {command}', 2)
save()
''';

/// curl and shasum for the same test: the intermediate "from apple.com" is a file of the fixture
const _fakeCurl = r'''
import json, pathlib, shutil, sys
HERE = pathlib.Path(__file__).resolve().parent
calls = json.loads((HERE / 'curl-calls.json').read_text()) if (HERE / 'curl-calls.json').exists() else []
calls.append(sys.argv[1:])
(HERE / 'curl-calls.json').write_text(json.dumps(calls))
shutil.copyfile(HERE / 'DeveloperIDG2CA.cer', sys.argv[sys.argv.index('-o') + 1])
''';

const _fakeShasum = r'''
import hashlib, sys
print(f'{hashlib.sha256(open(sys.argv[-1], "rb").read()).hexdigest()}  {sys.argv[-1]}')
''';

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
      'fake_clang.py': _fakeClang,
      'fake_csrutil.py': _fakeCsrutil,
      'fake_arch.py': _fakeArch,
      'libonnxruntime.dylib': 'the library as downloaded',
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
        'clang': [...python!, p.join(root.path, 'fake_clang.py')],
        'csrutil': [...python!, p.join(root.path, 'fake_csrutil.py')],
        'arch': [...python!, p.join(root.path, 'fake_arch.py')],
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

  group('mac_sign.py probe', () {
    ScriptRun probe(({Directory root, String app, String tools}) f, {String image = 'open', String sip = 'disabled'}) {
      final signed = sign(f);
      expect(signed.exitCode, 0, reason: '$signed');
      return runCiScript(
        'packaging/macos/mac_sign.py',
        [
          'probe',
          '--tools',
          f.tools,
          '--app',
          f.app,
          '--source',
          p.join(f.root.path, 'Release.entitlements'),
          '--library',
          p.join(f.root.path, 'libonnxruntime.dylib'),
          '--identity',
          _hash,
          '--work',
          p.join(f.root.path, 'work'),
        ],
        environment: {'FAKE_IMAGE': image, 'FAKE_SIP': sip},
      );
    }

    test('a runner without library validation: the ad hoc copy loads too, said, and the job goes on', () {
      final f = fixture();
      final run = probe(f);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('System Integrity Protection status: disabled.'));
      expect(run.output, contains('says nothing about the exception'));
      expect(run.output, contains('the exception stays'));
      expect(run.output, isNot(contains('not needed')));
      // The control: with library validation asked for in the signature, the same library is refused by its team
      expect(run.output, contains('library validation asked for in the signature: refused'));
      expect(run.output, isNot(contains('::warning::')));
    });

    test('says what each signature holds and opens the library and an ad hoc copy of it', () {
      final f = fixture();
      final run = probe(f);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('flags 0x10000(runtime), team $_team, entitlements'));
      expect(run.output, contains('flags 0x12000(library-validation,runtime), team $_team, entitlements'));
      expect('com.apple.security.cs.disable-library-validation=True'.allMatches(run.output), hasLength(1));
      expect('library validation required by the kernel: yes'.allMatches(run.output), hasLength(2));
      expect('library validation required by the kernel: no'.allMatches(run.output), hasLength(3));
      // The library itself keeps its own signature: only its copy is signed again
      final adhoc = calls(f.root).where((call) => call.contains('-') && call.contains('--sign')).toList();
      expect(adhoc, hasLength(1));
      expect(p.basename(adhoc.single.last), 'libonnxruntime-adhoc.dylib');
      expect(File(p.join(f.root.path, 'libonnxruntime.dylib')).readAsStringSync(), 'the library as downloaded');
    });

    test('a Mac that enforces library validation: the exception is shown needed', () {
      final run = probe(fixture(), image: 'enforcing', sip: 'enabled');
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('refused by library validation without the exception: the exception is needed'));
    });

    test('library validation that refuses the ad hoc copy and accepts the library: a warning, not a failure', () {
      final run = probe(fixture(), image: 'accepting', sip: 'enabled');
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('::warning::'));
      expect(run.output, contains('may not be needed'));
    });

    test('a library that does not load under the signature of the app fails the job', () {
      final run = probe(fixture(), image: 'broken');
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('not loaded with the entitlements of the app'));
    });
  }, skip: Platform.isWindows ? 'the fixture app holds symbolic links' : skipCiScripts);

  group('mac_sign.py container', () {
    const password = 'the password of the test container';
    const subject = 'Developer ID Application: Frédéric Test (ABCDE12345)';
    final environment = {'P12_PASSWORD': password};
    late Directory root;
    late String sha1;
    var serial = 0;

    ProcessResult openssl(List<String> arguments) {
      final result = Process.runSync('openssl', arguments, workingDirectory: root.path, environment: environment);
      expect(result.exitCode, 0, reason: 'openssl ${arguments.join(' ')}\n${result.stdout}${result.stderr}');
      return result;
    }

    /// A container of [key] and [cert] with [options], in algorithms OpenSSL 1.1 and 3 both write and read without
    /// -legacy, or in those [options] name with [ownAlgorithms]
    String make(
      String name, {
      String key = 'key.pem',
      String cert = 'cert.pem',
      List<String> options = const [],
      bool ownAlgorithms = false,
    }) {
      openssl([
        'pkcs12',
        '-export',
        '-inkey',
        key,
        '-in',
        cert,
        '-passout',
        'env:P12_PASSWORD',
        if (!ownAlgorithms) ...['-keypbe', 'PBE-SHA1-3DES', '-certpbe', 'PBE-SHA1-3DES', '-macalg', 'sha1'],
        ...options,
        '-out',
        name,
      ]);
      return p.join(root.path, name);
    }

    /// [first] made again with a key bag twice: its own, or that of [from]
    String twice(String first, String name, {String? from}) {
      final result = Process.runSync(python!.first, [
        ...python!.skip(1),
        '-c',
        _addKeyBag,
        first,
        p.join(root.path, name),
        ?from,
      ], environment: environment);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      return p.join(root.path, name);
    }

    /// The key and certificate bags of a container, and the SHA-1 of its first certificate
    ({int keys, int certificates, String sha1}) inside(String container) {
      final info = openssl(['pkcs12', '-in', container, '-passin', 'env:P12_PASSWORD', '-info', '-noout']);
      final lines = const LineSplitter().convert('${info.stdout}${info.stderr}').map((line) => line.trim());
      final certificates = p.join(root.path, 'inside-${serial++}.pem');
      openssl(['pkcs12', '-in', container, '-passin', 'env:P12_PASSWORD', '-nokeys', '-out', certificates]);
      final shown = openssl(['x509', '-in', certificates, '-noout', '-fingerprint', '-sha1']);
      return (
        keys: lines.where((line) => line.startsWith('Shrouded Keybag') || line == 'Key bag').length,
        certificates: lines.where((line) => line == 'Certificate bag').length,
        sha1: RegExp(r'Fingerprint=([0-9A-F:]+)').firstMatch('${shown.stdout}')!.group(1)!.replaceAll(':', ''),
      );
    }

    ScriptRun container(String p12, {String secret = password}) {
      final run = runCiScript(
        'packaging/macos/mac_sign.py',
        ['container', '--p12', p12, '--password-env', 'P12_PASSWORD'],
        environment: {'P12_PASSWORD': secret},
      );
      // Nothing of the key or its password is ever said, and no file is written beside the container
      expect(run.output, isNot(contains('PRIVATE KEY')));
      expect(run.output, isNot(contains(secret)));
      expect(root.listSync().map((entry) => p.basename(entry.path)), isNot(contains(startsWith('container-'))));
      return run;
    }

    setUpAll(() {
      root = Directory(Directory.systemTemp.createTempSync('immuch360_container_').resolveSymbolicLinksSync());
      for (final (key, cert, name) in [
        ('key.pem', 'cert.pem', '/CN=$subject/OU=ABCDE12345'),
        ('other.pem', 'other-cert.pem', '/CN=Another Test'),
      ]) {
        openssl([
          'req',
          '-x509',
          '-newkey',
          'rsa:2048',
          '-nodes',
          '-keyout',
          key,
          '-out',
          cert,
          '-days',
          '2',
          '-utf8',
          '-subj',
          name,
        ]);
      }
      final shown = openssl(['x509', '-in', 'cert.pem', '-noout', '-fingerprint', '-sha1']);
      sha1 = RegExp(r'Fingerprint=([0-9A-F:]+)').firstMatch('${shown.stdout}')!.group(1)!.replaceAll(':', '');
    });

    tearDownAll(() {
      if (root.existsSync()) {
        root.deleteSync(recursive: true);
      }
    });

    test('what the container holds, said without a secret: the key and its certificate', () {
      final run = container(make('plain.p12'));
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('1 key bag (1 key), 1 certificate bag'));
      expect(run.output, contains('CN=$subject'));
      expect(run.output, contains('SHA-1 $sha1'));
      expect(run.output, contains('of the key'));
      expect(run.output, contains('the identity of the container: the key and its certificate (SHA-1 $sha1)'));
      expect(run.output, contains('pbeWithSHA1And3-KeyTripleDES-CBC'));
      // Said only: the keychain imports the container itself
      expect(run.output, isNot(contains('container for the keychain')));
    });

    test('a container in the algorithms of the secret, RC2 for its certificate, as -legacy writes it', () {
      final run = container(
        make('legacy.p12', ownAlgorithms: true, options: [if (_openssl?.startsWith('OpenSSL 3') ?? false) '-legacy']),
      );
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('pbeWithSHA1And40BitRC2-CBC'));
      expect(run.output, contains('the identity of the container: the key and its certificate (SHA-1 $sha1)'));
    });

    test('its key twice, its certificate twice, another certificate beside it: said', () {
      final doubled = twice(make('one-key.p12'), 'key-twice.p12');
      expect(inside(doubled).keys, 2, reason: 'the fixture holds the key twice');
      final key = container(doubled);
      expect(key.exitCode, 0, reason: '$key');
      expect(key.output, contains('2 key bags (1 key), 1 certificate bag'));
      expect(key.output, contains('the key is in the container 2 times'));

      final certificate = container(make('cert-twice.p12', options: ['-certfile', 'cert.pem']));
      expect(certificate.exitCode, 0, reason: '$certificate');
      expect(certificate.output, contains('1 key bag (1 key), 2 certificate bags'));
      expect(certificate.output, contains('its certificate is in the container 2 times'));

      final other = container(make('other-cert.p12', options: ['-certfile', 'other-cert.pem']));
      expect(other.exitCode, 0, reason: '$other');
      expect(other.output, contains('CN=Another Test'));
      expect(other.output, contains('not of the key'));
      expect(other.output, contains('the identity of the container: the key and its certificate (SHA-1 $sha1)'));
    });

    test('two different keys, no key, no certificate of the key, a wrong password: refused before the keychain', () {
      final two = container(
        twice(
          make('first.p12'),
          'two-keys.p12',
          from: make('second.p12', key: 'other.pem', cert: 'other-cert.pem'),
        ),
      );
      expect(two.exitCode, 1, reason: '$two');
      expect(two.output, contains('2 different keys in the container'));

      final noKey = container(make('no-key.p12', options: ['-nokeys']));
      expect(noKey.exitCode, 1, reason: '$noKey');
      expect(noKey.output, contains('no private key in the container'));

      final noCertificate = container(make('no-cert.p12', options: ['-nocerts']));
      expect(noCertificate.exitCode, 1, reason: '$noCertificate');
      expect(noCertificate.output, contains('no certificate of the key in the container'));

      final wrong = container(make('wrong.p12'), secret: 'not the password of the container');
      expect(wrong.exitCode, 1, reason: '$wrong');
      expect(wrong.output, contains('the container cannot be read'));

      final none = runCiScript(
        'packaging/macos/mac_sign.py',
        ['container', '--p12', make('none.p12'), '--password-env', 'P12_PASSWORD'],
        environment: {'P12_PASSWORD': ''},
      );
      expect(none.exitCode, 2, reason: '$none');
    });
  }, skip: Platform.isWindows ? 'POSIX file modes' : (_openssl == null ? 'no openssl' : skipCiScripts));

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

    test('the keychain imports the decoded container once, after mac_sign.py has said what it holds', () {
      final step = steps(job(release, 'sign-macos')).singleWhere((step) => step.contains('id: keychain\n'));
      final lines = step.split('\n');
      int at(String text) => lines.indexWhere((line) => line.contains(text));
      expect(step, contains(r'mac_sign.py container --p12 "$RUNNER_TEMP/devid/devid.p12"'));
      expect(step, isNot(contains('identity.p12')));
      expect(
        RegExp(r'security import "\$RUNNER_TEMP/devid/devid.p12" -k "\$KEYCHAIN" -f pkcs12').allMatches(step),
        hasLength(1),
      );
      expect(at('mac_sign.py container'), lessThan(at('security create-keychain')));
      // The decoded secret goes as soon as it is imported
      expect(
        at(r'rm -f "$RUNNER_TEMP/devid/devid.p12"'),
        greaterThan(at(r'security import "$RUNNER_TEMP/devid/devid.p12"')),
      );
      expect(at(r'rm -f "$RUNNER_TEMP/devid/devid.p12"'), lessThan(at('security set-key-partition-list')));
    });

    group('the keychain step on the macOS image', () {
      late Directory root;
      late String p12;
      late String leaf;
      late String g2Sha256;
      const password = 'the password of the test container';

      setUp(() {
        root = Directory(Directory.systemTemp.createTempSync('immuch360_keychain_').resolveSymbolicLinksSync());
        folders.add(root);
        final bin = Directory(p.join(root.path, 'bin'))..createSync();
        for (final (name, source) in [
          ('security', _fakeKeychainSecurity),
          ('curl', _fakeCurl),
          ('shasum', _fakeShasum),
        ]) {
          File(p.join(root.path, 'fake_$name.py')).writeAsStringSync(source);
          final wrapper = File(p.join(bin.path, name))
            ..writeAsStringSync('#!/bin/sh\nexec ${python!.join(' ')} "${root.path}/fake_$name.py" "\$@"\n');
          Process.runSync('chmod', ['+x', wrapper.path]);
        }
        File(p.join(root.path, 'DeveloperIDG2CA.cer')).writeAsStringSync('the intermediate of the fixture');
        ProcessResult openssl(List<String> arguments) {
          final result = Process.runSync(
            'openssl',
            arguments,
            workingDirectory: root.path,
            environment: {'P12_PASSWORD': password},
          );
          expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
          return result;
        }

        openssl([
          'req',
          '-x509',
          '-newkey',
          'rsa:2048',
          '-nodes',
          '-keyout',
          'key.pem',
          '-out',
          'cert.pem',
          '-days',
          '2',
          '-utf8',
          '-subj',
          '/CN=$_identity/OU=$_team',
        ]);
        openssl([
          'pkcs12',
          '-export',
          '-inkey',
          'key.pem',
          '-in',
          'cert.pem',
          '-passout',
          'env:P12_PASSWORD',
          '-keypbe',
          'PBE-SHA1-3DES',
          '-certpbe',
          'PBE-SHA1-3DES',
          '-macalg',
          'sha1',
          '-out',
          'devid.p12',
        ]);
        p12 = p.join(root.path, 'devid.p12');
        final shown = openssl(['x509', '-in', 'cert.pem', '-noout', '-fingerprint', '-sha1']);
        leaf = RegExp(r'Fingerprint=([0-9A-F:]+)').firstMatch('${shown.stdout}')!.group(1)!.replaceAll(':', '');
        final sum = Process.runSync(python!.first, [
          ...python!.skip(1),
          p.join(root.path, 'fake_shasum.py'),
          p.join(root.path, 'DeveloperIDG2CA.cer'),
        ]);
        g2Sha256 = '${sum.stdout}'.split(' ').first;
      });

      /// The run block of the keychain step, run as GitHub runs it (bash -e) with the fake security, curl and shasum
      ({ProcessResult result, String output, Map<String, dynamic> keychains, int curls}) runStep({String image = ''}) {
        final step = steps(job(release, 'sign-macos')).singleWhere((step) => step.contains('id: keychain\n'));
        final lines = step.split('\n');
        final script = <String>[];
        for (final line in lines.skip(lines.indexOf('        run: |') + 1)) {
          if (line.isNotEmpty && !line.startsWith('          ')) {
            break;
          }
          script.add(line.length > 10 ? line.substring(10) : '');
        }
        final file = File(p.join(root.path, 'keychain-step.sh'))..writeAsStringSync('${script.join('\n')}\n');
        final temp = Directory(p.join(root.path, 'runner-temp'))..createSync();
        final output = File(p.join(root.path, 'github-output'))..writeAsStringSync('');
        final result = Process.runSync(
          'bash',
          ['--noprofile', '--norc', '-e', file.path],
          workingDirectory: repositoryRoot,
          environment: {
            'PATH': '${p.join(root.path, 'bin')}:${Platform.environment['PATH']}',
            'RUNNER_TEMP': temp.path,
            'KEYCHAIN': p.join(temp.path, 'immuch360-signing.keychain-db'),
            'GITHUB_OUTPUT': output.path,
            'IDENTITY_NAME': _identity,
            'APPLE_DEVID_P12_BASE64': base64Encode(File(p12).readAsBytesSync()),
            'APPLE_DEVID_P12_PASSWORD': password,
            'G2_SHA256': g2Sha256,
            'FAKE_LOGIN': p.join(root.path, 'login.keychain-db'),
            'FAKE_IDENTITY_NAME': _identity,
            'FAKE_LEAF_SHA1': leaf,
            'FAKE_G2_SHA256': g2Sha256,
            'FAKE_IMAGE': image,
          },
        );
        final said = '${result.stdout}${result.stderr}';
        expect(said, isNot(contains(password)));
        expect(said, isNot(contains('PRIVATE KEY')));
        // Nothing decoded is left in the runner's temporary folder once the identity is in
        expect(
          temp.listSync(recursive: true).map((entry) => p.basename(entry.path)),
          isNot(contains(endsWith('.p12'))),
        );
        expect(output.readAsStringSync(), result.exitCode == 0 ? contains('identity=$leaf\n') : anything);
        final state = File(p.join(root.path, 'keychains.json'));
        final curls = File(p.join(root.path, 'curl-calls.json'));
        return (
          result: result,
          output: said,
          keychains: state.existsSync() ? jsonDecode(state.readAsStringSync()) as Map<String, dynamic> : {},
          curls: curls.existsSync() ? (jsonDecode(curls.readAsStringSync()) as List).length : 0,
        );
      }

      int intermediates(Map<String, dynamic> keychains) {
        final held = (keychains['keychains'] as Map).values.single as Map;
        return (held['certificates'] as List)
            .where((certificate) => (certificate as Map)['name'] == 'Developer ID Certification Authority')
            .length;
      }

      test('macOS 15 adds Apple\'s intermediate with the identity: it is not imported a second time', () {
        final run = runStep();
        expect(run.result.exitCode, 0, reason: run.output);
        expect(run.output, isNot(contains('already exists')));
        expect(run.output, contains('the identity of the container: the key and its certificate (SHA-1 $leaf)'));
        expect(run.output, contains('Developer ID Certification Authority (G2) in the keychain with the identity'));
        expect(run.output, contains('$_identity, SHA-1 $leaf'));
        expect(intermediates(run.keychains), 1);
        expect(run.curls, 0);
        // The keychain of the job is searched first, before the login keychain
        final keychain = p.join(root.path, 'runner-temp', 'immuch360-signing.keychain-db');
        expect((run.keychains['search'] as List).first, keychain);
      });

      test('an image that adds the identity alone: Apple\'s intermediate from its page, checked by its SHA-256', () {
        final run = runStep(image: 'no-chain');
        expect(run.result.exitCode, 0, reason: run.output);
        expect(run.output, contains('1 identity imported.'));
        expect(run.output, contains('Developer ID Certification Authority (G2) from apple.com, SHA-256 $g2Sha256'));
        expect(intermediates(run.keychains), 1);
        expect(run.curls, 1);
      });
    }, skip: Platform.isWindows ? 'bash and the fake tools' : (_openssl == null ? 'no openssl' : null));

    test('the summary of the self check of the signed app is printed only when that self check ran', () {
      final all = steps(job(release, 'sign-macos'));
      final selfCheck = all.singleWhere((step) => step.contains('first_start.sh'));
      final id = RegExp(r'\n        id: ([\w-]+)\n').firstMatch(selfCheck)?.group(1);
      expect(id, isNotNull, reason: 'the self check step needs an id: $selfCheck');
      final summary = all.singleWhere((step) => step.contains('self_check_summary.py first-start'));
      expect(summary, contains('always()'));
      expect(summary, contains("steps.$id.outcome != 'skipped'"));
    });

    test('the ONNX Runtime step says the state of the image and never holds the job for it', () {
      final step = steps(job(release, 'sign-macos')).singleWhere((step) => step.contains('mac_sign.py probe'));
      // The hosted images run with System Integrity Protection disabled: a library that loads without the exception
      // there is said, with the ad hoc copy that shows it, in the summary of the run
      expect(step, contains('System Integrity Protection'));
      expect(step, contains('an ad hoc copy'));
      expect(step, contains('GITHUB_STEP_SUMMARY'));
      expect(step, isNot(contains('library validation must refuse it')));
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
