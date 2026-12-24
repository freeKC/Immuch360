// "Sign in with my password" of the D20 card (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D20): the id of the
// session got by light read before the sign in, the password making a session of its own, then that child deleted and
// the line "signed in with" forgotten; a wrong password or a failed sign in leaves everything as it was. Once through
// SettingsLightOwnSignIn with fakes, once through settingsLightOwnSignInProvider as the card calls it (the app's
// sessions API and sign in replaced, the real Store).

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/models/auth/auth_state.model.dart';
import 'package:immich_mobile/models/auth/login_response.model.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import '../../service.mocks.dart';

class _MockSessionsApi extends Mock implements SessionsApi {}

/// The steps, in the order they ran
class _Steps {
  final steps = <String>[];
  Exception? loginError;
  Exception? deleteError;
  Exception? currentError;
  String? current = 'child-1';

  SettingsLightOwnSignIn get signIn => SettingsLightOwnSignIn(
    currentSessionId: () async {
      steps.add('current');
      if (currentError case final error?) {
        throw error;
      }
      return current;
    },
    email: () => 'ana@example.org',
    login: (email, password) async {
      steps.add('login $email $password');
      if (loginError case final error?) {
        throw error;
      }
    },
    deleteSession: (id) async {
      steps.add('delete $id');
      if (deleteError case final error?) {
        throw error;
      }
    },
    forgetSignedInBy: () async => steps.add('forget'),
  );
}

class _AuthNotifier extends AuthNotifier {
  _AuthNotifier(Ref ref, this.steps)
    : super(
        MockAuthService(),
        MockApiService(),
        MockUserService(),
        MockSecureStorageService(),
        MockWidgetService(),
        ref,
      ) {
    state = const AuthState(
      deviceId: 'device-1',
      userId: 'user-1',
      userEmail: 'ana@example.org',
      name: 'Ana',
      profileImagePath: '',
      isAdmin: false,
      isAuthenticated: true,
    );
  }

  final List<String> steps;
  Exception? error;

  @override
  Future<LoginResponse> login(String email, String password) async {
    steps.add('login $email $password');
    if (error case final error?) {
      throw error;
    }
    return LoginResponse(
      accessToken: 'own-token',
      userId: 'user-1',
      userEmail: email,
      name: 'Ana',
      profileImagePath: '',
      isAdmin: false,
      shouldChangePassword: false,
    );
  }
}

SessionResponseDto _session(String id, {required bool current}) => SessionResponseDto(
  appVersion: '3.4.11',
  createdAt: '2026-12-24T10:00:00.000Z',
  current: current,
  deviceOS: 'Android',
  deviceType: 'immich-android',
  id: id,
  isPendingSyncReset: false,
  updatedAt: '2026-12-24T10:00:08.000Z',
);

void main() {
  group('SettingsLightOwnSignIn', () {
    test('the child is read first, then the sign in, then the child deleted and the line forgotten', () async {
      final steps = _Steps();
      expect(await steps.signIn('secret'), SettingsLightOwnSignInResult.signedIn);
      expect(steps.steps, ['current', 'login ana@example.org secret', 'delete child-1', 'forget']);
    });

    test('a wrong password: nothing deleted, nothing forgotten', () async {
      for (final code in [401, 400]) {
        final steps = _Steps()..loginError = ApiException(code, 'Incorrect email or password');
        expect(await steps.signIn('wrong'), SettingsLightOwnSignInResult.wrongPassword, reason: '$code');
        expect(steps.steps, ['current', 'login ana@example.org wrong'], reason: '$code');
      }
    });

    test('a sign in that fails otherwise: nothing deleted, nothing forgotten', () async {
      for (final error in [ApiException(500, 'down'), Exception('no network')]) {
        final steps = _Steps()..loginError = error;
        expect(await steps.signIn('secret'), SettingsLightOwnSignInResult.failed);
        expect(steps.steps, ['current', 'login ana@example.org secret']);
      }
    });

    test('the child not known or not deleted: this device is still signed in on its own, the line forgotten', () async {
      final unknown = _Steps()..currentError = ApiException(500, 'down');
      expect(await unknown.signIn('secret'), SettingsLightOwnSignInResult.signedIn);
      expect(unknown.steps, ['current', 'login ana@example.org secret', 'forget']);

      final none = _Steps()..current = null;
      expect(await none.signIn('secret'), SettingsLightOwnSignInResult.signedIn);
      expect(none.steps, ['current', 'login ana@example.org secret', 'forget']);

      final kept = _Steps()..deleteError = ApiException(404, 'gone');
      expect(await kept.signIn('secret'), SettingsLightOwnSignInResult.signedIn);
      expect(kept.steps, ['current', 'login ana@example.org secret', 'delete child-1', 'forget']);
    });
  });

  group('settingsLightOwnSignInProvider, as the card calls it', () {
    late Drift db;
    late MockApiService api;
    late _MockSessionsApi sessions;
    late List<String> steps;
    late ProviderContainer container;
    late _AuthNotifier auth;

    setUpAll(() async {
      db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      await StoreService.init(storeRepository: StoreRepository(db));
    });

    tearDownAll(() async {
      await db.close();
    });

    setUp(() async {
      steps = [];
      api = MockApiService();
      sessions = _MockSessionsApi();
      when(() => api.sessionsApi).thenReturn(sessions);
      when(() => sessions.getSessions()).thenAnswer((_) async {
        steps.add('current');
        return [_session('parent-of-other', current: false), _session('child-1', current: true)];
      });
      when(() => sessions.deleteSession(any())).thenAnswer((invocation) async {
        steps.add('delete ${invocation.positionalArguments.first}');
      });
      await Store.put(StoreKey.pairingSignedInBy, 'Office PC');
      container = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          authProvider.overrideWith((ref) => auth = _AuthNotifier(ref, steps)),
        ],
      );
      container.read(authProvider);
    });

    tearDown(() => container.dispose());

    test('signed in: the current session deleted after the sign in, the line "signed in with" gone', () async {
      final result = await container.read(settingsLightOwnSignInProvider)('secret');
      expect(result, SettingsLightOwnSignInResult.signedIn);
      expect(steps, ['current', 'login ana@example.org secret', 'delete child-1']);
      expect(Store.tryGet(StoreKey.pairingSignedInBy), isNull);
    });

    test('a wrong password: the child kept, the line kept', () async {
      auth.error = ApiException(401, 'Incorrect email or password');
      final result = await container.read(settingsLightOwnSignInProvider)('wrong');
      expect(result, SettingsLightOwnSignInResult.wrongPassword);
      expect(steps, ['current', 'login ana@example.org wrong']);
      verifyNever(() => sessions.deleteSession(any()));
      expect(Store.tryGet(StoreKey.pairingSignedInBy), 'Office PC');
    });
  });
}
