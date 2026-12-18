import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/utils/cache/custom_image_cache.dart';

void main() {
  test('a TV keeps fewer pictures: the thumbnails up to 64 MB, three full images', () {
    final cache = CustomImageCache();
    final phone = CustomImageCache();

    cache.limitForTelevision();

    // The thumbnails take the bytes of the cache, the full images and the previews of the big neighbours their own
    expect(phone.maximumSizeBytes, 3 * ImageCache().maximumSizeBytes);
    expect(cache.maximumSizeBytes, 3 * CustomImageCache.televisionSmallBytes);
    expect(cache.maximumSize, phone.maximumSize - 10 + 2 * CustomImageCache.televisionLargeCount);
  });

  testWidgets('the previews of the big neighbours do not push the splat photo on screen out of the cache', (
    tester,
  ) async {
    final cache = CustomImageCache();
    final image = (await tester.runAsync(() => createTestImage(width: 4, height: 4)))!;
    RemoteFullImageProvider remote(String id, {bool preload = false}) => RemoteFullImageProvider(
      assetId: id,
      thumbhash: 'h',
      assetType: AssetType.image,
      isAnimated: false,
      previewOnly: true,
      preload: preload,
    );
    void put(RemoteFullImageProvider key) =>
        cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image.clone()))));

    // A splat photo the viewer shows (previewOnly), then six preloads of big neighbours (preload)
    final splat = remote('splat');
    put(splat);
    final preloads = [for (var i = 0; i < 6; i++) remote('neighbour-$i', preload: true)];
    preloads.forEach(put);

    expect(cache.containsKey(splat), isTrue);
    // The preloads share their own bucket of five
    expect(cache.containsKey(preloads.first), isFalse);
    expect(preloads.skip(1).every(cache.containsKey), isTrue);
  });
}
