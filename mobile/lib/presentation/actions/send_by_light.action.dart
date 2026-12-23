import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_flow.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/light_send/light_send.provider.dart';

/// Immuch360: "Send by light" of the photo or video the viewer shows, next to "Play on…" (lot VQ1,
/// light_send_flow.dart): the file shown on this screen as light for a phone with the VORQALUX app to film. Only where
/// this build carries the light transfer and on an Android phone or tablet, an iPhone, an iPad, an Android TV or a
/// Google TV (never the Quest: lightSendOfferedProvider); the computers reach it from their Share menu, a TV from a
/// button of the viewer's top bar (its viewer has no menu, lot VQ-TV-SEND).
class SendByLightAction extends ActionBuilder {
  const SendByLightAction();

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    if (!ref.watch(lightSendOfferedProvider)) {
      return null;
    }
    final asset = ref.watch(assetViewerProvider.select((state) => state.currentAsset));
    if (asset == null || !(asset.isImage || asset.isVideo)) {
      return null;
    }
    return .new(
      icon: Icons.flare_rounded,
      label: context.t.light_send_title,
      onAction: () {
        final flow = LightSendFlow.of(ref);
        if (flow != null) {
          unawaited(flow.send(context, asset, fileType: ref.read(appConfigProvider).share.fileType));
        }
      },
    );
  }
}
