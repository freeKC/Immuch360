import 'package:flutter/foundation.dart';
import 'package:openapi/api.dart';

abstract interface class _Dynamic {
  /// The default of a field of [value], the answer being upgraded
  Object? resolve(Map value);
}

class _CurrentTimestamp implements _Dynamic {
  const _CurrentTimestamp();

  @override
  Object? resolve(Map value) => DateTime.now().toIso8601String();
}

/// The value of the field [key] of the same answer
class _SameAs implements _Dynamic {
  const _SameAs(this.key);

  final String key;

  @override
  Object? resolve(Map value) => value[key];
}

const _now = _CurrentTimestamp();

@visibleForTesting
final Map<String, Map<String, Object?>> openApiPatches = {
  'UserPreferencesResponseDto': {
    'download.includeEmbeddedVideos': false,
    'folders': FoldersResponse(enabled: false, sidebarWeb: false).toJson(),
    'memories': MemoriesResponse(enabled: true, duration: 5, sidebarWeb: false).toJson(),
    'ratings': RatingsResponse(enabled: false).toJson(),
    'people': PeopleResponse(enabled: true, sidebarWeb: false, updateStrategy: PersonUpdateStrategy.everyone).toJson(),
    'tags': TagsResponse(enabled: false, sidebarWeb: false).toJson(),
    'sharedLinks': SharedLinksResponse(enabled: true, sidebarWeb: false).toJson(),
    'cast': CastResponse(gCastEnabled: false).toJson(),
    'albums': {'defaultAssetOrder': 'desc'},
    'recentlyAdded': RecentlyAddedResponse(sidebarWeb: false).toJson(),
  },
  'PublicConfigDto': {
    'map': PublicConfigMapDto(
      enabled: true,
      lightStyle: 'https://tiles.immich.cloud/v1/style/light.json',
      darkStyle: 'https://tiles.immich.cloud/v1/style/dark.json',
    ).toJson(),
    'ffmpeg': PublicConfigFFmpegDto(realtime: PublicConfigFFmpegRealtimeDto(enabled: false)).toJson(),
    'passkey': {'enabled': false},
  },
  'ServerConfigDto': {
    'mapLightStyleUrl': 'https://tiles.immich.cloud/v1/style/light.json',
    'mapDarkStyleUrl': 'https://tiles.immich.cloud/v1/style/dark.json',
    'minFaces': 3,
  },
  'UserResponseDto': {'profileChangedAt': _now},
  'AssetResponseDto': {'visibility': 'timeline', 'createdAt': _now, 'isEdited': false},
  'UserAdminResponseDto': {'profileChangedAt': _now, 'clusterGroupId': ''},
  'LoginResponseDto': {'isOnboarded': false},
  'SyncUserV1': {'profileChangedAt': _now, 'hasProfileImage': false},
  'SyncAssetV1': {'isEdited': false},
  'ServerFeaturesDto': {'ocr': false, 'realtimeTranscoding': false, 'backups': false},
  // Immich 4.0 answers a search without its albums, its facets and its total (upstream pull request 33988), which the
  // client of the 3.4.3 spec requires: a 3.4 server answered no album and counted the items of the page as the total
  'SearchAssetResponseDto': {'nextCursor': null, 'total': const _SameAs('count'), 'facets': const []},
  'SearchResponseDto': {
    'albums': {'total': 0, 'count': 0, 'items': const [], 'facets': const []},
  },
  'MemoriesResponse': {'duration': 5, 'sidebarWeb': false},
  'PeopleResponse': {'updateStrategy': 'everyone'},
  'PersonResponseDto': {'otherPeople': const [], 'sharedBy': const [], 'sharedWith': const []},
  'ServerVersionResponseDto': {'featureLevel': 0},
  'WorkflowResponseDto': {'logging': false},
  'AdminConfigDto': {
    'passkey': {'enabled': false, 'domain': null, 'additionalDomains': const []},
  },
  'UserConfigDto': {
    'notifications': UserConfigNotificationsDto(smtp: UserConfigSmtpDto(enabled: false)).toJson(),
    'passkey': {'enabled': false},
  },
};

// ignore: unused-code
void upgradeDto(dynamic value, String targetType) {
  if (value is! Map) {
    return;
  }
  final fields = openApiPatches[targetType];
  if (fields == null) {
    return;
  }
  fields.forEach((key, defaultValue) {
    addDefault(value, key, defaultValue is _Dynamic ? defaultValue.resolve(value) : defaultValue);
  });
}

void addDefault(dynamic value, String keys, dynamic defaultValue) {
  // Loop through the keys and assign the default value if the key is not present
  final List<String> keyList = keys.split('.');
  dynamic current = value;

  for (int i = 0; i < keyList.length - 1; i++) {
    if (current[keyList[i]] == null) {
      current[keyList[i]] = {};
    }
    current = current[keyList[i]];
  }

  if (current[keyList.last] == null) {
    current[keyList.last] = defaultValue;
  }
}
