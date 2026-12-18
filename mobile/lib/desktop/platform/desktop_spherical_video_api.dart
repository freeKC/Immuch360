// SphericalVideoApi on the computers (design 1.2 and 2.6): open pushes the 360° player route of the app's window and
// returns at once, as the native open starts an activity on Android. The headers are dropped: the player reads the
// server's videos through the media bridge, which carries the session itself (spherical_player_route.dart).

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/desktop/video/desktop_stabilization.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/spherical_player_route.dart';
import 'package:immich_mobile/desktop/video/spherical_start.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart';

class DesktopSphericalVideoApi implements SphericalVideoApi {
  /// [navigator] gives the root navigator of the app (the router's), null when there is none yet; [stabilization]
  /// keeps what Flutter says of the stabilisation of each video until its player reads it; [starts] where the viewer
  /// was when the user switched to the 360° view and the frame it showed (spherical_start.dart); [route] the route of
  /// the player, the tests' own
  DesktopSphericalVideoApi({
    this.navigator,
    DesktopStabilizationInbox? stabilization,
    SphericalStarts? starts,
    Route<void> Function(SphericalPlayerArgs args)? route,
  }) : stabilization = stabilization ?? DesktopStabilizationInbox.instance,
       starts = starts ?? SphericalStarts.instance,
       route = route ?? DesktopSphericalPlayerPage.route;

  final GlobalKey<NavigatorState>? Function()? navigator;
  final DesktopStabilizationInbox stabilization;
  final SphericalStarts starts;
  final Route<void> Function(SphericalPlayerArgs args) route;

  @override
  // ignore: non_constant_identifier_names
  final BinaryMessenger? pigeonVar_binaryMessenger = null;

  @override
  // ignore: non_constant_identifier_names
  final String pigeonVar_messageChannelSuffix = '';

  @override
  Future<void> open(
    String url,
    Map<String, String> headers,
    String title,
    String? closeLabel,
    String? errorMessage,
    StereoLayout stereoLayout,
    Map<String, String> stereoLabels,
    SphereCoverage coverage,
    String? fallbackUrl,
    String? rawProjection,
  ) async {
    final state = navigator?.call()?.currentState;
    if (state == null || !desktopVideoAvailable) {
      // As a phone without the native player: the caller gives the viewer's video back
      throw PlatformException(code: 'unsupported', message: 'No 360 video player on this computer');
    }
    // Not awaited: the route's future ends when it closes, the native open returns once the player started
    unawaited(
      state.push(
        route(
          SphericalPlayerArgs(
            url: url,
            title: title,
            layout: stereoLayout,
            coverage: coverage,
            fallbackUrl: fallbackUrl,
            rawProjection: rawProjection,
            errorMessage: errorMessage,
            startAt: starts.take(url),
            still: starts.takeStill(url),
          ),
        ),
      ),
    );
  }

  /// The gyroscope choice of the phones: a computer has no gyroscope, its player turns with the mouse and the keys
  @override
  Future<void> setMotion(bool enabled) async {}

  /// The stabilisation of the video at [url] (issue 14, lot d2): kept in [stabilization] until the player of that URL
  /// reads it, then given to it as it comes (desktop_stabilization.dart). Flutter sends it where the player stabilises
  /// (videoStabilizationSupportedProvider: renderer C on Windows, Linux and macOS, as
  /// PluginRenderer.stabilizationSupportedOn says), before the open and once the table is built.
  @override
  Future<void> setStabilization(
    String url,
    bool enabled,
    bool hasTrack,
    Int64List? presentationTimesUs,
    Float64List? corrections,
    String? summary,
  ) async {
    stabilization.post(
      DesktopStabilizationMessage(
        url: url,
        enabled: enabled,
        hasTrack: hasTrack,
        table: hasTrack ? pluginStabilizationOf(presentationTimesUs, corrections) : null,
        summary: summary,
      ),
    );
  }
}
