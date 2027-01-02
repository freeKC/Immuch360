// The share sheet for the files of the app. On Android share_plus (10.1.4, Share.kt) copies every file into its share
// cache on the main thread, whatever its path: a long 360° video froze the app until the system called it "not
// responding". The app makes that copy itself, away from the main thread, then opens the sheet (ShareFilesPlugin.kt).
// iPhone, iPad, Windows and macOS keep share_plus as it is.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

/// Hands [files] to the share sheet, with [text] and [subject]; [origin] is where an iPad anchors it
Future<void> shareFiles(List<XFile> files, {String? text, String? subject, Rect? origin}) async {
  if (CurrentPlatform.isAndroid) {
    await AndroidShareSheet().share(
      [for (final file in files) (path: file.path, mimeType: file.mimeType, move: false)],
      text: text,
      subject: subject,
    );
    return;
  }
  await Share.shareXFiles(files, text: text, subject: subject, sharePositionOrigin: origin);
}

/// A file for the share sheet: [move] when it is a temporary file of the cache that nothing else needs, which is then
/// moved rather than copied
typedef FileToShare = ({String path, String? mimeType, bool move});

/// Copies a file, calling the first function before each part, which throws to stop, and the second with its size after
typedef FileCopy =
    Future<void> Function(File source, File target, void Function() check, void Function(int bytes) onCopied);

class _Stopped implements Exception {
  const _Stopped();
}

/// The share sheet of Android. The other app reads the copies after the sheet has closed, at a time nothing tells
/// (an upload of an hour, a mail sent later): they stay until a later share or start of the app.
class AndroidShareSheet {
  AndroidShareSheet({SharedCopies? copies, this._copy = _copyInParts}) : _copies = copies ?? SharedCopies();

  static const channel = MethodChannel('immuch360/share_files');

  /// How long the copies of a share stay when another one follows
  static const keptForNextShare = Duration(hours: 1);

  /// What is copied between two steps of the progress, and before a stop is heard
  static const copyPart = 4 * 1024 * 1024;

  /// ENOSPC of Linux
  static const _storageFull = 28;

  final SharedCopies _copies;
  final FileCopy _copy;

  /// Makes [files] ready, telling [onProgress] from 0 to 1, then opens the share sheet. False, and nothing left behind,
  /// when [stopped] said so meanwhile; throws when a file could not be copied or the sheet opened.
  Future<bool> share(
    List<FileToShare> files, {
    String? text,
    String? subject,
    void Function(double progress)? onProgress,
    bool Function()? stopped,
  }) async {
    final sent = await _copies.sent();
    await _copies.discardOlderThan(sent, keptForNextShare);
    final Directory folder;
    try {
      folder = await _prepare(files, sent, onProgress, stopped);
    } on _Stopped {
      return false;
    }
    try {
      await _inFront();
      if (stopped?.call() ?? false) {
        await folder.delete(recursive: true);
        return false;
      }
      await channel.invokeMethod<void>('share', {
        'paths': [for (final (index, file) in files.indexed) _target(folder, index, file)],
        'mimeType': commonMimeType([for (final file in files) file.mimeType ?? _mimeTypeOf(file.path)]),
        'text': text,
        'subject': subject,
      });
    } catch (_) {
      await folder.delete(recursive: true);
      rethrow;
    }
    return true;
  }

  /// Once the app is in front: Android opens nothing for an app the user has left, and says nothing of it. Left during a
  /// long copy, the sheet is there when the user comes back
  static Future<void> _inFront() async {
    switch (WidgetsBinding.instance.lifecycleState) {
      case null || AppLifecycleState.resumed || AppLifecycleState.inactive:
        return;
      case AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
        final back = Completer<void>();
        final listener = AppLifecycleListener(onResume: back.complete);
        await back.future;
        listener.dispose();
    }
  }

  /// A new folder of [sent] that holds [files]
  Future<Directory> _prepare(
    List<FileToShare> files,
    Directory sent,
    void Function(double progress)? onProgress,
    bool Function()? stopped,
  ) async {
    await sent.create(recursive: true);
    final folder = await sent.createTemp('sent_');
    try {
      await _fill(folder, files, onProgress, stopped);
      return folder;
    } on FileSystemException catch (error) {
      await folder.delete(recursive: true);
      // The earlier shares give their room, as share_plus had them do at each share
      if (error.osError?.errorCode != _storageFull || !await _copies.discardOlderThan(sent, Duration.zero)) {
        rethrow;
      }
    } catch (_) {
      await folder.delete(recursive: true);
      rethrow;
    }
    return _prepare(files, sent, onProgress, stopped);
  }

  /// Each file in a folder of its own: two files may have the same name, which is what the other app sees
  static String _target(Directory folder, int index, FileToShare file) =>
      p.join(folder.path, '$index', p.basename(file.path));

  Future<void> _fill(
    Directory folder,
    List<FileToShare> files,
    void Function(double progress)? onProgress,
    bool Function()? stopped,
  ) async {
    final toCopy = <(File, File)>[];
    final toMove = <(File, File)>[];
    var total = 0;
    for (final (index, file) in files.indexed) {
      final source = File(file.path);
      final target = File(_target(folder, index, file));
      await target.parent.create();
      (file.move ? toMove : toCopy).add((source, target));
      total += file.move ? 0 : source.lengthSync();
    }
    var copied = 0;
    for (final (source, target) in toCopy) {
      await _copy(
        source,
        target,
        () {
          if (stopped?.call() ?? false) {
            throw const _Stopped();
          }
        },
        (bytes) {
          copied += bytes;
          onProgress?.call(total == 0 ? 1 : (copied / total).clamp(0, 1));
        },
      );
    }
    if (stopped?.call() ?? false) {
      throw const _Stopped();
    }
    // Last: a copy that fails is tried again, and finds every file where it was
    for (final (source, target) in toMove) {
      await source.rename(target.path);
    }
  }

  /// In an isolate of its own: the thread that draws the app, which the progress keeps busy, never waits for it nor
  /// slows it down
  static Future<void> _copyInParts(
    File source,
    File target,
    void Function() check,
    void Function(int bytes) onCopied,
  ) async {
    final messages = ReceivePort();
    final isolate = await Isolate.spawn(_copyParts, (
      source.path,
      target.path,
      messages.sendPort,
    ), onExit: messages.sendPort);
    Object? stop;
    Object? failure;
    var whole = false;
    await for (final message in messages) {
      if (message == null) {
        // The isolate has gone, and its hold on both files with it
        messages.close();
      } else if (message is int) {
        try {
          check();
          onCopied(message);
        } catch (error) {
          stop = error;
          isolate.kill(priority: Isolate.immediate);
        }
      } else if (message is bool) {
        whole = message;
      } else {
        failure = message as Object;
      }
    }
    if (stop ?? failure case final error?) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
    if (!whole) {
      throw FileSystemException('The copy ended before its end', source.path);
    }
  }

  /// Sends the size of each part written, then true, or the error that ended the copy
  static void _copyParts((String, String, SendPort) files) {
    final (source, target, messages) = files;
    RandomAccessFile? input;
    RandomAccessFile? output;
    try {
      input = File(source).openSync();
      output = File(target).openSync(mode: FileMode.writeOnly);
      final part = Uint8List(copyPart);
      for (var length = input.readIntoSync(part); length > 0; length = input.readIntoSync(part)) {
        output.writeFromSync(part, 0, length);
        messages.send(length);
      }
      output.closeSync();
      output = null;
      messages.send(true);
    } on FileSystemException catch (error) {
      messages.send(error);
    } finally {
      output?.closeSync();
      input?.closeSync();
    }
  }

  static String _mimeTypeOf(String path) => lookupMimeType(path) ?? 'application/octet-stream';

  /// One type for the whole share, as share_plus told it: the type of every file, else their family, else any
  static String commonMimeType(List<String> types) {
    if (types.toSet().length == 1) {
      return types.first;
    }
    final families = {for (final type in types) type.split('/').first};
    return families.length == 1 ? '${families.single}/*' : '*/*';
  }
}
