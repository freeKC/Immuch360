// Files shared to the app on Android are copied into it first, on a thread of their own
// (packages/share_handler_android). What the user sees meanwhile: the app as it is, then, when the copy lasts (a long
// video), the dialog of the app's own share, "Preparing...", until the page of the share opens.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_open.dart';
import 'package:immich_mobile/repositories/share_handler.repository.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/widgets/common/preparing_dialog.dart';

class ShareReadingNotice {
  ShareReadingNotice(this._router, this._toasts);

  /// A copy shorter than this shows nothing: a photo takes a few milliseconds
  static const delay = Duration(milliseconds: 500);

  final AppRouter _router;
  final ToastService? _toasts;

  bool _reading = false;
  Timer? _timer;
  Route<void>? _dialog;

  void onReading(ShareReading state) {
    switch (state) {
      case ShareReading.reading:
        _reading = true;
        _timer ??= Timer(delay, () => unawaited(_show()));
      case ShareReading.idle:
        close();
      case ShareReading.unreadable:
        unawaited(_tellUnreadable());
    }
  }

  void close() {
    _reading = false;
    _timer?.cancel();
    _timer = null;
    final dialog = _dialog;
    _dialog = null;
    if (dialog != null && dialog.isActive) {
      dialog.navigator?.removeRoute(dialog);
    }
  }

  Future<void> _show() async {
    // At a cold start the splash page may still be there, and a dialog over it goes with it
    await untilAppFirstPage(_router);
    final navigator = _router.navigatorKey.currentState;
    if (!_reading || _dialog != null || navigator == null || !navigator.mounted) {
      return;
    }
    final dialog = DialogRoute<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => const PreparingDialog(progress: AlwaysStoppedAnimation(null)),
    );
    _dialog = dialog;
    // Back closes it: the copy goes on, and the page of the share opens at its end
    await navigator.push(dialog);
  }

  Future<void> _tellUnreadable() async {
    await untilAppFirstPage(_router);
    await _toasts?.error(StaticTranslations.instance.splat_open_file_failed);
  }
}
