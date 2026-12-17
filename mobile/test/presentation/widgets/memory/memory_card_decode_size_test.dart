import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/memory.model.dart';
import 'package:immich_mobile/presentation/widgets/images/full_image.widget.dart';
import 'package:immich_mobile/presentation/widgets/memory/memory_card.widget.dart';

import '../../../test_utils.dart';
import '../../../unit/presentation/presentation_context.dart';

// Upstream pull request 33506: the photo of a memory card asked for its picture at an infinite size, so the preview was
// decoded at its full size whatever the screen; it now asks for the size of the screen
void main() {
  testWidgets('the photo of a memory card is decoded at the size of the screen', (tester) async {
    final context = await PresentationContext.create();
    addTearDown(context.dispose);
    final asset = TestUtils.createRemoteAsset(id: 'a1', width: 8000, height: 6000);
    final memory = Memory(
      id: 'm1',
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime(2026, 10, 1),
      ownerId: 'owner1',
      type: MemoryTypeEnum.onThisDay,
      data: const MemoryData(year: 2020),
      isSaved: false,
      memoryAt: DateTime(2026, 10, 1),
      assets: [asset],
    );

    await tester.pumpTestWidget(context, MemoryCard(asset: asset, memory: memory, showTitle: false));
    // The image itself does not load in a test
    tester.takeException();

    final image = tester.widget<FullImage>(find.byType(FullImage));
    expect(image.size.isFinite, isTrue);
    expect(image.size, MediaQuery.sizeOf(tester.element(find.byType(FullImage))));
  });
}
