import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/utils/semver.dart';
import 'package:immich_mobile/utils/version_compatibility.dart';

void main() {
  group('app major version behind server', () {
    const message =
        'Your mobile app version is not compatible with the server! Please update your mobile app to the latest version.';

    test('returns message when app major is behind server major', () {
      final result = getVersionCompatibilityMessage(
        serverVersion: const SemVer(major: 2, minor: 0, patch: 0),
        appVersion: const SemVer(major: 1, minor: 200, patch: 0),
      );
      expect(result, message);
    });

    test('returns null when app major matches server major', () {
      final result = getVersionCompatibilityMessage(
        serverVersion: const SemVer(major: 2, minor: 0, patch: 0),
        appVersion: const SemVer(major: 2, minor: 0, patch: 0),
      );
      expect(result, null);
    });
  });

  group('app major version too far ahead of server', () {
    const message =
        'Your server version is not compatible with the mobile app! Please update your server to the latest version.';

    test('returns message when app major is more than one ahead of server', () {
      final result = getVersionCompatibilityMessage(
        serverVersion: const SemVer(major: 1, minor: 200, patch: 0),
        appVersion: const SemVer(major: 3, minor: 0, patch: 0),
      );
      expect(result, message);
    });

    test('returns null when app major is exactly one ahead of server', () {
      final result = getVersionCompatibilityMessage(
        serverVersion: const SemVer(major: 1, minor: 200, patch: 0),
        appVersion: const SemVer(major: 2, minor: 0, patch: 0),
      );
      expect(result, null);
    });
  });
  // Immuch360 keeps the version name of the Immich line it comes from (3.4.x) and is proven against Immich 4.0 (lot
  // IMMICH-4-READY, 4.0.0-rc.3 and the 4.0.0 API of 17 December 2026): a 4.x server is no reason for a warning, a
  // server of a major the app does not know yet still is
  group('the Immich servers the app is proven against', () {
    const appTooOld =
        'Your mobile app version is not compatible with the server! Please update your mobile app to the latest version.';
    const app = SemVer(major: 3, minor: 4, patch: 8);

    test('app 3.4.8 on Immich 4.0.0, its release candidate and a later 4.x: no warning', () {
      for (final server in const [
        SemVer(major: 4, minor: 0, patch: 0),
        SemVer(major: 4, minor: 0, patch: 0, prerelease: 3),
        SemVer(major: 4, minor: 2, patch: 1),
      ]) {
        expect(
          getVersionCompatibilityMessage(serverVersion: server, appVersion: app),
          isNull,
          reason: '$server',
        );
      }
    });

    test('app 3.4.8 on Immich 5.0.0 or its release candidate, a major it does not know: the warning stays', () {
      for (final server in const [
        SemVer(major: 5, minor: 0, patch: 0),
        SemVer(major: 5, minor: 0, patch: 0, prerelease: 0),
      ]) {
        expect(
          getVersionCompatibilityMessage(serverVersion: server, appVersion: app),
          appTooOld,
          reason: '$server',
        );
      }
    });

    test('app 3.4.8 on Immich 3.4.3 and 2.7.5: no warning, as before', () {
      for (final server in const [SemVer(major: 3, minor: 4, patch: 3), SemVer(major: 2, minor: 7, patch: 5)]) {
        expect(
          getVersionCompatibilityMessage(serverVersion: server, appVersion: app),
          isNull,
          reason: '$server',
        );
      }
    });

    test('app 3.4.8 on Immich 1.x, really too old: the server warning stays', () {
      expect(
        getVersionCompatibilityMessage(serverVersion: const SemVer(major: 1, minor: 135, patch: 3), appVersion: app),
        'Your server version is not compatible with the mobile app! Please update your server to the latest version.',
      );
    });
  });
}
