import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/models/view_intent/view_intent_payload.extension.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';

void main() {
  test('the name another app gave wins over the name of the temporary copy', () {
    final copy = ViewIntentPayload(
      path: '/data/user/0/app/cache/view_intent_123.insv',
      mimeType: 'video/mp4',
      name: 'VID_20240101_120000_00_001.insv',
      source: 'content://com.example.files/root/VID_20240101_120000_00_001.insv',
    );
    expect(copy.fileName, 'VID_20240101_120000_00_001.insv');
    expect(copy.isFromAnotherApp, isTrue);
    expect(copy.shownSource, 'content://com.example.files/root/VID_20240101_120000_00_001.insv');
  });

  test('without one, the end of the path; a file the app gives itself comes from no other app', () {
    final own = ViewIntentPayload(path: '/storage/emulated/0/Movies/Été à Noël.MKV', mimeType: 'video/x-matroska');
    expect(own.fileName, 'Été à Noël.MKV');
    expect(own.isFromAnotherApp, isFalse);
    expect(own.shownSource, '/storage/emulated/0/Movies/Été à Noël.MKV');
    expect(own.isVideo, isTrue);
    expect(own.isMedia, isTrue);
    expect(own.playbackStyle, AssetPlaybackStyle.video);
  });

  test('a sound or a document is no media', () {
    expect(ViewIntentPayload(mimeType: 'audio/mpeg', name: 'song.mp3').isMedia, isFalse);
    expect(ViewIntentPayload(mimeType: 'application/pdf').isMedia, isFalse);
    expect(ViewIntentPayload(mimeType: 'image/heic').isMedia, isTrue);
  });
}
