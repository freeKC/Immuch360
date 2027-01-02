import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Immuch360: the copies Android needs of the files shared to the app, and from it. A long 360° video takes several GB:
/// each is deleted once nothing reads it any more, in place of staying until Android empties the cache.
///
/// Only what is in the two folders of these copies, inside the cache of the app, is ever deleted. A file of the user
/// shared by its own path, and any other file of the cache, never is.
class SharedCopies {
  SharedCopies({Future<Directory> Function()? cache, DateTime Function()? now})
    : _cache = cache ?? getTemporaryDirectory,
      _now = now ?? DateTime.now;

  /// The files shared to the app, each in a folder of its own (sharedCopyFolder in ShareIntake.kt of
  /// packages/share_handler_android)
  static const receivedFolder = 'shared_to_app';

  /// The files shared from the app: the one folder that the file provider of share_plus lets another app read
  static const sentFolder = 'share_plus';

  /// A copy left behind (the app closed before its end, a file handed to another app) goes at the next start after this
  static const keptFor = Duration(days: 1);

  static final _log = Logger('SharedCopies');

  final Future<Directory> Function() _cache;
  final DateTime Function() _now;

  Future<Directory> sent() async => Directory(p.join((await _cache()).path, sentFolder));

  /// Deletes those of [paths] that are copies of files shared to the app
  Future<void> discard(Iterable<String> paths) async {
    for (final path in paths) {
      try {
        final received = p.join((await _cache()).path, receivedFolder);
        final copy = p.normalize(path);
        // Exactly <cache>/shared_to_app/<a folder of its own>/<name>
        if (p.equals(p.dirname(p.dirname(copy)), received)) {
          await _delete(Directory(p.dirname(copy)));
        }
      } catch (error) {
        _log.warning('A copy of a shared file stays until a later start', error);
      }
    }
  }

  /// At the start of the app: what both folders still hold, older than [keptFor]
  Future<void> discardOld() async {
    try {
      final cache = await _cache();
      await discardOlderThan(Directory(p.join(cache.path, receivedFolder)), keptFor);
      await discardOlderThan(Directory(p.join(cache.path, sentFolder)), keptFor);
    } catch (error) {
      _log.warning('The old copies of shared files stay until a later start', error);
    }
  }

  /// Deletes what [folder] holds and nothing has written to for [age]. Returns whether anything went
  Future<bool> discardOlderThan(Directory folder, Duration age) async {
    if (!folder.existsSync()) {
      return false;
    }
    final limit = _now().subtract(age);
    var any = false;
    for (final entry in folder.listSync(followLinks: false)) {
      try {
        if (!_lastWritten(entry).isAfter(limit)) {
          await _delete(entry);
          any = true;
        }
      } on FileSystemException catch (error) {
        _log.warning('An old copy of a shared file stays until a later start', error);
      }
    }
    return any;
  }

  /// The latest time of [entry] and of what it holds: the time of a folder is not that of the file written in it
  static DateTime _lastWritten(FileSystemEntity entry) {
    var latest = entry.statSync().modified;
    if (entry is Directory) {
      for (final inner in entry.listSync(recursive: true, followLinks: false)) {
        final time = inner.statSync().modified;
        latest = time.isAfter(latest) ? time : latest;
      }
    }
    return latest;
  }

  static Future<void> _delete(FileSystemEntity entry) async {
    if (entry.existsSync()) {
      await entry.delete(recursive: true);
    }
  }
}
