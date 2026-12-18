// RTX Video Super Resolution in the NVIDIA app, read from reg.exe's listings of the display adapters' class key
// (nvidia_app_setting.dart): the subkey of the card in use found by its device id, its value read as on, off or
// unknown, and the reading kept a few seconds; read again once the driver answered, a reading that failed never kept
// nor taken for off, and each reading said at the info level with what reg.exe gave (store/m2/release-57/
// video-viewer.md item 7: "Not now" on a fresh profile with the setting on, and no line said what was read).

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/nvidia_app_setting.dart';
import 'package:logging/logging.dart';

/// reg.exe's listing of the class key on a laptop with an Intel chip (0000) and an RTX 4060 Laptop GPU (0001)
const _classListing = '''

HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}
    (Default)    REG_SZ    Display adapters
    Class    REG_SZ    Display

HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0000
HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0001
HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\Configuration
HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\Properties
''';

/// reg.exe's listing of the NVIDIA card's subkey, with Super Resolution as the owner's laptop had it on 28 November
String _nvidiaListing({String? superResolution = '0x80000001'}) =>
    '''

HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0001
    DriverDesc    REG_SZ    NVIDIA GeForce RTX 4060 Laptop GPU
    MatchingDeviceId    REG_SZ    pci\\ven_10de&dev_28e0&subsys_3d391462
    DriverVersion    REG_SZ    32.0.15.6094
${superResolution == null ? '' : '    _User_Global_XEN_SuperResolution    REG_DWORD    $superResolution\n'}    _User_Global_VAL_SuperResolution    REG_DWORD    0x4

HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0001\\Settings
''';

const _intelListing = '''
HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0000
    DriverDesc    REG_SZ    Intel(R) UHD Graphics
    MatchingDeviceId    REG_SZ    pci\\ven_8086&dev_a788
''';

void main() {
  tearDown(() {
    NvidiaAppSetting.forget();
    NvidiaAppSetting.reader = (device) async => VendorAppSetting.unknown;
    NvidiaAppSetting.clock = DateTime.now;
  });

  test("the card's ids from the key the probe's answer is kept with", () {
    expect(cardIdsOf('10de:28e0:32.0.15.6094:NVIDIA GeForce RTX 4060 Laptop GPU'), (vendor: 0x10de, device: 0x28e0));
    expect(cardIdsOf('8086:a788:31.0.101.5333:Intel(R) UHD Graphics'), (vendor: 0x8086, device: 0xa788));
    expect(cardIdsOf('unknown'), isNull);
    expect(cardIdsOf('card'), isNull);
    expect(cardIdsOf(null), isNull);
  });

  test("the adapters' subkeys of the class key, not its other subkeys", () {
    expect(adapterSubkeys(_classListing), [
      r'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0000',
      r'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0001',
    ]);
    expect(adapterSubkeys(''), isEmpty);
  });

  test('the values of a subkey as reg.exe writes them', () {
    final values = registryValues(_nvidiaListing());
    expect(values['DriverDesc'], 'NVIDIA GeForce RTX 4060 Laptop GPU');
    expect(values['MatchingDeviceId'], r'pci\ven_10de&dev_28e0&subsys_3d391462');
    expect(values[superResolutionValue], '0x80000001');
    expect(registryValues(_nvidiaListing().replaceAll('\n', '\r\n'))[superResolutionValue], '0x80000001');
  });

  test('Super Resolution of the card in use: on as on the owner\'s laptop, off, unknown, another card', () {
    expect(superResolutionOf(registryValues(_nvidiaListing()), 0x28e0), VendorAppSetting.on);
    expect(
      superResolutionOf(registryValues(_nvidiaListing(superResolution: '0x80000000')), 0x28e0),
      VendorAppSetting.off,
    );
    expect(superResolutionOf(registryValues(_nvidiaListing(superResolution: '0x0')), 0x28e0), VendorAppSetting.off);
    expect(
      superResolutionOf(registryValues(_nvidiaListing(superResolution: null)), 0x28e0),
      VendorAppSetting.unknown,
      reason: 'never set in the NVIDIA app',
    );
    expect(superResolutionOf(registryValues(_nvidiaListing()), 0x2860), isNull, reason: 'another NVIDIA card');
    expect(superResolutionOf(registryValues(_intelListing), 0xa788), isNull, reason: 'not an NVIDIA card');
  });

  test('a reading is kept a few seconds, and a reader that fails reads unread, kept for nothing', () async {
    var reads = 0;
    NvidiaAppSetting.reader = (device) async {
      reads++;
      return VendorAppSetting.on;
    };
    expect(await NvidiaAppSetting.superResolution(0x28e0), VendorAppSetting.on);
    expect(await NvidiaAppSetting.superResolution(0x28e0), VendorAppSetting.on);
    expect(reads, 1);
    expect(await NvidiaAppSetting.superResolution(0x2860), VendorAppSetting.on, reason: 'another card is read');
    expect(reads, 2);
    NvidiaAppSetting.forget();
    var failures = 0;
    NvidiaAppSetting.reader = (device) async {
      failures++;
      throw StateError('no reg.exe');
    };
    expect(await NvidiaAppSetting.superResolution(0x28e0), VendorAppSetting.unread);
    expect(await NvidiaAppSetting.superResolution(0x28e0), VendorAppSetting.unread);
    expect(failures, 2, reason: 'a reading that failed is read again at once, never kept');
  });

  test('a reading made before the driver answered is made again once it answered', () async {
    final answer = Object();
    var reads = 0;
    var setting = VendorAppSetting.unknown;
    NvidiaAppSetting.reader = (device) async {
      reads++;
      return setting;
    };
    expect(await NvidiaAppSetting.superResolution(0x28e0), VendorAppSetting.unknown);
    setting = VendorAppSetting.on;
    expect(await NvidiaAppSetting.superResolution(0x28e0), VendorAppSetting.unknown, reason: 'kept, same answer');
    expect(await NvidiaAppSetting.superResolution(0x28e0, after: answer), VendorAppSetting.on);
    expect(await NvidiaAppSetting.superResolution(0x28e0, after: answer), VendorAppSetting.on);
    expect(reads, 2);
  });

  test('each reading is said at the info level, with what reg.exe gave and its time', () async {
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.loggerName == 'NvidiaAppSetting')
        .listen((record) => lines.add('${record.level.name} ${record.message}'));
    addTearDown(subscription.cancel);
    final values = registryValues(_nvidiaListing());
    expect(
      superResolutionDetails(
        r'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0001',
        values,
      ),
      'adapter 0001: XEN 0x80000001, VAL 0x4',
    );
    expect(
      superResolutionDetails('HKEY_LOCAL_MACHINE\\X\\0001', registryValues(_nvidiaListing(superResolution: null))),
      'adapter 0001: XEN missing, VAL 0x4',
    );

    NvidiaAppSetting.reader = (device) async => VendorAppSetting.on;
    await NvidiaAppSetting.superResolution(0x28e0);
    await NvidiaAppSetting.superResolution(0x28e0);
    NvidiaAppSetting.reader = (device) async => throw StateError('reg.exe took longer than 5 s');
    await NvidiaAppSetting.superResolution(0x28e0, after: Object());
    expect(lines, [
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: on for the card 10de:28e0, before the driver answered, '
          r'read in \d+ ms$',
        ),
      ),
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: unread for the card 10de:28e0, the driver answered '
          r'\(Bad state: reg.exe took longer than 5 s\), read in \d+ ms$',
        ),
      ),
    ]);
  });
}
