// The playlists of a live conversion, as two Immich servers wrote them (test/infrastructure/network/realtime/fixtures)
// and as no server should.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/realtime/hls_master.dart';

String _fixture(String name) => File('test/infrastructure/network/realtime/fixtures/$name').readAsStringSync();

const _id = '1d3fda13-b37a-4500-8f64-72a01279046f';

String _main(List<String> lines) => ['#EXTM3U', ...lines, ''].join('\n');

const _size = '#EXT-X-STREAM-INF:BANDWIDTH=6750000,RESOLUTION=720x1280,CODECS="avc1.64001f,mp4a.40.2"';

String _media(List<String> lines) =>
    ['#EXTM3U', '#EXT-X-VERSION:7', '#EXT-X-TARGETDURATION:2', '#EXT-X-MAP:URI="init.mp4"', ...lines].join('\n');

Matcher _refused(int line, String words) => throwsA(
  isA<HlsFormatException>()
      .having((error) => error.line, 'line', line)
      .having((error) => error.message, 'message', contains(words)),
);

void main() {
  for (final server in ['343', '401']) {
    test('the playlists of Immich $server', () {
      final text = _fixture('immich-$server-main.m3u8');
      final master = HlsMaster.parse(text);
      expect(text, contains('${master.sessionId}/5/playlist.m3u8'));
      expect([for (final variant in master.variants) variant.index], [1, 2, 4, 5, 7, 8]);
      expect(master.otherTags.map((tag) => tag.text), ['#EXT-X-VERSION:7', '#EXT-X-INDEPENDENT-SEGMENTS']);
      final size = master.variantOf(5)!;
      expect((size.bandwidth, size.width, size.height, size.shortSide), (6750000, 720, 1280, 720));
      expect(size.codecs, ['avc1.64001f', 'mp4a.40.2'], reason: 'a comma inside quotes');
      expect((size.frameRate, size.videoRange), (30, 'SDR'));
      expect(master.variantOf(3), isNull);

      final media = HlsMedia.parse(_fixture('immich-$server-variant.m3u8'));
      expect(media.durations, List.filled(8, const Duration(seconds: 2)));
      expect(media.duration, const Duration(seconds: 16));
      expect((media.targetSeconds, media.version), (2, 7));
    });
  }

  group('the main playlist', () {
    test('an address may be whole: only its end is read', () {
      final master = HlsMaster.parse(
        _main([_size, 'https://other.example/api/assets/x/video/stream/$_id/5/playlist.m3u8']),
      );
      expect((master.sessionId, master.variants.single.index), (_id, 5));
    });

    test('a tag it does not know is kept, with its line', () {
      final master = HlsMaster.parse(_main(['#EXT-X-NEW-THING:A=1', _size, '$_id/5/playlist.m3u8']));
      expect((master.otherTags.single.text, master.otherTags.single.line), ('#EXT-X-NEW-THING:A=1', 2));
    });

    test('what is not one is refused, with the line', () {
      expect(() => HlsMaster.parse('<html>Sign in</html>'), _refused(1, '#EXTM3U'));
      expect(() => HlsMaster.parse(''), _refused(1, '#EXTM3U'));
      expect(() => HlsMaster.parse('#EXTM3U\n'), _refused(1, 'no size'));
      expect(() => HlsMaster.parse(_main(['$_id/5/playlist.m3u8'])), _refused(2, 'without its size'));
      expect(() => HlsMaster.parse(_main([_size])), _refused(2, 'without its address'));
      expect(() => HlsMaster.parse(_main([_size, _size, '$_id/5/playlist.m3u8'])), _refused(2, 'without its address'));
      expect(() => HlsMaster.parse(_main([_size, 'low/index.m3u8'])), _refused(3, 'not the address'));
      expect(() => HlsMaster.parse(_main([_size, '$_id/5/playlist.m3u8?x=1'])), _refused(3, 'not the address'));
      expect(
        () => HlsMaster.parse(_main([_size, '$_id/5/playlist.m3u8', _size, '$_id/5/playlist.m3u8'])),
        _refused(5, 'twice'),
      );
      expect(
        () => HlsMaster.parse(
          _main([_size, '$_id/5/playlist.m3u8', _size, '00000000-b37a-4500-8f64-72a01279046f/8/playlist.m3u8']),
        ),
        _refused(5, 'second session'),
      );
      expect(
        () => HlsMaster.parse(_main(['#EXT-X-STREAM-INF:RESOLUTION=720x1280', '$_id/5/playlist.m3u8'])),
        _refused(2, 'BANDWIDTH'),
      );
      expect(
        () => HlsMaster.parse(_main(['#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=720', '$_id/5/playlist.m3u8'])),
        _refused(2, 'RESOLUTION'),
      );
      expect(
        () => HlsMaster.parse(_main(['#EXT-X-STREAM-INF:BANDWIDTH=1,CODECS="avc1', '$_id/5/playlist.m3u8'])),
        _refused(2, 'attributes'),
      );
      expect(() => HlsMaster.parse(_fixture('immich-401-variant.m3u8')), _refused(4, 'playlist of a size'));
    });

    test('the session of a refused playlist is still found, to end it', () {
      expect(HlsMaster.sessionIn(_main([_size, 'odd', '$_id/5/playlist.m3u8'])), _id);
      expect(HlsMaster.sessionIn('<html></html>'), isNull);
    });
  });

  group('the playlist of a size', () {
    test('what is not one is refused, with the line', () {
      expect(() => HlsMedia.parse('{"message":"Not Found"}'), _refused(1, '#EXTM3U'));
      expect(() => HlsMedia.parse(_media(['#EXTINF:2.0,', 'seg_0.m4s'])), _refused(6, 'cut'));
      expect(() => HlsMedia.parse(_media(['#EXTINF:2.0,', '#EXT-X-ENDLIST'])), _refused(5, 'without its segment'));
      expect(() => HlsMedia.parse(_media(['#EXTINF:two,', 'seg_0.m4s'])), _refused(5, 'duration'));
      expect(() => HlsMedia.parse(_media(['#EXTINF:0.0,', 'seg_0.m4s'])), _refused(5, 'duration'));
      expect(() => HlsMedia.parse(_media(['seg_0.m4s', '#EXT-X-ENDLIST'])), _refused(5, 'without its duration'));
      expect(() => HlsMedia.parse(_media(['#EXTINF:2.0,', 'seg_1.m4s'])), _refused(6, 'where 0 was expected'));
      expect(() => HlsMedia.parse(_media(['#EXTINF:2.0,', '0.ts'])), _refused(6, 'not the address'));
      expect(() => HlsMedia.parse(_media(['#EXT-X-ENDLIST'])), _refused(5, 'no segment'));
      expect(
        () => HlsMedia.parse(_media(['#EXTINF:2.0,', 'seg_0.m4s', '#EXT-X-ENDLIST', '#EXTINF:2.0,'])),
        _refused(8, 'after'),
      );
      expect(() => HlsMedia.parse(_media(['#EXT-X-KEY:METHOD=AES-128,URI="k"'])), _refused(5, 'cannot be served'));
      expect(() => HlsMedia.parse(_media(['#EXT-X-MAP:URI="init.mp4"'])), _refused(5, 'more than one init'));
      expect(
        () => HlsMedia.parse('#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2.0,\nseg_0.m4s\n#EXT-X-ENDLIST'),
        _refused(4, 'before #EXT-X-MAP'),
      );
      expect(() => HlsMedia.parse(_fixture('immich-401-main.m3u8')), _refused(4, 'main playlist'));
    });

    test('the segment of a position, and where a segment starts', () {
      final media = HlsMedia.parse(
        _media([
          '#EXTINF:2.002,',
          'seg_0.m4s',
          '#EXTINF:2.002,',
          'seg_1.m4s',
          '#EXTINF:0.5,',
          'seg_2.m4s',
          '#EXT-X-ENDLIST',
        ]),
      );
      expect(media.indexAt(const Duration(seconds: -1)), 0);
      expect(media.indexAt(Duration.zero), 0);
      expect(media.indexAt(const Duration(milliseconds: 2001)), 0);
      expect(media.indexAt(const Duration(milliseconds: 2002)), 1);
      expect(media.indexAt(const Duration(milliseconds: 4100)), 2);
      expect(media.indexAt(const Duration(hours: 1)), 2);
      expect(media.startOf(2), const Duration(milliseconds: 4004));
    });

    test('the one written for the player: same durations, the names of the bridge, no address of the server', () {
      final media = HlsMedia.parse(
        _media([
          '#EXT-X-SESSION-KEYS:URI="https://photos.example/key"',
          '#EXTINF:2.002,',
          'seg_0.m4s',
          '#EXT-X-DISCONTINUITY',
          '#EXTINF:0.5,',
          'seg_1.m4s',
          '#EXT-X-ENDLIST',
        ]),
      );
      expect(media.otherTags, hasLength(2), reason: 'kept, both of them');
      expect(media.write(init: 'init.mp4', segment: (index) => '$index.m4s').split('\n'), [
        '#EXTM3U',
        '#EXT-X-VERSION:7',
        '#EXT-X-INDEPENDENT-SEGMENTS',
        '#EXT-X-TARGETDURATION:2',
        '#EXT-X-MEDIA-SEQUENCE:0',
        '#EXT-X-PLAYLIST-TYPE:VOD',
        '#EXT-X-MAP:URI="init.mp4"',
        '#EXTINF:2.002000,',
        '0.m4s',
        '#EXT-X-DISCONTINUITY',
        '#EXTINF:0.500000,',
        '1.m4s',
        '#EXT-X-ENDLIST',
        '',
      ]);
    });

    test('a segment longer than the target raises it, as the HLS rules ask', () {
      final media = HlsMedia.parse(_media(['#EXTINF:2.857143,', 'seg_0.m4s', '#EXT-X-ENDLIST']));
      expect(media.write(init: 'i', segment: (index) => 's'), contains('#EXT-X-TARGETDURATION:3\n'));
    });
  });
}
