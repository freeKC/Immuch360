// One reception by light (lot VQ3-ANDROID-RX, plan of 20 December 2026; plan of 17 December, D6, D9, D10, D21): the
// camera films a screen that sends, VORQALUX's library reads it, the user says Receive or Refuse, the file is checked,
// then it lands. Platform free: the receive page of every platform drives this, with the camera and the landing of its
// platform (LightCameraApi, [LightLandingTarget]) and the library's receiver ([LightReceiveStore]).
//
// What it holds to:
// * nothing of a file is written before the user's Receive (the library's manual consent, D9);
// * an offer over [lightReceiveMaxFileSize] (100 MiB) is refused; the free space of the store is checked first against
//   lightReceiveDiskNeeded of the offer's size (what the library itself needs, it refuses a consent over it), so the
//   user learns it before Receive rather than at the end;
// * a program or an installer is named as such on the offer (D21);
// * an interrupted reception is offered again by the library as resumable: the offer says how far it went;
// * sessions older than [lightReceiveKeepSessions] are deleted when a reception starts;
// * after the check, the file is moved out by its content (light_receive_landing.dart) and its session deleted;
// * in settings mode (lot VQ6-SETTINGS-LIGHT: Restore settings, Receive by light) nothing lands: the checked file is
//   read into memory, its session deleted, and the page opens it with the code it showed; an offer larger than a
//   settings file is refused.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:logging/logging.dart';

final _log = Logger('LightReceive');

/// The library's store, in the app's support folder
const lightReceiveStoreFolder = 'vorqalux-rx';

/// How long an unfinished reception is kept for its sender to come back
const lightReceiveKeepSessions = Duration(days: 7);

/// How long the camera looks before the page gives its hints
const lightReceiveHintsAfter = Duration(seconds: 15);

/// From this thermal status on (Android's PowerManager.THERMAL_STATUS_MODERATE), the page says the phone is warm
const lightReceiveWarmStatus = 2;

/// How long a start waits for a stop of the same camera still in progress: the camera answers busy until its last
/// capture is released, and Android stops it off the main thread in up to about 3 s
const lightReceiveStopWait = Duration(seconds: 4);

/// The stop in progress of each camera, for the next start to wait for (a page closed then opened again at once)
final _cameraStops = Expando<Future<void>>('light camera stops');

/// The receiver's calls a reception makes: [LightReceiver] of immuch_vorqalux, a fake in the tests
abstract interface class LightReceiverPort {
  int get handle;
  LightOffer? pendingOffer();
  void confirm(Uint8List sessionId);
  LightProgress progress();
  Future<LightResult> finalize();
  String? finalPath();
  Future<void> destroy();
}

/// The library's store: a receiver opened on it, and its sessions when none is open
abstract interface class LightReceiveStore {
  Future<LightReceiverPort> open(String storeRoot);
  Future<List<LightStoredSession>> sessions(String storeRoot);
  Future<void> deleteSession(String storeRoot, Uint8List sessionId);
}

/// [LightReceiveStore] of VORQALUX's library
class LibraryLightReceiveStore implements LightReceiveStore {
  const LibraryLightReceiveStore();

  @override
  Future<LightReceiverPort> open(String storeRoot) async =>
      LibraryLightReceiver(await LightReceiver.open(storeRoot: storeRoot));

  @override
  Future<List<LightStoredSession>> sessions(String storeRoot) async =>
      LightStoredSession.listOf(await LightReceiver.sessions(storeRoot));

  @override
  Future<void> deleteSession(String storeRoot, Uint8List sessionId) =>
      LightReceiver.deleteSession(storeRoot, sessionId);
}

/// [LightReceiverPort] of VORQALUX's library; [receiver] for the computers' frames and the tests
class LibraryLightReceiver implements LightReceiverPort {
  LibraryLightReceiver(this._receiver);

  final LightReceiver _receiver;

  LightReceiver get receiver => _receiver;

  @override
  int get handle => _receiver.handle;

  @override
  LightOffer? pendingOffer() => _receiver.pendingOffer();

  @override
  void confirm(Uint8List sessionId) => _receiver.confirm(sessionId);

  @override
  LightProgress progress() => _receiver.progress();

  @override
  Future<LightResult> finalize() => _receiver.finalize();

  @override
  String? finalPath() => _receiver.finalPath();

  @override
  Future<void> destroy() => _receiver.destroy();
}

/// A session the store keeps (vqrx_sessions_json)
class LightStoredSession {
  const LightStoredSession({
    required this.id,
    required this.name,
    required this.fileSize,
    required this.verifiedBytes,
    required this.finalized,
    this.modified,
  });

  final Uint8List id;
  final String name;
  final int fileSize;
  final int verifiedBytes;
  final bool finalized;

  /// The last write of its journal
  final DateTime? modified;

  /// The sessions of the library's listing; an entry it cannot read is left out
  static List<LightStoredSession> listOf(Object? json) {
    final sessions = json is Map ? json['sessions'] : null;
    if (sessions is! List) {
      return const [];
    }
    final out = <LightStoredSession>[];
    for (final entry in sessions) {
      if (entry is! Map) {
        continue;
      }
      final id = lightSessionIdOf(entry['manifest_id']);
      if (id == null) {
        continue;
      }
      final modified = entry['last_modified_unix_ms'];
      out.add(
        LightStoredSession(
          id: id,
          name: '${entry['safe_name'] ?? ''}',
          fileSize: (entry['file_size'] as num?)?.toInt() ?? 0,
          verifiedBytes: (entry['verified_bytes'] as num?)?.toInt() ?? 0,
          finalized: entry['finalized'] == true,
          modified: modified is num ? DateTime.fromMillisecondsSinceEpoch(modified.toInt(), isUtc: true) : null,
        ),
      );
    }
    return out;
  }
}

/// The 32 bytes of a session id written in hexadecimal, null for anything else
Uint8List? lightSessionIdOf(Object? hex) {
  if (hex is! String || hex.length != 64) {
    return null;
  }
  final bytes = Uint8List(32);
  for (var i = 0; i < 32; i++) {
    final value = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    if (value == null) {
      return null;
    }
    bytes[i] = value;
  }
  return bytes;
}

String _hex(Uint8List bytes) => bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

/// Where a reception stands
enum LightReceivePhase {
  /// The library opens, the camera starts
  starting,

  /// The camera permission was refused
  permissionDenied,

  /// No back camera
  noCamera,

  /// The camera could not film (see [LightReceiveSession.cameraStatus]) or the library could not open
  cameraFailed,

  /// The camera films, nothing is offered (or the user refused the offer)
  searching,

  /// A file is offered: Receive or Refuse
  offer,

  /// Receiving, after the user's Receive
  receiving,

  /// Every byte came: the library checks the file, then it lands
  checking,

  /// The file is in its place ([LightReceiveSession.landed])
  landed,

  /// The file did not pass its check, or could not land ([LightReceiveSession.failure])
  failed,
}

/// Why an offer cannot be received
enum LightOfferBlock {
  /// Over [lightReceiveMaxFileSize]
  tooLarge,

  /// The store's drive has less free space than lightReceiveDiskNeeded of its size
  noSpace,

  /// In settings mode: larger than a settings file can be ([settingsLightMaxBytes])
  notSettings,
}

/// Why a reception failed
enum LightReceiveFailure { notVerified, landingRefused, landingFailed }

/// An offer as the page shows it
class LightReceiveOffer {
  const LightReceiveOffer({
    required this.offer,
    required this.needed,
    required this.free,
    required this.block,
    required this.resumedBytes,
  });

  final LightOffer offer;

  /// What the library needs on disk for it: lightReceiveDiskNeeded(size)
  final int needed;

  /// The free space of the store's drive, null when the system does not say
  final int? free;
  final LightOfferBlock? block;

  /// How much of it an interrupted reception had checked, for a resumable offer
  final int? resumedBytes;

  String get name => offer.name;
  int get size => offer.fileSize;
  bool get executable => lightReceiveIsExecutable(offer.name);
  bool get resumable => offer.resumable;
  bool get canReceive => block == null;
}

/// The block of an offer of [size] bytes on a drive of [free] bytes (null: unknown, not blocked)
LightOfferBlock? lightOfferBlockOf(int size, int? free) {
  if (size > lightReceiveMaxFileSize) {
    return LightOfferBlock.tooLarge;
  }
  if (free != null && free < lightReceiveDiskNeeded(size)) {
    return LightOfferBlock.noSpace;
  }
  return null;
}

/// One reception, from the camera to the landed file
class LightReceiveSession extends ChangeNotifier {
  LightReceiveSession({
    required this.store,
    required this.camera,
    required this.landing,
    required this.storeRoot,
    required this.freeBytes,
    DateTime Function()? now,
    this.tick = const Duration(milliseconds: 200),
  }) : _now = now ?? DateTime.now;

  final LightReceiveStore store;
  final LightCameraApi camera;
  final LightLandingTarget landing;
  final String storeRoot;
  final Future<int?> Function(String path) freeBytes;
  final DateTime Function() _now;
  final Duration tick;

  /// Settings mode, set by the page before [start]: nothing lands, the checked file is read into [receivedText]
  bool settings = false;

  LightReceivePhase _phase = LightReceivePhase.starting;
  LightReceivePhase get phase => _phase;

  LightCameraStart? _cameraStart;

  /// What the camera chose, once started
  LightCameraStart? get cameraStart => _cameraStart;
  LightCameraStatus? _cameraStatus;
  LightCameraStatus? get cameraStatus => _cameraStatus;

  LightReceiveOffer? _offer;

  /// The offer waiting for Receive or Refuse, then the one being received
  LightReceiveOffer? get offer => _offer;

  LightProgress? _progress;
  LightProgress? get progress => _progress;

  bool _hints = false;

  /// Nothing read for [lightReceiveHintsAfter]: the page gives its hints
  bool get showHints => _hints;

  bool _warm = false;

  /// The phone is warm (thermal status [lightReceiveWarmStatus] or more)
  bool get warm => _warm;

  double? _rate;

  /// Checked bytes a second, over the last seconds
  double? get rate => _rate;

  LightLanded? _landed;
  LightLanded? get landed => _landed;
  LightReceivedType? _landedType;
  LightReceivedType? get landedType => _landedType;

  LightReceiveFailure? _failure;
  LightReceiveFailure? get failure => _failure;

  String? _receivedText;

  /// In settings mode, the checked file, read into memory and never landed (the phase is then landed)
  String? get receivedText => _receivedText;

  /// The camera read something of a signal: a symbol or a session (the settings mode hides its code from then on)
  bool get readSomething => _readSomething;

  LightReceiverPort? _receiver;
  Timer? _timer;
  bool _cameraOn = false;
  bool _busy = false;
  bool _closed = false;

  /// The app is not in the foreground ([pause]); [_restartAtResume]: the camera starts again at [resume]
  bool _background = false;
  bool _restartAtResume = false;
  bool _consented = false;
  bool _readSomething = false;
  DateTime? _searchSince;
  int _ticks = 0;
  final _refused = <String>{};
  final _stored = <String, LightStoredSession>{};
  final _samples = <(DateTime, int)>[];

  void _set(LightReceivePhase phase) {
    _phase = phase;
    if (!_closed) {
      notifyListeners();
    }
  }

  /// Deletes the old sessions, opens the library's store, then the camera
  Future<void> start() async {
    await _purge();
    if (_closed) {
      return;
    }
    if (!await camera.hasPermission() && !await camera.requestPermission()) {
      _set(LightReceivePhase.permissionDenied);
      return;
    }
    try {
      _receiver = await store.open(storeRoot);
    } catch (error) {
      // A library that cannot open its store is said as a camera that cannot film: nothing to receive with
      _log.warning('The light transfer library did not open its store: $error');
      _set(LightReceivePhase.cameraFailed);
      return;
    }
    if (_closed) {
      await _receiver?.destroy();
      return;
    }
    await _startCamera();
  }

  /// The camera on the receiver, then a look at the library at each [tick]; what the receiver checked is kept, so a
  /// camera started again after a loss goes on with the reception where it was
  Future<void> _startCamera() async {
    // A page closed just before may still be stopping the camera
    await _stopInProgress();
    final receiver = _receiver;
    if (_closed || receiver == null) {
      return;
    }
    if (_background) {
      _restartAtResume = true;
      return;
    }
    final started = await camera.start(receiver.handle);
    if (_closed || _background) {
      // The page was left, or the app sent to the background, while the camera opened: it is stopped here (close()
      // found it off and closed the receiver; in the background it starts again at resume, also when the app comes
      // back while that stop still runs: the restart waits for it)
      if (!_closed) {
        _restartAtResume = true;
      }
      if (started.status == LightCameraStatus.started) {
        await _stop();
      }
      return;
    }
    _cameraStatus = started.status;
    if (started.status != LightCameraStatus.started) {
      _log.info('The camera did not start: ${started.status.name}');
      final retry = started.status == LightCameraStatus.busy || started.status == LightCameraStatus.failed;
      if (!retry) {
        await _release();
      }
      _set(switch (started.status) {
        LightCameraStatus.permissionDenied => LightReceivePhase.permissionDenied,
        LightCameraStatus.noCamera => LightReceivePhase.noCamera,
        _ => LightReceivePhase.cameraFailed,
      });
      return;
    }
    _cameraOn = true;
    _cameraStart = started;
    _log.info(
      'Camera ${started.width}x${started.height} at ${started.fps} fps, preview ${started.previewWidth}x'
      '${started.previewHeight}, slow ${started.slow}, manual exposure ${started.manualExposure}',
    );
    _searchSince = _now();
    _samples.clear();
    _set(
      _consented
          ? LightReceivePhase.receiving
          : _offer != null
          ? LightReceivePhase.offer
          : LightReceivePhase.searching,
    );
    _timer = Timer.periodic(tick, (_) => unawaited(_step()));
  }

  /// The camera could not film (taken by another app, failed, or lost meanwhile): [retry] starts it again
  bool get canRetry => !_closed && _phase == LightReceivePhase.cameraFailed && _receiver != null;

  /// The user's Retry: the camera started again on the same receiver
  Future<void> retry() async {
    if (!canRetry) {
      return;
    }
    _set(LightReceivePhase.starting);
    await _startCamera();
  }

  /// The app left the foreground: the camera and the timer stop (Android takes the camera from an app in the
  /// background anyway), the receiver keeps what it checked; [resume] starts the camera again
  Future<void> pause() async {
    if (_closed || _background) {
      return;
    }
    _background = true;
    _restartAtResume = _cameraOn || canRetry;
    _timer?.cancel();
    _timer = null;
    await _stopCamera();
  }

  /// The app is in the foreground again: the camera stopped by [pause], or lost meanwhile, starts again by itself, once
  Future<void> resume() async {
    if (_closed || !_background) {
      return;
    }
    _background = false;
    if (!_restartAtResume) {
      return;
    }
    _restartAtResume = false;
    _set(LightReceivePhase.starting);
    await _startCamera();
  }

  /// Why the camera stopped filming by itself, null while it films (or where the platform does not say)
  Future<LightCameraStatus?> _lost() async {
    try {
      return await camera.lost();
    } catch (error) {
      _log.fine('The camera does not say whether it still films: $error');
      return null;
    }
  }

  /// The camera stopped filming by itself: it is released and the timer stops; the receiver, the offer and the consent
  /// stay for [retry] or the return to the foreground
  Future<void> _lose(LightCameraStatus status) async {
    _log.info('The camera stopped filming: ${status.name}');
    _timer?.cancel();
    _timer = null;
    await _stopCamera();
    _cameraStatus = status;
    _set(LightReceivePhase.cameraFailed);
  }

  Future<void> _purge() async {
    List<LightStoredSession> sessions;
    try {
      sessions = await store.sessions(storeRoot);
    } catch (error) {
      _log.info('The sessions of the light transfer could not be listed: $error');
      return;
    }
    final now = _now();
    for (final session in sessions) {
      final modified = session.modified;
      if (modified != null && now.difference(modified) > lightReceiveKeepSessions) {
        try {
          await store.deleteSession(storeRoot, session.id);
        } catch (error) {
          _log.info('An old session of the light transfer could not be deleted: $error');
        }
      } else {
        _stored[_hex(session.id)] = session;
      }
    }
  }

  /// One look at the library: the offer, the progress, the end; the hints and the warmth
  Future<void> _step() async {
    final receiver = _receiver;
    if (_busy || _closed || receiver == null) {
      return;
    }
    _busy = true;
    final before = _shown();
    try {
      _ticks++;
      final lost = await _lost();
      if (lost != null && _cameraOn && !_closed) {
        await _lose(lost);
        return;
      }
      final progress = receiver.progress();
      _progress = progress;
      if (progress.symbolsUseful > 0 || progress.hasSession) {
        _readSomething = true;
      }
      if (!_consented) {
        await _lookForOffer(receiver);
      } else {
        _measure(progress);
        if (progress.complete) {
          await _complete(receiver);
          return;
        }
      }
      final since = _searchSince;
      final hints = !_readSomething && since != null && _now().difference(since) >= lightReceiveHintsAfter;
      if (hints != _hints) {
        _hints = hints;
      }
      if (_ticks % 25 == 1) {
        _warm = await camera.thermalStatus() >= lightReceiveWarmStatus;
      }
      // Told only when something shown changed: the page is not built again at every look
      if (!_closed && _shown() != before) {
        notifyListeners();
      }
    } catch (error) {
      _log.warning('The light reception stopped: $error');
      _failure = LightReceiveFailure.notVerified;
      await _stopCamera();
      _set(LightReceivePhase.failed);
    } finally {
      _busy = false;
    }
  }

  /// What the page shows of this reception, to tell it only when that changes
  Object _shown() => (_phase, _offer, _progress?.verifiedBytes, _hints, _warm, _rate?.round(), _readSomething);

  Future<void> _lookForOffer(LightReceiverPort receiver) async {
    final pending = receiver.pendingOffer();
    if (pending == null) {
      return;
    }
    _readSomething = true;
    final id = _hex(pending.sessionId);
    if (_refused.contains(id)) {
      return;
    }
    final current = _offer;
    if (current != null && _hex(current.offer.sessionId) == id && _phase == LightReceivePhase.offer) {
      return;
    }
    _offer = await _viewOf(pending);
    _set(LightReceivePhase.offer);
  }

  Future<LightReceiveOffer> _viewOf(LightOffer offer) async {
    int? free;
    try {
      // The library made the store when it opened
      free = await freeBytes(storeRoot);
    } catch (error) {
      _log.info('The free space of the light store could not be read: $error');
    }
    final stored = offer.resumable ? _stored[_hex(offer.sessionId)] : null;
    return LightReceiveOffer(
      offer: offer,
      needed: lightReceiveDiskNeeded(offer.fileSize),
      free: free,
      block: settings && offer.fileSize > settingsLightMaxBytes
          ? LightOfferBlock.notSettings
          : lightOfferBlockOf(offer.fileSize, free),
      resumedBytes: stored?.verifiedBytes,
    );
  }

  /// The user's Receive: the free space checked again, then the library's consent
  Future<void> receive() async {
    final receiver = _receiver;
    final current = _offer;
    if (receiver == null || current == null || _phase != LightReceivePhase.offer || !current.canReceive) {
      return;
    }
    final fresh = await _viewOf(current.offer);
    // Closed, refused, or already received by a first tap (the phase is then receiving, and never offer again)
    if (_closed || _phase != LightReceivePhase.offer) {
      return;
    }
    // The consent goes only to the offer the library still holds: the sender may have stopped meanwhile
    final pending = receiver.pendingOffer();
    if (pending == null || _hex(pending.sessionId) != _hex(current.offer.sessionId)) {
      if (identical(_offer, current)) {
        _offer = null;
        _set(LightReceivePhase.searching);
      }
      return;
    }
    if (!fresh.canReceive) {
      _offer = fresh;
      _set(LightReceivePhase.offer);
      return;
    }
    receiver.confirm(current.offer.sessionId);
    _consented = true;
    _offer = fresh;
    _samples.clear();
    _set(LightReceivePhase.receiving);
  }

  /// The user's Refuse: this offer is not shown again in this reception
  void refuse() {
    final current = _offer;
    if (current == null || _phase != LightReceivePhase.offer) {
      return;
    }
    _refused.add(_hex(current.offer.sessionId));
    _offer = null;
    _set(LightReceivePhase.searching);
  }

  void _measure(LightProgress progress) {
    final now = _now();
    _samples.add((now, progress.verifiedBytes));
    while (_samples.length > 2 && now.difference(_samples.first.$1) > const Duration(seconds: 3)) {
      _samples.removeAt(0);
    }
    final first = _samples.first;
    final span = now.difference(first.$1).inMilliseconds;
    _rate = span >= 500 ? (progress.verifiedBytes - first.$2) * 1000 / span : _rate;
  }

  Future<void> _complete(LightReceiverPort receiver) async {
    _set(LightReceivePhase.checking);
    _timer?.cancel();
    await _stopCamera();
    final offer = _offer!.offer;
    final result = await receiver.finalize();
    final path = result.passed ? receiver.finalPath() : null;
    if (path == null) {
      _log.warning('The received file did not pass its check: result ${result.status}');
      _failure = LightReceiveFailure.notVerified;
      await _release();
      _set(LightReceivePhase.failed);
      return;
    }
    final file = File(path);
    if (settings) {
      await _readSettings(receiver, offer, file);
      return;
    }
    final type = await lightReceivedTypeOfFile(file);
    final landed = await landing.land(file, name: lightLandingName(offer.name, type), type: type);
    _log.info('A file received by light, ${type.kind.name}, landed: ${landed.status.name}');
    await _release();
    if (landed.status != LightLandStatus.landed) {
      // The session stays in the store (deleted after [lightReceiveKeepSessions]): the file is not lost yet
      _failure = landed.status == LightLandStatus.permissionDenied
          ? LightReceiveFailure.landingRefused
          : LightReceiveFailure.landingFailed;
      _set(LightReceivePhase.failed);
      return;
    }
    try {
      await store.deleteSession(storeRoot, offer.sessionId);
    } catch (error) {
      _log.info('The session of a landed file could not be deleted: $error');
    }
    _landed = landed;
    _landedType = type;
    _set(LightReceivePhase.landed);
  }

  /// Settings mode: the checked file read into memory, then its session and the file itself deleted; nothing lands
  Future<void> _readSettings(LightReceiverPort receiver, LightOffer offer, File file) async {
    String? text;
    try {
      text = await file.readAsString();
    } catch (error) {
      _log.warning('The settings received by light could not be read: ${error.runtimeType}');
    }
    await _release();
    try {
      await store.deleteSession(storeRoot, offer.sessionId);
    } catch (error) {
      _log.info('The session of the settings received by light could not be deleted: $error');
    }
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (error) {
      _log.info('The settings file received by light could not be deleted from the store: ${error.runtimeType}');
    }
    if (text == null) {
      _failure = LightReceiveFailure.notVerified;
      _set(LightReceivePhase.failed);
      return;
    }
    _log.info('Settings received by light: ${text.length} characters, kept in memory only');
    _receivedText = text;
    _set(LightReceivePhase.landed);
  }

  Future<void> _stopCamera() async {
    if (!_cameraOn) {
      return;
    }
    _cameraOn = false;
    // Its preview texture goes with it
    _cameraStart = null;
    await _stop();
  }

  /// Stops the camera (its error only logged); the next start of the same camera waits for this
  Future<void> _stop() {
    final stopping = _stopQuietly();
    _cameraStops[camera] = stopping;
    return stopping;
  }

  Future<void> _stopQuietly() async {
    try {
      await camera.stop();
    } catch (error) {
      _log.info('The camera did not stop cleanly: $error');
    }
  }

  Future<void> _stopInProgress() async {
    final stopping = _cameraStops[camera];
    if (stopping == null) {
      return;
    }
    await stopping.timeout(
      lightReceiveStopWait,
      onTimeout: () => _log.info('The camera still stops after ${lightReceiveStopWait.inSeconds} s: started anyway'),
    );
  }

  Future<void> _release() async {
    final receiver = _receiver;
    _receiver = null;
    if (receiver != null) {
      try {
        await receiver.destroy();
      } catch (error) {
        _log.info('The light receiver did not close cleanly: $error');
      }
    }
  }

  /// Stops the camera and closes the library's store: an unfinished reception resumes at the next one
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    _timer?.cancel();
    await _stopCamera();
    await _release();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
