// Where Send by light is offered (lot VQ1): only in a build that carries the light transfer (the GitHub builds), on the
// computers and on Android phones and tablets; never on a TV, nor on the Quest, nor where the device is not known yet;
// and its host is the web view the splat viewer already has.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/infrastructure/splat/pigeon_splat_viewer_host.dart';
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
  bool offered({required bool built, SplatDeviceClass? device}) {
    final container = ProviderContainer(
      overrides: [lightSendBuiltProvider.overrideWithValue(built), splatDeviceClassProvider.overrideWithValue(device)],
    );
    addTearDown(container.dispose);
    return container.read(lightSendOfferedProvider);
  }

  test('a build without the light transfer offers it nowhere', () {
    for (final device in [...SplatDeviceClass.values, null]) {
      expect(offered(built: false, device: device), isFalse, reason: '$device');
    }
  });

  test('a GitHub build: the computers, phones and tablets; never a TV, the Quest, or a device not known yet', () {
    expect(offered(built: true, device: SplatDeviceClass.computer), isTrue);
    expect(offered(built: true, device: SplatDeviceClass.phone), isTrue);
    expect(offered(built: true, device: SplatDeviceClass.quest), isFalse);
    expect(offered(built: true, device: null), isFalse, reason: 'a TV, iOS, or Android before it said what it is');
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
