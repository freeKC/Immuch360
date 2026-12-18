// What Send by light keeps on this device: whether the long warning was read once (the short one comes every time),
// and the brightness switch of Android. A small JSON file in the app's support folder.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

final _log = Logger('LightSendStore');

class LightSendStore {
  LightSendStore(this._file);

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
      _log.warning('The light sending choices could not be read: $error');
      return {};
    }
  }

  Future<void> _write(String key, Object value) async {
    try {
      final file = await _file();
      final json = {...await _read(), key: value};
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(json), flush: true);
    } catch (error) {
      _log.warning('The light sending choices could not be written: $error');
    }
  }

  /// Whether the long warning was read on this device (its "I understand")
  Future<bool> warningRead() async => (await _read())['warningRead'] == true;

  Future<void> setWarningRead() => _write('warningRead', true);

  /// "Raise the brightness while sending" (Android), on unless the user turned it off
  Future<bool> raiseBrightness() async => (await _read())['raiseBrightness'] != false;

  Future<void> setRaiseBrightness(bool on) => _write('raiseBrightness', on);
}
