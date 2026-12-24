// Settings by light against a real Immich server (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D20): the child
// session made by PairingSessions.create through the app's AppPairingSessions, its first use seen from createdAt and
// updatedAt once the other device made a request with its app's user agent, the deletion of an unused child, the
// cascade: the parent signing out ends the child, and "Sign in with my password" (SettingsLightOwnSignIn) on the new
// device: a session of its own, the child deleted, so that the parent signing out no longer ends it. Run on the build
// host against its local server (port 2283), with the server's account in the environment (IMMUCH_COMPAT_EMAIL,
// IMMUCH_COMPAT_PASSWORD, never printed):
//
//   flutter test test/providers/settings_file/settings_light_immich_test.dart \
//     --dart-define=SETTINGS_LIGHT_IMMICH=http://127.0.0.1:2283
//
// Skipped without that define (the suite and the CI have no server).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/providers/pairing/phone_pairing.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:openapi/api.dart';

const _server = String.fromEnvironment('SETTINGS_LIGHT_IMMICH');

/// One request of [userAgent] to the server, its status and its JSON
Future<(int, Object?)> _request(
  String method,
  String path, {
  String? token,
  Object? body,
  String userAgent = 'Dart',
}) async {
  final client = HttpClient()..userAgent = userAgent;
  try {
    final request = await client.openUrl(method, Uri.parse('$_server/api$path'));
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  } finally {
    client.close();
  }
}

AppPairingSessions _sessionsOf(String token) {
  final client = ApiClient(basePath: '$_server/api')..addDefaultHeader('Authorization', 'Bearer $token');
  return AppPairingSessions(SessionsApi(client));
}

void main() {
  final email = Platform.environment['IMMUCH_COMPAT_EMAIL'];
  final password = Platform.environment['IMMUCH_COMPAT_PASSWORD'];
  final skip = _server.isEmpty || email == null || password == null
      ? 'no Immich server given (SETTINGS_LIGHT_IMMICH and the account in the environment)'
      : null;

  Future<String> signIn() async {
    final (status, json) = await _request(
      'POST',
      '/auth/login',
      body: {'email': email, 'password': password},
      userAgent: 'immich-android/3.4.10',
    );
    expect(status, 201);
    return (json! as Map)['accessToken'] as String;
  }

  test('a recent server tells first use', () async {
    final (status, json) = await _request('GET', '/server/version');
    expect(status, 200);
    final version = json! as Map;
    // ignore: avoid_print
    print('SETTINGS_LIGHT server ${version['major']}.${version['minor']}.${version['patch']}');
    expect(settingsLightServerTellsFirstUse(version['major'] as int, version['minor'] as int), isTrue);
  }, skip: skip);

  test('the child: unused at first, used once the other device made a request, then the parent signs out', () async {
    final parent = await signIn();
    final sessions = _sessionsOf(parent);
    final child = await sessions.create(deviceType: settingsLightSessionName, deviceOS: '');
    final made = (await sessions.list()).singleWhere((session) => session.id == child.id);
    expect(made.createdAt, isNotNull);
    expect(settingsLightUsed(made.createdAt, made.updatedAt), isFalse, reason: 'nobody used it yet');
    final watch = SettingsLightWatch(sessions, child.id);
    expect(await watch.look(), isFalse);
    // The sender's own requests leave it as it is
    await sessions.list();
    expect(await watch.look(), isFalse);

    // The other device's first request, with its app's user agent, after the margin
    await Future<void>.delayed(settingsLightFirstUseMargin + const Duration(seconds: 1));
    final (meStatus, me) = await _request('GET', '/users/me', token: child.token, userAgent: 'immich-android/3.4.11');
    expect(meStatus, 200);
    expect((me! as Map)['email'], email);
    expect(await watch.look(), isTrue, reason: 'first use seen from createdAt and updatedAt');
    final used = (await sessions.list()).singleWhere((session) => session.id == child.id);
    // ignore: avoid_print
    print('SETTINGS_LIGHT child created ${used.createdAt} updated ${used.updatedAt}');

    // The cascade: the parent signs out, the child ends with it
    final (logout, _) = await _request('POST', '/auth/logout', token: parent);
    expect(logout, anyOf(200, 201));
    final (after, _) = await _request('GET', '/users/me', token: child.token, userAgent: 'immich-android/3.4.11');
    expect(after, 401, reason: 'signing out on the old device signs the new one out');
  }, skip: skip);

  test('Sign in with my password: a session of its own, the child deleted, the parent sign out ends nothing', () async {
    final parent = await signIn();
    final child = await _sessionsOf(parent).create(deviceType: settingsLightSessionName, deviceOS: '');
    String? own;
    var forgotten = false;
    final ownSignIn = SettingsLightOwnSignIn(
      // As the app does: the current session of the device signed in with the child
      currentSessionId: () async {
        final client = ApiClient(basePath: '$_server/api')..addDefaultHeader('Authorization', 'Bearer ${child.token}');
        final sessions = await SessionsApi(client).getSessions();
        return sessions?.where((session) => session.current).firstOrNull?.id;
      },
      email: () => email!,
      login: (email, password) async {
        final (status, json) = await _request(
          'POST',
          '/auth/login',
          body: {'email': email, 'password': password},
          userAgent: 'immich-android/3.4.11',
        );
        if (status != 201) {
          throw ApiException(status, 'sign in refused');
        }
        own = (json! as Map)['accessToken'] as String;
      },
      deleteSession: (id) async {
        final client = ApiClient(basePath: '$_server/api')..addDefaultHeader('Authorization', 'Bearer $own');
        await SessionsApi(client).deleteSession(id);
      },
      forgetSignedInBy: () async => forgotten = true,
    );

    expect(await ownSignIn('not the password of ${email!}'), SettingsLightOwnSignInResult.wrongPassword);
    final (still, _) = await _request('GET', '/users/me', token: child.token, userAgent: 'immich-android/3.4.11');
    expect(still, 200, reason: 'a wrong password deletes nothing');
    expect(forgotten, isFalse);

    expect(await ownSignIn(password!), SettingsLightOwnSignInResult.signedIn);
    expect(forgotten, isTrue);
    final (gone, _) = await _request('GET', '/users/me', token: child.token, userAgent: 'immich-android/3.4.11');
    expect(gone, 401, reason: 'the session got by light is deleted');
    final (mine, _) = await _request('GET', '/users/me', token: own, userAgent: 'immich-android/3.4.11');
    expect(mine, 200);

    final (logout, _) = await _request('POST', '/auth/logout', token: parent);
    expect(logout, anyOf(200, 201));
    final (after, _) = await _request('GET', '/users/me', token: own, userAgent: 'immich-android/3.4.11');
    expect(after, 200, reason: 'signing out on the old device no longer signs this one out');
    await _request('POST', '/auth/logout', token: own);
  }, skip: skip);

  test('the clean up deletes a child unused for a day, keeps a used one, forgets one the server lost', () async {
    final parent = await signIn();
    final sessions = _sessionsOf(parent);
    final unused = await sessions.create(deviceType: settingsLightSessionName, deviceOS: '');
    final used = await sessions.create(deviceType: settingsLightSessionName, deviceOS: '');
    await Future<void>.delayed(settingsLightFirstUseMargin + const Duration(seconds: 1));
    final (status, _) = await _request('GET', '/users/me', token: used.token, userAgent: 'immich-ios/3.4.11');
    expect(status, 200);
    final dayAgo = DateTime.now().toUtc().subtract(const Duration(hours: 25));
    final children = [
      SettingsLightChild(id: unused.id, at: dayAgo, firstUseKnown: true),
      SettingsLightChild(id: used.id, at: dayAgo, firstUseKnown: true),
      SettingsLightChild(id: '00000000-0000-4000-8000-000000000000', at: dayAgo, firstUseKnown: true),
    ];
    final plan = settingsLightCleanUp(children, await sessions.list(), DateTime.now().toUtc());
    expect(plan.delete, [unused.id]);
    expect([for (final child in plan.keep) child.id], [used.id]);
    expect(plan.keep.single.used, isTrue);
    for (final id in plan.delete) {
      await sessions.delete(id);
    }
    final (gone, _) = await _request('GET', '/users/me', token: unused.token, userAgent: 'immich-android/3.4.11');
    expect(gone, 401);
    await _request('POST', '/auth/logout', token: parent);
    final (cascade, _) = await _request('GET', '/users/me', token: used.token, userAgent: 'immich-ios/3.4.11');
    expect(cascade, 401);
  }, skip: skip);
}
