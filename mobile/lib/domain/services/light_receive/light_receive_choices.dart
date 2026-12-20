// What the receive page remembers on this device: whether the long warning of the sharp camera view was read once (its
// one line comes every time). A small JSON file in the app's support folder.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

final _log = Logger('LightReceiveChoices');

class LightReceiveChoices {
  LightReceiveChoices(this._file);

  final Future<File> Function() _file;

  Future<Map<String, Object?>> _read() async {
    try {
      final file = await _file();
      if (!file.existsSync()) {
        return {};
      }
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, Object?> ? json : {};
    } catch (error) {
      _log.warning('The light receiving choices could not be read: $error');
      return {};
    }
  }

  /// Whether the long warning of the sharp camera view was read on this device (its "I understand")
  Future<bool> sharpWarningRead() async => (await _read())['sharpWarningRead'] == true;

  Future<void> setSharpWarningRead() async {
    try {
      final file = await _file();
      final json = {...await _read(), 'sharpWarningRead': true};
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(json), flush: true);
    } catch (error) {
      _log.warning('The light receiving choices could not be written: $error');
    }
  }
}
