// The red and cyan view of a photo of two eyes side by side (lib/desktop/ai/sbs_view_modes.dart, SbsViewMode.anaglyph)
// in a built app, on the graphics backend each system draws with: Impeller on OpenGL ES on Linux, Impeller on Metal on
// macOS, the Windows engine's own. Desktop parity lot F1, item 4: on Linux the view showed the cyan eye only, the red
// of the left eye lost (seen 30 November 2026 under Mesa's d3d12 and llvmpipe: a mean red of 0.4 of 255 where the left
// eye alone gave 186), so not the driver: the right eye was added with BlendMode.plus inside a layer, and the plus
// seemed not applied there.
//
// A frame of two eyes of one colour each (the left (220, 40, 40), the right (30, 160, 210)) is painted by the viewer's
// painter in a RepaintBoundary of the app's window, read back through the engine (toImage), and the middle pixel must
// hold the red of the left eye with the green and blue of the right one. A few ways of adding the two eyes are drawn
// beside it and printed, for the record of what each backend does with them. Run by the Linux (Xvfb, Mesa's software
// renderer), macOS and Windows jobs of the desktop workflow:
//   flutter test integration_test/desktop_anaglyph_test.dart -d linux|macos|windows

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/ai/sbs_view_modes.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:integration_test/integration_test.dart';

const _leftEye = Color.fromARGB(255, 220, 40, 40);
const _rightEye = Color.fromARGB(255, 30, 160, 210);

/// A frame of two eyes of 64 x 64 pixels each, of one colour each
Future<ui.Image> _frame() {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = _leftEye)
    ..drawRect(const Rect.fromLTWH(64, 0, 64, 64), Paint()..color = _rightEye);
  return recorder.endRecording().toImage(128, 64);
}

/// Other ways of adding the two eyes, drawn as the painter draws its own, for the record
typedef _Way = void Function(Canvas canvas, ui.Image image, Rect area, Rect left, Rect right);

Paint _eye(List<double> matrix, {BlendMode blend = BlendMode.srcOver}) => Paint()
  ..filterQuality = FilterQuality.medium
  ..colorFilter = ColorFilter.matrix(matrix)
  ..blendMode = blend;

const _redOnWhite = <double>[
  1, 0, 0, 0, 0, //
  0, 0, 0, 0, 255, //
  0, 0, 0, 0, 255, //
  0, 0, 0, 1, 0, //
];
const _cyanOnWhite = <double>[
  0, 0, 0, 0, 255, //
  0, 1, 0, 0, 0, //
  0, 0, 1, 0, 0, //
  0, 0, 0, 1, 0, //
];

final _ways = <String, _Way>{
  'plus on the right eye, in a layer (build 39)': (canvas, image, area, left, right) => canvas
    ..saveLayer(area, Paint())
    ..drawRect(area, Paint()..color = const Color(0xFF000000))
    ..drawImageRect(image, left, area, _eye(anaglyphLeftMatrix))
    ..drawImageRect(image, right, area, _eye(anaglyphRightMatrix, blend: BlendMode.plus))
    ..restore(),
  'plus as the blend of a layer that holds the right eye': (canvas, image, area, left, right) {
    canvas
      ..drawRect(area, Paint()..color = const Color(0xFF000000))
      ..drawImageRect(image, left, area, _eye(anaglyphLeftMatrix))
      ..saveLayer(area, Paint()..blendMode = BlendMode.plus)
      ..drawImageRect(image, right, area, _eye(anaglyphRightMatrix))
      ..restore();
  },
  'screen on the right eye': (canvas, image, area, left, right) => canvas
    ..drawRect(area, Paint()..color = const Color(0xFF000000))
    ..drawImageRect(image, left, area, _eye(anaglyphLeftMatrix))
    ..drawImageRect(image, right, area, _eye(anaglyphRightMatrix, blend: BlendMode.screen)),
  'lighten on the right eye': (canvas, image, area, left, right) => canvas
    ..drawRect(area, Paint()..color = const Color(0xFF000000))
    ..drawImageRect(image, left, area, _eye(anaglyphLeftMatrix))
    ..drawImageRect(image, right, area, _eye(anaglyphRightMatrix, blend: BlendMode.lighten)),
  'modulate of two eyes on white': (canvas, image, area, left, right) => canvas
    ..drawImageRect(image, left, area, _eye(_redOnWhite))
    ..drawImageRect(image, right, area, _eye(_cyanOnWhite, blend: BlendMode.modulate)),
};

class _WayPainter extends CustomPainter {
  const _WayPainter(this.image, this.way);

  final ui.Image image;
  final _Way way;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    way(canvas, image, area, const Rect.fromLTWH(0, 0, 64, 64), const Rect.fromLTWH(64, 0, 64, 64));
  }

  @override
  bool shouldRepaint(_WayPainter oldDelegate) => false;
}

/// The middle pixel of what the boundary of [key] shows, read back through the engine
Future<(int, int, int)> _middle(WidgetTester tester, Key key) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final image = await boundary.toImage();
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final at = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
  final pixel = (bytes.getUint8(at), bytes.getUint8(at + 1), bytes.getUint8(at + 2));
  image.dispose();
  return pixel;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the red and cyan view holds the red of the left eye and the green and blue of the right one', (
    tester,
  ) async {
    final image = (await tester.runAsync(_frame))!;
    Widget boundary(Key key, CustomPainter painter) => RepaintBoundary(
      key: key,
      child: SizedBox(width: 96, height: 96, child: CustomPaint(painter: painter)),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              boundary(
                const Key('anaglyph_painter'),
                SbsPhotoPainter(image: image, mode: SbsViewMode.anaglyph, eyes: StereoEyes.full),
              ),
              for (final (index, way) in _ways.values.indexed)
                boundary(Key('anaglyph_way_$index'), _WayPainter(image, way)),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final ways = <String, (int, int, int)>{};
    for (final (index, name) in _ways.keys.indexed) {
      ways[name] = (await tester.runAsync(() => _middle(tester, Key('anaglyph_way_$index'))))!;
    }
    final painted = (await tester.runAsync(() => _middle(tester, const Key('anaglyph_painter'))))!;
    // ignore: avoid_print
    print('Anaglyph, the viewer\'s painter: RGB $painted, expected about (220, 160, 210)');
    for (final MapEntry(key: name, value: pixel) in ways.entries) {
      // ignore: avoid_print
      print('Anaglyph, $name: RGB $pixel');
    }

    final (red, green, blue) = painted;
    expect(red, inInclusiveRange(214, 226), reason: 'the red of the left eye');
    expect(green, inInclusiveRange(154, 166), reason: 'the green of the right eye');
    expect(blue, inInclusiveRange(204, 216), reason: 'the blue of the right eye');
    await tester.pumpWidget(const SizedBox());
    image.dispose();
  });
}
