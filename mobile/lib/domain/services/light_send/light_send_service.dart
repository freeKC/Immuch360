// One sending by light from start to end (lot VQ1): the session registered on the media bridge, the page shown by the
// web view of this device (LightSendHost: the window of a computer, SplatViewerActivity with its light purpose on
// Android, LightPageViewController on iPhone and iPad), the automatic stop counted from what the element says, the
// session gone once the page closed. On a TV (lot VQ-TV-SEND) the page is told so, and the facts of the TV's screen go
// to the app's log at the page's first plan.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/domain/services/splat_viewer_session.dart';
import 'package:logging/logging.dart';

final _log = Logger('LightSend');

/// The web view that shows the page of a sending: a window of its own, maximized, on a computer; SplatViewerActivity
/// full screen with the light purpose on Android phones and tablets; LightPageViewController full screen on iPhone and
/// iPad (lot VQ5-IOS-SEND)
abstract interface class LightSendHost {
  /// Shows [pageUrl] titled [title] and completes with how it ended once its window or screen is gone; on the phones
  /// [raiseBrightness] raises the brightness while it shows
  Future<SplatHostClosed> openLight(Uri pageUrl, {required String title, required bool raiseBrightness});

  /// Closes the page (Esc in it, an error of the element, the app closing); nothing when none is open
  Future<void> close();

  /// What the system says of the display scale before the page opens (D19 of the plan: desktop_webview_window's
  /// displayScale on a computer, UIScreen's scale and native scale on iPhone and iPad), null where there is nothing to
  /// read (Android)
  Future<Map<Object?, Object?>?> displayScale();
}

/// How a sending ended
enum LightSendEnd {
  /// The user closed the page (Esc, Back, the window's close)
  closed,

  /// No web view can run the sender: none at all, one too old, or the element refused to start ("init")
  noWebView,

  /// The page or its web view failed
  failed,
}

class LightSendOutcome {
  const LightSendOutcome(this.end, {this.sent = Duration.zero, this.stopped = false});

  final LightSendEnd end;

  /// The time spent sending, every emission of the window together
  final Duration sent;

  /// The app stopped the sending and closed the page because what it waited for came (the other device signed in
  /// with the settings it got by light)
  final bool stopped;
}

/// See the top of this file
class LightSendService {
  LightSendService({
    required this._bridge,
    required this._host,
    required this._loadPage,
    Duration Function()? clock,
    this.tick = const Duration(seconds: 1),
    this.closeAfterStop = const Duration(seconds: 2),
  }) : _clock = clock ?? _monotonic;

  final MediaBridge _bridge;
  final LightSendHost _host;
  final Future<Map<String, Uint8List>> Function() _loadPage;
  final Duration Function() _clock;

  /// How often the countdown and the automatic stop are looked at
  final Duration tick;

  /// How long the page stays after a stop asked by [sendData]'s `stopWhen`, so that its panel shows the stop
  final Duration closeAfterStop;

  static final _watch = Stopwatch()..start();
  static Duration _monotonic() => _watch.elapsed;

  /// Shows [source] ([bytes] long, named [name]) by light until the page closes. [texts] are the bar's texts in the
  /// app's language ([lang], `en` or `fr` for the element: its own texts exist in those two only), with `{name}` where
  /// the page puts the name of the file the element holds (the user may choose or drop another one on it). A [tv] gets
  /// the page of a remote, and [display], what its WebView and its display say, goes to the log at the first plan with
  /// what the page measured
  Future<LightSendOutcome> send({
    required File source,
    required String name,
    required int bytes,
    required String lang,
    required Map<String, String> texts,
    required String title,
    bool raiseBrightness = true,
    bool tv = false,
    String? display,
    void Function(LightSendEvent event)? onEvent,
  }) => _send(
    source: source,
    name: name,
    bytes: bytes,
    lang: lang,
    texts: texts,
    title: title,
    raiseBrightness: raiseBrightness,
    tv: tv,
    display: display,
    onEvent: onEvent,
  );

  /// Shows [data], a file built in memory (a settings file, lot VQ6-SETTINGS-LIGHT), as [send] shows a file of this
  /// device; it is never written to disk. When [stopWhen] completes while the page shows, the sending is stopped
  /// through /control and the page closed [closeAfterStop] later: the outcome says so.
  Future<LightSendOutcome> sendData({
    required Uint8List data,
    required String name,
    required String lang,
    required Map<String, String> texts,
    required String title,
    bool raiseBrightness = true,
    bool tv = false,
    String? display,
    Future<void>? stopWhen,
    void Function(LightSendEvent event)? onEvent,
  }) => _send(
    data: data,
    name: name,
    bytes: data.length,
    lang: lang,
    texts: texts,
    title: title,
    raiseBrightness: raiseBrightness,
    tv: tv,
    display: display,
    stopWhen: stopWhen,
    onEvent: onEvent,
  );

  Future<LightSendOutcome> _send({
    File? source,
    Uint8List? data,
    required String name,
    required int bytes,
    required String lang,
    required Map<String, String> texts,
    required String title,
    required bool raiseBrightness,
    required bool tv,
    required String? display,
    Future<void>? stopWhen,
    void Function(LightSendEvent event)? onEvent,
  }) async {
    await _bridge.start();
    final page = await _loadPage();
    final id = newSplatViewerSessionId();
    final control = LightSendControl();
    final stop = LightAutoStop(bytes: bytes, clock: _clock);
    var noWebView = false;
    var pageFailed = false;
    var planned = false;

    void update() {
      control.remaining = stop.remaining;
      control.kept = stop.kept;
      if (stop.takeDue()) {
        _log.info('Sent for ${stop.sent.inSeconds} s: the automatic stop is asked');
        control.stop();
      }
    }

    void handle(LightSendEvent event) {
      switch (event) {
        case LightSendState(:final state):
          stop.onState(state);
        case LightSendStart(:final netKiBs):
          if (netKiBs != null) {
            stop.onStart(netKiBs);
          }
          _log.info(
            'The element sends: ${event.zoneWidth}x${event.zoneHeight} physical pixels at ${event.hz?.toStringAsFixed(1)} Hz, '
            '${netKiBs?.toStringAsFixed(1)} KiB/s calculated, exact pixels ${event.exactPixels}, restart ${event.restart}',
          );
        case LightSendKeep():
          stop.keep();
        case LightSendStop(:final reason):
          _log.info('The element stopped: $reason');
        case LightSendError(:final where, :final message):
          _log.warning('The element failed at $where: $message');
          if (where == 'init') {
            // A web view that cannot run the sender (no module Worker, no WebAssembly): said as a web view too old
            noWebView = true;
            unawaited(_host.close());
          } else if (where == 'file' || where == 'page') {
            pageFailed = true;
            unawaited(_host.close());
          }
        case LightSendReady(:final size):
          // A file the user chose or dropped on the element: the stop counts on its size from now on
          if (size != null && size > 0 && size != stop.bytes) {
            _log.info('The element took another file of $size bytes');
            stop.bytes = size;
          }
        case LightSendClose():
          unawaited(_host.close());
        case LightSendChooser():
          _log.info('Another file was asked in the page: the bar says to choose it in the app');
        case final LightSendPlan plan when tv && !planned:
          planned = true;
          _log.info(lightSendTvScreenLine(plan, display));
        case LightSendPrepared() || LightSendPlan():
          break;
      }
      update();
      onEvent?.call(event);
    }

    _bridge.registerGenerated(
      id,
      LightSendSession(
        id: id,
        page: page,
        light: {'v': 1, 'lang': lang, 'name': name, 'size': bytes, 'title': title, ...texts, if (tv) 'tv': true},
        source: source,
        data: data,
        control: control,
        onEvent: handle,
      ),
    );
    final ticker = Timer.periodic(tick, (_) => update());
    var open = true;
    var stopped = false;
    Timer? closing;
    unawaited(
      stopWhen?.then((_) {
        if (!open) {
          return;
        }
        _log.info('What the sending waited for came: the stop is asked');
        stopped = true;
        control.stop();
        closing = Timer(closeAfterStop, () => unawaited(_host.close()));
      }),
    );
    try {
      final how = await _host.openLight(
        _bridge.urlFor(id, 'index.html'),
        title: title,
        raiseBrightness: raiseBrightness,
      );
      stop.onState('closed');
      _log.info('The light page closed: $how, sent for ${stop.totalSent.inSeconds} s');
      if (noWebView || how == SplatHostClosed.noWebView) {
        return LightSendOutcome(LightSendEnd.noWebView, sent: stop.totalSent);
      }
      if (pageFailed || how != SplatHostClosed.user) {
        return LightSendOutcome(LightSendEnd.failed, sent: stop.totalSent, stopped: stopped);
      }
      return LightSendOutcome(LightSendEnd.closed, sent: stop.totalSent, stopped: stopped);
    } finally {
      open = false;
      closing?.cancel();
      ticker.cancel();
      _bridge.unregisterGenerated(id);
    }
  }
}

/// The line of the app's log at the first plan of a page on a TV: what its web view gives the page (CSS pixels, the
/// pixel ratio, the element's box and its device pixels), the frame the element planned, then [display] (the WebView's
/// version and the display's mode and modes)
String lightSendTvScreenLine(LightSendPlan plan, String? display) {
  final view = plan.fields['view'];
  String number(Object? value) => switch (value) {
    final int whole => '$whole',
    final double real when real == real.roundToDouble() => '${real.round()}',
    final num real => '$real',
    _ => '?',
  };
  final facts = <String>[];
  if (view is Map) {
    final dpr = view['dpr'];
    final width = view['boxWidth'];
    final height = view['boxHeight'];
    final device = dpr is num && width is num && height is num
        ? '${(width * dpr).round()}x${(height * dpr).round()} device px'
        : 'device px unknown';
    facts.add(
      'web view ${number(view['cssWidth'])}x${number(view['cssHeight'])} CSS px at devicePixelRatio ${number(dpr)}, '
      'the element ${number(width)}x${number(height)} CSS px, $device',
    );
  } else {
    facts.add('the page told nothing of its web view');
  }
  facts.add(
    plan.ok
        ? 'frame ${number(plan.fields['frameWidth'])}x${number(plan.fields['frameHeight'])} '
              '(module ${number(plan.fields['module'])})'
        : 'no frame: ${plan.fields['message']}',
  );
  return 'The screen of this TV at the first plan: ${facts.join(', ')}; ${display ?? 'nothing read of the display'}';
}
