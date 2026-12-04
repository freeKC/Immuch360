import 'package:flutter/material.dart';

/// The content of a box of the AI features (Enhance, Make 3D, splat scene), scrolled when it is taller than the
/// window. Its scroll bar stays shown while there is more to see: with the bar that only shows under the mouse, the
/// line at the bottom edge read as cut (Windows session of 1 Dec 2026, a 2560 x 1440 screen at 150 %).
class DialogScrollArea extends StatefulWidget {
  const DialogScrollArea({super.key, required this.child});

  final Widget child;

  @override
  State<DialogScrollArea> createState() => _DialogScrollAreaState();
}

class _DialogScrollAreaState extends State<DialogScrollArea> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    // One bar: the one below, not a second one from the scroll behaviour of a computer
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _controller,
        // Room for the bar, so that it never covers the end of a line
        padding: const EdgeInsetsDirectional.only(end: 14),
        child: widget.child,
      ),
    ),
  );
}
