// RTX Video Super Resolution in the NVIDIA app, read from the display adapters' class key of the registry
// (nvidia_app_setting.dart): the subkey of the card in use found by its device id, its value read as on, off or
// unknown, and the reading kept a few seconds; read again once the driver answered, a reading that failed never kept
// nor taken for off, and each reading said at the info level with what was read (store/m2/release-57/
// video-viewer.md item 7: "Not now" on a fresh profile with the setting on, and no line said what was read).
//
// The owner's laptop on 20 December 2026 (store/m2/release-61/desk-try-61.md, point B): the Intel chip's subkey 0000
// took 10.3 s to list with reg.exe, past the 5 s limit of each query, so the NVIDIA card's 0002 was never reached and
// every reading was "unread" although the setting was on (XEN 0x80000001, VAL 0x4). The registry is now read one value
// at a time, every adapter at once, within one short limit.
//
// The owner's try of 23 December 2026 (lots/DESK-VSR-READ, try-part1.md and try-part2.md): the reading took 0 ms, but
// with Super Resolution switched off in the NVIDIA app XEN stayed 0x80000001 and only VAL changed (0x4 on, 0x0 off,
// 0x5 once back on), so the app, reading XEN's lowest bit, still said on. VAL is the switch: 0 off, nonzero on.

import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/nvidia_app_setting.dart';
import 'package:logging/logging.dart';

/// The values of the NVIDIA card's subkey, with Super Resolution on as the owner's laptop had it, [xen] and [val] its
/// two values
Map<String, String> _nvidiaValues({String? xen = '0x80000001', String? val = '0x4'}) => {
  'DriverDesc': 'NVIDIA GeForce RTX 4060 Laptop GPU',
  'MatchingDeviceId': r'pci\ven_10de&dev_28e0&subsys_3d391462',
  'DriverVersion': '32.0.15.6094',
  superResolutionValue: ?xen,
  superResolutionLevelValue: ?val,
};

/// The three readings of the NVIDIA card's subkey 0002 on the owner's laptop, by name: XEN never moved, VAL followed
/// the switch of the NVIDIA app and carries its quality level
const _realReadings = [
  (
    name: 'on with level 4 (20 December, 23 December 12h53)',
    xen: '0x80000001',
    val: '0x4',
    setting: VendorAppSetting.on,
  ),
  (name: 'off (23 December 13h15)', xen: '0x80000001', val: '0x0', setting: VendorAppSetting.off),
  (name: 'on with level 5 (23 December 13h25)', xen: '0x80000001', val: '0x5', setting: VendorAppSetting.on),
];

const _intelValues = {'DriverDesc': 'Intel(R) UHD Graphics', 'MatchingDeviceId': r'pci\ven_8086&dev_a788'};

/// The device id of the owner's RTX 4060 Laptop GPU on 20 December (desk-try-61.md)
const _laptopCard = 0x28a0;

/// The adapters of the owner's laptop on 20 December, in the order of the class key: the Intel chip (0000), a virtual
/// monitor (0001, its device id made up here) and the NVIDIA card (0002), with [xen] and [val] as its two values
Map<String, Map<String, String>> _laptop({String? xen = '0x80000001', String? val = '0x4'}) => {
  '0000': {'DriverDesc': 'Intel(R) UHD Graphics', 'MatchingDeviceId': r'pci\ven_8086&dev_a7a8'},
  '0001': {'DriverDesc': 'Meta Virtual Monitor', 'MatchingDeviceId': r'root\metavirtualmonitor'},
  '0002': {
    'DriverDesc': 'NVIDIA GeForce RTX 4060 Laptop GPU',
    'MatchingDeviceId': r'pci\ven_10de&dev_28a0&subsys_299d1043',
    'DriverVersion': '32.0.16.1656',
    superResolutionValue: ?xen,
    superResolutionLevelValue: ?val,
  },
};

/// A registry of [adapters] (subkey to its values) under the class key, beside the class key's own other subkeys;
/// the values of a subkey of [slow] come after its time, those of [failing] throw, as do the values of
/// [failingValues] ("subkey name"), and [listing] fails the class key
class _FakeRegistry implements AdapterRegistry {
  _FakeRegistry(
    this.adapters, {
    this.slow = const {},
    this.failing = const {},
    this.failingValues = const {},
    this.listing,
  });

  final Map<String, Map<String, String>> adapters;
  final Map<String, Duration> slow;
  final Set<String> failing;
  final Set<String> failingValues;
  final Error? listing;

  /// Every value asked, "subkey name", in the order asked
  final asked = <String>[];

  @override
  Future<List<String>> subkeys() async {
    final error = listing;
    if (error != null) {
      throw error;
    }
    return [...adapters.keys, 'Configuration', 'Properties'];
  }

  @override
  Future<String?> value(String subkey, String name) async {
    asked.add('$subkey $name');
    final wait = slow[subkey];
    if (wait != null) {
      await Future<void>.delayed(wait);
    }
    if (failing.contains(subkey)) {
      throw StateError('the subkey $subkey refused');
    }
    if (failingValues.contains('$subkey $name')) {
      throw StateError('$name of $subkey refused');
    }
    return adapters[subkey]?[name];
  }
}

/// The reading of [registry] for [device] in fake time: what it gave (or threw) and how much fake time it took
({({VendorAppSetting setting, String details})? reading, Object? error, Duration took}) _read(
  AdapterRegistry registry,
  int device, {
  Duration wait = const Duration(minutes: 1),
}) {
  ({VendorAppSetting setting, String details})? reading;
  Object? error;
  Duration? took;
  fakeAsync((async) {
    unawaited(
      readSuperResolution(registry, device).then(
        (value) {
          reading = value;
          took = async.elapsed;
        },
        onError: (Object value) {
          error = value;
          took = async.elapsed;
        },
      ),
    );
    async.flushMicrotasks();
    while (took == null && async.elapsed < wait) {
      async.elapse(const Duration(milliseconds: 10));
    }
    async.elapse(wait);
  });
  return (reading: reading, error: error, took: took ?? wait);
}

/// A line of the test on the real registry, in the run's output
void _report(String line) => stdout.writeln('nvidia app setting: $line');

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

  test('Super Resolution of the card in use: VAL decides (0 off, any other level on), XEN changes nothing', () {
    for (final reading in _realReadings) {
      expect(
        superResolutionOf(_nvidiaValues(xen: reading.xen, val: reading.val), 0x28e0),
        reading.setting,
        reason: reading.name,
      );
    }
    for (final xen in ['0x80000000', '0x0', '0x1', null]) {
      expect(superResolutionOf(_nvidiaValues(xen: xen), 0x28e0), VendorAppSetting.on, reason: 'XEN $xen, VAL 0x4');
      expect(
        superResolutionOf(_nvidiaValues(xen: xen, val: '0x0'), 0x28e0),
        VendorAppSetting.off,
        reason: 'XEN $xen, VAL 0x0',
      );
    }
    expect(
      superResolutionOf(_nvidiaValues(val: null), 0x28e0),
      VendorAppSetting.unknown,
      reason: 'VAL missing: never set in the NVIDIA app',
    );
    expect(superResolutionOf(_nvidiaValues(val: 'four'), 0x28e0), VendorAppSetting.unknown, reason: 'VAL no number');
    expect(superResolutionOf(_nvidiaValues(xen: null, val: null), 0x28e0), VendorAppSetting.unknown);
    expect(superResolutionOf(_nvidiaValues(), 0x2860), isNull, reason: 'another NVIDIA card');
    expect(superResolutionOf(_intelValues, 0xa788), isNull, reason: 'not an NVIDIA card');
  });

  group("the registry of the owner's laptop (desk-try-61.md, point B)", () {
    test("the Intel chip's 0000 slow: the NVIDIA card's 0002 is still read, at once", () {
      final registry = _FakeRegistry(_laptop(), slow: {'0000': const Duration(milliseconds: 10267)});
      final result = _read(registry, _laptopCard);
      expect(result.error, isNull);
      expect(result.reading?.setting, VendorAppSetting.on);
      expect(result.reading?.details, 'adapter 0002: XEN 0x80000001, VAL 0x4');
      expect(result.took, Duration.zero, reason: 'nothing waits for the Intel chip');
      expect(registry.asked, [
        '0000 MatchingDeviceId',
        '0001 MatchingDeviceId',
        '0002 MatchingDeviceId',
        '0002 $superResolutionValue',
        '0002 $superResolutionLevelValue',
      ], reason: 'one value at a time, the two values of Super Resolution of the NVIDIA card only');
    });

    test("the Intel chip's 0000 slow and the setting off: off within the limit, the slow subkey said", () {
      // The reading of 23 December 13h15, the setting switched off in the NVIDIA app
      final registry = _FakeRegistry(_laptop(val: '0x0'), slow: {'0000': const Duration(seconds: 10)});
      final result = _read(registry, _laptopCard);
      expect(result.error, isNull);
      expect(result.reading?.setting, VendorAppSetting.off);
      expect(result.reading?.details, 'adapter 0002: XEN 0x80000001, VAL 0x0; 0000 not answered within 500 ms');
      expect(result.took, NvidiaAppSetting.readLimit);
    });

    test("the Intel chip's 0000 failing: the NVIDIA card's 0002 is still read, the failure said", () {
      final registry = _FakeRegistry(_laptop(), failing: {'0000'});
      final result = _read(registry, _laptopCard);
      expect(result.error, isNull);
      expect(result.reading?.setting, VendorAppSetting.on);
      expect(
        result.reading?.details,
        'adapter 0002: XEN 0x80000001, VAL 0x4; 0000 not read (Bad state: the subkey 0000 refused)',
      );
      expect(result.took, Duration.zero);
    });

    test('the three readings of the owner\'s laptop: VAL decides, XEN 0x80000001 in all three, both said', () {
      for (final reading in _realReadings) {
        final result = _read(_FakeRegistry(_laptop(xen: reading.xen, val: reading.val)), _laptopCard);
        expect(result.error, isNull, reason: reading.name);
        expect(result.reading?.setting, reading.setting, reason: reading.name);
        expect(result.reading?.details, 'adapter 0002: XEN ${reading.xen}, VAL ${reading.val}', reason: reading.name);
      }
    });

    test('VAL missing or no number: unknown, said as read; VAL that cannot be read: unread, with why', () {
      final missing = _read(_FakeRegistry(_laptop(val: null)), _laptopCard);
      expect(missing.reading?.setting, VendorAppSetting.unknown);
      expect(missing.reading?.details, 'adapter 0002: XEN 0x80000001, VAL missing');
      final noNumber = _read(_FakeRegistry(_laptop(val: 'four')), _laptopCard);
      expect(noNumber.reading?.setting, VendorAppSetting.unknown);
      expect(noNumber.reading?.details, 'adapter 0002: XEN 0x80000001, VAL four');
      final neither = _read(_FakeRegistry(_laptop(xen: null, val: null)), _laptopCard);
      expect(neither.reading?.setting, VendorAppSetting.unknown);
      expect(neither.reading?.details, 'adapter 0002: XEN missing, VAL missing');
      final xenOnly = _read(_FakeRegistry(_laptop(xen: null)), _laptopCard);
      expect(xenOnly.reading?.setting, VendorAppSetting.on, reason: 'XEN missing changes nothing beside VAL 0x4');

      final refused = _read(_FakeRegistry(_laptop(), failingValues: {'0002 $superResolutionLevelValue'}), _laptopCard);
      expect(refused.reading, isNull);
      expect('${refused.error}', contains('0002 not read (Bad state: $superResolutionLevelValue of 0002 refused)'));
    });

    test('no NVIDIA card at all: unknown at once, no value of Super Resolution asked of another card', () {
      final adapters = _laptop()..remove('0002');
      final registry = _FakeRegistry(adapters);
      final result = _read(registry, _laptopCard);
      expect(result.reading?.setting, VendorAppSetting.unknown);
      expect(result.reading?.details, 'no adapter of this card among 2');
      expect(result.took, Duration.zero);
      expect(registry.asked, ['0000 MatchingDeviceId', '0001 MatchingDeviceId']);
    });

    test('nothing of the card read: the reading fails (unread), with why', () {
      final slow = _read(_FakeRegistry(_laptop(), slow: {'0002': const Duration(seconds: 10)}), _laptopCard);
      expect(slow.error, isA<StateError>());
      expect('${slow.error}', contains('0002 not answered within 500 ms'));
      expect(slow.took, NvidiaAppSetting.readLimit);

      final refused = _read(_FakeRegistry(_laptop(), failing: {'0002'}), _laptopCard);
      expect('${refused.error}', contains('0002 not read (Bad state: the subkey 0002 refused)'));

      final noKey = _read(_FakeRegistry(_laptop(), listing: StateError('no class key')), _laptopCard);
      expect('${noKey.error}', contains('no class key'));

      final empty = _read(_FakeRegistry({}), _laptopCard);
      expect('${empty.error}', contains('no display adapter'));
    });
  });

  test('a reading that takes milliseconds: one limit of 500 ms, read again once only, 3 s later', () {
    expect(NvidiaAppSetting.readLimit, const Duration(milliseconds: 500));
    expect(NvidiaAppSetting.retries, 1);
    expect(NvidiaAppSetting.retryAfter, const Duration(seconds: 3));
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
      throw StateError('no registry');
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

  test('each reading is said at the info level, with what was read and its time', () async {
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.loggerName == 'NvidiaAppSetting')
        .listen((record) => lines.add('${record.level.name} ${record.message}'));
    addTearDown(subscription.cancel);
    expect(
      superResolutionDetails(
        r'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0001',
        _nvidiaValues(),
      ),
      'adapter 0001: XEN 0x80000001, VAL 0x4',
    );
    expect(superResolutionDetails('0001', _nvidiaValues(xen: null)), 'adapter 0001: XEN missing, VAL 0x4');

    NvidiaAppSetting.reader = (device) => NvidiaAppSetting.readFrom(_FakeRegistry(_laptop()), device);
    await NvidiaAppSetting.superResolution(_laptopCard);
    await NvidiaAppSetting.superResolution(_laptopCard);
    NvidiaAppSetting.reader = (device) =>
        NvidiaAppSetting.readFrom(_FakeRegistry(_laptop(), failing: {'0002'}), device);
    await NvidiaAppSetting.superResolution(_laptopCard, after: Object());
    NvidiaAppSetting.reader = (device) => NvidiaAppSetting.readFrom(_FakeRegistry(_laptop()..remove('0002')), device);
    await NvidiaAppSetting.superResolution(0x2860, after: Object());
    // Switched off, then back on at another level, in the NVIDIA app (23 December, 13h15 and 13h25)
    for (final val in ['0x0', '0x5']) {
      NvidiaAppSetting.reader = (device) => NvidiaAppSetting.readFrom(_FakeRegistry(_laptop(val: val)), device);
      await NvidiaAppSetting.superResolution(_laptopCard, after: Object());
    }
    expect(lines, [
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: on for the card 10de:28a0, before the driver answered '
          r'\(adapter 0002: XEN 0x80000001, VAL 0x4\), read in \d+ ms$',
        ),
      ),
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: unread for the card 10de:28a0, the driver answered '
          r'\(Bad state: nothing of the card read: 0002 not read \(Bad state: the subkey 0002 refused\)\), '
          r'read in \d+ ms$',
        ),
      ),
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: unknown for the card 10de:2860, the driver answered '
          r'\(no adapter of this card among 2\), read in \d+ ms$',
        ),
      ),
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: off for the card 10de:28a0, the driver answered '
          r'\(adapter 0002: XEN 0x80000001, VAL 0x0\), read in \d+ ms$',
        ),
      ),
      matches(
        RegExp(
          r'^INFO RTX Video Super Resolution in the NVIDIA app: on for the card 10de:28a0, the driver answered '
          r'\(adapter 0002: XEN 0x80000001, VAL 0x5\), read in \d+ ms$',
        ),
      ),
    ]);
  });

  // The registry of the computer the tests run on, through Windows' own functions: whatever it holds, the reading ends
  // within a second (the CI's Windows runner has no NVIDIA card: it says so at once)
  test('the real registry of this Windows is read in under a second', () async {
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.loggerName == 'NvidiaAppSetting')
        .listen((record) => lines.add(record.message));
    addTearDown(subscription.cancel);
    NvidiaAppSetting.reader = NvidiaAppSetting.readRegistry;

    final watch = Stopwatch()..start();
    final subkeys = await const WindowsAdapterRegistry().subkeys();
    final listed = watch.elapsedMicroseconds;
    final setting = await NvidiaAppSetting.superResolution(_laptopCard);
    watch.stop();
    _report(
      'The class key lists ${subkeys.join(', ')} in $listed µs; the reading: $setting in '
      '${watch.elapsedMilliseconds} ms in all',
    );
    lines.forEach(_report);
    for (final subkey in subkeys.where((name) => RegExp(r'^\d{4}$').hasMatch(name))) {
      _report('$subkey: ${await const WindowsAdapterRegistry().value(subkey, 'MatchingDeviceId')}');
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    expect(lines, hasLength(1));
    expect(
      await const WindowsAdapterRegistry().value('0000', 'No value of that name in Immuch360'),
      isNull,
      reason: 'a missing value is null, not a failure',
    );
  }, skip: !Platform.isWindows);
}
