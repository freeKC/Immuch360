import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart';
import 'package:immich_mobile/desktop/ai/engine/immersive_engine.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart' show isPartialSphere;
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart' show readGPanoTags;
import 'package:path/path.dart' as p;

import '../../../domain/services/linear_dng_fixture.dart';

void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('immuch360-ai-dng'));
  tearDown(() => folder.deleteSync(recursive: true));

  ImmersiveSource sourceOf(String name, List<int> bytes) {
    final path = p.join(folder.path, name);
    File(path).writeAsBytesSync(bytes);
    return ImmersiveSource(name: name, size: bytes.length, sha1: 'c3VtCg==', path: path);
  }

  test('a LinearRaw DNG reaches the engines as the JPEG of its reader, its path, size and sum kept', () async {
    final dng = buildLinearDng(width: 64, height: 32, samples: (x, y) => [x * 200, y * 300, 4000]);
    final source = sourceOf('IMG_PureShot.dng', dng);
    final prepared = await pictureForAi(source);
    expect(prepared.path, source.path);
    expect((prepared.size, prepared.sha1), (dng.length, 'c3VtCg=='));
    final jpeg = img.decodeJpg(prepared.bytes!)!;
    expect((jpeg.width, jpeg.height), (64, 32));
  });

  test('the JPEG keeps the GPano XMP of the DNG: the crop of a partial panorama is still seen', () async {
    // A panorama of 180° x 90°: no sphere to go around for the stereo panorama engine
    const xmp =
        '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
        '<rdf:Description xmlns:GPano="http://ns.google.com/photos/1.0/panorama/" '
        'GPano:ProjectionType="equirectangular" GPano:FullPanoWidthPixels="128" GPano:FullPanoHeightPixels="64" '
        'GPano:CroppedAreaImageWidthPixels="64" GPano:CroppedAreaImageHeightPixels="32" '
        'GPano:CroppedAreaLeftPixels="32" GPano:CroppedAreaTopPixels="16"/></rdf:RDF></x:xmpmeta>';
    final dng = buildLinearDng(width: 64, height: 32, samples: (_, _) => const [3000, 3000, 3000], xmp: xmp);
    final prepared = await pictureForAi(sourceOf('partial.dng', dng));
    final jpeg = prepared.bytes!;
    expect(img.decodeJpg(jpeg), isNotNull);
    final tags = await readGPanoTags(
      (offset, length) async => Uint8List.sublistView(jpeg, offset, (offset + length).clamp(0, jpeg.length)),
      jpeg.length,
    );
    expect(tags?.crop, isNotNull);
    expect(isPartialSphere(tags!.crop!), isTrue);
  });

  test('any other photo, and a DNG of sensor data, reach them as before', () async {
    final jpeg = sourceOf('photo.jpg', img.encodeJpg(img.Image(width: 4, height: 4)));
    expect(identical(await pictureForAi(jpeg), jpeg), isTrue);
    final mosaic = sourceOf('mosaic.dng', buildLinearDng(samples: (_, _) => const [1, 2, 3], photometric: 32803));
    expect(identical(await pictureForAi(mosaic), mosaic), isTrue);
    final bytes = ImmersiveSource(name: 'copy.dng', size: 3, sha1: '', bytes: Uint8List(3));
    expect(identical(await pictureForAi(bytes), bytes), isTrue);
  });

  test('a LinearRaw DNG cut short fails as a decode, not as a lost source', () async {
    final dng = buildLinearDng(width: 64, height: 32, samples: (_, _) => const [100, 100, 100]);
    final source = sourceOf('cut.dng', Uint8List.sublistView(dng, 0, dng.length - 4000));
    await expectLater(
      pictureForAi(source),
      throwsA(isA<ConversionException>().having((error) => error.code, 'code', ImmersiveErrorCode.decodeFailed)),
    );
  });
}
