// Send by light from the viewer (lot VQ1, plan of 17 December 2026, section 3.1): the file fetched as Share fetches
// it (an item of the server is downloaded first, with its progress and Cancel), the long warning the first time on
// this device, the sheet, then the page until it closes, and the files fetched let go. A computer reaches it from its
// Share menu (desktop_share.dart), an Android phone or tablet, an iPhone or an iPad from the viewer's menu
// (send_by_light.action.dart), an Android TV or a Google TV from the buttons of the viewer's top bar (lot VQ-TV-SEND,
// viewer_top_app_bar.widget.dart), the whole way driven by the remote.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/share/desktop_share.dart' show DesktopSharePreparingDialog;
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_store.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/light_send/pigeon_light_page_host.dart';
import 'package:immich_mobile/infrastructure/splat/pigeon_splat_viewer_host.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_sheet.dart';
import 'package:immich_mobile/providers/light_send/light_send.provider.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('LightSendFlow');

/// The oldest Android System WebView that shows the page (SplatViewerRules.MIN_WEBVIEW_MAJOR_LIGHT)
const lightSendMinWebView = 97;

/// What one sending works with, read from the providers when it is asked: the widget that asked may be gone once a
/// menu closes
class LightSendFlow {
  LightSendFlow({
    required this.media,
    required this.service,
    required this.host,
    required this.store,
    bool? computer,
    this.tv = false,
  }) : computer = computer ?? CurrentPlatform.isDesktop;

  /// The flow of this device, null where Send by light is not offered
  static LightSendFlow? of(WidgetRef ref) {
    if (!ref.read(lightSendOfferedProvider)) {
      return null;
    }
    final service = ref.read(lightSendServiceProvider);
    final host = ref.read(lightSendHostProvider);
    if (service == null || host == null) {
      return null;
    }
    return LightSendFlow(
      media: ref.read(assetMediaRepositoryProvider),
      service: service,
      host: host,
      store: ref.read(lightSendStoreProvider),
      tv: ref.read(lightSendTvProvider),
    );
  }

  final AssetMediaRepository media;
  final LightSendService service;
  final LightSendHost host;
  final LightSendStore store;
  final bool computer;

  /// An Android TV or a Google TV (lot VQ-TV-SEND): its own lines (its web view, its warnings, what a TV can send),
  /// no link to open on the TV, the remote's focus on Cancel first, and the page told it is a TV
  final bool tv;

  /// Sends [asset] by light: its original, or its preview when [fileType] says so or when the user takes the smaller
  /// copy of a photo too large
  Future<void> send(BuildContext context, BaseAsset asset, {ShareAssetType fileType = ShareAssetType.original}) async {
    final t = StaticTranslations.instance;
    final navigator = Navigator.of(context, rootNavigator: true);
    final ready = await _ready();
    if (!ready.ok) {
      return;
    }
    var type = fileType;
    while (navigator.mounted) {
      final fetched = await _fetch(navigator, asset, type);
      if (fetched == null) {
        return;
      }
      try {
        final file = fetched.single.file;
        final bytes = file.lengthSync();
        final smaller = !asset.isVideo && asset.hasRemote && type != ShareAssetType.preview;
        if (!navigator.mounted) {
          return;
        }
        final name = p.basename(file.path);
        final facts = await _facts(
          navigator.context,
          name: name,
          bytes: bytes,
          isVideo: asset.isVideo,
          smaller: smaller,
        );
        if (!navigator.mounted) {
          return;
        }
        if (facts.fit == LightSendFit.fits && !await store.warningRead()) {
          if (!navigator.mounted || !await showLightSendLongWarning(navigator.context, tv: tv)) {
            return;
          }
          await store.setWarningRead();
        }
        if (!navigator.mounted) {
          return;
        }
        var raise = facts.raiseBrightness;
        final choice = await showLightSendSheet(
          navigator.context,
          facts,
          onBrightness: (on) {
            raise = on;
            unawaited(store.setRaiseBrightness(on));
          },
        );
        if (choice == LightSendChoice.smaller) {
          type = ShareAssetType.preview;
          continue;
        }
        if (choice != LightSendChoice.send || !navigator.mounted) {
          return;
        }
        final outcome = await service.send(
          source: file,
          name: name,
          bytes: bytes,
          lang: _lang(navigator.context),
          title: t.light_send_title,
          raiseBrightness: raise,
          tv: tv,
          display: ready.display,
          texts: _texts(t),
        );
        _tell(outcome);
        return;
      } finally {
        await media.releaseShareFiles(fetched);
      }
    }
  }

  /// Sends [data], a settings file sealed with the code of the other device (lot VQ6-SETTINGS-LIGHT), held in memory
  /// only and named [name]: the same web view checks, long warning and sheet as a photo or a video (M12: no way to the
  /// page but through the sheet), the sheet saying what a sealed file means. [stopWhen] stops the sending (the other
  /// device signed in). Null when the page never opened: no web view for it, or the user cancelled.
  Future<LightSendOutcome?> sendData(
    BuildContext context, {
    required String name,
    required Uint8List data,
    Future<void>? stopWhen,
  }) async {
    final t = StaticTranslations.instance;
    final navigator = Navigator.of(context, rootNavigator: true);
    final ready = await _ready();
    if (!ready.ok || !navigator.mounted) {
      return null;
    }
    final facts = await _facts(navigator.context, name: name, bytes: data.length, isVideo: false, sealed: true);
    if (!navigator.mounted) {
      return null;
    }
    if (!await store.warningRead()) {
      if (!navigator.mounted || !await showLightSendLongWarning(navigator.context, tv: tv)) {
        return null;
      }
      await store.setWarningRead();
    }
    if (!navigator.mounted) {
      return null;
    }
    var raise = facts.raiseBrightness;
    final choice = await showLightSendSheet(
      navigator.context,
      facts,
      onBrightness: (on) {
        raise = on;
        unawaited(store.setRaiseBrightness(on));
      },
    );
    if (choice != LightSendChoice.send || !navigator.mounted) {
      return null;
    }
    final outcome = await service.sendData(
      data: data,
      name: name,
      lang: _lang(navigator.context),
      title: t.light_send_title,
      raiseBrightness: raise,
      tv: tv,
      display: ready.display,
      texts: _texts(t),
      stopWhen: stopWhen,
    );
    if (!outcome.stopped) {
      _tell(outcome);
    }
    return outcome;
  }

  /// Whether the web view of this device shows the page (said when it does not), and what the display of a TV says,
  /// for the log at the page's first plan (the service writes it)
  Future<({bool ok, String? display})> _ready() async {
    final t = StaticTranslations.instance;
    final host = this.host;
    final noWebView = tv ? t.light_send_no_webview_tv : t.light_send_no_webview;
    final webView = host is PigeonSplatViewerHost ? await host.webViewMajorVersion() : null;
    if (webView != null && webView < lightSendMinWebView) {
      _log.info('Android System WebView $webView cannot show the page of Send by light (needs $lightSendMinWebView)');
      snackbar.error(noWebView);
      return (ok: false, display: null);
    }
    final display = tv && host is PigeonSplatViewerHost
        ? 'WebView $webView; ${await host.displayModes() ?? 'the display modes could not be read'}'
        : null;
    // iPhone and iPad: the WebKit of an iOS older than lightSendMinIos cannot run the page
    if (host is PigeonLightPageHost && !await host.showsPage()) {
      snackbar.error(t.light_send_no_webview);
      return (ok: false, display: null);
    }
    return (ok: true, display: display);
  }

  static String _lang(BuildContext context) => Localizations.localeOf(context).languageCode == 'fr' ? 'fr' : 'en';

  /// The bar's texts, `{name}` filled by the page with the file the element holds, which the user may change in it
  Map<String, String> _texts(Translations t) => {
    'ready': computer
        ? t.light_send_bar_ready_computer(name: '{name}')
        : host is PigeonLightPageHost
        ? t.light_send_bar_ready_iphone(name: '{name}')
        : t.light_send_bar_ready_phone(name: '{name}'),
    'sending': t.light_send_bar_sending(name: '{name}'),
    'stopsIn': t.light_send_bar_stops_in(time: '{time}'),
    'untilStop': t.light_send_bar_until_stop,
    'keep': t.light_send_bar_keep,
    // What the bar says when a phone answers the element's "Choose another file" with nothing (light.js)
    'chooserRefused': t.light_send_bar_chooser_refused,
  };

  void _tell(LightSendOutcome outcome) {
    final t = StaticTranslations.instance;
    final noWebView = tv ? t.light_send_no_webview_tv : t.light_send_no_webview;
    switch (outcome.end) {
      case LightSendEnd.noWebView:
        snackbar.error(noWebView);
      case LightSendEnd.failed:
        snackbar.error(t.scaffold_body_error_occurred);
      case LightSendEnd.closed when outcome.sent >= const Duration(seconds: 1):
        snackbar.info(t.light_send_sent_for(time: lightSendClock(outcome.sent)));
      case LightSendEnd.closed:
        break;
    }
  }

  /// What the sheet says of the file [name]: its estimate on this screen, the scale of a computer's display, reduced
  /// motion; [sealed] for a settings file sealed with the code of the other device
  Future<LightSendFacts> _facts(
    BuildContext context, {
    required String name,
    required int bytes,
    required bool isVideo,
    bool smaller = false,
    bool sealed = false,
  }) async {
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    final size = view.display.size;
    final zone = lightSendZone(size.width.round(), size.height.round(), ratio);
    final rate = lightSendCalculatedKiBs(zone.width, zone.height);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // A computer's display scale, or UIScreen's on iPhone and iPad; Android gives the page its device pixels
    final reading = await host.displayScale();
    final scale = computer || reading != null ? lightScaleOf(reading) : null;
    _log.info('Display ${size.width.round()}x${size.height.round()} at $ratio, scale $scale, ${rate.round()} KiB/s');
    return LightSendFacts(
      name: name,
      bytes: bytes,
      isVideo: isVideo,
      computer: computer,
      estimate: lightSendEstimate(bytes, rate),
      hasSmallerCopy: smaller,
      reducedMotion: reducedMotion,
      scale: scale,
      iphone: host is PigeonLightPageHost,
      tv: tv,
      sealed: sealed,
      raiseBrightness: computer || await store.raiseBrightness(),
    );
  }

  /// The file of [asset] fetched for the sending, with the progress of Share and its Cancel; null when cancelled or
  /// failed (said)
  Future<List<ShareFetchedFile>?> _fetch(NavigatorState navigator, BaseAsset asset, ShareAssetType type) async {
    final t = StaticTranslations.instance;
    final cancel = Completer<void>();
    final progress = ValueNotifier<double?>(null);
    var open = true;
    final dialogClosed = showDialog<void>(
      context: navigator.context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => DesktopSharePreparingDialog(
        progress: progress,
        onCancel: () {
          if (!cancel.isCompleted) {
            cancel.complete();
          }
        },
      ),
    ).whenComplete(() => open = false);
    List<ShareFetchedFile>? fetched;
    try {
      fetched = await media.fetchShareFiles(
        [asset],
        fileType: type,
        cancelCompleter: cancel,
        onAssetDownloadProgress: (value) => progress.value = value,
      );
    } catch (error) {
      _log.warning('The file to send by light could not be fetched: ${error.runtimeType}');
      fetched = null;
    } finally {
      if (open && navigator.mounted) {
        navigator.pop();
      }
      unawaited(dialogClosed.whenComplete(progress.dispose));
    }
    if (fetched == null || fetched.length != 1) {
      if (!cancel.isCompleted) {
        snackbar.error(t.scaffold_body_error_occurred);
      }
      if (fetched != null) {
        await media.releaseShareFiles(fetched);
      }
      return null;
    }
    if (!cancel.isCompleted) {
      cancel.complete();
    }
    return fetched;
  }
}
