// The files shared to the app are copied on a thread of Android: the app says so when the copy lasts, and when a file
// cannot be read (ShareReadingNotice).

import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/repositories/share_handler.repository.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/share_reading_notice.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/widgets/common/preparing_dialog.dart';
import 'package:mocktail/mocktail.dart';

import '../widget_tester_extensions.dart';

class _MockAppRouter extends Mock implements AppRouter {}

class _Tabs extends Fake implements RouteData {
  @override
  String get name => TabShellRoute.name;
}

class _Toasts extends ToastService {
  final errors = <String>[];

  @override
  FutureOr<void> error(String message, {ToastOption? toast}) {
    errors.add(message);
  }
}

void main() {
  late _Toasts toasts;
  late ShareReadingNotice notice;
  late GlobalKey<NavigatorState> navigator;

  setUp(() {
    navigator = GlobalKey<NavigatorState>();
    final router = _MockAppRouter();
    when(() => router.navigatorKey).thenReturn(navigator);
    when(() => router.stackData).thenReturn([_Tabs()]);
    toasts = _Toasts();
    notice = ShareReadingNotice(router, toasts);
  });

  Future<void> pumpApp(WidgetTester tester) => tester.pumpConsumerWidget(
    Navigator(
      key: navigator,
      pages: const [
        MaterialPage<void>(
          name: TabShellRoute.name,
          child: Scaffold(body: Text('tabs')),
        ),
      ],
      onDidRemovePage: (_) {},
    ),
  );

  final dialog = find.byType(PreparingDialog);

  testWidgets('a long copy shows the waiting dialog of the app until its end', (tester) async {
    await pumpApp(tester);
    notice.onReading(ShareReading.reading);
    await tester.pump(ShareReadingNotice.delay - const Duration(milliseconds: 1));
    expect(dialog, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(dialog, findsOneWidget);

    notice.onReading(ShareReading.idle);
    await tester.pump(const Duration(milliseconds: 300));
    expect(dialog, findsNothing);
    expect(find.text('tabs'), findsOneWidget);
    expect(toasts.errors, isEmpty);
  });

  testWidgets('a short copy shows nothing', (tester) async {
    await pumpApp(tester);
    notice.onReading(ShareReading.reading);
    await tester.pump(const Duration(milliseconds: 100));
    notice.onReading(ShareReading.idle);
    await tester.pump(const Duration(seconds: 2));
    expect(dialog, findsNothing);
  });

  testWidgets('the end of a copy closes its own dialog only, not a page opened over it', (tester) async {
    await pumpApp(tester);
    notice.onReading(ShareReading.reading);
    await tester.pump(ShareReadingNotice.delay);
    await tester.pump(const Duration(milliseconds: 300));
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('another page'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    notice.onReading(ShareReading.idle);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('another page'), findsOneWidget);
    expect(find.byType(PreparingDialog, skipOffstage: false), findsNothing);
  });

  testWidgets('a dialog left with Back does not come again, and the end of the copy closes nothing else', (
    tester,
  ) async {
    await pumpApp(tester);
    notice.onReading(ShareReading.reading);
    await tester.pump(ShareReadingNotice.delay);
    await tester.pump(const Duration(milliseconds: 300));
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(dialog, findsNothing);
    notice.onReading(ShareReading.idle);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('tabs'), findsOneWidget);
  });

  testWidgets('a file that cannot be read is told in one line', (tester) async {
    await pumpApp(tester);
    notice.onReading(ShareReading.reading);
    notice.onReading(ShareReading.idle);
    notice.onReading(ShareReading.unreadable);
    await tester.pump(const Duration(seconds: 1));
    expect(toasts.errors, [StaticTranslations.instance.splat_open_file_failed]);
    expect(dialog, findsNothing);
  });
}
