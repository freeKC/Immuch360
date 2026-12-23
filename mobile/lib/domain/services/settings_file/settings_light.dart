// Settings by light between Immuch360 devices (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D8, D20, D21; plan
// of 20 December 2026, M9, M12). The new device makes a one-time code and shows it; the user types it on the device
// that has the settings, which seals the settings file with it and shows the file by light; the new device films it and
// opens it with the same code.
//
// * The code: ten symbols of the pairing alphabet (about 49.5 bits), made by the RECEIVER, so that it is never on the
//   filmed screen. It is the passphrase of the existing sealed format (Argon2id 19 MiB, two passes; AES-256-GCM): the
//   light file is an ordinary sealed file, with no new field.
// * Both levels are sealed: "settings only" goes through withoutSecrets first, and the sealed header says "accounts" as
//   every sealed file does, so the receiver reads the real level from the content.
// * A clear file is never sent by light, and in settings mode a clear file is refused: a stranger's clear file would
//   fill a server address into the sign in form (plan D21).
// * At the accounts level the Immich sign in is a NEW child session made for the other device (PairingSessions.create,
//   as "Sign in with your phone" does), never the sender's own unless the user says so when the server cannot make one.
//   The child ends with its parent (Immich session.table.ts, onDelete CASCADE). Its first use is seen on Immich v2.2.0
//   or later, whose first request from a new app version writes the session's updatedAt (Immich commit 032de9ff2f):
//   the sending then stops. On an older server, or when the version cannot be read, first use cannot be told: the
//   sending stops on its timer and an unused child is never deleted. On v2.2.0 or later a child still unused after 24 h
//   is deleted.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/pairing/pairing_protocol.dart';
import 'package:immich_mobile/domain/services/pairing/phone_pairing.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_file_crypto.dart';
import 'package:logging/logging.dart';

final _log = Logger('SettingsLight');

/// The largest file a reception in settings mode takes: the limit of a settings file opened from another app
const settingsLightMaxBytes = 4 * 1024 * 1024;

/// A new code for the other device: [pairingCodeLength] symbols of [pairingCodeAlphabet]
String newSettingsLightCode([Random? random]) => newPairingCode(random);

/// The code as typed (capitals, spaces and dashes taken out), null when it cannot be a code
String? normalizeSettingsLightCode(String typed) => normalizePairingCode(typed);

/// The code as the receiving device shows it, in two groups of five
String formatSettingsLightCode(String code) => formatPairingCode(code);

/// Why a file received in settings mode does not open
enum SettingsLightError {
  /// Not sealed: refused in settings mode
  clearFile,

  /// Sealed with another code, or changed on the way (the encryption checks the header and the content)
  wrongCode,

  /// Not a settings file
  notASettingsFile,

  /// A settings file of a later format
  newerVersion,

  /// A settings file whose content does not read once opened
  damaged,
}

class SettingsLightException implements Exception {
  const SettingsLightException(this.error);

  final SettingsLightError error;

  @override
  String toString() => 'SettingsLightException(${error.name})';
}

/// The level a content really has, whatever its header says: the accounts level when it holds a secret
SettingsFileLevel settingsLevelOfContent(SettingsFileContent content) =>
    content.hasSecrets ? SettingsFileLevel.accounts : SettingsFileLevel.settings;

/// The text of the file to send by light: [content] (everything this install would put in an accounts level file)
/// at [level], sealed with [code]. [kdf] and [nonce] are for the tests.
Future<String> sealSettingsForLight({
  required SettingsFileContent content,
  required SettingsFileLevel level,
  required String code,
  required SettingsFileOrigin origin,
  required DateTime createdAt,
  SettingsFileKdf? kdf,
  List<int>? nonce,
}) async {
  final normalized = normalizeSettingsLightCode(code);
  if (normalized == null) {
    throw ArgumentError('Not a code of the other device');
  }
  final sealed = await sealSettingsFile(
    content: level == SettingsFileLevel.settings ? content.withoutSecrets() : content,
    passphrase: normalized,
    origin: origin,
    createdAt: createdAt,
    kdf: kdf,
    nonce: nonce,
  );
  return sealed.encode();
}

/// A file received in settings mode, opened with the code
class SettingsLightOpened {
  const SettingsLightOpened(this.file, this.content);

  final SettingsFile file;
  final SettingsFileContent content;

  /// Read from the content, never from the header (always "accounts" for a sealed file)
  SettingsFileLevel get level => settingsLevelOfContent(content);
}

/// Opens [text], received in settings mode, with [code], the code this device showed; throws [SettingsLightException]
Future<SettingsLightOpened> openSettingsFromLight(String text, String code) async {
  final SettingsFile file;
  try {
    file = SettingsFile.parse(text);
  } on SettingsFileException catch (error) {
    throw SettingsLightException(switch (error.error) {
      SettingsFileError.newerVersion => SettingsLightError.newerVersion,
      SettingsFileError.notASettingsFile => SettingsLightError.notASettingsFile,
      _ => SettingsLightError.damaged,
    });
  }
  if (!file.isEncrypted) {
    throw const SettingsLightException(SettingsLightError.clearFile);
  }
  final normalized = normalizeSettingsLightCode(code);
  if (normalized == null) {
    throw const SettingsLightException(SettingsLightError.wrongCode);
  }
  try {
    return SettingsLightOpened(file, await openSettingsFile(file, passphrase: normalized));
  } on SettingsFileException catch (error) {
    throw SettingsLightException(
      error.error == SettingsFileError.wrongPassphrase ? SettingsLightError.wrongCode : SettingsLightError.damaged,
    );
  }
}

/// Whether an Immich server of this version writes a session's updatedAt at its first use (v2.2.0 and later)
bool settingsLightServerTellsFirstUse(int major, int minor) => major > 2 || (major == 2 && minor >= 2);

/// How much later than its creation the server must have written a session's updatedAt for it to count as used
const settingsLightFirstUseMargin = Duration(seconds: 5);

/// How often the sender asks the server whether the other device signed in
const settingsLightPollEvery = Duration(seconds: 5);

/// After this long unused, a child is deleted (on a server that tells first use only)
const settingsLightUnusedFor = Duration(hours: 24);

/// Whether a session the server lists with [createdAt] and [updatedAt] was used
bool settingsLightUsed(DateTime? createdAt, DateTime? updatedAt) =>
    createdAt != null && updatedAt != null && updatedAt.difference(createdAt) > settingsLightFirstUseMargin;

/// A session this device made for another one by light: its id on the server, never its token
class SettingsLightChild {
  const SettingsLightChild({required this.id, required this.at, required this.firstUseKnown, this.used = false});

  final String id;

  /// When it was made
  final DateTime at;

  /// The server tells first use (v2.2.0 or later): only then is an unused child deleted
  final bool firstUseKnown;

  /// The other device signed in with it
  final bool used;

  SettingsLightChild asUsed() => SettingsLightChild(id: id, at: at, firstUseKnown: firstUseKnown, used: true);

  Map<String, Object> toJson() => {
    'id': id,
    'at': at.toUtc().toIso8601String(),
    'firstUseKnown': firstUseKnown,
    'used': used,
  };

  static SettingsLightChild? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String || json['at'] is! String) {
      return null;
    }
    final at = DateTime.tryParse(json['at'] as String);
    if (at == null) {
      return null;
    }
    return SettingsLightChild(
      id: json['id'] as String,
      at: at,
      firstUseKnown: json['firstUseKnown'] == true,
      used: json['used'] == true,
    );
  }

  static List<SettingsLightChild> listOf(String? stored) {
    if (stored == null) {
      return const [];
    }
    try {
      final decoded = jsonDecode(stored);
      return [
        if (decoded is List)
          for (final entry in decoded) ?SettingsLightChild.fromJson(entry),
      ];
    } on FormatException {
      return const [];
    }
  }

  static String encodeList(List<SettingsLightChild> children) =>
      jsonEncode([for (final child in children) child.toJson()]);
}

/// What to do with [children] given the [sessions] the server lists now: the ones the server no longer has are
/// forgotten (signed out on the web, from the other device, or by the cascade), the used ones marked, and the ones
/// unused for [settingsLightUnusedFor] deleted, on a server that tells first use only
({List<SettingsLightChild> keep, List<String> delete}) settingsLightCleanUp(
  List<SettingsLightChild> children,
  List<({String id, DateTime? createdAt, DateTime? updatedAt})> sessions,
  DateTime now,
) {
  final listed = {for (final session in sessions) session.id: session};
  final keep = <SettingsLightChild>[];
  final delete = <String>[];
  for (final child in children) {
    final session = listed[child.id];
    if (session == null) {
      continue;
    }
    final used = child.used || (child.firstUseKnown && settingsLightUsed(session.createdAt, session.updatedAt));
    if (!used && child.firstUseKnown && now.difference(child.at) >= settingsLightUnusedFor) {
      delete.add(child.id);
      continue;
    }
    keep.add(used ? child.asUsed() : child);
  }
  return (keep: keep, delete: delete);
}

/// Asks the server every [every] whether the other device signed in with the child [id]; [used] completes when it did
class SettingsLightWatch {
  SettingsLightWatch(this._sessions, this.id, {this.every = settingsLightPollEvery});

  final PairingSessions _sessions;
  final String id;
  final Duration every;
  final _used = Completer<void>();
  Timer? _timer;
  bool _looking = false;

  Future<void> get used => _used.future;

  bool get isUsed => _used.isCompleted;

  void start() {
    _timer ??= Timer.periodic(every, (_) => unawaited(look()));
  }

  /// One question to the server; true once the child was used. A server that does not answer is asked again.
  Future<bool> look() async {
    if (_used.isCompleted) {
      return true;
    }
    if (_looking) {
      return false;
    }
    _looking = true;
    try {
      for (final session in await _sessions.list()) {
        if (session.id == id && settingsLightUsed(session.createdAt, session.updatedAt)) {
          _log.info('Settings by light: the other device signed in');
          _used.complete();
          stop();
          return true;
        }
      }
    } catch (error) {
      _log.fine('Settings by light: the sessions of the server are not known now: ${error.runtimeType}');
    } finally {
      _looking = false;
    }
    return false;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
