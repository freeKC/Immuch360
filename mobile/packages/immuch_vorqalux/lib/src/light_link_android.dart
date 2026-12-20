// The Kotlin side of the light transfer on Android: com.vorqalux.sdk.internal.RxNative of the pin (the JNI functions of
// the same libvorqalux_rx), compiled into the phone flavour and loaded by System.loadLibrary in
// android/app/src/lightlink/kotlin/app/alextran/immich/lightlink/LightLink.kt, only in a build with the switch on.
// Android's camera thread of a later lot submits its frames there, straight to the receiver Dart opened, with the
// handle Dart gives: the library Dart opens and the one Kotlin loads must be one instance, which
// integration_test/light_link_android_test.dart proves. A build without it has no handler: every call answers null.

import 'package:flutter/services.dart';
import 'package:immuch_vorqalux/src/light_link.dart';

/// What Kotlin's replay of a folder of states did (submitStates, debug builds)
typedef LightLinkReplay = ({int submitted, int accepted, int queueFull, int dropped});

class LightLinkAndroid {
  const LightLinkAndroid._();

  static const channel = MethodChannel('immuch360/light_link');

  /// Kotlin loads the library and gives RxNative.nativeAbiVersion ((major << 16) | minor), or null where it cannot
  static Future<int?> kotlinAbiVersion() async {
    if (!lightLinkBuilt) {
      return null;
    }
    try {
      return await channel.invokeMethod<int>('abiVersion');
    } on MissingPluginException {
      return null;
    }
  }

  /// Debug builds only: Kotlin reads the PGM states of [folder] (P5, 8 bits) in the order of their names and hands each
  /// to the receiver [handle] through RxNative.nativeSubmitFrame, from a direct ByteBuffer, as the camera thread does;
  /// one state in [dropEvery] is left out (0 keeps them all), the first at [dropOffset], so that a camera that misses
  /// other states at each lap of the sender's carousel is played by a new offset at each lap. Without [hold], each state
  /// is one frame and a frame the library's queue refuses is offered again. With [hold], the states are fed like a
  /// camera, through the camera's own path (LightFrameSink): each state held over [hold] frames, frames [intervalMs]
  /// apart on their clock and in time, a refused frame lost and counted; [stopStates] ends it early
  static Future<LightLinkReplay?> submitStates(
    int handle,
    String folder, {
    int dropEvery = 0,
    int dropOffset = 0,
    int hold = 0,
    int intervalMs = 50,
  }) async {
    if (!lightLinkBuilt) {
      return null;
    }
    final answer = await channel.invokeMapMethod<String, int>('submitStates', {
      'handle': handle,
      'folder': folder,
      'dropEvery': dropEvery,
      'dropOffset': dropOffset,
      'hold': hold,
      'intervalMs': intervalMs,
    });
    if (answer == null) {
      return null;
    }
    return (
      submitted: answer['submitted'] ?? 0,
      accepted: answer['accepted'] ?? 0,
      queueFull: answer['queueFull'] ?? 0,
      dropped: answer['dropped'] ?? 0,
    );
  }

  /// Debug builds only: the replay of [submitStates] that runs ends at its next frame
  static Future<void> stopStates() async {
    if (!lightLinkBuilt) {
      return;
    }
    await channel.invokeMethod<void>('stopStates');
  }

  /// Debug builds only: the receiving camera takes frames from 640 x 480 up, for the wiring test of an emulator's camera
  /// (1280 x 720 at most); a phone's camera is held to 1920 x 1080 and more
  static Future<void> allowSmallCamera() async {
    if (!lightLinkBuilt) {
      return;
    }
    await channel.invokeMethod<void>('allowSmallCamera');
  }
}
