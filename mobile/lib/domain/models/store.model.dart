import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:immich_mobile/domain/models/user.model.dart';

part 'store.model.freezed.dart';

/// Key for each possible value in the `Store`.
/// Defines the data type for each value
enum StoreKey<T> {
  version<int>._(0),
  currentUser<UserDto>._(2),
  deviceId<String>._(4),
  serverUrl<String>._(10),
  accessToken<String>._(11),
  serverEndpoint<String>._(12),
  advancedTroubleshooting<bool>._(114),
  enableHapticFeedback<bool>._(126),

  manageLocalMediaAndroid<bool>._(137),
  // Read-only Mode settings
  readonlyModeEnabled<bool>._(138),

  syncMigrationStatus<String>._(1013),

  // Keys of this fork start at 5000, away from the ranges upstream uses (0 to 16, 100 to 141, 1000 to 1013)
  /// Stereo layout the user picked in the Spatial 2.5D player, per asset: a JSON map from the asset id (the server
  /// id when there is one, else the id on the device) to a SpatialStereoLayout name
  spatialLayoutOverrides<String>._(5000),

  /// Assets the user chose to view as 360° although the server does not flag them: a JSON list of asset keys, the
  /// same as for the stereo layouts above, the latest choice last
  forcedPanoramaAssets<String>._(5001),

  /// Coverage of the sphere the user picked in a 360° viewer, per asset: a JSON map from the asset key, the same as
  /// for the stereo layouts above, to a SphereCoverage name ("full" or "half"), the latest choice last
  sphereCoverageOverrides<String>._(5002),

  /// The app runs without an Immich server: the photos and videos of this device only, no account, no sync, no
  /// backup. Set by "Use without a server" on the login page, cleared when a server is connected
  localSession<bool>._(5003),

  /// 360° photos and videos found on this device by reading their files (the server knows nothing about them):
  /// a JSON map from the local asset id to what was found, the latest entries last
  localPanoramaAssets<String>._(5004),

  /// The network shares of the types builds 19 and older know (SMB, WebDAV, DLNA) the user added: a JSON list of
  /// NetworkSource, in the order they were added. Never holds a password, those live in the secure storage
  networkSources<String>._(5005),

  /// Apple spatial media found by reading their files (the server tells nothing about them), so that a photo is read
  /// once: a JSON map from `r:<remote id>:<checksum>` or `l:<local id>:<updatedAt ms>` to what was found, the latest
  /// entries last
  appleSpatialAssets<String>._(5020),

  /// Install id of this phone in "Share this phone on the network", 16 hex digits generated once: the headset knows
  /// the share by it when the address changes, and the phone skips its own share when it looks for others
  phoneShareId<String>._(5021),

  /// The network sources of the types that build 19 and older do not know (Plex servers, Tapo cameras, any later
  /// type): a JSON list like networkSources. Kept apart because those builds drop the sources of a type they do not
  /// know and write their list back without them; this key they never load
  networkSourcesExtra<String>._(5022),

  /// X-Plex-Client-Identifier of this install, 32 hex digits made on first use: the Plex server lists the app once per
  /// install
  plexClientIdentifier<String>._(5023),

  /// What each Plex server said about its address outside home at the last connection at home: a JSON map from the
  /// source id to {host, port, mapping, at}. Apart from the sources, whose change closes the open connection
  plexLearnedAddresses<String>._(5024),

  /// The photos and videos of the network shares found 360° when the app read them (the 360° badge of a share folder,
  /// a viewer), for the 360° list: a JSON list of NetworkPanoramaFile, the latest found last
  networkPanoramaFiles<String>._(5025),

  /// The flat photos turned with the one-key rotation of the viewers and kept on this device (see view_rotation.dart):
  /// a JSON map from `a:<asset key>` to the quarter turns, and from `n:<source id>:<path>` to the quarter turns, size
  /// and date of a file of a share, the latest last
  viewRotations<String>._(5026),

  /// The name of this big screen (a TV, the Quest window, a computer) on the server: the one the user confirmed on the
  /// phone that signed it in, else the name of the device. Its session is named "Immuch360 on" and that name, and the
  /// big screens send it in their device headers so that the server keeps that name (sign in with your phone)
  pairingScreenLabel<String>._(5027),

  /// The phone that signed this big screen in, for the line "Signed in as ... with ..." of the account dialog;
  /// removed at the sign out
  pairingSignedInBy<String>._(5028),

  /// The TVs and computers this phone signed in ("Connected by this phone"): a JSON list of {sessionId, label, kind,
  /// os, at}. Never a token: the sessions are the server's, this list only names them; removed at the sign out
  pairedScreens<String>._(5029),

  /// The DJI live video showed a live picture from a remote once on this install: the plug step may then offer to open
  /// the live screen when the remote is plugged in
  djiLivePictureSeen<bool>._(5030),

  /// That offer was answered, yes or not now: it is not made again, and the switch stays in Advanced
  djiLiveOfferAnswered<bool>._(5031),

  /// No longer read from the build of 25 October, when the ring became on by default ([djiObstacleRingOff]); kept so
  /// that its number is never given again, its value removed at the start (djiRetiredSettings)
  djiObstacleAlertOn<bool>._(5032),

  /// The obstacle sound was turned off in Advanced, on a phone, a headset or a TV: it is on by default everywhere
  djiObstacleSoundOff<bool>._(5033),

  /// No longer read from the build of 25 October ([djiHeadsetLowestDelayOff]); kept so that its number is never given
  /// again, its value removed at the start (djiRetiredSettings)
  djiHeadsetLowestDelay<bool>._(5034),

  /// "Glow from" of the obstacle ring, in centimetres: 300 when never set
  djiObstacleFarCm<int>._(5040),

  /// "Strong glow from" of the obstacle ring, in centimetres: 100 when never set
  djiObstacleNearCm<int>._(5041),

  /// "Show the side, not confirmed yet": the ring's side while our captures only make it likely, off by default
  djiObstacleSideTest<bool>._(5042),

  /// "Show the side" was turned off once the side is proven: it is on by default then
  djiObstacleSideOff<bool>._(5043),

  /// No longer read from the build of 25 October ([djiObstacleHapticOff]); kept so that its number is never given
  /// again, its value removed at the start (djiRetiredSettings)
  djiObstacleHapticOn<bool>._(5044),

  /// No longer read from the build of 25 October ([djiObstacleNumbersOff]); kept so that its number is never given
  /// again, its value removed at the start (djiRetiredSettings)
  djiObstacleNumbersOn<bool>._(5045),

  /// No longer read from the build of 25 October: a TV's sound is on by default and kept in [djiObstacleSoundOff]; kept
  /// so that its number is never given again, its value removed at the start (djiRetiredSettings)
  djiObstacleTvSoundOn<bool>._(5046),

  /// Every experimental switch of the DJI pages is on by default (FreeKC's rule of 25 October): these say the pilot
  /// turned one off. The obstacle ring, while its data is not proven, on a phone; on a TV or a headset, the ring on that
  /// screen
  djiObstacleRingOff<bool>._(5047),

  /// "Vibrate with the tick", on a phone with a vibrator
  djiObstacleHapticOff<bool>._(5048),

  /// "Show the distance by the glow", on each device
  djiObstacleNumbersOff<bool>._(5049),

  /// "Lowest delay (less smoothing)", on a headset
  djiHeadsetLowestDelayOff<bool>._(5050),

  /// The obstacle indicator drawn as a frame at the picture's edges: a circle around the centre by default, on each
  /// device
  djiObstacleShapeFrame<bool>._(5051),

  /// "Play from a phone" was turned off on this big screen (a TV, the Quest window, a computer): on by default, the
  /// lab rule. 5460 and on are the numbers of the play on the TV lot of release 45, apart from the lots of that night
  playFromPhoneOff<bool>._(5460),

  /// "Ask before a phone plays" on a TV or a computer: off by default (the phone's user chose the film); the Quest
  /// always asks
  playFromPhoneAsk<bool>._(5461),

  /// Backup album choices restored from a settings file before this device's albums were listed (a new install,
  /// before its first scan): a JSON object {"replace": bool, "albums": [{id, name, selection}]}, applied and removed
  /// after the next scan of the device (see SettingsFileService.applyPendingBackupAlbums). 5480 and on are the
  /// numbers of the settings file lot of release 46
  pendingBackupAlbums<String>._(5480),

  /// The version picked on the page of a Plex film that has several (release 47): a JSON map from
  /// `<source id>:<ratingKey>` to the id of the Plex Media picked, the latest last. Kept on this device only (the
  /// default depends on the screen). 5470 and on are the numbers of the Plex audio and versions lot of release 47
  plexFilmVersions<String>._(5470),

  /// The id of this install in the DeviceId of the requests to Jellyfin and Emby servers (release 49): 32 hex digits
  /// made on first use, followed by the start of the source id in each request (see jellyfinDeviceIdOf). Never
  /// exported: another device that took it would end this one's sessions. 5490 and on are the numbers of the
  /// Jellyfin lot of release 49
  jellyfinDeviceId<String>._(5490),

  /// The sessions this device made for other devices it passed its settings to by light (lot VQ6-SETTINGS-LIGHT), as
  /// a JSON list of SettingsLightChild (id, when, whether the server tells first use, used): never a token. Sign out
  /// clears it (the children end with this device's session). 5500 and on are the numbers of that lot
  settingsLightChildren<String>._(5500),

  /// The invitation to rate the app: its opens, viewings, crashes and asks, one JSON object (RateAppState of
  /// lib/domain/models/rate_app.dart). Sign out keeps it, an uninstall removes it
  rateAppState<String>._(5052),

  // Legacy keys that have been migrated to the new metadata store
  legacyBackupRequireCharging<bool>._(7),
  legacyBackupTriggerDelay<int>._(8),
  legacySyncAlbums<bool>._(131),
  legacyEnableBackup<bool>._(1003),
  legacyUseWifiForUploadVideos<bool>._(1004),
  legacyUseWifiForUploadPhotos<bool>._(1005),
  legacySelectedAlbumSortOrder<int>._(113),
  legacySelectedAlbumSortReverse<bool>._(123),
  legacyAlbumGridView<bool>._(140),
  legacyAutoEndpointSwitching<bool>._(132),
  legacyPreferredWifiName<String>._(133),
  legacyLocalEndpoint<String>._(134),
  legacyExternalEndpointList<String>._(135),
  legacyCustomHeaders<String>._(127),
  legacyLoopVideo<bool>._(117),
  legacyLoadOriginalVideo<bool>._(136),
  legacyAutoPlayVideo<bool>._(139),
  legacyTapToNavigate<bool>._(141),
  legacyPreferRemoteImage<bool>._(116),
  legacyLoadOriginal<bool>._(101),
  legacyPrimaryColor<String>._(128),
  legacyDynamicTheme<bool>._(129),
  legacyColorfulInterface<bool>._(130),
  legacyThemeMode<String>._(102),
  legacyCleanupKeepFavorites<bool>._(1008),
  legacyCleanupKeepMediaType<int>._(1009),
  legacyCleanupKeepAlbumIds<String>._(1010),
  legacyCleanupCutoffDaysAgo<int>._(1011),
  legacyCleanupDefaultsInitialized<bool>._(1012),
  legacyTilesPerRow<int>._(103),
  legacyGroupAssetsBy<int>._(105),
  legacyStorageIndicator<bool>._(109),
  legacyMapRelativeDate<int>._(119),
  legacyMapShowFavoriteOnly<bool>._(118),
  legacyMapIncludeArchived<bool>._(121),
  legacyMapThemeMode<int>._(124),
  legacyMapwithPartners<bool>._(125),
  legacyLogLevel<int>._(115);

  const StoreKey._(this.id);
  final int id;
  Type get type => T;
}

@freezed
abstract class StoreDto<T> with _$StoreDto<T> {
  const factory StoreDto(StoreKey<T> key, T? value) = _StoreDto<T>;
}
