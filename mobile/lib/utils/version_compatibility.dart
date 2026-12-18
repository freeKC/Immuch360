import 'dart:math';

import 'package:immich_mobile/utils/semver.dart';

/// The newest Immich server major each line of the app is proven against, by the major of its version name. Immuch360
/// keeps the version name of the Immich line it comes from (3.4.x) while it already works with Immich 4: proven against
/// 4.0.0-rc.3, whose API is the one of 4.0.0 (lot IMMICH-4-READY, 18 December 2026). A line that is not listed is proven
/// against its own major only. Raise a line only once the app has been proven against the next major.
const provenServerMajors = {3: 4};

/// The major the app counts as its own against a server: its version name's, or the newest it is proven against
int provenAppMajor(SemVer appVersion) => max(appVersion.major, provenServerMajors[appVersion.major] ?? 0);

String? getVersionCompatibilityMessage({required SemVer serverVersion, required SemVer appVersion}) {
  // Add latest compat info up top

  // ensure mobile app major version is not behind server major version, the majors the app is proven against included
  if (provenAppMajor(appVersion) < serverVersion.major) {
    return 'Your mobile app version is not compatible with the server! Please update your mobile app to the latest version.';
  }

  // ensure mobile app major version is not ahead of server major version by more than 1 major version
  if (appVersion.major > serverVersion.major + 1) {
    return 'Your server version is not compatible with the mobile app! Please update your server to the latest version.';
  }

  return null;
}
