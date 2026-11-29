// Whether the graphics driver of this Windows computer accepts the upscaling of mpv's d3d11vpp filter (NVIDIA RTX
// Video Super Resolution, else Intel Video Super Resolution), asked of mpv itself, never guessed from the card's name
// (video_picture.dart): a player of its own, outside the pool and muted, opens a clip of ten grey frames of 640 x 360
// (written to a folder of its own in the temporary folder, deleted after) with the filter set before the open, and
// reads what mpv says of it. mpv's VERBOSE line "NVIDIA RTX Super Resolution enabled." (or Intel's) means the driver
// took the vendor's extension; its WARN "Failed to enable ..." that it refused it; "Creating filter 'd3d11vpp' failed."
// that mpv could not make the filter at all (no Direct3D 11 video device). A clip the card's decoder did not decode
// (d3d11va) gives no answer: the filter takes the card's own frames. A lasting answer (accepted, or refused with mpv's
// reason) is kept with the card's model and driver version (gpuKeyOf), so the probe runs again after a driver update;
// an answer that may only hold for that time (no player, no answer, the clip not decoded) is kept for the session
// only, and asked again when the user turns the setting on. It runs when the user turns the setting on, and, the
// setting being on by default since 29 November 2026, in the background at the first video it suits when nothing is
// known for this card (a driver updated since). About a second of work for the graphics card, in the app's process:
// the card's key is written to the settings file before the driver is asked (VideoPictureStore.markProbing), so that
// a driver that takes the process down is read at the next start as a check that did not finish, kept for that card
// and driver, and not asked again by default (the user's own turn on asks again). A probe that takes longer than
// [DriverUpscalingProbe.limit] ends the same way, so the menu never waits on it for the whole session.
//
// The clip: libx264 at its slowest preset on FFmpeg's gradients source, its SEI and metadata taken out, made on
// 28 November 2026 for this probe (store/m2/video-enhance-2026-11-28/lot1-sharper-2026-11-28.md).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/gpu_decoders.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('DriverUpscalingProbe');

/// Why the probe found no upscaler, kept as [DriverProbeResult.reason] when mpv said nothing of its own; all but
/// [filter] are transientProbeReasons (video_picture.dart)
abstract final class DriverProbeReason {
  /// The card's decoder did not decode the clip (hwdec-current was not d3d11va)
  static const decoding = 'decoding';

  /// mpv said nothing of the filter within the probe's wait
  static const noAnswer = 'no-answer';

  /// mpv could not make the filter
  static const filter = 'filter';

  /// The probe itself failed (no player could be made)
  static const failed = 'failed';

  /// The last probe did not finish: the app closed during it, or it took longer than [DriverUpscalingProbe.limit]
  static const interrupted = interruptedProbeReason;
}

abstract final class DriverUpscalingProbe {
  /// What runs the probe: mpv by default, a fake in the tests
  @visibleForTesting
  static Future<DriverProbeResult> Function(String key)? runner;

  /// The key of the card in use (gpuKeyOf), by default from the decoder probe's (Windows only); the tests give their
  /// own
  static Future<String> Function() cardKey = () async => gpuKeyOf(await DesktopGpuDecoders.adapter());

  static Future<DriverProbeResult?>? _running;

  /// The longest a probe may take as a whole (two upscalers at 5 s each, the player made and the clip opened twice)
  @visibleForTesting
  static Duration limit = const Duration(seconds: 30);

  /// Whether the probe is running now
  static final running = ValueNotifier(false);

  /// The answer for the card in use: the one known, or the probe's once it ran (once at a time); null off Windows.
  /// [retry] asks again when what is known for this card may only have held for that time (DriverProbeResult.lasting),
  /// or when the last probe did not finish (DriverProbeResult.interrupted).
  static Future<DriverProbeResult?> ensure({bool windows = false, bool retry = false}) async {
    if (!windows && !Platform.isWindows) {
      return null;
    }
    await VideoPictureStore.load();
    final key = await cardKey();
    final known = VideoPictureStore.probe.value;
    if (known != null && known.key == key && (!retry || (known.lasting && !known.interrupted))) {
      return known;
    }
    return _running ??= _run(key).whenComplete(() {
      _running = null;
      running.value = false;
    });
  }

  static Future<DriverProbeResult?> _run(String key) async {
    running.value = true;
    // On disk before the driver is asked, see the top of this file
    await VideoPictureStore.markProbing(key);
    final DriverProbeResult result;
    try {
      // Through a completer of the exact type, so that the limit below applies to any runner's future
      final answer = Completer<DriverProbeResult>();
      unawaited((runner ?? probeDriverUpscaling)(key).then(answer.complete, onError: answer.completeError));
      result = await answer.future.timeout(
        limit,
        onTimeout: () {
          _log.warning('The probe of the driver upscaling took longer than ${limit.inSeconds} s: stopped waiting');
          return DriverProbeResult(key: key, reason: DriverProbeReason.interrupted);
        },
      );
    } catch (error) {
      _log.warning('The probe of the driver upscaling failed: ${redactPlayerText('$error')}');
      await VideoPictureStore.endProbing();
      return null;
    }
    _log.info('Driver upscaling on this computer: ${result.upscaler?.name ?? 'none (${result.reason})'}');
    await VideoPictureStore.remember(result);
    return result;
  }

  @visibleForTesting
  static void forget() {
    _running = null;
    running.value = false;
  }
}

/// The probe with mpv, see the top of this file; [key] is the card's (gpuKeyOf)
Future<DriverProbeResult> probeDriverUpscaling(String key, {Duration wait = const Duration(seconds: 5)}) async {
  final folder = await Directory.systemTemp.createTemp('immuch360-picture-');
  DesktopPlayer? player;
  try {
    final clip = File(p.join(folder.path, 'probe.mp4'));
    await clip.writeAsBytes(base64Decode(driverProbeClip), flush: true);
    player = await DesktopPlayer.create(PlayerKind.playback, measureDecoding: false);
    await player.setVolume(0);
    await player.enableDriverLog();
    var reason = DriverProbeReason.noAnswer;
    for (final upscaler in DriverUpscaler.values) {
      final answer = Completer<DriverSignal?>();
      final subscription = player.driverSignals.listen((signal) {
        if (!answer.isCompleted && (signal.upscaler == null || signal.upscaler == upscaler)) {
          answer.complete(signal);
        }
      });
      // Before the open, on this player of its own: a filter mpv refuses there drops the clip's picture, which is
      // only the probe's (the players of the pages set it at run time, see video_picture.dart)
      await player.setVideoFilters(driverFilter(upscaler, 2));
      await player.open(clip.path);
      final signal = await answer.future.timeout(wait, onTimeout: () => null);
      await subscription.cancel();
      final hwdec = (await player.mpvProperty('hwdec-current')).trim();
      await player.stop();
      if (signal?.kind == DriverSignalKind.enabled) {
        return DriverProbeResult(key: key, upscaler: upscaler);
      }
      if (signal?.kind == DriverSignalKind.filterFailed) {
        reason = DriverProbeReason.filter;
        break;
      }
      if (signal == null && hwdec != 'd3d11va') {
        reason = DriverProbeReason.decoding;
        break;
      }
      reason = signal?.reason ?? DriverProbeReason.noAnswer;
    }
    return DriverProbeResult(key: key, reason: reason);
  } catch (error) {
    _log.warning('No player for the probe of the driver upscaling: ${redactPlayerText('$error')}');
    return DriverProbeResult(key: key, reason: DriverProbeReason.failed);
  } finally {
    await player?.dispose();
    try {
      await folder.delete(recursive: true);
    } catch (error) {
      _log.fine('The folder of the probe stays in the temporary folder: $error');
    }
  }
}

/// Ten grey frames of 640 x 360 at 25 frames a second, H.264 Main in MP4 (1551 bytes), see the top of this file
@visibleForTesting
const driverProbeClip =
    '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';
