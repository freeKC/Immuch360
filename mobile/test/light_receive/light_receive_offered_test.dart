// Where "Receive by light" is offered (lot VQ3-ANDROID-RX): a build with the light transfer, its library loaded with
// the ABI the app was written for, a back camera, an Android phone or tablet, an iPhone or an iPad (lot VQ5-IOS-RX).
// Never with the switch off, on a TV, on the Quest, on a computer (its webcam is lot VQ4), on a device without a camera,
// or after an ABI mismatch; and the Library card follows it. On iPhone and iPad the camera is AVFoundation's, given the
// address of vqrx_submit_frame, and a kept file is offered to Save to Files and the share sheet.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/infrastructure/light_receive/ios_light_receive.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/presentation/widgets/light_receive/light_receive_card.widget.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart' show LightLinkStatus, lightLinkBuilt;

import '../widget_tester_extensions.dart';

class _Camera extends LightCameraApi {
  _Camera(this.has);

  final bool has;

  @override
  Future<bool> hasCamera() async => has;
}

class _Silent extends LightCameraApi {
  @override
  Future<bool> hasCamera() => Future.error(Exception('no answer on the channel'));
}

void main() {
  List<Override> overrides({
    required bool built,
    SplatDeviceClass? device,
    LightLinkStatus library = LightLinkStatus.available,
    LightCameraApi? camera,
    bool ios = false,
  }) => [
    lightReceiveBuiltProvider.overrideWithValue(built),
    lightReceiveIosProvider.overrideWithValue(ios),
    splatDeviceClassProvider.overrideWithValue(device),
    lightReceiveLibraryProvider.overrideWithValue(library),
    lightCameraApiProvider.overrideWithValue(camera ?? _Camera(true)),
  ];

  Future<bool> offered({
    required bool built,
    SplatDeviceClass? device,
    LightLinkStatus library = LightLinkStatus.available,
    LightCameraApi? camera,
    bool ios = false,
  }) async {
    final container = ProviderContainer(
      overrides: overrides(built: built, device: device, library: library, camera: camera, ios: ios),
    );
    addTearDown(container.dispose);
    container.listen(lightReceiveOfferedProvider, (_, _) {});
    await container.read(lightReceiveHasCameraProvider.future);
    return container.read(lightReceiveOfferedProvider);
  }

  test(
    'an Android phone or tablet with a camera, in a build with the light transfer and its library: offered',
    () async {
      expect(await offered(built: true, device: SplatDeviceClass.phone), isTrue);
    },
  );

  test('the switch off (the store builds): offered nowhere', () async {
    for (final device in [...SplatDeviceClass.values, null]) {
      expect(await offered(built: false, device: device), isFalse, reason: '$device');
    }
  });

  test('never on a TV, the Quest or a computer', () async {
    expect(await offered(built: true, device: null), isFalse, reason: 'a TV: no device class, and not iOS');
    expect(await offered(built: true, device: SplatDeviceClass.quest), isFalse);
    expect(await offered(built: true, device: SplatDeviceClass.computer), isFalse, reason: 'webcams are lot VQ4');
  });

  test('never without a camera, nor where the platform does not answer', () async {
    expect(await offered(built: true, device: SplatDeviceClass.phone, camera: _Camera(false)), isFalse);
    expect(await offered(built: true, device: SplatDeviceClass.phone, camera: _Silent()), isFalse);
  });

  test('never after an ABI mismatch, nor with a library that did not load', () async {
    for (final library in [LightLinkStatus.abiMismatch, LightLinkStatus.notLoaded, LightLinkStatus.notBuilt]) {
      expect(
        await offered(built: true, device: SplatDeviceClass.phone, library: library),
        isFalse,
        reason: '$library',
      );
    }
  });

  test('an iPhone or an iPad with a camera, in a build with the light transfer and its library: offered', () async {
    // iOS has no splat viewer: its device class stays null
    expect(await offered(built: true, ios: true), isTrue);
  });

  test('an iPhone or an iPad: never with the switch off, without a camera, or without the library', () async {
    expect(await offered(built: false, ios: true), isFalse);
    expect(await offered(built: true, ios: true, camera: _Camera(false)), isFalse);
    expect(await offered(built: true, ios: true, camera: _Silent()), isFalse);
    for (final library in [LightLinkStatus.abiMismatch, LightLinkStatus.notLoaded, LightLinkStatus.notBuilt]) {
      expect(await offered(built: true, ios: true, library: library), isFalse, reason: '$library');
    }
  });

  test('the camera and the kept files of iPhone and iPad are their own; Android keeps its own', () {
    var container = ProviderContainer(overrides: [lightReceiveIosProvider.overrideWithValue(true)]);
    addTearDown(container.dispose);
    expect(container.read(lightCameraApiProvider), isA<IosLightCamera>());
    expect(container.read(lightReceiveKeptActionsProvider), isA<PigeonLightKeptActions>());
    container = ProviderContainer(overrides: [lightReceiveIosProvider.overrideWithValue(false)]);
    addTearDown(container.dispose);
    expect(container.read(lightCameraApiProvider), isNot(isA<IosLightCamera>()));
    expect(container.read(lightReceiveKeptActionsProvider), isNull);
  });

  test('built as the switch of the light transfer says (off in git: the tests run without it)', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(lightReceiveBuiltProvider), lightLinkBuilt);
    if (!lightLinkBuilt) {
      expect(container.read(lightReceiveLibraryProvider), LightLinkStatus.notBuilt, reason: 'the library is not asked');
    }
  });

  testWidgets('the Library card shows where it is offered, and only there', (tester) async {
    await tester.pumpConsumerWidget(
      const LightReceiveCollectionCard(),
      overrides: overrides(built: true, device: SplatDeviceClass.phone),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('light_receive_card')), findsOneWidget);
    expect(find.text('Receive by light'), findsOneWidget);

    await tester.pumpConsumerWidget(
      const LightReceiveCollectionCard(),
      overrides: overrides(built: true, device: null),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('light_receive_card')), findsNothing);
  });
}
