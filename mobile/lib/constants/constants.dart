import 'dart:io';

const String kMobileMetadataKey = "mobile-app";

// Number of log entries to retain on app start
const int kLogTruncateLimit = 2000;
// Number of log entries that triggers the trim back to kLogTruncateLimit
const int kLogTruncateThreshold = 3000;

// Sync
const int kSyncEventBatchSize = 5000;

// Hash batch limits
final int kBatchHashFileLimit = Platform.isIOS ? 32 : 512;

// Secure storage keys
const String kSecuredPinCode = "secured_pin_code";

// background_downloader task groups
const String kManualUploadGroup = 'manual_upload_group';
const String kBackupGroup = 'backup_group';
const String kBackupLivePhotoGroup = 'backup_live_photo_group';
const String kDownloadGroupImage = 'group_image';
const String kDownloadGroupVideo = 'group_video';
const String kDownloadGroupLivePhoto = 'group_livephoto';
const String kShareDownloadGroup = 'group_share';

// Timeline constants
const int kTimelineAssetLoadBatchSize = 1024;
const int kTimelineAssetLoadOppositeSize = 64;

// Widget keys
const String kWidgetAuthToken = "widget_auth_token";
const String kWidgetServerEndpoint = "widget_server_url";
const String kWidgetCustomHeaders = "widget_custom_headers";

// add widget identifiers here for new widgets
// these are used to force a widget refresh
// (iOSName, androidFQDN)
const List<(String, String)> kWidgetNames = [
  ('com.immich.widget.random', 'app.alextran.immich.widget.RandomReceiver'),
  ('com.immich.widget.memory', 'app.alextran.immich.widget.MemoryReceiver'),
];

const int kMinMonthsToEnableScrubberSnap = 12;

/// The --flavor of the headset APK (build.sh on ai1 and immuch360-release.yml build it with --flavor quest), the only
/// one with LiteRT and the splat module.
const String kQuestFlavor = 'quest';

const String kImmichAppStoreLink = "https://apps.apple.com/us/app/immuch360-360-3d-player/id6817655965";
const String kImmichPlayStoreLink = "https://play.google.com/store/apps/details?id=com.aprogsys.immuch360";
const String kImmichLatestRelease = "https://github.com/freeKC/Immuch360/releases/latest";
const String kImmichServerLatestRelease = "https://github.com/immich-app/immich/releases/latest";

/// The page of the app on the Meta Horizon Store, where the store build of the Quest is updated.
const String kHorizonStoreLink = "https://www.meta.com/experiences/immuch360/1384208401440714/";

/// The download page of the website, with the installers of the computers (the GitHub Latest release is the Android
/// one and holds no desktop file).
const String kWebsiteDownloadLink = "https://immuch360.com/download/";

/// Hides the debug banner of debug builds, for store screenshots taken on a simulator
/// (`--dart-define=IMMUCH_SCREENSHOTS=true`).
const bool kScreenshotMode = bool.fromEnvironment("IMMUCH_SCREENSHOTS");

const int kPhotoTabIndex = 0;
const int kSearchTabIndex = 1;
const int kAlbumTabIndex = 2;
// ignore: unused-code
const int kLibraryTabIndex = 3;

// Workaround for SQLite's variable limit (SQLITE_MAX_VARIABLE_NUMBER = 32766)
const int kDriftMaxChunk = 32000;
