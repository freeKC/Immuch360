// Where a settings file comes from, on each device (settings_file_io.dart): iOS opens the document picker of the Files
// app (DocumentPickerChannel.swift), Android its system file picker (DocumentTreeApi.pickFile), the computers their
// file dialog. Before, iOS had no picker: a file was opened from the Files app with Share, Immuch360.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/files/file_pickers.dart';
import 'package:immich_mobile/platform/document_tree_api.g.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

class _DocumentTree extends Fake implements DocumentTreeApi {
  _DocumentTree(this.answer);

  final PickedFile? Function(String folder, int maxBytes) answer;
  final asked = <(String, int)>[];

  @override
  Future<PickedFile?> pickFile(String folder, int maxBytes) async {
    asked.add((folder, maxBytes));
    return answer(folder, maxBytes);
  }
}

class _FilePickers extends Fake implements FilePickers {
  _FilePickers(this.path);

  final String? path;
  final asked = <List<String>>[];

  @override
  Future<String?> openFile({String? initialDirectory, String? typeLabel, List<String> extensions = const []}) async {
    asked.add(extensions);
    return path;
  }
}

const _text = '{"format":"immuch360-settings","version":1}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late List<MethodCall> pickerCalls;

  /// The copy the native picker makes in the temporary files of the app
  File copy(String text, {String name = 'immuch360-settings-2026-12-17.json'}) =>
      File(p.join(folder.path, name))..writeAsStringSync(text);

  /// The document picker of iOS as DocumentPickerChannel.swift answers: [answer] for "pickFile"
  void iosPicker(Object? Function(MethodCall call) answer) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      IosDocumentPicker.channel,
      (call) async {
        pickerCalls.add(call);
        return answer(call);
      },
    );
  }

  setUp(() {
    folder = Directory.systemTemp.createTempSync('settings_file_io_test');
    pickerCalls = [];
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      IosDocumentPicker.channel,
      null,
    );
    debugDefaultTargetPlatformOverride = null;
    if (folder.existsSync()) {
      folder.deleteSync(recursive: true);
    }
  });

  PlatformSettingsFileIo io([_DocumentTree? tree]) =>
      PlatformSettingsFileIo(() => tree ?? _DocumentTree((_, _) => fail('Android only')));

  group('iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    test('has a file picker; saves through the share sheet as before', () {
      expect(io().canPick, isTrue);
      expect(io().canSave, isFalse);
      expect(io().canShare, isTrue);
    });

    test('the file picked in the Files app is read, then its copy goes', () async {
      final picked = copy(_text);
      iosPicker((_) => {'path': picked.path, 'name': p.basename(picked.path), 'size': _text.length});

      expect(await io().pick(), _text);

      expect(pickerCalls.single.method, 'pickFile');
      expect(pickerCalls.single.arguments, {'folder': 'settings_file', 'maxBytes': settingsFileMaxBytes});
      expect(picked.existsSync(), isFalse, reason: 'the copy in the temporary files; the file stays in Files');
    });

    test('going back gives nothing', () async {
      iosPicker((_) => null);

      expect(await io().pick(), isNull);
      expect(pickerCalls, hasLength(1));
    });

    test('a file over the limit is told as such, from the picker or from its copy', () async {
      iosPicker((_) => throw PlatformException(code: 'too_large', message: 'The file is larger than 4194304 bytes'));
      await expectLater(
        io().pick(),
        throwsA(isA<SettingsFileIoException>().having((e) => e.error, 'error', SettingsFileIoError.tooLarge)),
      );

      final big = copy('x' * (settingsFileMaxBytes + 1), name: 'big.json');
      iosPicker((_) => {'path': big.path, 'name': 'big.json', 'size': settingsFileMaxBytes + 1});
      await expectLater(
        io().pick(),
        throwsA(isA<SettingsFileIoException>().having((e) => e.error, 'error', SettingsFileIoError.tooLarge)),
      );
    });

    test('a picker that cannot open says so, and any other failure is a failed read', () async {
      iosPicker((_) => throw PlatformException(code: 'no_picker', message: 'Nothing to present the picker from'));
      await expectLater(
        io().pick(),
        throwsA(isA<SettingsFileIoException>().having((e) => e.error, 'error', SettingsFileIoError.noPicker)),
      );

      iosPicker((_) => throw PlatformException(code: 'busy', message: 'The file picker is open already'));
      await expectLater(
        io().pick(),
        throwsA(isA<SettingsFileIoException>().having((e) => e.error, 'error', SettingsFileIoError.failed)),
      );

      iosPicker((_) => {'name': 'no path'});
      await expectLater(
        io().pick(),
        throwsA(isA<SettingsFileIoException>().having((e) => e.error, 'error', SettingsFileIoError.failed)),
      );
    });
  });

  test('Android keeps its system file picker, never the one of iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final picked = copy(_text);
    final tree = _DocumentTree((_, _) => PickedFile(path: picked.path, name: 'x.json', size: _text.length));
    iosPicker((_) => fail('not on Android'));

    expect(await io(tree).pick(), _text);

    expect(tree.asked, [('settings_file', settingsFileMaxBytes)]);
    expect(pickerCalls, isEmpty);
    expect(picked.existsSync(), isFalse);
    expect(io(tree).canSave, isTrue);
  });

  test('a computer keeps its file dialog, and the file stays where it is', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final picked = copy(_text);
    final dialogs = _FilePickers(picked.path);
    final before = filePickers;
    filePickers = dialogs;
    addTearDown(() => filePickers = before);
    iosPicker((_) => fail('not on a computer'));

    expect(io().canPick, isTrue);
    expect(await io().pick(), _text);

    expect(dialogs.asked, [
      ['json'],
    ]);
    expect(pickerCalls, isEmpty);
    expect(picked.existsSync(), isTrue);
  });
}
