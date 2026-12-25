// The title the app gives to MaterialApp, read in its sources. Android shows it in the list of recent apps, so a title
// of 'Immich' there named the app Immich (issue 32). Both files come from upstream: a later upstream merge that puts
// 'Immich' back fails this test.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The files that build the app's MaterialApp: the app itself, and the splash screen of a database that cannot open
const _files = ['lib/main.dart', 'lib/pages/common/splash_screen.page.dart'];

final _materialApp = RegExp(r'\bMaterialApp(\.router)?\(');
final _title = RegExp(r'''\btitle:\s*['"]([^'"]*)['"]''');

/// The title given to each MaterialApp of the file: the first title argument after it, before the next MaterialApp
List<String?> _titles(String code) {
  final starts = _materialApp.allMatches(code).map((match) => match.end).toList();
  return [
    for (final (index, start) in starts.indexed)
      _title.firstMatch(code.substring(start, index + 1 < starts.length ? starts[index + 1] : code.length))?.group(1),
  ];
}

void main() {
  for (final path in _files) {
    test('$path names the app Immuch360 in the recent apps', () {
      final titles = _titles(File(path).readAsStringSync());
      expect(titles, hasLength(1), reason: 'one MaterialApp in $path');
      expect(titles.single, 'Immuch360');
    });
  }
}
