import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';

TimelineService _timeline(TimelineOrigin origin) => TimelineService((
  assetSource: (index, count) async => const [],
  bucketSource: () => Stream.value(const <Bucket>[]),
  origin: origin,
));

void main() {
  /// What viewIntentFileOf tells from a widget under a scope whose timeline is [timeline], with [path] set; and how
  /// many times that timeline was built
  Future<({String? file, int timelineReads})> fileOf(
    WidgetTester tester, {
    String? path,
    required TimelineService Function() timeline,
  }) async {
    var timelineReads = 0;
    String? file;
    final container = ProviderContainer(
      overrides: [
        timelineServiceProvider.overrideWith((ref) {
          timelineReads++;
          final service = timeline();
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    addTearDown(container.dispose);
    if (path != null) {
      container.read(viewIntentFilePathProvider.notifier).setPath(path);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            file = viewIntentFileOf(ref);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return (file: file, timelineReads: timelineReads);
  }

  testWidgets('with no file handed over, the timeline is never read (the computers, the iPhone)', (tester) async {
    final result = await fileOf(tester, timeline: () => throw StateError('the main timeline built for no file'));

    expect(result.file, isNull);
    expect(result.timelineReads, 0);
  });

  testWidgets('the file handed over is the one of a viewer of a link', (tester) async {
    const path = '/storage/emulated/0/Movies/flat.mp4';
    final result = await fileOf(tester, path: path, timeline: () => _timeline(TimelineOrigin.deepLink));

    expect(result.file, path);
    expect(result.timelineReads, 1);
  });

  testWidgets('a viewer of the library never shows the file handed over', (tester) async {
    final result = await fileOf(
      tester,
      path: '/storage/emulated/0/Movies/flat.mp4',
      timeline: () => _timeline(TimelineOrigin.main),
    );

    expect(result.file, isNull);
  });
}
