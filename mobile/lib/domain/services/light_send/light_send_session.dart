// One sending by light (plan of 17 December 2026, lot VQ1): the generated media the media bridge serves under a random
// id, on its own origin (http://127.0.0.1:<port>, a secure context), shown by the web views the app already has (the
// window of a computer, SplatViewerActivity on Android with its light purpose):
//
//   GET  /<token>/<s>/index.html, light.css, light.js     the app's page (assets/light_page), from memory
//   GET  /<token>/<s>/vorqalux-sender.js, .wasm            VORQALUX's web sender, byte for byte (assets/vorqalux_sender)
//   GET  /<token>/<s>/light.json                           the file's name, the language, the texts of the bar
//   GET  /<token>/<s>/file                                 the file to send, from disk
//   GET  /<token>/<s>/control                              what the app asks of the page: a stop, the countdown
//   POST /<token>/<s>/events                               what the element and the page tell the app
//
// The page is a column: the app's static bar of 48 CSS px, then the element `<vorqalux-sender no-picker
// no-fullscreen>` without `fill`, sized by light.css. Its script hands the file to the element (prepare); the sending
// starts only with a real click on the element's Start, under its own warning line (the element has no start method).
// Nothing is cached (no-store everywhere); the page loads nothing but the app's own origin, the scripts of the
// session, its WebAssembly and its module Worker.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/splat_viewer_session.dart';

/// The app's page in its assets
const lightPageAssetFolder = 'assets/light_page';
const lightPageFiles = ['index.html', 'light.css', 'light.js'];

/// VORQALUX's web sender in the app's assets (VENDOR.md one folder up)
const vorqaluxSenderAssetFolder = 'assets/vorqalux_sender/web-v0.3.0';
const vorqaluxSenderFiles = ['vorqalux-sender.js', 'vorqalux-sender.wasm'];
const vorqaluxSenderNoticeAsset = '$vorqaluxSenderAssetFolder/vorqalux-sender-notice.txt';

/// The Content-Security-Policy of the page: the app's origin only, WebAssembly compiled from the bytes the element
/// fetched, its module Worker from the same origin, no inline script or style
const lightSendCsp =
    "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; connect-src 'self'; "
    "style-src 'self'; img-src 'self' data: blob:";

/// The page and the sender from [bundle], by name
Future<Map<String, Uint8List>> loadLightSendPage(AssetBundle bundle) async {
  final files = <String, Uint8List>{};
  for (final (folder, names) in [
    (lightPageAssetFolder, lightPageFiles),
    (vorqaluxSenderAssetFolder, vorqaluxSenderFiles),
  ]) {
    for (final name in names) {
      final data = await bundle.load('$folder/$name');
      files[name] = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
  }
  return files;
}

/// What the element and the page tell the app (light.js), parsed from its JSON
sealed class LightSendEvent {
  const LightSendEvent();

  /// The event of [json], null for one this app does not know
  static LightSendEvent? parse(Map<String, Object?> json) => switch (json['type']) {
    'prepared' => const LightSendPrepared(),
    'ready' => LightSendReady(json['name'] is String ? '${json['name']}' : null, switch (json['size']) {
      final num size => size.toInt(),
      _ => null,
    }),
    'plan' => LightSendPlan(json),
    'start' => LightSendStart(json),
    'state' when json['state'] is String => LightSendState('${json['state']}'),
    'stop' => LightSendStop('${json['reason']}', (json['seconds'] as num?)?.toDouble()),
    'error' => LightSendError('${json['where']}', '${json['message']}'),
    'keep' => const LightSendKeep(),
    'close' => const LightSendClose(),
    'chooser' => const LightSendChooser(),
    _ => null,
  };
}

/// The element took the file: its Start is offered
final class LightSendPrepared extends LightSendEvent {
  const LightSendPrepared();
}

/// The element took a file (`vorqalux-ready`): the app's at first, then any the user chose or dropped on it ("Choose
/// another file"), whose [size] the automatic stop counts on
final class LightSendReady extends LightSendEvent {
  const LightSendReady(this.name, this.size);

  final String? name;
  final int? size;
}

/// The frame the element plans in its area, before the start (`vorqalux-plan`)
final class LightSendPlan extends LightSendEvent {
  const LightSendPlan(this.fields);

  final Map<String, Object?> fields;

  bool get ok => fields['ok'] == true;
  bool get reduced => fields['reduced'] == true;
}

/// The element showed its first state, at the start and at each resume (`vorqalux-start`): the net rate it calculated
/// for its area (never shown as such: the estimates count 0.35 of it), whether its pixels are exact
final class LightSendStart extends LightSendEvent {
  const LightSendStart(this.fields);

  final Map<String, Object?> fields;

  double? get netKiBs => (fields['netKiBs'] as num?)?.toDouble();
  double? get minSeconds => (fields['minSeconds'] as num?)?.toDouble();
  bool get restart => fields['restart'] == true;
  int? get zoneWidth => (fields['zoneWidth'] as num?)?.toInt();
  int? get zoneHeight => (fields['zoneHeight'] as num?)?.toInt();
  double? get hz => (fields['hz'] as num?)?.toDouble();
  bool? get exactPixels => fields['exactPixels'] as bool?;
}

/// The element's state: idle, reading, preparing, ready, arming, sending, suspended, stopped, error
final class LightSendState extends LightSendEvent {
  const LightSendState(this.state);

  final String state;
}

/// The element stopped (`vorqalux-stop`): button, pointer, escape, hidden, pagehide, removed, api, error...
final class LightSendStop extends LightSendEvent {
  const LightSendStop(this.reason, this.seconds);

  final String reason;
  final double? seconds;
}

/// An error of the element (`vorqalux-error`, where: init, read, prepare, start ...) or of the page (where: file)
final class LightSendError extends LightSendEvent {
  const LightSendError(this.where, this.message);

  final String where;
  final String message;
}

/// "Keep sending" in the app's bar
final class LightSendKeep extends LightSendEvent {
  const LightSendKeep();
}

/// Esc while nothing is sent: the window closes
final class LightSendClose extends LightSendEvent {
  const LightSendClose();
}

/// "Choose another file" of the element, or a file dropped on the page, answered by the phone's host with M8's line
/// instead of the system's picker (the page script of the iPhone's host, lot VQ5-IOS-SEND): the file is chosen in the
/// app, where its limit, its sheet and its estimate apply
final class LightSendChooser extends LightSendEvent {
  const LightSendChooser();
}

/// What the app asks of the page, which reads it every 500 ms: [stops] grows by one at each stop asked (the automatic
/// stop now, "the other device signed in" later), [remaining] is the countdown of the bar, [kept] after "Keep sending"
class LightSendControl {
  int stops = 0;
  Duration? remaining;
  bool kept = false;

  /// Asks the element to stop
  void stop() => stops++;

  Map<String, Object?> toJson() => {'stop': stops, 'remaining': remaining?.inSeconds, 'keep': kept};
}

/// The generated media of one sending: [page] (from [loadLightSendPage]), [light] written as light.json, and [source]
/// served as `file`, or [data], a file built in memory and never written to disk (a settings file sent by light, lot
/// VQ6-SETTINGS-LIGHT). The events the page posts come out of [onEvent]; anything else posted is refused.
class LightSendSession implements GeneratedMedia, GeneratedMediaSink {
  LightSendSession({
    required this.id,
    required this._page,
    required Map<String, Object?> light,
    this.source,
    this.data,
    required this.control,
    required this.onEvent,
  }) : assert((source == null) != (data == null)),
       _light = Uint8List.fromList(utf8.encode(jsonEncode(light)));

  final String id;
  final Map<String, Uint8List> _page;
  final Uint8List _light;

  /// The file to send, on this device
  final File? source;

  /// Or the bytes to send, held in memory only
  final Uint8List? data;
  final LightSendControl control;
  final void Function(LightSendEvent event) onEvent;

  static const _noStore = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'};

  @override
  GeneratedFile? file(String name) {
    switch (name) {
      case 'file':
        final bytes = data;
        if (bytes != null) {
          return GeneratedFile(bytes, 'application/octet-stream', headers: _noStore);
        }
        return GeneratedFile.disk(source!, 'application/octet-stream', headers: _noStore);
      case 'light.json':
        return GeneratedFile(_light, splatViewerContentType(name), headers: _noStore);
      case 'control':
        return GeneratedFile(
          Uint8List.fromList(utf8.encode(jsonEncode(control.toJson()))),
          splatViewerContentType('control.json'),
          headers: _noStore,
        );
    }
    final bytes = _page[name];
    if (bytes == null) {
      return null;
    }
    return GeneratedFile(
      bytes,
      splatViewerContentType(name),
      headers: {
        ..._noStore,
        if (name == 'index.html') 'Content-Security-Policy': lightSendCsp,
        if (name == 'index.html') 'Referrer-Policy': 'no-referrer',
      },
    );
  }

  @override
  bool received(String name, Uint8List body) {
    if (name != 'events') {
      return false;
    }
    try {
      final json = jsonDecode(utf8.decode(body));
      if (json is Map<String, Object?>) {
        final event = LightSendEvent.parse(json);
        if (event != null) {
          onEvent(event);
        }
      }
    } on FormatException {
      // A post that is not JSON is dropped: the page goes on
    }
    return true;
  }
}
