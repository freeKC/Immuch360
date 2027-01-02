import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:immich_mobile/constants/colors.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/spatial/viewer_position.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/config/ai_immersive_config.dart';
import 'package:immich_mobile/domain/models/config/album_config.dart';
import 'package:immich_mobile/domain/models/config/backup_config.dart';
import 'package:immich_mobile/domain/models/config/cleanup_config.dart';
import 'package:immich_mobile/domain/models/config/feature_message_config.dart';
import 'package:immich_mobile/domain/models/config/image_config.dart';
import 'package:immich_mobile/domain/models/config/kiosk_config.dart';
import 'package:immich_mobile/domain/models/config/map_config.dart';
import 'package:immich_mobile/domain/models/config/network_config.dart';
import 'package:immich_mobile/domain/models/config/share_config.dart';
import 'package:immich_mobile/domain/models/config/slideshow_config.dart';
import 'package:immich_mobile/domain/models/config/theme_config.dart';
import 'package:immich_mobile/domain/models/config/timeline_config.dart';
import 'package:immich_mobile/domain/models/config/viewer_config.dart';
import 'package:immich_mobile/domain/models/film_player_preference.dart';
import 'package:immich_mobile/domain/models/headset_slideshow_look.dart';
import 'package:immich_mobile/domain/models/log.model.dart';
import 'package:immich_mobile/domain/models/realtime_conversion.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/providers/album/album_sort_by_options.provider.dart';
import 'package:immich_mobile/utils/semver.dart';

part 'app_config.freezed.dart';

const defaultConfig = AppConfig();

@freezed
abstract class AppConfig with _$AppConfig {
  const AppConfig._();

  const factory AppConfig({
    @Default(LogLevel.info) LogLevel logLevel,
    // Stored by name: older builds skip a setting whose name they do not know
    @Default(TvLayoutMode.auto) TvLayoutMode tvLayout,
    @Default(ThemeConfig()) ThemeConfig theme,
    @Default(CleanupConfig()) CleanupConfig cleanup,
    @Default(MapConfig()) MapConfig map,
    @Default(TimelineConfig()) TimelineConfig timeline,
    @Default(ImageConfig()) ImageConfig image,
    @Default(ViewerConfig()) ViewerConfig viewer,
    @Default(SlideshowConfig()) SlideshowConfig slideshow,
    @Default(AlbumConfig()) AlbumConfig album,
    @Default(BackupConfig()) BackupConfig backup,
    @Default(NetworkConfig()) NetworkConfig network,
    @Default(ShareConfig()) ShareConfig share,
    Set<String>? supportedFileExtensions,
    @Default(FeatureMessageConfig()) FeatureMessageConfig featureMessage,
    // Stored by name, like the others: older builds skip them
    @Default(false) bool uploadTagSpheres,
    // The DJI drone page, experimental but on by default from build 27: Settings, Advanced turns it off
    @Default(true) bool djiImportEnabled,
    // The DJI link diagnostics page, experimental and on by default like the other experimental switches: Settings,
    // Advanced turns it off. Nothing on that page sends anything to an aircraft.
    @Default(true) bool djiLinkEnabled,
    // The AI features, see AiImmersiveConfig: on by default like the other experimental switches
    @Default(AiImmersiveConfig()) AiImmersiveConfig aiImmersive,
    // The kiosk mode of the Meta Quest, see KioskConfig: on by default, nothing happens until a media is chosen
    @Default(KioskConfig()) KioskConfig kiosk,
  }) = _AppConfig;

  T read<T>(SettingsKey<T> key) =>
      (switch (key) {
            .logLevel => logLevel,
            .tvLayout => tvLayout,
            .themePrimaryColor => theme.primaryColor,
            .themeMode => theme.mode,
            .themeDynamic => theme.dynamicTheme,
            .themeColorfulInterface => theme.colorfulInterface,
            .imagePreferRemote => image.preferRemote,
            .imageLoadOriginal => image.loadOriginal,
            .viewerLoopVideo => viewer.loopVideo,
            .viewerLoopVideoOnTv => viewer.loopVideoOnTv,
            .viewerResumeVideos => viewer.resumeVideos,
            .viewerResumeMinMinutes => viewer.resumeMinMinutes,
            .viewerLoadOriginalVideo => viewer.loadOriginalVideo,
            .viewerAutoPlayVideo => viewer.autoPlayVideo,
            .viewerTapToNavigate => viewer.tapToNavigate,
            .viewerTvShowDateTime => viewer.tvShowDateTime,
            .viewerSpatial25d => viewer.spatial25d,
            .viewerSpatialMoveWith => viewer.spatialMoveWith,
            .viewerSpatialSensitivity => viewer.spatialSensitivity,
            .viewerSpatialReverse => viewer.spatialReverse,
            .viewerStabilizeVideos => viewer.stabilizeVideos,
            .viewerPanoramaGyroscope => viewer.panoramaGyroscope,
            .viewerReverseThumbstickTurn => viewer.reverseThumbstickTurn,
            .viewerFlat3dByName => viewer.flat3dByName,
            .viewerSharpFlatScreens => viewer.sharpFlatScreens,
            .viewerFrostedFlatScreens => viewer.frostedFlatScreens,
            .viewerSlideshowBackground => viewer.slideshowBackground,
            .viewerSlideshowTransition => viewer.slideshowTransition,
            .viewerGaussianSplats => viewer.gaussianSplats,
            .viewerLargeSplats => viewer.largeSplats,
            .viewerHighPerformanceGpu => viewer.highPerformanceGpu,
            .viewerKeepAllGaussians => viewer.keepAllGaussians,
            .viewerMarkSplatPhotos => viewer.markSplatPhotos,
            .viewerAv2Videos => viewer.av2Videos,
            .viewerSpatialWebcam => viewer.spatialWebcam,
            .viewerSpatialWebcamConsent => viewer.spatialWebcamConsent,
            .viewerSpatialCamera => viewer.spatialCamera,
            .viewerVideoSource => viewer.videoSource,
            .viewerRealtimeConversion => viewer.realtimeConversion,
            .viewerFilmWikipedia => viewer.filmWikipedia,
            .viewerFilmPlayer => viewer.filmPlayer,
            .viewerPlexConversion => viewer.plexConversion,
            .networkAutoEndpointSwitching => network.autoEndpointSwitching,
            .networkPreferredWifiName => network.preferredWifiName,
            .networkLocalEndpoint => network.localEndpoint,
            .networkExternalEndpointList => network.externalEndpointList,
            .networkCustomHeaders => network.customHeaders,
            .albumSortMode => album.sortMode,
            .albumIsReverse => album.isReverse,
            .albumIsGrid => album.isGrid,
            .backupEnabled => backup.enabled,
            .backupUseCellularForVideos => backup.useCellularForVideos,
            .backupUseCellularForPhotos => backup.useCellularForPhotos,
            .backupRequireCharging => backup.requireCharging,
            .backupTriggerDelay => backup.triggerDelay,
            .backupSyncAlbums => backup.syncAlbums,
            .timelineTilesPerRow => timeline.tilesPerRow,
            .timelineGroupAssetsBy => timeline.groupAssetsBy,
            .timelineStorageIndicator => timeline.storageIndicator,
            .timelineSmoothScrubbing => timeline.smoothScrubbing,
            .mapShowFavoriteOnly => map.favoritesOnly,
            .mapRelativeDate => map.relativeDays,
            .mapCustomFrom => map.customFrom,
            .mapCustomTo => map.customTo,
            .mapIncludeArchived => map.includeArchived,
            .mapThemeMode => map.themeMode,
            .mapWithPartners => map.withPartners,
            .cleanupKeepFavorites => cleanup.keepFavorites,
            .cleanupKeepMediaType => cleanup.keepMediaType,
            .cleanupKeepAlbumIds => cleanup.keepAlbumIds,
            .cleanupCutoffDaysAgo => cleanup.cutoffDaysAgo,
            .cleanupDefaultsInitialized => cleanup.defaultsInitialized,
            .shareFileType => share.fileType,
            .slideshowRepeat => slideshow.repeat,
            .slideshowDuration => slideshow.duration,
            .slideshowLook => slideshow.look,
            .slideshowDirection => slideshow.direction,
            .supportedFileExtensions => supportedFileExtensions,
            .featureMessageSeenRelease => featureMessage.seenRelease,
            .uploadTagSpheres => uploadTagSpheres,
            .djiImportEnabled => djiImportEnabled,
            .djiLinkEnabled => djiLinkEnabled,
            .aiImmersiveEnabled => aiImmersive.enabled,
            .aiImmersiveOlderHeadsets => aiImmersive.olderHeadsets,
            .aiReliefQuestMode => aiImmersive.questMode,
            .aiReliefStrength => aiImmersive.questStrength,
            .kioskEnabled => kiosk.enabled,
            .kioskMedia => kiosk.media,
            .kioskEndText => kiosk.endText,
          })
          as T;

  factory AppConfig.fromEntries(Map<SettingsKey, Object?> overrides) =>
      overrides.entries.fold(const AppConfig(), (config, entry) => config.write(entry.key, entry.value));

  AppConfig write<T, U extends T>(SettingsKey<T> key, U value) {
    return switch (key) {
      .logLevel => copyWith(logLevel: value as LogLevel),
      .tvLayout => copyWith(tvLayout: value as TvLayoutMode),
      .themePrimaryColor => copyWith(theme: theme.copyWith(primaryColor: value as ImmichColorPreset)),
      .themeMode => copyWith(theme: theme.copyWith(mode: value as ThemeMode)),
      .themeDynamic => copyWith(theme: theme.copyWith(dynamicTheme: value as bool)),
      .themeColorfulInterface => copyWith(theme: theme.copyWith(colorfulInterface: value as bool)),
      .imagePreferRemote => copyWith(image: image.copyWith(preferRemote: value as bool)),
      .imageLoadOriginal => copyWith(image: image.copyWith(loadOriginal: value as bool)),
      .viewerLoopVideo => copyWith(viewer: viewer.copyWith(loopVideo: value as bool)),
      .viewerLoopVideoOnTv => copyWith(viewer: viewer.copyWith(loopVideoOnTv: value as bool)),
      .viewerResumeVideos => copyWith(viewer: viewer.copyWith(resumeVideos: value as bool)),
      .viewerResumeMinMinutes => copyWith(viewer: viewer.copyWith(resumeMinMinutes: value as int)),
      .viewerLoadOriginalVideo => copyWith(viewer: viewer.copyWith(loadOriginalVideo: value as bool)),
      .viewerAutoPlayVideo => copyWith(viewer: viewer.copyWith(autoPlayVideo: value as bool)),
      .viewerTapToNavigate => copyWith(viewer: viewer.copyWith(tapToNavigate: value as bool)),
      .viewerTvShowDateTime => copyWith(viewer: viewer.copyWith(tvShowDateTime: value as bool)),
      .viewerSpatial25d => copyWith(viewer: viewer.copyWith(spatial25d: value as bool)),
      .viewerSpatialMoveWith => copyWith(viewer: viewer.copyWith(spatialMoveWith: value as ViewerPositionKind?)),
      .viewerSpatialSensitivity => copyWith(viewer: viewer.copyWith(spatialSensitivity: value as int)),
      .viewerSpatialReverse => copyWith(viewer: viewer.copyWith(spatialReverse: value as bool)),
      .viewerStabilizeVideos => copyWith(viewer: viewer.copyWith(stabilizeVideos: value as bool)),
      .viewerPanoramaGyroscope => copyWith(viewer: viewer.copyWith(panoramaGyroscope: value as bool)),
      .viewerReverseThumbstickTurn => copyWith(viewer: viewer.copyWith(reverseThumbstickTurn: value as bool)),
      .viewerFlat3dByName => copyWith(viewer: viewer.copyWith(flat3dByName: value as bool)),
      .viewerSharpFlatScreens => copyWith(viewer: viewer.copyWith(sharpFlatScreens: value as bool)),
      .viewerFrostedFlatScreens => copyWith(viewer: viewer.copyWith(frostedFlatScreens: value as bool)),
      .viewerSlideshowBackground => copyWith(
        viewer: viewer.copyWith(slideshowBackground: value as SlideshowBackground?),
      ),
      .viewerSlideshowTransition => copyWith(
        viewer: viewer.copyWith(slideshowTransition: value as SlideshowTransition),
      ),
      .viewerGaussianSplats => copyWith(viewer: viewer.copyWith(gaussianSplats: value as bool)),
      .viewerLargeSplats => copyWith(viewer: viewer.copyWith(largeSplats: value as bool)),
      .viewerHighPerformanceGpu => copyWith(viewer: viewer.copyWith(highPerformanceGpu: value as bool)),
      .viewerKeepAllGaussians => copyWith(viewer: viewer.copyWith(keepAllGaussians: value as bool)),
      .viewerMarkSplatPhotos => copyWith(viewer: viewer.copyWith(markSplatPhotos: value as bool)),
      .viewerAv2Videos => copyWith(viewer: viewer.copyWith(av2Videos: value as bool)),
      .viewerSpatialWebcam => copyWith(viewer: viewer.copyWith(spatialWebcam: value as bool)),
      .viewerSpatialWebcamConsent => copyWith(viewer: viewer.copyWith(spatialWebcamConsent: value as bool)),
      .viewerSpatialCamera => copyWith(viewer: viewer.copyWith(spatialCamera: value as String?)),
      .viewerVideoSource => copyWith(viewer: viewer.copyWith(videoSource: value as VideoSourcePolicy?)),
      .viewerRealtimeConversion => copyWith(viewer: viewer.copyWith(realtimeConversion: value as RealtimeConversion)),
      .viewerFilmWikipedia => copyWith(viewer: viewer.copyWith(filmWikipedia: value as bool)),
      .viewerFilmPlayer => copyWith(viewer: viewer.copyWith(filmPlayer: value as FilmPlayerPreference)),
      .viewerPlexConversion => copyWith(viewer: viewer.copyWith(plexConversion: value as bool)),
      .networkAutoEndpointSwitching => copyWith(network: network.copyWith(autoEndpointSwitching: value as bool)),
      .networkPreferredWifiName => copyWith(
        network: network.copyWith(preferredWifiName: .fromNullable(value as String?)),
      ),
      .networkLocalEndpoint => copyWith(network: network.copyWith(localEndpoint: .fromNullable(value as String?))),
      .networkExternalEndpointList => copyWith(network: network.copyWith(externalEndpointList: value as List<String>)),
      .networkCustomHeaders => copyWith(network: network.copyWith(customHeaders: value as Map<String, String>)),
      .albumSortMode => copyWith(album: album.copyWith(sortMode: value as AlbumSortMode)),
      .albumIsReverse => copyWith(album: album.copyWith(isReverse: value as bool)),
      .albumIsGrid => copyWith(album: album.copyWith(isGrid: value as bool)),
      .backupEnabled => copyWith(backup: backup.copyWith(enabled: value as bool)),
      .backupUseCellularForVideos => copyWith(backup: backup.copyWith(useCellularForVideos: value as bool)),
      .backupUseCellularForPhotos => copyWith(backup: backup.copyWith(useCellularForPhotos: value as bool)),
      .backupRequireCharging => copyWith(backup: backup.copyWith(requireCharging: value as bool)),
      .backupTriggerDelay => copyWith(backup: backup.copyWith(triggerDelay: value as int)),
      .backupSyncAlbums => copyWith(backup: backup.copyWith(syncAlbums: value as bool)),
      .timelineTilesPerRow => copyWith(timeline: timeline.copyWith(tilesPerRow: value as int)),
      .timelineGroupAssetsBy => copyWith(timeline: timeline.copyWith(groupAssetsBy: value as GroupAssetsBy)),
      .timelineStorageIndicator => copyWith(timeline: timeline.copyWith(storageIndicator: value as bool)),
      .timelineSmoothScrubbing => copyWith(timeline: timeline.copyWith(smoothScrubbing: value as bool)),
      .mapShowFavoriteOnly => copyWith(map: map.copyWith(favoritesOnly: value as bool)),
      .mapRelativeDate => copyWith(map: map.copyWith(relativeDays: value as int)),
      .mapCustomFrom => copyWith(map: map.copyWith(customFrom: .fromNullable(value as DateTime?))),
      .mapCustomTo => copyWith(map: map.copyWith(customTo: .fromNullable(value as DateTime?))),
      .mapIncludeArchived => copyWith(map: map.copyWith(includeArchived: value as bool)),
      .mapThemeMode => copyWith(map: map.copyWith(themeMode: value as ThemeMode)),
      .mapWithPartners => copyWith(map: map.copyWith(withPartners: value as bool)),
      .cleanupKeepFavorites => copyWith(cleanup: cleanup.copyWith(keepFavorites: value as bool)),
      .cleanupKeepMediaType => copyWith(cleanup: cleanup.copyWith(keepMediaType: value as AssetKeepType)),
      .cleanupKeepAlbumIds => copyWith(cleanup: cleanup.copyWith(keepAlbumIds: value as List<String>)),
      .cleanupCutoffDaysAgo => copyWith(cleanup: cleanup.copyWith(cutoffDaysAgo: value as int)),
      .cleanupDefaultsInitialized => copyWith(cleanup: cleanup.copyWith(defaultsInitialized: value as bool)),
      .shareFileType => copyWith(share: share.copyWith(fileType: value as ShareAssetType)),
      .slideshowRepeat => copyWith(slideshow: slideshow.copyWith(repeat: value as bool)),
      .slideshowDuration => copyWith(slideshow: slideshow.copyWith(duration: value as int)),
      .slideshowLook => copyWith(slideshow: slideshow.copyWith(look: value as SlideshowLook)),
      .slideshowDirection => copyWith(slideshow: slideshow.copyWith(direction: value as SlideshowDirection)),
      .supportedFileExtensions => copyWith(supportedFileExtensions: value as Set<String>?),
      .featureMessageSeenRelease => copyWith(featureMessage: featureMessage.copyWith(seenRelease: value as SemVer)),
      .uploadTagSpheres => copyWith(uploadTagSpheres: value as bool),
      .djiImportEnabled => copyWith(djiImportEnabled: value as bool),
      .djiLinkEnabled => copyWith(djiLinkEnabled: value as bool),
      .aiImmersiveEnabled => copyWith(aiImmersive: aiImmersive.copyWith(enabled: value as bool)),
      .aiImmersiveOlderHeadsets => copyWith(aiImmersive: aiImmersive.copyWith(olderHeadsets: value as bool)),
      .aiReliefQuestMode => copyWith(aiImmersive: aiImmersive.copyWith(questMode: value as ReliefViewMode)),
      .aiReliefStrength => copyWith(aiImmersive: aiImmersive.copyWith(questStrength: value as ReliefStrength)),
      .kioskEnabled => copyWith(kiosk: kiosk.copyWith(enabled: value as bool)),
      .kioskMedia => copyWith(kiosk: kiosk.copyWith(media: value as String?)),
      .kioskEndText => copyWith(kiosk: kiosk.copyWith(endText: value as String?)),
    };
  }
}
