import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/models/server_info/server_config.model.dart';
import 'package:immich_mobile/models/server_info/server_disk_info.model.dart';
import 'package:immich_mobile/models/server_info/server_features.model.dart';
import 'package:immich_mobile/models/server_info/server_version.model.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/debug_print.dart';

final serverInfoServiceProvider = Provider(
  (ref) => ServerInfoService(ref.watch(apiServiceProvider), ref.watch(driftProvider).backupRepository),
);

class ServerInfoService {
  final ApiService _apiService;
  final BackupRepository _backupRepository;

  const ServerInfoService(this._apiService, this._backupRepository);

  Future<ServerDiskInfo?> getDiskInfo() async {
    try {
      final dto = await _apiService.serverInfoApi.getStorage();
      if (dto != null) {
        return ServerDiskInfo.fromDto(dto);
      }
    } catch (e) {
      dPrint(() => "Error [getDiskInfo] $e");
    }
    return null;
  }

  Future<ServerVersion?> getServerVersion() async {
    try {
      final dto = await _apiService.serverInfoApi.getServerVersion();
      if (dto != null) {
        return ServerVersion.fromDto(dto);
      }
    } catch (e) {
      dPrint(() => "Error [getServerVersion] $e");
    }
    return null;
  }

  Future<ServerFeatures?> getServerFeatures() async {
    final realtimeTranscoding = getRealtimeTranscoding();
    try {
      final dto = await _apiService.serverInfoApi.getServerFeatures();
      if (dto != null) {
        return ServerFeatures.fromDto(dto, realtimeTranscoding: await realtimeTranscoding);
      }
    } catch (e) {
      dPrint(() => "Error [getServerFeatures] $e");
    }
    return null;
  }

  /// The longest [getRealtimeTranscoding] takes
  static const realtimeTranscodingTimeout = Duration(seconds: 3);

  /// Whether the server converts videos while they play, asked now. Read from its public configuration (Immich 3.2 and
  /// later), which replaces GET /server/features, and from the latter on a server that does not have it. The answers
  /// are read as they came: the generated classes take a field that is missing for false.
  Future<RealtimeTranscoding> getRealtimeTranscoding() async {
    try {
      return await _readRealtimeTranscoding().timeout(realtimeTranscodingTimeout);
    } catch (e) {
      dPrint(() => "Error [getRealtimeTranscoding] ${e.runtimeType}");
      return RealtimeTranscoding.unknown;
    }
  }

  Future<RealtimeTranscoding> _readRealtimeTranscoding() async {
    final config = await _apiService.configPublicApi.getPublicConfigWithHttpInfo();
    if (config.statusCode == 200) {
      return switch (jsonDecode(config.body)) {
        {'ffmpeg': {'realtime': {'enabled': final bool enabled}}} => _realtimeTranscodingOf(enabled),
        _ => RealtimeTranscoding.unknown,
      };
    }
    if (config.statusCode != 404) {
      return RealtimeTranscoding.unknown;
    }
    final features = await _apiService.serverInfoApi.getServerFeaturesWithHttpInfo();
    return switch (features.statusCode == 200 ? jsonDecode(features.body) : null) {
      {'realtimeTranscoding': final bool enabled} => _realtimeTranscodingOf(enabled),
      _ => RealtimeTranscoding.unknown,
    };
  }

  static RealtimeTranscoding _realtimeTranscodingOf(bool enabled) =>
      enabled ? RealtimeTranscoding.on : RealtimeTranscoding.off;

  Future<ServerConfig?> getServerConfig() async {
    try {
      final dto = await _apiService.serverInfoApi.getServerConfig();
      if (dto != null) {
        return ServerConfig.fromDto(dto);
      }
    } catch (e) {
      dPrint(() => "Error [getServerConfig] $e");
    }
    return null;
  }

  Future<void> refreshSupportedFileExtensions() async {
    try {
      final dto = await _apiService.serverInfoApi.getSupportedMediaTypes();
      if (dto == null) {
        return;
      }

      final extensions = {...dto.image, ...dto.video};
      if (!setEquals(extensions, SettingsRepository.instance.appConfig.supportedFileExtensions)) {
        await SettingsRepository.instance.write(SettingsKey.supportedFileExtensions, extensions);
        await _backupRepository.clearUnsupported();
      }
    } catch (e) {
      dPrint(() => "Error [refreshSupportedFileExtensions] $e");
    }
  }
}
