// The receiving core of the light transfer: VORQALUX's C library libvorqalux_rx (ABI 3.0) through dart:ffi. The only
// file of the app that sees its bindings (bindings.g.dart).
//
// Dart owns the sessions. A receiver is opened with a store folder, a maximum file size that is always passed (100 MiB
// at most, never 0, which would be the engine's own 100 GiB) and a disk budget. The calls the header says block
// (vqrx_open, vqrx_pause, vqrx_finalize, vqrx_destroy) and those that walk the store (the list of sessions, the
// deletion of one) run on one long lived worker isolate; the others return at once and run where they are called. A
// receiver crosses isolates and threads as its integer handle: the camera thread of a later lot hands its frames to
// the library itself, on Android through com.vorqalux.sdk.internal.RxNative of the same library and the same handles.
//
// The whole of it is built in only when the build passes --dart-define=IMMUCH360_LIGHT_LINK=true (the GitHub builds,
// with the switch of the build hook, see README.md): without it every entry below stops at [lightLinkBuilt], so that
// the compiler leaves the bindings and their loading out of the app. A library that is missing, cannot load or has
// another ABI is reported as [LightLinkStatus.notLoaded] or [LightLinkStatus.abiMismatch], never a crash.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:immuch_vorqalux/src/bindings.g.dart' as vq;

/// Whether this build carries the light transfer: --dart-define=IMMUCH360_LIGHT_LINK=true, off by default
const bool lightLinkBuilt = bool.fromEnvironment('IMMUCH360_LIGHT_LINK');

/// The ABI this file was written for, checked at load (vqrx_check_abi)
const lightLinkAbiMajor = 3;
const lightLinkAbiMinor = 0;

/// The largest file the app receives by light, always passed to the library (D6 of the plan: the largest round trip
/// ever carried, in software)
const lightReceiveMaxFileSize = 100 * 1024 * 1024;

/// What the library needs on disk for a file of [fileSize] bytes: the file and its temporary data, at most 1.5 times
/// the file and 64 MiB (temp_cap_for of VORQALUX's receiver, which refuses a confirmation over the budget)
int lightReceiveDiskNeeded(int fileSize) => fileSize + fileSize + fileSize ~/ 2 + 64 * 1024 * 1024;

/// Whether the light transfer can run in this app
enum LightLinkStatus {
  /// Built in, loaded, and of the ABI this file was written for
  available,

  /// Not built in: a build without the switch (the store builds)
  notBuilt,

  /// Built in, but the library is missing or could not load (iOS until its lot, or a broken package)
  notLoaded,

  /// The library answers with another ABI than [lightLinkAbiMajor].[lightLinkAbiMinor]
  abiMismatch,
}

/// The status of the light transfer in this app, from vqrx_check_abi. [checkAbi] stands for the library in tests
LightLinkStatus lightLinkStatus({@visibleForTesting int Function(int major, int minMinor)? checkAbi}) {
  if (!lightLinkBuilt) {
    return LightLinkStatus.notBuilt;
  }
  return lightLinkStatusOf(checkAbi ?? vq.vqrx_check_abi);
}

/// The address of vqrx_submit_frame in the library this app loaded, for a camera that hands its frames to the library
/// on its own thread without linking it (the iPhone's Runner/Core/LightCapture.swift, lot VQ5-IOS-RX): the handles of
/// the receivers opened here are valid there, and the library stays loaded as long as the app runs. An
/// [UnsupportedError] in a build without the light transfer, or when the library is missing or of another ABI
int lightSubmitFrameAddress({@visibleForTesting LightLinkStatus Function()? status}) {
  _ensureBuilt();
  _ensureAvailable((status ?? lightLinkStatus)());
  return Native.addressOf<NativeFunction<vq.vq_status Function(vq.vqrx_receiver, Pointer<vq.vqrx_frame>)>>(
    vq.vqrx_submit_frame,
  ).address;
}

/// [lightLinkStatus] without the build switch, for the tests of a build that has it off
@visibleForTesting
LightLinkStatus lightLinkStatusOf(int Function(int major, int minMinor) checkAbi) {
  try {
    return checkAbi(lightLinkAbiMajor, lightLinkAbiMinor) == vq.VQ_OK
        ? LightLinkStatus.available
        : LightLinkStatus.abiMismatch;
    // A @Native function whose asset is missing throws an ArgumentError at its first call, a library that cannot load
    // an error of its own: both mean "not here"
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return LightLinkStatus.notLoaded;
  }
}

/// A call of the library that failed: [code] is the status of vorqalux.h (VQ_E_*), [message] the library's own text
/// (in French, not to be shown: the app maps the codes to its own words)
class LightLinkException implements Exception {
  const LightLinkException(this.operation, this.code, [this.message = '']);

  final String operation;
  final int code;
  final String message;

  @override
  String toString() => 'LightLinkException: $operation returned $code${message.isEmpty ? '' : ' ($message)'}';
}

/// A file a sender offers, waiting for the user's consent (vqrx_offer)
class LightOffer {
  const LightOffer({
    required this.sessionId,
    required this.fileSha256,
    required this.fileSize,
    required this.chunkCount,
    required this.name,
    required this.resumable,
  });

  /// The id of the sender's manifest, given back to [LightReceiver.confirm]
  final Uint8List sessionId;
  final Uint8List fileSha256;
  final int fileSize;
  final int chunkCount;

  /// The name the sender gives, made safe by the library: never a path
  final String name;

  /// A session of this store that was interrupted: confirming resumes it
  final bool resumable;
}

/// Where a reception stands (vqrx_progress_info)
class LightProgress {
  const LightProgress({
    required this.state,
    required this.flags,
    required this.chunkCount,
    required this.chunksVerified,
    required this.fileSize,
    required this.verifiedBytes,
    required this.symbolsNeeded,
    required this.symbolsUseful,
    required this.framesSubmitted,
    required this.framesAccepted,
    required this.framesProcessed,
  });

  /// VQRX_STATE_* of vorqalux.h, an open list
  final int state;
  final int flags;
  final int chunkCount;
  final int chunksVerified;
  final int fileSize;
  final int verifiedBytes;
  final int symbolsNeeded;
  final int symbolsUseful;
  final int framesSubmitted;
  final int framesAccepted;
  final int framesProcessed;

  bool get hasSession => flags & vq.VQRX_PROGRESS_HAS_SESSION != 0;
  bool get finished => flags & vq.VQRX_PROGRESS_FINISHED != 0;
  bool get complete => state == vq.VQRX_STATE_COMPLETE;
}

/// How a reception ended (vqrx_result)
class LightResult {
  const LightResult({required this.status, required this.fileSize, required this.sha256, required this.sessionId});

  /// VQRX_RESULT_* of vorqalux.h
  final int status;
  final int fileSize;
  final Uint8List sha256;
  final Uint8List sessionId;

  /// The file was rebuilt and its SHA-256, read again on disk, is the one the sender announced
  bool get passed => status == vq.VQRX_RESULT_PASS;
}

/// The values of vqrx_config an [LightReceiver.open] passes, apart from the folder: manual consent, the maximum file
/// size and the disk budget. A maximum of 0 (the engine's 100 GiB) or above [lightReceiveMaxFileSize] is refused
@visibleForTesting
({int consent, int maxFileSize, int diskBudget}) lightReceiverConfig({
  int maxFileSize = lightReceiveMaxFileSize,
  int? diskBudget,
}) {
  if (maxFileSize <= 0 || maxFileSize > lightReceiveMaxFileSize) {
    throw ArgumentError.value(maxFileSize, 'maxFileSize', 'between 1 and $lightReceiveMaxFileSize bytes');
  }
  final budget = diskBudget ?? lightReceiveDiskNeeded(maxFileSize);
  if (budget <= 0) {
    throw ArgumentError.value(diskBudget, 'diskBudget', 'more than 0 bytes');
  }
  return (consent: vq.VQRX_CONSENT_MANUAL, maxFileSize: maxFileSize, diskBudget: budget);
}

/// A receiving session of the library on a store folder: frames in, an offer, the user's consent, a file out
class LightReceiver {
  LightReceiver._(this.handle, this.storeRoot);

  /// The library's handle, an integer valid on any thread and in any isolate
  final int handle;
  final String storeRoot;

  Pointer<vq.vqrx_frame>? _frame;
  Pointer<Uint8> _plane = nullptr;
  int _planeCapacity = 0;
  bool _destroyed = false;

  /// Opens the store [storeRoot] (created when missing) and starts the library's receiving threads. [maxFileSize] is
  /// always passed, 100 MiB unless a test asks for less; [diskBudget] is the most one session may take on disk, by
  /// default what a file of [maxFileSize] needs (vorqalux.h: required, per session). A library that is not there or
  /// has another ABI is an [UnsupportedError] here, before anything is asked of it ([status] stands for
  /// [lightLinkStatus] in tests)
  static Future<LightReceiver> open({
    required String storeRoot,
    @visibleForTesting int maxFileSize = lightReceiveMaxFileSize,
    int? diskBudget,
    @visibleForTesting LightLinkStatus Function()? status,
  }) async {
    _ensureBuilt();
    _ensureAvailable((status ?? lightLinkStatus)());
    final config = lightReceiverConfig(maxFileSize: maxFileSize, diskBudget: diskBudget);
    final handle = await _LightWorker.run(() => _open(storeRoot, config));
    return LightReceiver._(handle, storeRoot);
  }

  /// Hands one luminance plane (8 bits a pixel) to the library, which copies it and returns at once:
  /// VQ_OK, VQ_SKIPPED, VQ_E_QUEUE_FULL (the frame is dropped and counted, not fatal) or VQ_E_PAUSED. Other codes
  /// throw. For the computers' and the tests' frames; Android's camera thread submits through RxNative
  int submitLuma(
    Uint8List luma, {
    required int width,
    required int height,
    int? rowStride,
    int? timestampNs,
    int? frameNumber,
    int droppedBefore = 0,
  }) {
    _ensureOpen();
    final frame = _frame ??= calloc<vq.vqrx_frame>();
    if (luma.length > _planeCapacity) {
      if (_plane != nullptr) {
        malloc.free(_plane);
      }
      _plane = malloc<Uint8>(luma.length);
      _planeCapacity = luma.length;
    }
    _plane.asTypedList(luma.length).setAll(0, luma);
    var present = 0;
    if (timestampNs != null) {
      present |= vq.VQRX_FRAME_HAS_TIMESTAMP;
    }
    if (frameNumber != null) {
      present |= vq.VQRX_FRAME_HAS_FRAME_NUMBER;
    }
    if (droppedBefore > 0) {
      present |= vq.VQRX_FRAME_HAS_DROPPED_BEFORE;
    }
    frame.ref
      ..struct_size = sizeOf<vq.vqrx_frame>()
      ..present = present
      ..width = width
      ..height = height
      ..pixel_format = vq.VQ_PIXEL_Y8
      ..row_stride = rowStride ?? width
      ..data = _plane
      ..len = luma.length
      ..timestamp_ns = timestampNs ?? 0
      ..frame_number = frameNumber ?? 0
      ..dropped_before = droppedBefore;
    final status = vq.vqrx_submit_frame(handle, frame);
    if (status < 0 && status != vq.VQ_E_QUEUE_FULL && status != vq.VQ_E_PAUSED) {
      throw _failure('vqrx_submit_frame', status);
    }
    return status;
  }

  /// The file a sender offers, waiting for consent, or null when none waits
  LightOffer? pendingOffer() {
    _ensureOpen();
    return using((arena) {
      final offer = arena<vq.vqrx_offer>()..ref.struct_size = sizeOf<vq.vqrx_offer>();
      final status = vq.vqrx_pending_offer(handle, offer);
      if (status == vq.VQ_NO_EVENT) {
        return null;
      }
      _check('vqrx_pending_offer', status);
      final ref = offer.ref;
      final nameBytes = <int>[];
      for (var i = 0; i < 256 && ref.name[i] != 0; i++) {
        nameBytes.add(ref.name[i] & 0xff);
      }
      return LightOffer(
        sessionId: _bytes(ref.session_id, 32),
        fileSha256: _bytes(ref.file_sha256, 32),
        fileSize: ref.file_size,
        chunkCount: ref.chunk_count,
        name: utf8.decode(nameBytes, allowMalformed: true),
        resumable: ref.flags & vq.VQRX_OFFER_RESUMABLE != 0,
      );
    });
  }

  /// The user's consent for the offer [sessionId]: nothing of a file is written in the store before it
  void confirm(Uint8List sessionId) {
    _ensureOpen();
    if (sessionId.length != 32) {
      throw ArgumentError.value(sessionId.length, 'sessionId', '32 bytes');
    }
    using((arena) {
      final id = arena<Uint8>(32)..asTypedList(32).setAll(0, sessionId);
      _check('vqrx_confirm', vq.vqrx_confirm(handle, id));
    });
  }

  LightProgress progress() {
    _ensureOpen();
    return using((arena) {
      final info = arena<vq.vqrx_progress_info>()..ref.struct_size = sizeOf<vq.vqrx_progress_info>();
      _check('vqrx_progress', vq.vqrx_progress(handle, info));
      final ref = info.ref;
      return LightProgress(
        state: ref.state,
        flags: ref.flags,
        chunkCount: ref.chunk_count,
        chunksVerified: ref.chunks_verified,
        fileSize: ref.file_size,
        verifiedBytes: ref.verified_bytes,
        symbolsNeeded: ref.symbols_needed,
        symbolsUseful: ref.symbols_useful,
        framesSubmitted: ref.frames_submitted,
        framesAccepted: ref.frames_accepted,
        framesProcessed: ref.frames_processed,
      );
    });
  }

  /// The library's full snapshot of the session (JSON)
  Map<String, Object?> snapshot() {
    _ensureOpen();
    final text = lightLinkReadString('vqrx_snapshot_json', (buffer, capacity, needed) {
      return vq.vqrx_snapshot_json(handle, buffer, capacity, needed);
    });
    return (jsonDecode(text) as Map).cast<String, Object?>();
  }

  /// Pauses the reception (the frames submitted meanwhile are refused and counted)
  Future<void> pause() async {
    _ensureOpen();
    final h = handle;
    await _LightWorker.run(() => _check('vqrx_pause', vq.vqrx_pause(h)));
  }

  void resume() {
    _ensureOpen();
    _check('vqrx_resume', vq.vqrx_resume(handle));
  }

  /// Ends the reception: the frames left are processed, and a complete file is published after its SHA-256 is read
  /// again on disk. Once only: later calls give the same result
  Future<LightResult> finalize() async {
    _ensureOpen();
    final h = handle;
    return _LightWorker.run(() => _finalize(h));
  }

  /// The path of the published file, or null when no file was published
  String? finalPath() {
    _ensureOpen();
    try {
      return lightLinkReadString('vqrx_final_path', (buffer, capacity, needed) {
        return vq.vqrx_final_path(handle, buffer, capacity, needed);
      });
    } on LightLinkException catch (error) {
      if (error.code == vq.VQ_E_NOT_COMPLETE) {
        return null;
      }
      rethrow;
    }
  }

  /// Closes the session and frees the store; an interrupted session resumes at the next open of the same store
  Future<void> destroy() async {
    if (_destroyed) {
      return;
    }
    _destroyed = true;
    final h = handle;
    try {
      await _LightWorker.run(() => _check('vqrx_destroy', vq.vqrx_destroy(h)));
    } finally {
      if (_frame != null) {
        calloc.free(_frame!);
        _frame = null;
      }
      if (_plane != nullptr) {
        malloc.free(_plane);
        _plane = nullptr;
        _planeCapacity = 0;
      }
    }
  }

  /// The sessions a store keeps (JSON), without a receiver
  static Future<Object?> sessions(String storeRoot) async {
    _ensureBuilt();
    _ensureAvailable(lightLinkStatus());
    final text = await _LightWorker.run(
      () => using((arena) {
        final root = _utf8(storeRoot, arena);
        return lightLinkReadString('vqrx_sessions_json', (buffer, capacity, needed) {
          return vq.vqrx_sessions_json(root.pointer, root.length, buffer, capacity, needed);
        });
      }),
    );
    return jsonDecode(text);
  }

  /// Deletes the session [sessionId] of a store, its published file included, while no receiver has the store open
  static Future<void> deleteSession(String storeRoot, Uint8List sessionId) async {
    if (sessionId.length != 32) {
      throw ArgumentError.value(sessionId.length, 'sessionId', '32 bytes');
    }
    _ensureBuilt();
    _ensureAvailable(lightLinkStatus());
    await _LightWorker.run(
      () => using((arena) {
        final root = _utf8(storeRoot, arena);
        final id = arena<Uint8>(32)..asTypedList(32).setAll(0, sessionId);
        _check('vqrx_delete_session', vq.vqrx_delete_session(root.pointer, root.length, id));
      }),
    );
  }

  void _ensureOpen() {
    if (_destroyed) {
      throw StateError('this receiver was destroyed');
    }
  }
}

void _ensureBuilt() {
  if (!lightLinkBuilt) {
    throw UnsupportedError('this build has no light transfer (IMMUCH360_LIGHT_LINK)');
  }
}

/// A library that is missing, cannot load or has another ABI: the same kind of error as a build without it
void _ensureAvailable(LightLinkStatus status) {
  if (status != LightLinkStatus.available) {
    throw UnsupportedError('the light transfer library is ${status.name}');
  }
}

int _open(String storeRoot, ({int consent, int maxFileSize, int diskBudget}) config) => using((arena) {
  final root = _utf8(storeRoot, arena);
  final cfg = arena<vq.vqrx_config>();
  cfg.ref
    ..struct_size = sizeOf<vq.vqrx_config>()
    ..consent = config.consent
    ..storage_root = root.pointer
    ..storage_root_len = root.length
    ..disk_budget = config.diskBudget
    ..max_file_size = config.maxFileSize
    ..advanced_json = nullptr
    ..advanced_json_len = 0;
  final out = arena<Uint64>();
  _check('vqrx_open', vq.vqrx_open(cfg, out));
  return out.value;
});

LightResult _finalize(int handle) => using((arena) {
  final result = arena<vq.vqrx_result>()..ref.struct_size = sizeOf<vq.vqrx_result>();
  _check('vqrx_finalize', vq.vqrx_finalize(handle, result));
  final ref = result.ref;
  return LightResult(
    status: ref.status,
    fileSize: ref.file_size,
    sha256: _bytes(ref.sha256, 32),
    sessionId: _bytes(ref.session_id, 32),
  );
});

({Pointer<Char> pointer, int length}) _utf8(String text, Arena arena) {
  final bytes = utf8.encode(text);
  final pointer = arena<Uint8>(bytes.length + 1);
  pointer.asTypedList(bytes.length).setAll(0, bytes);
  pointer[bytes.length] = 0;
  return (pointer: pointer.cast<Char>(), length: bytes.length);
}

Uint8List _bytes(Array<Uint8> array, int length) => Uint8List.fromList([for (var i = 0; i < length; i++) array[i]]);

/// An output string of the library, by its two calls: the size first, then the text (again if it grew between them).
/// The text read is the one the second call wrote: `*needed` always holds its size, NUL included, and a live snapshot
/// may be shorter than the size the first call gave
@visibleForTesting
String lightLinkReadString(
  String operation,
  int Function(Pointer<Char> buffer, int capacity, Pointer<Size> needed) call,
) {
  return using((arena) {
    final needed = arena<Size>();
    var status = call(nullptr, 0, needed);
    for (var attempt = 0; attempt < 4; attempt++) {
      if (status != vq.VQ_E_BUFFER_TOO_SMALL && status != vq.VQ_OK) {
        break;
      }
      final capacity = needed.value;
      final buffer = arena<Uint8>(capacity == 0 ? 1 : capacity);
      status = call(buffer.cast(), capacity, needed);
      if (status == vq.VQ_OK) {
        return _writtenText(buffer, capacity, needed.value);
      }
    }
    throw _failure(operation, status);
  });
}

/// The text of a successful call into [buffer] of [capacity] bytes: [needed] bytes with its NUL, never past the buffer
String _writtenText(Pointer<Uint8> buffer, int capacity, int needed) {
  final length = needed < capacity ? needed : capacity;
  return utf8.decode(buffer.asTypedList(length > 0 ? length - 1 : 0), allowMalformed: true);
}

void _check(String operation, int status) {
  if (status < 0) {
    throw _failure(operation, status);
  }
}

/// The failure of [operation], with the library's last message of this thread, read at once after the call
LightLinkException _failure(String operation, int status) {
  var message = '';
  try {
    message = using((arena) {
      final needed = arena<Size>();
      vq.vqrx_last_error_message(nullptr, 0, needed);
      final capacity = needed.value;
      if (capacity == 0) {
        return '';
      }
      final buffer = arena<Uint8>(capacity);
      if (vq.vqrx_last_error_message(buffer.cast(), capacity, needed) != vq.VQ_OK) {
        return '';
      }
      return _writtenText(buffer, capacity, needed.value);
    });
    // The message is a help, never a reason to lose the code
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {}
  return LightLinkException(operation, status, message);
}

/// [job] on the worker isolate of the blocking calls, its error given back as it was thrown
@visibleForTesting
Future<T> lightLinkOnWorker<T>(T Function() job) => _LightWorker.run(job);

/// The one long lived isolate of the blocking calls. Each job is a closure of integers and strings, run there
/// synchronously; its result or its error comes back on a port of its own, closed after the answer, so that nothing
/// keeps the calling isolate alive between jobs
class _LightWorker {
  static Future<SendPort>? _commands;

  static Future<T> run<T>(T Function() job) async {
    final commands = await (_commands ??= _spawn());
    final completer = Completer<T>();
    final reply = RawReceivePort();
    reply.handler = (Object? message) {
      reply.close();
      switch (message) {
        case (true, final Object? value):
          completer.complete(value as T);
        case (false, final Object error, final String stack):
          completer.completeError(error, StackTrace.fromString(stack));
      }
    };
    commands.send((job, reply.sendPort));
    return completer.future;
  }

  static Future<SendPort> _spawn() async {
    final completer = Completer<SendPort>();
    final ready = RawReceivePort();
    ready.handler = (Object? port) {
      ready.close();
      completer.complete(port! as SendPort);
    };
    await Isolate.spawn(_main, ready.sendPort, debugName: 'light link');
    return completer.future;
  }

  static void _main(SendPort ready) {
    final commands = RawReceivePort();
    commands.handler = (Object? message) {
      final (job, reply) = message! as (Object? Function(), SendPort);
      try {
        reply.send((true, job()));
        // Every failure goes back to the caller
        // ignore: avoid_catches_without_on_clauses
      } catch (error, stack) {
        try {
          // The error itself, so that the caller catches it by its type
          reply.send((false, error, '$stack'));
        } on ArgumentError {
          // An error holding something that cannot cross isolates comes back as its text
          reply.send((false, '$error', '$stack'));
        }
      }
    };
    ready.send(commands.sendPort);
  }
}
