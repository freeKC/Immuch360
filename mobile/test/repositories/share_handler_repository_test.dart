// The files shared to the app on Android are copied before the plugin answers: the app must hear of the copy, and of a
// second share, while it still waits for the share that started it (ShareHandlerRepository).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:immich_mobile/repositories/share_handler.repository.dart';
import 'package:path/path.dart' as p;
import 'package:share_handler/share_handler.dart';

class _Plugin extends ShareHandlerPlatform {
  final initial = Completer<SharedMedia?>();
  // ignore: close_sinks
  final stream = StreamController<SharedMedia>.broadcast();

  @override
  Future<SharedMedia?> getInitialSharedMedia() => initial.future;

  @override
  Stream<SharedMedia> get sharedMediaStream => stream.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = EventChannel('com.shoutsocial.share_handler/reading');

  late Directory folder;
  late _Plugin plugin;
  late MockStreamHandlerEventSink reading;
  late ShareHandlerRepository repository;
  late List<String> heard;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('share_handler_repository_test');
    plugin = _Plugin();
    final before = ShareHandlerPlatform.instance;
    ShareHandlerPlatform.instance = plugin;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(channel, MockStreamHandler.inline(onListen: (_, sink) => reading = sink));
    addTearDown(() {
      ShareHandlerPlatform.instance = before;
      messenger.setMockStreamHandler(channel, null);
      folder.deleteSync(recursive: true);
    });
    heard = [];
    repository = ShareHandlerRepository()
      ..onReading = ((state) => heard.add(state.name))
      ..onSharedMedia = ((attachments) => heard.addAll(attachments.map((attachment) => p.basename(attachment.path))));
  });

  SharedMedia media(String name) {
    final path = p.join(folder.path, name);
    File(path).writeAsStringSync('content');
    return SharedMedia(
      attachments: [SharedAttachment(path: path, type: SharedAttachmentType.video)],
    );
  }

  test('Android: a copy and a second share are heard before the share that started the app is read', () async {
    unawaited(repository.init());
    await pumpEventQueue();
    reading.success('reading');
    reading.success('a word of a later version');
    await pumpEventQueue();
    plugin.stream.add(media('second.mp4'));
    await pumpEventQueue();
    expect(heard, ['reading', 'second.mp4']);

    reading.success('idle');
    reading.success('unreadable');
    await pumpEventQueue();
    plugin.initial.complete(media('first.mp4'));
    await pumpEventQueue();
    expect(heard, ['reading', 'second.mp4', 'idle', 'unreadable', 'first.mp4']);
  });

  test('a file that is neither a photo nor a video by its type is told apart', () async {
    final types = <ShareIntentAttachmentType>[];
    repository.onSharedMedia = (attachments) => types.addAll(attachments.map((attachment) => attachment.type));
    unawaited(repository.init());
    await pumpEventQueue();
    for (final type in SharedAttachmentType.values) {
      plugin.stream.add(
        SharedMedia(
          attachments: [SharedAttachment(path: media('a').attachments!.single!.path, type: type)],
        ),
      );
    }
    await pumpEventQueue();
    expect(types, [
      for (final type in SharedAttachmentType.values)
        switch (type) {
          SharedAttachmentType.image => ShareIntentAttachmentType.image,
          SharedAttachmentType.video => ShareIntentAttachmentType.video,
          _ => ShareIntentAttachmentType.other,
        },
    ]);
  });

  test('iPhone: the share that started the app first, then the stream, as before', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    unawaited(repository.init());
    await pumpEventQueue();
    expect(plugin.stream.hasListener, isFalse);

    plugin.initial.complete(media('first.mp4'));
    await pumpEventQueue();
    plugin.stream.add(media('second.mp4'));
    await pumpEventQueue();
    expect(heard, ['first.mp4', 'second.mp4']);
  });
}
