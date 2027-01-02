import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/platform/desktop_apis.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

final viewIntentServiceProvider = Provider((ref) => ViewIntentService(PlatformApis.viewIntent()));

class ViewIntentService {
  final ViewIntentHostApi _viewIntentHostApi;
  final Future<Directory> Function() _temporaryDirectory;

  /// Immuch360: a file shared to the app in a session without a server opens in the same viewer
  final SharedCopies _sharedCopies;
  String? _managedTempFilePath;
  final Set<String> _activeUploadPaths = {};

  ViewIntentService(this._viewIntentHostApi, {Future<Directory> Function()? temporaryDirectory})
    : _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory,
      _sharedCopies = SharedCopies(cache: temporaryDirectory);

  Future<ViewIntentPayload?> consumeViewIntent() async {
    try {
      return await _viewIntentHostApi.consumeViewIntent();
    } catch (_) {
      // Ignore errors - view intent might not be present
      return null;
    }
  }

  /// Immuch360: back to the app that handed the file over ("Open with"), this one staying as it is behind it
  Future<void> returnToCaller() async {
    try {
      await _viewIntentHostApi.returnToCaller();
    } catch (_) {
      // The app then stays where it is
    }
  }

  Future<void> setManagedTempFilePath(String path) async {
    final previous = _managedTempFilePath;
    if (previous == path) {
      return;
    }
    _managedTempFilePath = path;
    if (previous != null) {
      await cleanupTempFile(previous);
    }
  }

  Future<void> cleanupManagedTempFile() async {
    final path = _managedTempFilePath;
    _managedTempFilePath = null;
    if (path != null) {
      await cleanupTempFile(path);
    }
  }

  Future<void> cleanupTempFile(String path) async {
    await _sharedCopies.discard([path]);
    if (!await _isManagedTempFile(path)) {
      return;
    }
    if (_activeUploadPaths.contains(path)) {
      return;
    }

    try {
      final file = File(path);
      // ignore: avoid_slow_async_io
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup only.
    }
  }

  Future<void> cleanupStaleTempFiles() async {
    try {
      final tempDirectory = await _temporaryDirectory();
      await for (final entity in tempDirectory.list()) {
        if (entity is! File) {
          continue;
        }

        final path = entity.path;
        if (!_isCopyIn(tempDirectory, path) || path == _managedTempFilePath || _activeUploadPaths.contains(path)) {
          continue;
        }

        await entity.delete();
      }
    } catch (_) {
      // Best-effort cleanup only.
    }
  }

  /// Immuch360: a copy the app made of a file handed over, in its own cache folder (ViewIntentPlugin.kt). A file of the
  /// user's opened from where it is ("Open with" by its path) is never one, whatever its name and its folder's.
  Future<bool> _isManagedTempFile(String path) async {
    try {
      return _isCopyIn(await _temporaryDirectory(), path);
    } catch (_) {
      return false;
    }
  }

  bool _isCopyIn(Directory cache, String path) =>
      p.basename(path).startsWith('view_intent_') && p.equals(p.dirname(path), cache.path);
}
