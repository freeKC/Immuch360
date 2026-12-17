// The zoom of a photo with a remote control (tv_photo_zoom.dart): one step of 1.25 around the middle of the screen, up
// to 8 times the whole photo, never below it, where the photo is centred again; the arrows move a zoomed photo by a
// tenth of the screen, within its edges. The same on the PhotoView controller of the library's viewer and on the
// TransformationController of the photo page of a share.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_photo_zoom.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';
import 'package:immich_mobile/widgets/photo_view/src/utils/photo_view_utils.dart';

/// A 1920 x 1080 photo on a 960 x 540 screen: whole at a scale of 0.5
PhotoViewController photo() => PhotoViewController(initialScale: 0.5)
  ..scaleBoundaries = const ScaleBoundaries(
    PhotoViewComputedScale.contained,
    12.0,
    PhotoViewComputedScale.contained,
    Size(960, 540),
    Size(1920, 1080),
  );

void main() {
  test('zooms by one step, up to 8 times the whole photo', () {
    final controller = photo();
    expect(tvPhotoZoomed(controller), isFalse);

    expect(tvPhotoZoomBy(controller, zoomIn: true), isTrue);
    expect(tvPhotoZoomOf(controller), closeTo(1.25, 1e-9));
    expect(tvPhotoZoomed(controller), isTrue);

    var steps = 1;
    while (tvPhotoZoomBy(controller, zoomIn: true)) {
      steps++;
    }
    expect(tvPhotoZoomOf(controller), closeTo(tvPhotoMaxZoom, 1e-9));
    expect(steps, 10, reason: '1.25 to the ninth power is below 8, the tenth step stops there');
  });

  test('zooming out stops at the whole photo, centred again', () {
    final controller = photo();
    tvPhotoZoomBy(controller, zoomIn: true);
    tvPhotoZoomBy(controller, zoomIn: true);
    tvPhotoPan(controller, const Offset(1, 0));
    expect(controller.position, isNot(Offset.zero));

    expect(tvPhotoZoomBy(controller, zoomIn: false), isTrue);
    expect(tvPhotoZoomBy(controller, zoomIn: false), isTrue);
    expect(tvPhotoZoomed(controller), isFalse);
    expect(controller.scale, 0.5);
    expect(controller.position, Offset.zero);
    expect(tvPhotoZoomBy(controller, zoomIn: false), isFalse, reason: 'never below the whole photo');
  });

  test('a zoom keeps the point in the middle of the screen there', () {
    final controller = photo();
    controller.updateMultiple(scale: 1.0, position: const Offset(-96, 40));

    tvPhotoZoomBy(controller, zoomIn: true);

    expect(controller.scale, 1.25);
    expect(controller.position.dx, closeTo(-120, 1e-9));
    expect(controller.position.dy, closeTo(50, 1e-9));
  });

  test('the arrows move a zoomed photo by a tenth of the screen, up to its edges', () {
    final controller = photo();
    expect(tvPhotoPan(controller, const Offset(1, 0)), isFalse, reason: 'a whole photo does not move');

    // Twice the whole photo: 1920 x 1080 on screen, its edges 480 and 270 away
    controller.updateMultiple(scale: 1.0);
    expect(tvPhotoPan(controller, const Offset(1, 0)), isTrue);
    expect(controller.position, const Offset(-96, 0), reason: 'more of the right side comes into view');
    expect(tvPhotoPan(controller, const Offset(0, -1)), isTrue);
    expect(controller.position, const Offset(-96, 54), reason: 'more of the top');

    var presses = 0;
    while (tvPhotoPan(controller, const Offset(1, 0))) {
      presses++;
    }
    expect(controller.position.dx, -480);
    expect(presses, 4);
  });

  test('reset shows the whole photo, centred', () {
    final controller = photo()..updateMultiple(scale: 2.0, position: const Offset(100, -50));

    tvPhotoZoomReset(controller);

    expect(controller.scale, 0.5);
    expect(controller.position, Offset.zero);
  });

  test('a photo not laid out yet neither zooms nor moves', () {
    final controller = PhotoViewController();

    expect(tvPhotoZoomBy(controller, zoomIn: true), isFalse);
    expect(tvPhotoPan(controller, const Offset(1, 0)), isFalse);
    expect(tvPhotoZoomOf(controller), 1);
  });

  group('on the TransformationController of an InteractiveViewer', () {
    const screen = Size(960, 540);

    Offset translationOf(TransformationController controller) {
      final translation = controller.value.getTranslation();
      return Offset(translation.x, translation.y);
    }

    test('zooms by one step around the middle, up to 8 times the whole photo', () {
      final controller = TransformationController();
      expect(tvViewZoomed(controller), isFalse);

      expect(tvViewZoomBy(controller, viewport: screen, zoomIn: true), isTrue);
      expect(tvViewZoomOf(controller), closeTo(1.25, 1e-9));
      expect(translationOf(controller), const Offset(-120, -67.5), reason: 'the middle of the screen stays there');

      var steps = 1;
      while (tvViewZoomBy(controller, viewport: screen, zoomIn: true)) {
        steps++;
      }
      expect(tvViewZoomOf(controller), closeTo(tvPhotoMaxZoom, 1e-9));
      expect(steps, 10);
    });

    test('zooming out stops at the whole photo, centred again', () {
      final controller = TransformationController();
      tvViewZoomBy(controller, viewport: screen, zoomIn: true);
      tvViewZoomBy(controller, viewport: screen, zoomIn: true);
      tvViewPan(controller, const Offset(1, 0), viewport: screen);

      expect(tvViewZoomBy(controller, viewport: screen, zoomIn: false), isTrue);
      expect(tvViewZoomBy(controller, viewport: screen, zoomIn: false), isTrue);
      expect(tvViewZoomed(controller), isFalse);
      expect(controller.value, Matrix4.identity());
      expect(tvViewZoomBy(controller, viewport: screen, zoomIn: false), isFalse, reason: 'never below the whole photo');
    });

    test('the arrows move a zoomed photo by a tenth of the screen, up to its edges', () {
      final controller = TransformationController();
      expect(tvViewPan(controller, const Offset(1, 0), viewport: screen), isFalse, reason: 'a whole photo stays');

      // Twice the whole photo: its edges 480 and 270 away from the middle
      controller.value = Matrix4.identity()
        ..translateByDouble(-480, -270, 0, 1)
        ..scaleByDouble(2, 2, 1, 1);
      expect(tvViewPan(controller, const Offset(1, 0), viewport: screen), isTrue);
      expect(translationOf(controller), const Offset(-576, -270), reason: 'more of the right side comes into view');
      expect(tvViewPan(controller, const Offset(0, -1), viewport: screen), isTrue);
      expect(translationOf(controller), const Offset(-576, -216), reason: 'more of the top');

      var presses = 0;
      while (tvViewPan(controller, const Offset(1, 0), viewport: screen)) {
        presses++;
      }
      expect(translationOf(controller).dx, -960, reason: 'the right edge of the photo on the right of the screen');
      expect(presses, 4);
    });

    test('a photo narrower than the screen stays centred across, and moves within its own edges', () {
      final controller = TransformationController();
      // A portrait photo fitted whole: 270 x 540 in the middle of the screen
      const content = Size(270, 540);
      for (var i = 0; i < 4; i++) {
        tvViewZoomBy(controller, viewport: screen, content: content, zoomIn: true);
      }
      final scale = tvViewZoomOf(controller);
      expect(scale, closeTo(2.44140625, 1e-9));

      expect(tvViewPan(controller, const Offset(1, 0), viewport: screen, content: content), isFalse);
      expect(translationOf(controller).dx, closeTo(480 - 480 * scale, 1e-9), reason: '659 wide: centred');
      while (tvViewPan(controller, const Offset(0, 1), viewport: screen, content: content)) {}
      expect(translationOf(controller).dy, closeTo(540 - 540 * scale, 1e-9), reason: 'its bottom edge');
    });

    test('centring keeps the zoom and brings the middle of the photo to the middle of the screen', () {
      final controller = TransformationController();
      tvViewZoomBy(controller, viewport: screen, zoomIn: true);
      tvViewZoomBy(controller, viewport: screen, zoomIn: true);
      tvViewPan(controller, const Offset(1, 1), viewport: screen);

      tvViewCentre(controller, viewport: screen);
      expect(tvViewZoomOf(controller), closeTo(1.5625, 1e-9));
      expect(translationOf(controller).dx, closeTo((960 - 960 * 1.5625) / 2, 1e-9));
      expect(translationOf(controller).dy, closeTo((540 - 540 * 1.5625) / 2, 1e-9));

      // A whole photo stays whole
      tvViewZoomReset(controller);
      tvViewCentre(controller, viewport: screen);
      expect(controller.value, Matrix4.identity());
    });

    test('an empty screen neither zooms nor moves; reset shows the whole photo', () {
      final controller = TransformationController();
      expect(tvViewZoomBy(controller, viewport: Size.zero, zoomIn: true), isFalse);
      expect(tvViewPan(controller, const Offset(1, 0), viewport: Size.zero), isFalse);

      tvViewZoomBy(controller, viewport: screen, zoomIn: true);
      tvViewZoomReset(controller);
      expect(controller.value, Matrix4.identity());
    });
  });
}
