import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/ai/codec/sbs_codec.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_compare.dart';
import 'package:immich_mobile/desktop/ai/panorama/control_image.dart' show encodePngPicture;
import 'package:path/path.dart' as p;

import '../../../domain/services/linear_dng_fixture.dart';
import '../../../widget_tester_extensions.dart';
import '../ui/settle_still.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('immuch360-compare-dng'));
  tearDown(() => root.deleteSync(recursive: true));

  testWidgets('Compare of an enhanced LinearRaw DNG shows the picture of the reader as the original, never the file', (
    tester,
  ) async {
    // The PureShot DNG of an X3 in small: 400 x 200 pixels of 16 bit RGB, which no decoder of the engine reads
    final original = p.join(root.path, 'IMG_20261015_152835_00_001_PureShot.dng');
    File(original).writeAsBytesSync(buildLinearDng(width: 400, height: 200, samples: (x, y) => [x * 40, y * 80, 3000]));
    final rgba = Uint8List(400 * 200 * 4)..fillRange(0, 400 * 200 * 4, 200);
    final enhanced = p.join(root.path, 'IMG_20261015_152835_00_001_PureShot.enhanced.png');
    File(enhanced).writeAsBytesSync(encodePngPicture(SbsDecoded(width: 400, height: 200, rgba: rgba)));
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => unawaited(showEnhanceCompare(context, originalPath: original, enhancedPath: enhanced)),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await settleStill(tester);
    expect(find.byKey(const Key('ai_enhance_compare')), findsOneWidget);
    final before = tester.widget<Image>(find.byKey(const Key('ai_enhance_compare_before'))).image;
    expect(before, isNot(isA<FileImage>()), reason: 'the DNG is never read whole');
    // Its pixels known once the reader made the picture: "100 %" then works
    bool sizeReady() => tester.widget<TextButton>(find.byKey(const Key('ai_enhance_compare_size'))).onPressed != null;
    for (var i = 0; i < 100 && !sizeReady(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(sizeReady(), isTrue, reason: 'the original decoded');
    final info = Completer<ImageInfo>();
    await tester.runAsync(() async {
      final stream = before.resolve(ImageConfiguration.empty);
      stream.addListener(ImageStreamListener((image, _) => info.complete(image), onError: info.completeError));
      final image = await info.future;
      expect((image.image.width, image.image.height), (400, 200));
      image.dispose();
    });
    // A photo that is no DNG keeps the plain file
    expect(enhanceCompareOriginal(enhanced), isA<FileImage>());
  });
}
