// A path of this computer as the panel of the conversions shows it. The Windows take of 2 December 2026 saw the end
// message of a splat scene with "D:" alone on its line and the rest of the path below: Flutter breaks lines by the
// rules of Unicode (UAX #14), which keep a letter and a backslash or a slash together (LB24), so a long Windows path
// offers no break after any of its separators and is cut where the line breaker can (after "D:" in the take, inside
// a folder's name with the font of the tests on the Linux and Windows CI).
// Shown with a zero width space after each separator and a word joiner after the colon of a drive, the path wraps
// after one of its folders and never after "D:". What is copied, by the keys or by the menu, is the path as it is.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _breakAfter = '\u200B';
const _keepTogether = '\u2060';

/// [path] with a zero width space after each of its separators and a word joiner after the colon of its drive
String breakablePath(String path) {
  final drive = RegExp(r'^[A-Za-z]:(?=[\\/])').firstMatch(path);
  final head = drive == null ? '' : '${drive[0]}$_keepTogether';
  final rest = path.substring(drive?.end ?? 0).replaceAllMapped(RegExp(r'[\\/]+'), (m) => '${m[0]}$_breakAfter');
  return '$head$rest';
}

/// [shown] without what [breakablePath] added: the path as it is
String plainPath(String shown) => shown.replaceAll(_breakAfter, '').replaceAll(_keepTogether, '');

/// [path], selectable, wrapping after its folders (see the top of this file)
class PathText extends StatelessWidget {
  const PathText(this.path, {super.key, this.style});

  final String path;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Actions(
    actions: {CopySelectionTextIntent: _CopyPlainPath()},
    child: SelectableText(
      breakablePath(path),
      style: style,
      contextMenuBuilder: (context, state) => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: state.contextMenuAnchors,
        buttonItems: [
          for (final item in state.contextMenuButtonItems)
            item.type == ContextMenuButtonType.copy
                ? item.copyWith(
                    onPressed: () {
                      _copyPlain(state.textEditingValue);
                      state.hideToolbar();
                    },
                  )
                : item,
        ],
      ),
    ),
  );
}

void _copyPlain(TextEditingValue value) {
  if (value.selection.isValid && !value.selection.isCollapsed) {
    unawaited(Clipboard.setData(ClipboardData(text: plainPath(value.selection.textInside(value.text)))));
  }
}

/// The copy of the keys (Ctrl+C, Cmd+C): the selection of the path, as it is
class _CopyPlainPath extends ContextAction<CopySelectionTextIntent> {
  @override
  void invoke(CopySelectionTextIntent intent, [BuildContext? context]) {
    final state = context?.findAncestorStateOfType<EditableTextState>();
    if (state == null) {
      callingAction?.invoke(intent);
      return;
    }
    _copyPlain(state.textEditingValue);
  }
}
