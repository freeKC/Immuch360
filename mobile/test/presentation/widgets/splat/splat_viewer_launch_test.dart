// Save to Immich in the splat viewer for a splat file of this device (lot SPLAT-LOCAL): offered whatever the file's
// name, "server-" included (the prefix of the scenes the app keeps for the splat photos), greyed without a server as
// before. Where the scene of a splat photo is comes from its asset (splat_photo_launch_test.dart), never from a name.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/models/splat/splat_header.dart';
import 'package:immich_mobile/domain/services/splat_viewer_files.dart';
import 'package:immich_mobile/domain/services/splat_viewer_service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_session.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_photo_launch.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_viewer_launch.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/splat/splat_save.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';

import '../../../domain/splat_photo/splat_photo_fixtures.dart';
import '../../../domain/splat_photo/splat_save_fakes.dart';
import '../../../widget_tester_extensions.dart';

class _Viewings implements SplatViewerService {
  final savings = <SplatViewerSaving?>[];

  @override
  Future<SplatViewerOutcome> show({
    required SplatViewerSource source,
    required SplatHead head,
    required int fileBytes,
    required int cap,
    required SplatViewerLook look,
    void Function(SplatPrepareStep step, double done)? progress,
    SplatPrepareCancel? cancel,
    void Function()? onOpening,
    bool watchFrames = false,
    SplatViewerSaving? saving,
  }) async {
    savings.add(saving);
    onOpening?.call();
    return const SplatViewerOutcome(SplatViewerEnd.closed);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late _Viewings viewings;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('splat_viewer_launch');
    viewings = _Viewings();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  List<Override> overrides({required bool connected}) => [
    appConfigProvider.overrideWithValue(const AppConfig()),
    splatDeviceClassProvider.overrideWithValue(SplatDeviceClass.phone),
    splatViewerServiceProvider.overrideWithValue(viewings),
    splatPhotoMeteredProvider.overrideWithValue(() async => false),
    splatSaveServerProvider.overrideWithValue(() => connected ? FakeSplatSaveServer() : null),
  ];

  /// The splat file [file] in the splat viewer, as a folder of this device opens it
  Widget opener(File file) => Scaffold(
    body: Consumer(
      builder: (context, ref, _) => TextButton(
        onPressed: () => showSplatViewer(
          context,
          ref,
          source: SplatViewerSource.local(file.path),
          head: probeSplatHead(file.readAsBytesSync(), file.lengthSync()) as SplatHead,
          fileBytes: file.lengthSync(),
          cap: 150000,
        ),
        child: const Text('open'),
      ),
    ),
  );

  /// A tap on the button, the opening in real time, until the viewer got it: 20 s of the wall clock at most
  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() => tester.tap(find.text('open')));
    final watch = Stopwatch()..start();
    while (viewings.savings.isEmpty && watch.elapsed < const Duration(seconds: 20)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('a splat file named like a kept scene (server-) offers Save to Immich, as every splat file does', (
    tester,
  ) async {
    final file = File('${dir.path}/server-room.spz')..writeAsBytesSync(splatFixture('axes_v2.spz'));
    await tester.pumpConsumerWidget(opener(file), overrides: overrides(connected: true));

    await open(tester);
    final session = viewings.savings.single!.session;
    expect(session['offered'], isTrue);
    expect(session['onServer'], isFalse);
    expect(session['connected'], isTrue);
    expect(session['name'], 'server-room.spz');
    expect(viewings.savings.single!.takePoster(splatPhotoFixture('poster.jpg')), isTrue);
  });

  testWidgets('a splat file with no server connected: Save to Immich greyed, as before', (tester) async {
    final file = File('${dir.path}/room.spz')..writeAsBytesSync(splatFixture('axes_v2.spz'));
    await tester.pumpConsumerWidget(opener(file), overrides: overrides(connected: false));

    await open(tester);
    final session = viewings.savings.single!.session;
    expect(session['offered'], isTrue);
    expect(session['onServer'], isFalse);
    expect(session['connected'], isFalse);
    expect((session['texts']! as Map)['notConnected'], 'Connect to an Immich server to upload');
  });
}
