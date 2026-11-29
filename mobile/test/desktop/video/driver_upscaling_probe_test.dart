// The probe of the graphics driver's upscaling as the app runs it (driver_upscaling_probe.dart), around the probe of
// mpv itself, which only the Windows CI runs: the card's key written to the settings file before the driver is asked,
// so that a probe the app does not live through is not run again by default at each start; an overall limit, so that
// a probe that never ends does not hold the menu on "asking" for the whole session.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory folder;
  late int probes;

  File settingsFile() => File(p.join(folder.path, VideoPictureStore.fileName));

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('driver_upscaling_probe_test');
    VideoPictureStore.folder = () async => folder;
    VideoPictureStore.forget();
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.cardKey = () async => 'k';
    probes = 0;
  });

  tearDown(() async {
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.runner = null;
    DriverUpscalingProbe.limit = const Duration(seconds: 30);
    VideoPictureStore.forget();
    await folder.delete(recursive: true);
  });

  test('the card is on disk before the driver is asked; a probe the app did not live through is not run again by '
      'default, and is when the user turns it on', () async {
    Object? onDisk;
    final never = Completer<DriverProbeResult>();
    DriverUpscalingProbe.runner = (key) {
      probes++;
      onDisk = jsonDecode(settingsFile().readAsStringSync());
      return never.future;
    };
    unawaited(DriverUpscalingProbe.ensure(windows: true));
    for (var i = 0; i < 500 && probes == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(probes, 1);
    expect(onDisk, {'version': 2, 'probing': 'k'}, reason: 'written before the driver is asked');
    expect(DriverUpscalingProbe.running.value, isTrue);

    // The driver took the app's process down there: the next start
    VideoPictureStore.forget();
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.runner = (key) async {
      probes++;
      return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
    };
    final byDefault = await DriverUpscalingProbe.ensure(windows: true);
    expect(byDefault, const DriverProbeResult(key: 'k', reason: DriverProbeReason.interrupted));
    expect(probes, 1, reason: 'the default does not ask that driver again');

    // A new driver version is another card key: asked again
    DriverUpscalingProbe.cardKey = () async => 'k2';
    expect((await DriverUpscalingProbe.ensure(windows: true))?.offered, isTrue);
    expect(probes, 2);

    // The user's own turn on asks again
    DriverUpscalingProbe.cardKey = () async => 'k';
    VideoPictureStore.probe.value = const DriverProbeResult(key: 'k', reason: DriverProbeReason.interrupted);
    expect((await DriverUpscalingProbe.ensure(windows: true, retry: true))?.offered, isTrue);
    expect(probes, 3);
    expect(jsonDecode(settingsFile().readAsStringSync()), isNot(contains('probing')));
  });

  test('a probe that never ends stops being waited for after its limit, said as a check that did not finish', () async {
    DriverUpscalingProbe.limit = const Duration(milliseconds: 50);
    DriverUpscalingProbe.runner = (key) {
      probes++;
      return Completer<DriverProbeResult>().future;
    };
    final answer = await DriverUpscalingProbe.ensure(windows: true);
    expect(answer, const DriverProbeResult(key: 'k', reason: DriverProbeReason.interrupted));
    expect(DriverUpscalingProbe.running.value, isFalse, reason: 'the menu no longer says it is asking');
    expect(VideoPictureStore.probe.value, answer);
    expect(jsonDecode(settingsFile().readAsStringSync()), {
      'version': 2,
      'probe': {'key': 'k', 'upscaler': null, 'reason': 'interrupted'},
    });
    // Not asked again by default; the user's turn on asks again
    expect(await DriverUpscalingProbe.ensure(windows: true), answer);
    expect(probes, 1);
    await DriverUpscalingProbe.ensure(windows: true, retry: true);
    expect(probes, 2);
  });

  test('a probe that failed leaves no mark behind', () async {
    DriverUpscalingProbe.runner = (key) async => throw StateError('no player');
    expect(await DriverUpscalingProbe.ensure(windows: true), isNull);
    expect(jsonDecode(settingsFile().readAsStringSync()), {'version': 2});
    expect(DriverUpscalingProbe.running.value, isFalse);
  });
}
