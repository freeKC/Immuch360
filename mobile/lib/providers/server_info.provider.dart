import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/user.model.dart';
import 'package:immich_mobile/models/server_info/server_config.model.dart';
import 'package:immich_mobile/models/server_info/server_disk_info.model.dart';
import 'package:immich_mobile/models/server_info/server_features.model.dart';
import 'package:immich_mobile/models/server_info/server_info.model.dart';
import 'package:immich_mobile/models/server_info/server_version.model.dart';
import 'package:immich_mobile/services/server_info.service.dart';
import 'package:immich_mobile/utils/semver.dart';
import 'package:immich_mobile/utils/version_compatibility.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';

class ServerInfoNotifier extends StateNotifier<ServerInfo> {
  ServerInfoNotifier(this._serverInfoService)
    : super(
        const ServerInfo(
          serverVersion: ServerVersion(major: 0, minor: 0, patch: 0),
          serverFeatures: ServerFeatures(map: true, trash: true, oauthEnabled: false, passwordLogin: true),
          serverConfig: ServerConfig(
            trashDays: 30,
            oauthButtonText: '',
            externalDomain: '',
            mapLightStyleUrl: 'https://tiles.immich.cloud/v1/style/light.json',
            mapDarkStyleUrl: 'https://tiles.immich.cloud/v1/style/dark.json',
          ),
          serverDiskInfo: ServerDiskInfo(diskAvailable: "0", diskSize: "0", diskUse: "0", diskUsagePercentage: 0),
          versionStatus: VersionStatus.upToDate,
        ),
      );

  final ServerInfoService _serverInfoService;
  final _log = Logger("ServerInfoNotifier");

  Future<ServerInfo> getServerInfo() async {
    await getServerVersion();
    await getServerFeatures();
    await getServerConfig();
    await _serverInfoService.refreshSupportedFileExtensions();
    return state;
  }

  Future<void> getServerVersion() async {
    try {
      final serverVersion = await _serverInfoService.getServerVersion();

      // using isClientOutOfDate since that will show to users regardless of if they are an admin
      if (serverVersion == null) {
        state = state.copyWith(versionStatus: VersionStatus.error);
        return;
      }

      await _checkServerVersionMismatch(serverVersion);
    } catch (e, stackTrace) {
      _log.severe("Failed to get server version", e, stackTrace);
      state = state.copyWith(versionStatus: VersionStatus.error);
      return;
    }
  }

  Future<void> _checkServerVersionMismatch(ServerVersion serverVersion, {ServerVersion? latestVersion}) async {
    state = state.copyWith(serverVersion: serverVersion, latestVersion: latestVersion ?? state.latestVersion);

    final packageInfo = await PackageInfo.fromPlatform();
    final SemVer clientVersion = SemVer.fromString(packageInfo.version);

    // "Server update available" when the server itself reports a newer release, or when it is a major or minor release
    // behind the app. Never for a patch: Immuch360's version is the fork's own number and may be a patch ahead of the
    // newest Immich server (app 3.4.2 on a 3.4.1 server whose latest release is 3.4.1), so a patch gap between the app
    // and the server says nothing about the server. The latest release is the one of this call or of an earlier one
    final latest = latestVersion ?? state.latestVersion;
    final serverBehindApp =
        serverVersion < clientVersion &&
        switch (serverVersion.differenceType(clientVersion)) {
          SemVerType.major || SemVerType.minor => true,
          _ => false,
        };
    if ((latest != null && serverVersion < latest) || serverBehindApp) {
      state = state.copyWith(versionStatus: VersionStatus.serverOutOfDate);
      return;
    }

    // "App update available" only when the server is a major release ahead: Immuch360 follows upstream at its own
    // pace, so a newer minor (a 3.5.0 server for app 3.4.0) or a prerelease of the same release (app 3.4.0-rc.0 on a
    // 3.4.0 server) would ask everyone for an update the stores do not have yet, and the API stays compatible within a
    // major. Nor for the newer majors the app is proven against (Immich 4 for the 3.4 line, version_compatibility.dart)
    if (serverVersion.major > provenAppMajor(clientVersion)) {
      state = state.copyWith(versionStatus: VersionStatus.clientOutOfDate);
      return;
    }

    state = state.copyWith(versionStatus: VersionStatus.upToDate);
  }

  void handleReleaseInfo(ServerVersion serverVersion, ServerVersion? latestVersion) {
    // Update local server version
    unawaited(_checkServerVersionMismatch(serverVersion, latestVersion: latestVersion));
  }

  Future<void> getServerFeatures() async {
    final serverFeatures = await _serverInfoService.getServerFeatures();
    if (serverFeatures == null) {
      // What another server, or this one a while ago, said of its conversions is no longer known
      _setRealtimeTranscoding(RealtimeTranscoding.unknown);
      return;
    }
    state = state.copyWith(serverFeatures: serverFeatures);
  }

  /// Asks the server again whether it converts videos while they play, for a video about to need it: what was read when
  /// the app started may be old. Takes 3 s at most.
  Future<RealtimeTranscoding> refreshRealtimeTranscoding() async {
    final realtimeTranscoding = await _serverInfoService.getRealtimeTranscoding();
    if (mounted) {
      _setRealtimeTranscoding(realtimeTranscoding);
    }
    return realtimeTranscoding;
  }

  void _setRealtimeTranscoding(RealtimeTranscoding realtimeTranscoding) {
    state = state.copyWith(serverFeatures: state.serverFeatures.copyWith(realtimeTranscoding: realtimeTranscoding));
  }

  Future<void> getServerConfig() async {
    final serverConfig = await _serverInfoService.getServerConfig();
    if (serverConfig == null) {
      return;
    }
    state = state.copyWith(serverConfig: serverConfig);
  }
}

final serverInfoProvider = StateNotifierProvider<ServerInfoNotifier, ServerInfo>((ref) {
  return ServerInfoNotifier(ref.read(serverInfoServiceProvider));
});

final versionWarningPresentProvider = Provider.family<bool, UserDto?>((ref, user) {
  final serverInfo = ref.watch(serverInfoProvider);
  return switch (serverInfo.versionStatus) {
    VersionStatus.clientOutOfDate || VersionStatus.error => true,
    VersionStatus.serverOutOfDate => serverInfo.latestVersion != null && (user?.isAdmin ?? false),
    VersionStatus.upToDate => false,
  };
});
