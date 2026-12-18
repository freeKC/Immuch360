import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/utils/debug_print.dart';

/// The licence page entry of VORQALUX's web sender, the emitter of Send by light (assets/vorqalux_sender/VENDOR.md):
/// its released notice as it is, VORQALUX's licence (Apache-2.0, Copyright 2026 APROGSYS) and the notices of the 25
/// components linked into its WebAssembly. Registered only in the builds that carry the light transfer (main.dart),
/// whose bundle holds the notice; an entry whose text is not in the bundle is left out rather than failing the page.
Stream<LicenseEntry> vorqaluxSenderLicenses({AssetBundle? bundle}) async* {
  try {
    final text = await (bundle ?? rootBundle).loadString(vorqaluxSenderNoticeAsset, cache: false);
    yield LicenseEntryWithLineBreaks(
      const ['VORQALUX web sender'],
      'vorqalux-sender 0.3.0 (release web-v0.3.0 of VORQALUX), shown as it is released. It sends a photo or a short '
      'video by light: Send by light.\n\n${text.replaceAll('\r\n', '\n')}',
    );
  } catch (error) {
    dPrint(() => '$vorqaluxSenderNoticeAsset: $error');
  }
}
