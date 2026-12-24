// Settings by light (lot VQ6-SETTINGS-LIGHT): the sender's side (the child session made for the other device, the file
// built in memory and sealed with the other device's code, the sending stopped once the other device signed in, the
// children this device keeps for its Sign out line and their clean up), and the receiver's own sign in that replaces
// the child it got (plan of 17 December 2026, D8, D20). See settings_light.dart for the rules.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/pairing/phone_pairing.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_export.page.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_flow.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/network/phone_share.provider.dart';
import 'package:immich_mobile/providers/pairing/phone_pairing.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';

final _log = Logger('SettingsLight');

/// What the server lists for the child at its making, before the other device uses it (replaced by what that device's
/// requests say: its system and app version, which Authorized devices shows)
const settingsLightSessionName = 'Immuch360 (settings by light)';

/// Where the sender keeps the children it makes (the notifier below; a list in the tests)
abstract interface class SettingsLightChildrenStore {
  Future<void> add(SettingsLightChild child);
  Future<void> remove(String id);
  Future<void> markUsed(String id);
}

/// The children this device made by light, kept in the Store without any token, the latest first
class SettingsLightChildrenNotifier extends Notifier<List<SettingsLightChild>> implements SettingsLightChildrenStore {
  static const maxChildren = 32;

  @override
  List<SettingsLightChild> build() => SettingsLightChild.listOf(Store.tryGet(StoreKey.settingsLightChildren));

  Future<void> _save(List<SettingsLightChild> children) async {
    state = children;
    await Store.put(StoreKey.settingsLightChildren, SettingsLightChild.encodeList(children));
  }

  @override
  Future<void> add(SettingsLightChild child) =>
      _save([child, ...state.where((other) => other.id != child.id)].take(maxChildren).toList());

  @override
  Future<void> remove(String id) => _save(state.where((child) => child.id != id).toList());

  @override
  Future<void> markUsed(String id) => _save([for (final child in state) child.id == id ? child.asUsed() : child]);

  /// At a start or a return of the app (signed in): the children the server no longer lists are forgotten, and those
  /// unused for 24 h deleted on a server that tells first use (settingsLightCleanUp)
  Future<void> cleanUp({DateTime? now}) async {
    if (state.isEmpty) {
      return;
    }
    final sessions = ref.read(pairingSessionsProvider);
    try {
      final plan = settingsLightCleanUp(state, await sessions.list(), now ?? DateTime.now());
      // A deletion that fails is tried again at the next clean up
      final notDeleted = <String>{};
      for (final id in plan.delete) {
        try {
          await sessions.delete(id);
          _log.info('Settings by light: a session made for another device, unused for a day, is deleted');
        } catch (error) {
          _log.info('Settings by light: an unused session could not be deleted: ${error.runtimeType}');
          notDeleted.add(id);
        }
      }
      final kept = {for (final child in plan.keep) child.id: child};
      await _save([
        for (final child in state)
          if (kept[child.id] case final keep?) keep else if (notDeleted.contains(child.id)) child,
      ]);
    } catch (error) {
      _log.fine('Settings by light: the sessions of the server are not known now: ${error.runtimeType}');
    }
  }
}

final settingsLightChildrenProvider = NotifierProvider<SettingsLightChildrenNotifier, List<SettingsLightChild>>(
  SettingsLightChildrenNotifier.new,
);

/// Whether the server tells first use (Immich v2.2.0 or later); false when its version cannot be read
final settingsLightFirstUseKnownProvider = Provider<Future<bool> Function()>((ref) {
  return () async {
    try {
      final version = await ref.read(apiServiceProvider).serverInfoApi.getServerVersion();
      return version != null && settingsLightServerTellsFirstUse(version.major, version.minor);
    } catch (error) {
      _log.info('Settings by light: the version of the server is not known: ${error.runtimeType}');
      return false;
    }
  };
});

/// The name of this device, for the line "Signed in as ... with ..." of the device it signs in
final settingsLightDeviceNameProvider = Provider<Future<String> Function()>((ref) {
  return () async {
    if (CurrentPlatform.isDesktop) {
      try {
        return Platform.localHostname;
      } catch (_) {
        return Platform.operatingSystem;
      }
    }
    return phoneShareDeviceName();
  };
});

/// How a sending of the settings by light ended
enum SettingsLightSent {
  /// The page never opened (the user cancelled, no web view): a child made for it is deleted at once
  cancelled,

  /// The page opened and closed; with accounts on an older server, whether the other device signed in is not known
  sent,

  /// The other device signed in with the child: the sending stopped by itself
  signedInThere,

  /// With accounts, this device could not reach its server to make a session for the other device: nothing was sent,
  /// and the question of D8 was not asked (the server may well make one once reached)
  serverUnreachable,
}

/// The sender's side, behind its dependencies for the tests
class SettingsLightSender {
  SettingsLightSender({
    required this.build,
    required this.sessions,
    required this.children,
    required this.firstUseKnown,
    required this.deviceName,
    required this.signedIn,
    DateTime Function()? now,
    this.every = settingsLightPollEvery,
  }) : _now = now ?? DateTime.now;

  /// The file, sealed with the code (SettingsFileService.buildLightFile)
  final Future<String> Function({
    required SettingsFileLevel level,
    required String code,
    String? childToken,
    String? signedInBy,
    required bool ownSignIn,
  })
  build;
  final PairingSessions sessions;
  final SettingsLightChildrenStore children;
  final Future<bool> Function() firstUseKnown;
  final Future<String> Function() deviceName;
  final bool Function() signedIn;
  final DateTime Function() _now;
  final Duration every;

  /// Sends this install's settings at [level], sealed with [code], through [flow] (its warning and sheet first).
  /// [askOwnSignIn] is the question of D8 when the server cannot make a session for the other device.
  Future<SettingsLightSent> send(
    BuildContext context,
    LightSendFlow flow, {
    required SettingsFileLevel level,
    required String code,
    required Future<bool> Function() askOwnSignIn,
  }) async {
    String? childId;
    String? childToken;
    var ownSignIn = false;
    if (level == SettingsFileLevel.accounts && signedIn()) {
      try {
        final child = await sessions.create(deviceType: settingsLightSessionName, deviceOS: '');
        childId = child.id;
        childToken = child.token;
      } on PairingSessionsException catch (error) {
        _log.info('Settings by light: the server made no session for the other device (${error.failure.name})');
        // D8's question is for a server that cannot make a session (too old, or it refused), never for a server this
        // device does not reach: its own sign in would then go for nothing better than a network to come back
        if (error.failure == PairingSessionsFailure.phoneOffline) {
          return SettingsLightSent.serverUnreachable;
        }
        if (!context.mounted || !await askOwnSignIn()) {
          return SettingsLightSent.cancelled;
        }
        ownSignIn = true;
      }
    }
    final known = childId != null && await firstUseKnown();
    if (childId != null) {
      // Kept before it leaves, so that a sending the app never hears the end of still lists it
      await children.add(SettingsLightChild(id: childId, at: _now().toUtc(), firstUseKnown: known));
    }
    final String text;
    try {
      text = await build(
        level: level,
        code: code,
        childToken: childToken,
        signedInBy: childId == null ? null : await deviceName(),
        ownSignIn: ownSignIn,
      );
    } catch (error) {
      await _forget(childId);
      rethrow;
    }
    if (!context.mounted) {
      await _forget(childId);
      return SettingsLightSent.cancelled;
    }
    final watch = known ? (SettingsLightWatch(sessions, childId, every: every)..start()) : null;
    try {
      final outcome = await flow.sendData(
        context,
        name: SettingsFile.fileName(_now()),
        data: utf8.encode(text),
        stopWhen: watch?.used,
      );
      if (outcome == null) {
        await _forget(childId);
        return SettingsLightSent.cancelled;
      }
      if (outcome.stopped || (watch?.isUsed ?? false)) {
        await children.markUsed(childId!);
        return SettingsLightSent.signedInThere;
      }
      return SettingsLightSent.sent;
    } finally {
      watch?.stop();
    }
  }

  /// A child that never left this device is deleted at once: no orphan session
  Future<void> _forget(String? id) async {
    if (id == null) {
      return;
    }
    await children.remove(id);
    try {
      await sessions.delete(id);
    } catch (error) {
      // Its token went nowhere; the user still sees it in Authorized devices
      _log.warning('Settings by light: a session that never left could not be deleted: ${error.runtimeType}');
    }
  }
}

final settingsLightSenderProvider = Provider<SettingsLightSender>((ref) {
  final service = ref.watch(settingsFileServiceProvider);
  return SettingsLightSender(
    build: ({required level, required code, childToken, signedInBy, required ownSignIn}) async =>
        service.buildLightFile(
          level: level,
          origin: await ref.read(settingsFileOriginProvider.future),
          code: code,
          childToken: childToken,
          signedInBy: signedInBy,
          ownSignIn: ownSignIn,
        ),
    sessions: ref.watch(pairingSessionsProvider),
    children: ref.read(settingsLightChildrenProvider.notifier),
    firstUseKnown: ref.watch(settingsLightFirstUseKnownProvider),
    deviceName: ref.watch(settingsLightDeviceNameProvider),
    signedIn: () => service.isSignedIn,
  );
});

/// How the receiver's own sign in went
enum SettingsLightOwnSignInResult { signedIn, wrongPassword, failed }

/// The receiver's own sign in (D20): its password makes a session of its own, then the child it got by light is
/// deleted and the line "signed in with" forgotten. Behind its dependencies for the tests.
class SettingsLightOwnSignIn {
  const SettingsLightOwnSignIn({
    required this.currentSessionId,
    required this.email,
    required this.login,
    required this.deleteSession,
    required this.forgetSignedInBy,
  });

  /// The id of the session this device uses now (the child got by light), read before the sign in replaces it
  final Future<String?> Function() currentSessionId;
  final String Function() email;

  /// The sign in of the app with the password: a session of its own, which the app then uses
  final Future<void> Function(String email, String password) login;
  final Future<void> Function(String id) deleteSession;
  final Future<void> Function() forgetSignedInBy;

  Future<SettingsLightOwnSignInResult> call(String password) async {
    String? child;
    try {
      child = await currentSessionId();
    } catch (error) {
      _log.info('Settings by light: the session of this device is not known: ${error.runtimeType}');
    }
    try {
      await login(email(), password);
    } on ApiException catch (error) {
      return error.code == HttpStatus.unauthorized || error.code == HttpStatus.badRequest
          ? SettingsLightOwnSignInResult.wrongPassword
          : SettingsLightOwnSignInResult.failed;
    } catch (error) {
      _log.info('Settings by light: the sign in of this device failed: ${error.runtimeType}');
      return SettingsLightOwnSignInResult.failed;
    }
    if (child != null) {
      try {
        await deleteSession(child);
      } catch (error) {
        _log.info('Settings by light: the session got by light could not be deleted: ${error.runtimeType}');
      }
    }
    await forgetSignedInBy();
    return SettingsLightOwnSignInResult.signedIn;
  }
}

final settingsLightOwnSignInProvider = Provider<Future<SettingsLightOwnSignInResult> Function(String password)>((ref) {
  final api = ref.read(apiServiceProvider);
  return SettingsLightOwnSignIn(
    currentSessionId: () async {
      final sessions = await api.sessionsApi.getSessions();
      return sessions?.where((session) => session.current).firstOrNull?.id;
    },
    email: () => ref.read(authProvider).userEmail,
    login: (email, password) => ref.read(authProvider.notifier).login(email, password),
    // After the sign in, with the session of its own: the same user may delete any of its sessions
    deleteSession: (id) => api.sessionsApi.deleteSession(id),
    forgetSignedInBy: () => Store.delete(StoreKey.pairingSignedInBy),
  ).call;
});
