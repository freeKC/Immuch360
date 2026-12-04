// A path in the panel of the conversions (path_text.dart): the Windows take of 2 December 2026 saw the end message of a
// splat scene wrap right after "D:", the rest of the path on the next line. A long path now wraps after one of its
// folders, never after the drive, and what is copied is the path as it is.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/ai/ui/path_text.dart';

const _moped = r'D:\DEV\immuch\promo\rec\media\Splat\moped_splat.spz';

/// The first line of [text] laid out [width] pixels wide, as the panel lays it out
String _firstLine(String text, double width) {
  final span = TextSpan(text: text, style: const TextStyle(fontSize: 10));
  final painter = TextPainter(text: span, textDirection: TextDirection.ltr);
  painter.layout(maxWidth: width);
  addTearDown(painter.dispose);
  final line = painter.getLineBoundary(const TextPosition(offset: 0));
  return text.substring(line.start, line.end);
}

void main() {
  test('a zero width space after each separator, a word joiner after the colon of a drive; nothing else changes', () {
    expect(breakablePath(r'D:\DEV\Splat\moped_splat.spz'), 'D:\u2060\\\u200BDEV\\\u200BSplat\\\u200Bmoped_splat.spz');
    expect(breakablePath('/photos/salon/salon_splat.spz'), '/\u200Bphotos/\u200Bsalon/\u200Bsalon_splat.spz');
    expect(breakablePath(r'\\nas\photos\a.jpg'), '\\\\\u200Bnas\\\u200Bphotos\\\u200Ba.jpg');
    expect(breakablePath('salon_splat.spz'), 'salon_splat.spz');
    for (final path in [_moped, '/photos/salon/salon_splat.spz', r'\\nas\photos\a.jpg', 'C:/Users/me/a b.jpg', '']) {
      expect(plainPath(breakablePath(path)), path);
    }
  });

  test('a long Windows path wraps after one of its folders, not after "D:" as in build 38', () {
    // The Windows take: the path is wider than the panel. Laid out as it is, it never breaks after a separator (UAX #14
    // keeps a letter and a backslash together): the take broke it after "D:", the test font inside a folder's name
    final plain = _firstLine(_moped, 400);
    expect(plain.length, lessThan(_moped.length));
    expect(plain, isNot(endsWith(r'\')), reason: 'the cause: no break after a separator');
    final first = plainPath(_firstLine(breakablePath(_moped), 400));
    expect(first, isNot('D:'));
    expect(first, startsWith(r'D:\DEV\'));
    expect(first, endsWith(r'\'));
    // A path that fits stays on one line
    expect(plainPath(_firstLine(breakablePath(_moped), 2000)), _moped);
  });

  testWidgets('what is copied with the keys (Ctrl+A, Ctrl+C of Windows) is the path as it is', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SizedBox(width: 400, child: PathText(_moped))),
      ),
    );
    expect(find.text(breakablePath(_moped)), findsOneWidget);

    await tester.tap(find.byType(PathText));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    debugDefaultTargetPlatformOverride = null;
    expect(copied, _moped);
  });
}
