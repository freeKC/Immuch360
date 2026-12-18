import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.state.dart';

// Upstream pull request 33408: every scroll notification set the scrolling state, and each set told every widget
// that watches it, the tiles of the timeline included, even when nothing changed
void main() {
  test('setScrolling tells the listeners only when the scrolling state changes', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final states = <bool>[];
    container.listen(timelineStateProvider, (_, next) => states.add(next.isScrolling));
    final notifier = container.read(timelineStateProvider.notifier);

    for (var i = 0; i < 5; i++) {
      notifier.setScrolling(true);
    }
    notifier.setScrolling(false);
    notifier.setScrolling(false);

    expect(states, [true, false]);
  });
}
