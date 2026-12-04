import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// The mouse over the asset viewer of a computer (see AssetViewer): how many times it moved there, and whether it
/// rests on one of the viewer's bars. The controls of a video hide videoControlsHideAfter after its last move, never
/// while it rests on a bar, where a click must land on a shown button (VideoControls).
@immutable
class ViewerPointer {
  const ViewerPointer({this.moves = 0, this.onBars = false});

  final int moves;
  final bool onBars;
}

class ViewerPointerNotifier extends StateNotifier<ViewerPointer> {
  ViewerPointerNotifier() : super(const ViewerPointer());

  void moved() => state = ViewerPointer(moves: state.moves + 1, onBars: state.onBars);

  void setOnBars(bool onBars) {
    if (onBars != state.onBars) {
      state = ViewerPointer(moves: state.moves, onBars: onBars);
    }
  }
}

final viewerPointerProvider = StateNotifierProvider<ViewerPointerNotifier, ViewerPointer>(
  (ref) => ViewerPointerNotifier(),
);
