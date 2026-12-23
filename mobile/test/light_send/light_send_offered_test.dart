// Where Send by light is offered (lot VQ1): only in a build that carries the light transfer, on the computers, on
// Android phones and tablets and on iPhone and iPad (lot VQ5-IOS-SEND, without a device class of the splat viewer,
// which iOS still has not), and on Android TV and Google TV (lot VQ-TV-SEND, without a device class of the splat
// viewer either: a TV has none); never on the Quest, nor where the device is not known yet; and its host is the web
// view the splat viewer already has, or the light page of the iPhone.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/infrastructure/light_send/pigeon_light_page_host.dart';
import 'package:immich_mobile/infrastructure/splat/pigeon_splat_viewer_host.dart';
import 'package:immich_mobile/platform/tv_api.g.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/light_send/light_send.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart' show lightLinkBuilt;

class _SplatOnly implements SplatViewerHost {
  @override
  Future<SplatHostClosed> open(Uri pageUrl, {required String title}) async => SplatHostClosed.user;

  @override
  Future<void> close() async {}
}

void main() {
  bool offered({required bool built, SplatDeviceClass? device, bool ios = false, bool tv = false}) {
    final container = ProviderContainer(
      overrides: [
        lightSendBuiltProvider.overrideWithValue(built),
        splatDeviceClassProvider.overrideWithValue(device),
        lightSendIosProvider.overrideWithValue(ios),
        lightSendTvProvider.overrideWithValue(tv),
      ],
    );
    addTearDown(container.dispose);
    return container.read(lightSendOfferedProvider);
  }

  test('a build without the light transfer offers it nowhere', () {
    for (final device in [...SplatDeviceClass.values, null]) {
      expect(offered(built: false, device: device), isFalse, reason: '$device');
    }
    expect(offered(built: false, tv: true), isFalse, reason: 'a TV');
    expect(offered(built: false, ios: true), isFalse, reason: 'an iPhone');
  });

  test('a GitHub build: the computers, phones and tablets; never the Quest, or a device not known yet', () {
    expect(offered(built: true, device: SplatDeviceClass.computer), isTrue);
    expect(offered(built: true, device: SplatDeviceClass.phone), isTrue);
    expect(offered(built: true, device: SplatDeviceClass.quest), isFalse);
    expect(offered(built: true, device: null), isFalse, reason: 'Android before it said what it is');
  });

  test('Android TV and Google TV: offered when built, the screen that sends (lot VQ-TV-SEND)', () {
    expect(offered(built: true, tv: true), isTrue);
    expect(offered(built: false, tv: true), isFalse);
    // A TV has no splat viewer: its device class stays null, and the TV class alone offers it
    expect(offered(built: true, device: null, tv: true), isTrue);
  });

  test('a TV is told by the platform before the first frame: an Android TV, never the Quest, never iOS', () async {
    for (final (platform, television, horizon, tv) in [
      (TargetPlatform.android, true, false, true),
      (TargetPlatform.android, false, false, false),
      (TargetPlatform.android, true, true, false),
      (TargetPlatform.iOS, true, false, false),
      (TargetPlatform.linux, true, false, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final container = ProviderContainer(
        overrides: [
          tvDeviceProvider.overrideWithValue(TvDeviceInfo(isTelevision: television, isLowRamDevice: false)),
          isHorizonOsProvider.overrideWith((ref) => horizon),
        ],
      );
      try {
        await container.read(isHorizonOsProvider.future);
        expect(container.read(lightSendTvProvider), tv, reason: '$platform $television $horizon');
      } finally {
        container.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });

  test('iPhone and iPad: offered when built, never in a build without the light transfer', () {
    expect(offered(built: true, ios: true), isTrue);
    expect(offered(built: false, ios: true), isFalse);
  });

  test('iOS is told by the platform, and the splat viewer still has no device class there', () {
    for (final (platform, ios) in [
      (TargetPlatform.iOS, true),
      (TargetPlatform.android, false),
      (TargetPlatform.macOS, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final container = ProviderContainer();
      try {
        expect(container.read(lightSendIosProvider), ios, reason: '$platform');
        if (platform == TargetPlatform.iOS) {
          // The splat viewer reads it: iOS offers no splat viewer, and this lot does not change that
          expect(container.read(splatDeviceClassProvider), isNull);
          expect(container.read(splatFlatViewerProvider), isFalse);
        }
      } finally {
        container.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });

  test('on iPhone and iPad the host is the light page, a WKWebView of its own', () {
    final page = PigeonLightPageHost(listen: false);
    final container = ProviderContainer(
      overrides: [splatViewerHostProvider.overrideWithValue(null), lightPageHostProvider.overrideWithValue(page)],
    );
    addTearDown(container.dispose);
    expect(container.read(lightSendHostProvider), same(page));
    expect(container.read(lightSendServiceProvider), isA<LightSendService>());
  });

  test('nowhere else: Android and the computers have no light page host', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.linux, TargetPlatform.windows]) {
      debugDefaultTargetPlatformOverride = platform;
      final container = ProviderContainer();
      try {
        expect(container.read(lightPageHostProvider), isNull, reason: '$platform');
      } finally {
        container.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });

  test('built as the switch of the light transfer says (off in git: the tests run without it)', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(lightSendBuiltProvider), lightLinkBuilt);
  });

  test('the host is the web view of the splat viewer when it can show the light page', () {
    final pigeon = PigeonSplatViewerHost(listen: false);
    var container = ProviderContainer(overrides: [splatViewerHostProvider.overrideWithValue(pigeon)]);
    expect(container.read(lightSendHostProvider), same(pigeon));
    expect(container.read(lightSendServiceProvider), isA<LightSendService>());
    container.dispose();
    container = ProviderContainer(overrides: [splatViewerHostProvider.overrideWithValue(_SplatOnly())]);
    expect(container.read(lightSendHostProvider), isNull);
    expect(container.read(lightSendServiceProvider), isNull);
    container.dispose();
  });
}
