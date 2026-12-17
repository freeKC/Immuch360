// Issue 28: the log of a raw 360° video from a server said which stream the players of one stream would take
// ("under VideoSourcePolicy.alwaysTranscoded: VideoSourceChoice(VideoSourceKind.transcoded ...)"), and nothing said
// that the 360° view of a two-track recording reads the original all the same: readers took the transcoded stream for
// the one the view showed. The line after the plan tells which file the 360° view reads.

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/video_source_policy.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';

void main() {
  const original = 'https://photos.example.org/api/assets/x5/original';
  const transcoded = 'https://photos.example.org/api/assets/x5/video/playback';
  const tracks = [
    RawVideoTrack(file: 0, videoTrack: 0, trackId: 1, width: 3840, height: 3840, codec: 'hvc1'),
    RawVideoTrack(file: 0, videoTrack: 1, trackId: 2, width: 3840, height: 3840, codec: 'hvc1'),
  ];
  RawVideoPlan plan(String url, RawVideoLayout layout) => RawVideoPlan(
    kind: RawMediaKind.insta360Video,
    layout: layout,
    camera: 'Insta360 X5',
    tracks: tracks,
    url: url,
    trackOrderSource: 'field80',
  );

  test('a two-track recording from a server says that the 360° view reads its original, not the stream chosen', () {
    final line = rawViewSourceLine(
      'VID_20250416_143628_00_005.insv',
      plan(original, RawVideoLayout.twoTracks),
      const ChosenVideoSource(url: transcoded, kind: VideoSourceKind.transcoded),
    );
    expect(
      line,
      'VID_20250416_143628_00_005.insv: the 360° view reads the original of this raw recording (Insta360 X5, '
      'twoTracks) and stitches it on the device; the transcoded stream chosen above is not used',
    );
  });

  test('nothing more when the 360° view reads the stream chosen, or when there is no plan', () {
    const chosen = ChosenVideoSource(url: transcoded, kind: VideoSourceKind.transcoded);
    expect(rawViewSourceLine('VID.insv', plan(transcoded, RawVideoLayout.sideBySide), chosen), isNull);
    expect(rawViewSourceLine('VID.mp4', null, chosen), isNull);
  });
}
