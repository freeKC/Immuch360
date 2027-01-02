import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/realtime/realtime_sessions.dart';

/// The one live conversion of the app (ImmichRealtimeStream), ended while the app is in the background
final realtimeSessionsProvider = Provider<RealtimeSessions>((ref) {
  final sessions = RealtimeSessions();
  final listener = AppLifecycleListener(
    onPause: () => unawaited(sessions.appPaused()),
    onDetach: () => unawaited(sessions.appPaused()),
    onResume: sessions.appResumed,
  );
  ref.onDispose(listener.dispose);
  return sessions;
});
