# Platform audit: every `Platform.isAndroid` and `Platform.isIOS` line of the app, read for the computers

Immuch360 Desktop runs the code of the phone app on Windows, macOS and Linux. A test of `Platform.isAndroid`,
`Platform.isIOS`, `CurrentPlatform.isAndroid` or `CurrentPlatform.isIOS` sends a computer down one of the two phone
paths without anyone having decided it: an "iOS, else Android" branch takes the computers to Android, an "Android,
else iOS" branch takes them to iOS. This table records, for each such line of `mobile/lib`, what the computers do
there and whether that is right.

Read on the code of build 20 (`34cbb0665`, tag `v3.3.0-rc.0-20`): 93 lines in 54 files, generated files left out.
Line numbers are those of that commit; the wiring points of the desktop work moved some of them by a few lines.

Kept with each upstream sync (plan 20, section 9): list the lines again with

    git grep -n "Platform\.isAndroid\|Platform\.isIOS" -- mobile/lib ':!*.g.dart'

and give each new line a verdict here. New "iOS else Android" ternaries are caught by
`.github/desktop/check_platform_ternaries.py`, whose allow list follows this table.

Verdicts:

- **right**: the branch the computers take is the right one for them, nothing to do.
- **wired (G1)**: the line got a guarded hand over to `lib/desktop/` in the groundwork of phase 1.
- **hidden**: the feature is not offered on the computers (`deviceFeaturesProvider` or a desktop gate), so the
  line is not reached there.
- **harmless**: reached on the computers, with no effect.
- A verdict that names an agent (LIB, LAN, NET, IMG, UX) is work left to that agent of phase 1, in its own files or
  through the wiring point already there.

The three desktops behave alike on every line below: none of them is Android or iOS, and every desktop gate of the
app reads `CurrentPlatform.isDesktop`. Where Linux or macOS differ later (macOS photo library, Linux file sharing),
the gate is per desktop and is noted.

| Line (build 20) | What the line decides | Windows, Linux, macOS |
|---|---|---|
| `lib/constants/constants.dart:12` | Android branch: 512 files per hash batch | right: files of a folder, no iCloud |
| `lib/domain/services/asset.service.dart:189` | Android media management trash | right: no system trash on the computers |
| `lib/domain/services/background_worker.service.dart:324` | iOS background upload | right: the background worker does not run on the computers |
| `lib/domain/services/background_worker.service.dart:375` | Android background engine | right: idem |
| `lib/domain/services/background_worker.service.dart:381` | Android background engine | right: idem |
| `lib/domain/services/device_permission.service.dart:17` | iOS photos permission, else the Android version | wired (G1): the computers ask .photos of DesktopPermissionRepository; LIB may answer denied until a folder is chosen |
| `lib/domain/services/encoded_image_probe.dart:258` | Android only: the engine gets the formats of its own codecs, the others go to the native decoder at a bounded size or are refused, because the engine of Android decodes them through FlutterJNI.decodeImage at full size and aborts on an OutOfMemoryError (fix-crash-image-decode, 8 November 2026) | right: the engines of the computers have no such fallback; every buffer goes to the engine there, as before, and NativeImageDecodeApi is never called |
| `lib/domain/services/hash.service.dart:61` | Android trashed assets | right: no trash on the computers |
| `lib/domain/services/local_sync.service.dart:48` | Android media management | right |
| `lib/domain/services/local_sync.service.dart:83` | Android full album sync (deletions not detected natively) | iOS like path on the computers: LIB must report removed folders in getMediaChanges, or ask for this branch |
| `lib/domain/services/local_sync.service.dart:94` | iOS cloud albums | right: no cloud album |
| `lib/domain/services/local_sync.service.dart:335` | Android equality on updatedAt, else adjustmentTime and GPS | iOS like comparison on the computers: LIB fills adjustmentTime (file modification time) and the GPS of PlatformAsset, or a change is missed |
| `lib/domain/services/sync_stream.service.dart:210` | Android media management | right |
| `lib/domain/services/sync_stream.service.dart:217` | Android media management | right |
| `lib/domain/services/sync_stream.service.dart:223` | Android media management | right |
| `lib/domain/services/tiff_photos.dart:67` | Android has no TIFF decoder: the server's JPEG of a TIFF, the Dart decoder for the device and the shares (fix-tiff-android, 31 October 2026) | right: Windows and macOS keep their decoders (WIC, Core Graphics); Linux, whose engine reads no TIFF, takes the Dart decoder too (parity lot L07, release 51) |
| `lib/domain/utils/cloud_id_resolver.dart:20` | iOS cloud ids | right |
| `lib/domain/utils/migrate_cloud_ids.dart:32` | iOS cloud ids | right |
| `lib/infrastructure/network/plex/plex_client.dart:184` | Plex platform header, else Platform.operatingSystem | right: "windows", "linux", "macos" |
| `lib/infrastructure/network/plex/plex_client.dart:186` | idem | right |
| `lib/infrastructure/network/plex/plex_tv_auth.dart:306` | plex.tv platform header of "Sign in with Plex", else Platform.operatingSystem | right: "windows", "linux", "macos", as the Plex client |
| `lib/infrastructure/network/plex/plex_tv_auth.dart:308` | idem | right |
| `lib/infrastructure/network/upnp/ssdp.dart:60` | Android multicast socket option | right; LAN checks multicast on Windows |
| `lib/infrastructure/network/upnp/ssdp.dart:69` | SSDP user agent, else Platform.operatingSystem | right |
| `lib/infrastructure/repositories/local_album.repository.dart:70` | iOS assets unique to the album, else every asset of it | right: a file is in one folder |
| `lib/infrastructure/repositories/local_album.repository.dart:169` | Android: an asset is in one album | iOS like path on the computers: correct (it handles several albums), slower; LIB may ask for the Android branch |
| `lib/infrastructure/repositories/local_album.repository.dart:277` | iOS upsert, else Android upsert | right: the Android upsert fits one folder per file |
| `lib/infrastructure/repositories/local_album.repository.dart:369` | Android delete | iOS like path on the computers, correct; same remark as line 169 |
| `lib/infrastructure/repositories/network.repository.dart:21` | URLSession on iOS, else OkHttp | wired (G1): DesktopHttpStack before it |
| `lib/infrastructure/repositories/network.repository.dart:38` | iOS init after headers | right: the desktop headers apply at once |
| `lib/infrastructure/repositories/network.repository.dart:45` | iOS websocket, else OkHttp | wired (G1): DesktopHttpStack.createWebSocket before it |
| `lib/infrastructure/repositories/storage.repository.dart:144` | iOS temporary folder cleanup | right; DesktopStorageRepository overrides it |
| `lib/main.dart:91` | Android high refresh rate | right |
| `lib/main.dart:189` | Android navigation bar colour | right; initApp returns before it on the computers (G1) |
| `lib/main.dart:253` | Android notification texts | right |
| `lib/main.dart:391` | Android deletes the copies of shared files older than a day (lot ANDROID-SHARES-2, 2 January 2027) | right: the computers make none |
| `lib/pages/backup/backup.page.dart:203` | Android battery dialog on resume | right |
| `lib/pages/backup/backup.page.dart:271` | Android background options | right |
| `lib/pages/common/splash_screen.page.dart:431` | iOS background launch: the foreground backup waits for the first resume (upstream, October 2026) | right: the computers never start in the background, their splash starts the foreground backup at once |
| `lib/presentation/actions/delete.action.dart:245` | Android custom delete prompt | right; "Delete from device" hidden on the computers (G1) |
| `lib/presentation/actions/lock.action.dart:63` | Android dialog text, else iOS text | iOS text on the computers; harmless (local files are not deleted on the computers), UX may add a computer text |
| `lib/presentation/actions/share.action.dart:32` | Android share icon, else the iOS one | cosmetic: the iOS share icon on the computers; UX |
| `lib/presentation/pages/asset_troubleshoot.page.dart:134` | iOS cloud details | right |
| `lib/presentation/pages/network/network_video.page.dart:605` | the player of a film is chosen on Android only (film_player_choice.dart, release 46), behind `CurrentPlatform.isDesktop` | right: the computers keep `DesktopVideoView` and the file, no choice, no conversion |
| `lib/presentation/pages/network/network_video.page.dart:649` | idem, for the copy of a film on the device | right |
| `lib/presentation/pages/network/network_video.page.dart:1213` | a failed player hands the film over on Android only, behind `CurrentPlatform.isDesktop` | right: the computers show the error as before |
| `lib/presentation/pages/network/network_video.page.dart:1230` | the server's conversion offered by the audio and Dolby Vision notices (release 47) on Android only, behind `CurrentPlatform.isDesktop` | right: the computers have no conversion, the notice says what it can |
| `lib/presentation/pages/network/network_video.page.dart:1261` | the Dolby Vision profile 5 notice: a device player of Android without a Dolby Vision decoder; libmpv is checked first, so the computers get it | right: the computers' libmpv draws DV 5 in wrong colours, they are told |
| `lib/presentation/pages/network/network_video.page.dart:1286` | the audio AVFoundation decodes, on iOS, behind `CurrentPlatform.isDesktop` | right: the computers return before it (libmpv picks its own track) |
| `lib/presentation/pages/network/network_video.page.dart:1289` | the audio Media3 decodes on Android, behind `CurrentPlatform.isDesktop` | right |
| `lib/providers/network/plex_film_version.provider.dart:77` | the default version of a film avoids a very large file on a phone (Android, iOS), behind `CurrentPlatform.isDesktop` and the TV mode | right: a computer is no phone |
| `lib/providers/network/plex_film_version.provider.dart:83` | the decoders of Android for the default version, after the computers' own branch | right |
| `lib/presentation/pages/network/network_video.page.dart:1389` | the server's conversion offered for a link slower than the film (release 47) on Android only, behind `CurrentPlatform.isDesktop` | right: the computers play the file with libmpv, no conversion; the lighter version stays offered there |
| `lib/presentation/pages/network/phone_share.page.dart:80` | iOS foreground notice | right |
| `lib/presentation/pages/network/phone_share.page.dart:95` | phone share tile on phones only | wired (G1): shown on the computers once computerShareAvailable is true (LAN) |
| `lib/presentation/pages/pairing/connect_screen.page.dart:32` | a code of the LG webOS app leaves the TV unnamed on iOS, App Store guideline 2.3.10 (5 November 2026) | hidden: the computers are big screens, which never show Connect a TV or computer (isBigScreenProvider); they would get the text that names LG |
| `lib/presentation/pages/pairing/connect_screen.page.dart:201` | iOS local network hint of an unreachable screen (sign in with your phone, October 2026) | hidden: the computers are big screens, which never show Connect a TV or computer (isBigScreenProvider) |
| `lib/presentation/widgets/asset_viewer/asset_details/technical_details.widget.dart:299` | the 3D scene row of a photo says to open it in a headset on iOS, on a Meta Quest elsewhere, App Store guideline 2.3.10 (5 November 2026) | right: the computers name the Meta Quest, as the Android phones do |
| `lib/presentation/widgets/asset_viewer/asset_viewer.page.dart:534` | iOS immersive mode with details | harmless: SystemChrome goes through an optional channel that the desktop embedders ignore |
| `lib/presentation/widgets/asset_viewer/asset_viewer.page.dart:610` | iOS scroll physics, else clamping | right: clamping on the computers |
| `lib/presentation/widgets/asset_viewer/asset_viewer.page.dart:619` | gradient under the status bar, not on iOS | right |
| `lib/presentation/widgets/asset_viewer/panorama_viewer.widget.dart:58` | 360 video player on phones only | wired (phase 2c): true on the computers where libmpv loaded, the 360° route of DesktopSphericalVideoApi plays it, on a sphere drawn by renderer C of media_kit_360 (`PluginRenderer.supported`): Windows, Linux (patch 19) and macOS (patch 20, the 360° view in Metal: 360°, 3D 360° one eye, VR180); raw camera files are stitched where `PluginRenderer.stitchSupported`: Windows, Linux, and macOS since patch 22 (renderer C's stitches ported to Metal, desktop parity lot S2, 6 December 2026), a file of two streams stacked in one player by lavfi-complex there as on Linux, with the `hstack` filter of the app's macOS libmpv since `libmpv-macos-20261206-4` (lot M2; the frameworks of `libmpv-macos-20261113-2` had none, and showed one lens); a computer where the plugin does not stitch shows them as the camera recorded them, with `desktop_video_360_flat_system` (lot S1) |
| `lib/presentation/widgets/asset_viewer/video_viewer.widget.dart:150` | Android file URI, else path | right: a path; the video placeholder stands for the player (G1) until phase 2 |
| `lib/presentation/widgets/asset_viewer/video_viewer.widget.dart:171` | idem | right |
| `lib/presentation/widgets/asset_viewer/video_viewer.widget.dart:535` | idem, the original downloaded before it plays (fix-decoder-limit) | right: a path, which the player of the computers reads as any file |
| `lib/presentation/widgets/drone/dji_link_tile.widget.dart:19` | DJI link page on Android phones, tablets and the headset only (October 2026, not in build 20) | hidden: the computers take the not Android branch, so neither the Settings row nor the tile shows, and DjiLinkApi is never called |
| `lib/presentation/widgets/drone/drone_import_tile.widget.dart:19` | DJI drone page on Android phones only (October 2026, not in build 20) | hidden: the computers take the not Android branch, so neither the Settings row nor the tile shows, and DocumentTreeApi is never called |
| `lib/presentation/widgets/map/map.widget.dart:90` | Android map style | hidden: no map on the computers (deviceFeaturesProvider.maps) |
| `lib/presentation/widgets/map/map.widget.dart:106` | iOS map style | hidden |
| `lib/presentation/widgets/splat/splat_button.dart:69` | the verdict of a splat waits on Android until it is known whether this is a Meta Quest (splat viewer, 2 November 2026) | right: the computers take the gate of the splat viewer above it, before this line |
| `lib/presentation/widgets/splat/splat_photo_button.dart:46` | where a splat photo is explored, said on a computer or in a headset on iOS, App Store guideline 2.3.10 (5 November 2026) | right: the computers have a splat class and explore the scene themselves, never reaching this line |
| `lib/presentation/widgets/splat/splat_photo_launch.dart:92` | a splat photo's scene above 10 MB asks before it downloads over a metered network, read on Android only (3 November 2026) | right: a computer is never on a metered network for the app, it downloads at once |
| `lib/presentation/widgets/splat/splat_viewer_launch.dart:65` | Android says to update Android System WebView, else the computer's words for WebAssembly SIMD | right: the computers get their own text |
| `lib/presentation/widgets/splat/splat_viewer_launch.dart:81` | no web view: WebView2 on Windows, Android System WebView on Android | right: Windows is tested first, Linux and macOS say nothing more than the failure |
| `lib/presentation/widgets/splat/splat_viewer_launch.dart:85` | idem for a web view without SIMD | right |
| `lib/providers/app_life_cycle.provider.dart:155` | Android full sync on resume | iOS like partial sync on the computers; LIB adds the folder rescan on resume after five minutes (Design 1.8) |
| `lib/providers/app_life_cycle.provider.dart:165` | idem | idem |
| `lib/providers/asset_viewer/local_panorama.provider.dart:123` | iOS local availability check | right: files are local (placeholders are never published) |
| `lib/providers/backup/backup.provider.dart:139` | iOS: the foreground backup cancels the background uploads, whose temporary files it cleans up (upstream, October 2026) | right: no background upload on the computers |
| `lib/providers/drone/dji_attach_launch.provider.dart:88` | the DJI cable entry told to the native side on Android only (October 2026, not in build 20) | right: the computers return before any DjiLinkApi call at each start and resume |
| `lib/providers/infrastructure/immersive.provider.dart:16` | Quest only | right |
| `lib/providers/infrastructure/immersive.provider.dart:46` | whether this build offers the Gaussian splats, asked on Android only (30 October 2026) | right: the computers answer false without asking |
| `lib/providers/infrastructure/tv.provider.dart:26` | Android TV only | right |
| `lib/providers/network/device_folders.provider.dart:36` | Browse a folder of the device on Android phones, tablets and the headset only (31 October 2026, not in build 20) | hidden: the computers take the not Android branch, so neither the section of On this device (whose desktop side is the FoldersEntry branch) nor the Add menu entry shows, and DocumentTreeApi is never called |
| `lib/providers/network/film_downloads.provider.dart:88` | Download of the Plex films: the platform read in one place for its rules (the foreground service of Android, the iPhone kept open, where the copies go) | right: the computers copy into their download folder, with no service and no Wi-Fi rule |
| `lib/providers/network/phone_share.provider.dart:256` | Android device name | wired (G1): desktopShareDeviceName |
| `lib/providers/network/phone_share.provider.dart:260` | iOS device name | wired (G1) |
| `lib/providers/network/phone_share.provider.dart:390` | iOS pause in background | right: a computer keeps sharing |
| `lib/providers/network/phone_share.provider.dart:407` | Android notification permission | right |
| `lib/providers/permission.provider.dart:13` | initial notification permission state | right: notifications hidden on the computers |
| `lib/providers/rate_app.provider.dart:37` | the store of the build, for the invitation to rate the app: phones, tablets and the Quest only | right: the computers resolve to no store before reading anything, and start no invitation |
| `lib/providers/light_receive/light_receive.provider.dart:42` | Receive by light offered on iPhone and iPad (lot VQ5-IOS-RX, 23 December 2026), without a splat device class; their camera (LightCapture through LightCameraApi, given the address of vqrx_submit_frame), landing in Photos and kept files (LightReceiveIosApi) | right: the computers are not iOS; they take the Android branch, where the device class (computer) keeps Receive by light hidden; LightReceiveIosApi is never called there (pigeon-not-on-desktop.json) |
| `lib/providers/light_send/light_send.provider.dart:30` | Send by light offered on iPhone and iPad (lot VQ5-IOS-SEND, 20 December 2026), without a splat device class | right: the computers are not iOS; they are offered Send by light by their splat device class, as before |
| `lib/providers/light_send/light_send.provider.dart:47` | the light page of iPhone and iPad (LightPageViewController through LightPageHostApi) | right: null on the computers, whose window host (DesktopSplatViewerHost, through splatViewerHostProvider) lightSendHostProvider takes first; LightPageHostApi is never called there (pigeon-not-on-desktop.json) |
| `lib/providers/light_send/light_send.provider.dart:38` | Send by light offered on Android TV and Google TV (lot VQ-TV-SEND, 23 December 2026), without a splat device class | right: the computers are not Android, so never a TV here; they are offered Send by light by their splat device class, as before |
| `lib/providers/rate_app.provider.dart:41` | Horizon OS asked on Android only | right: not reached on the computers |
| `lib/providers/rate_app.provider.dart:60` | the crash marker of the foreground on iOS | right: not reached on the computers, which start no invitation |
| `lib/providers/raw/raw_video.provider.dart:43` | two stream raw playback on iOS | wired (phase 2d): the computers are neither, and play two streams where libmpv loaded (`CurrentPlatform.isDesktop` term of the same expression, the 360° route stacks them or falls back) |
| `lib/providers/raw/raw_video.provider.dart:45` | two stream raw playback on Android and Quest | wired (phase 2d): idem |
| `lib/providers/raw/raw_video.provider.dart:73` | the stabilisation of raw videos with the motion track of their camera (issue 14): the Android player (lot c), the immersive viewer of the Meta Quest (lot d3), the iOS player (lot d1), and the computers where renderer C draws the 360° view (lot d2, `desktopStabilizationSupported`, desktop_stabilization.dart) | Windows, Linux and macOS: on, the table goes to renderer C of media_kit_360 (v1.1.0 on Windows, patch 19 on Linux, patch 23 on macOS: the frame clock and the table ported to Swift, the correction drawn by the Metal port of the stitches), which turns each frame drawn by its own correction (`PluginRenderer.stabilizationSupportedOn` of `defaultTargetPlatform`, the three computers); the computers are neither Android nor iOS, so the phone term is false there |
| `lib/providers/raw/raw_video.provider.dart:74` | idem (the Android term of the same call) | right |
| `lib/providers/splat/splat_photo.provider.dart:131` | where a splat photo is explored from a device of no splat class: waits on Android until it is known whether this is a Meta Quest, says "explore it elsewhere" on iOS and a TV (3 November 2026) | right: the computers have a splat class and never reach this line |
| `lib/providers/splat/splat_viewer.provider.dart:28` | the device class of the splats: the computers first, then Android (headset, phone or tablet, not a TV) | right: `CurrentPlatform.isDesktop` is read before this line |
| `lib/providers/splat/splat_viewer.provider.dart:50` | the host of the splat viewer: SplatViewerActivity through SplatViewerApi on Android | wired: the computers override the provider with DesktopSplatViewerHost (desktop_overrides.dart), SplatViewerApi is never called there |
| `lib/providers/tapo/tapo_camera.provider.dart:167` | Android and iOS live view events | right: the computers' live view (`DesktopCameraLiveView`, `lib/desktop/video/camera_live_view.dart`) reports its states itself |
| `lib/providers/view_intent/view_intent_handler.provider.dart:18` | Android view intents, else the stub | right: the computers replace the provider (desktopOverrides) with DesktopOpenFilesHandler, which opens the files given to the program |
| `lib/repositories/asset_media.repository.dart:41` | Android trash support | right |
| `lib/repositories/asset_media.repository.dart:51` | Android trash, else photo_manager delete | wired (G1): `DesktopAssetMediaRepository`, a root override, deletes nothing until the system trash (phase 4) |
| `lib/repositories/asset_media.repository.dart:151` | iOS temporary entity | right: no temporary copy on the computers |
| `lib/repositories/asset_media.repository.dart:458` | Android makes the copies of a share itself, off the main thread, else share_plus (lot ANDROID-SHARES-2, 2 January 2027) | right: the computers share through lib/desktop/share, Linux saves into a folder |
| `lib/repositories/download.repository.dart:75` | live photo tasks | right: an Apple live photo downloads its two parts |
| `lib/repositories/download.repository.dart:93` | idem | right; DesktopFileMediaRepository.saveLivePhoto keeps both files (IMG) |
| `lib/repositories/network.repository.dart:18` | Android Wi-Fi name quotes | right |
| `lib/repositories/permission.repository.dart:26` | iOS has no SDK version | right; DesktopPermissionRepository overrides it |
| `lib/repositories/share_handler.repository.dart:38` | Android copies the files shared to the app before it gives them: its word of the copy, and the stream heard before the first share (lot ANDROID-FREEZES, 31 December 2026) | right: not reached, the computers replace this repository (desktop_overrides.dart) |
| `lib/services/api.service.dart:158` | iOS device headers | wired (G1): "Immuch360 Desktop" and the system name, never the computer name |
| `lib/services/api.service.dart:162` | Android device headers | wired (G1) |
| `lib/services/background_upload.service.dart:205` | iOS cloud upload | right |
| `lib/services/background_upload.service.dart:423` | iOS cloud id | right |
| `lib/services/cleanup.service.dart:13` | delete batch size | right: free up space hidden on the computers |
| `lib/services/download.service.dart:82` | Android DCIM/Immich, else none | right: no relative path on the computers; DesktopFileMediaRepository saves into the download folder |
| `lib/services/download.service.dart:103` | idem | right |
| `lib/services/foreground_upload.service.dart:480` | not found text, Android else iOS | wired (G1): asset_not_found_on_computer |
| `lib/services/foreground_upload.service.dart:495` | iOS cloud download | right |
| `lib/services/foreground_upload.service.dart:587` | iOS cloud id | right |
| `lib/services/share_files.dart:18` | the same for a file of the app (logs, settings file, database export) | right: share_plus as before on Windows and macOS, Linux saves before it |
| `lib/services/foreground_upload.service.dart:639` | iOS deletes its temporary copies | right, and needed: the computers upload the original files in place, never to be deleted |
| `lib/utils/app_health.dart:20` | Android health reports (main thread stalls, exit reasons) | right: Android only, the computers listen to nothing |
| `lib/utils/migration.dart:60` | Android date migration | right |
| `lib/widgets/asset_viewer/detail_panel/exif_map.dart:48` | Android map link | hidden: no map on the computers (G1) |
| `lib/widgets/asset_viewer/detail_panel/exif_map.dart:57` | iOS map link | hidden |
| `lib/widgets/common/mesmerizing_sliver_app_bar.dart:55` | iOS back icon | right |
| `lib/widgets/common/person_sliver_app_bar.dart:79` | iOS back icon | right |
| `lib/widgets/common/remote_album_sliver_app_bar.dart:74` | iOS back icon | right |
| `lib/widgets/forms/login/sign_in_completion.dart:49` | Android media management (moved from the login form, sign in with your phone) | right |
| `lib/widgets/settings/advanced_settings.dart:49` | Android 12 check | right |
| `lib/widgets/settings/film_player_settings.dart:29` | the film player and the server conversion settings on Android only, behind `CurrentPlatform.isDesktop` (release 46) | hidden: not shown on the computers |
| `lib/widgets/settings/backup_settings/backup_settings.dart:29` | Android background options | right; the computers show desktop_backup_while_open instead of the cellular options (G1) |
| `lib/widgets/settings/beta_sync_settings/sync_status_and_actions.dart:184` | iOS cloud ids | right |
| `lib/widgets/settings/beta_sync_settings/sync_status_and_actions.dart:363` | Android trash tools | right |
| `lib/widgets/settings/free_up_space_settings.dart:539` | iOS cloud option | hidden: free up space is not offered on the computers (G1) |
| `lib/providers/settings_file/settings_file_io.dart:77` | the settings file (issue 16): picking a file on Android | right: `CurrentPlatform.isDesktop` term of the same line, the computers pick with their file dialog |
| `lib/providers/settings_file/settings_file_io.dart:80` | the settings file: saving a file on Android | right: idem, the computers save with their file dialog |
| `lib/providers/settings_file/settings_file_io.dart:94` | the settings file: the Android picker (DocumentTreeApi) | right: the computers took the branch before it |
| `lib/providers/settings_file/settings_file_io.dart:117` | the settings file: the copy in the cache deleted after the read, on Android | right: the computers read the file where it is and delete nothing |
| `lib/providers/settings_file/settings_file_io.dart:138` | the settings file: no save dialog off Android | right: the computers returned before it |
| `lib/providers/play_on_screen/screen_native_viewers.dart:59` | Play from a phone: whether the immersive viewer of the Quest is open, read on Android only | right: the computers read their 360° player's session alone |
| `lib/providers/play_on_screen/screen_native_viewers.dart:68` | Play from a phone: whether a native viewer activity is in front, asked through the Android channel | right: on the computers the 360° player is a route of the window, whose own lifecycle the receiver follows (none) |
| `lib/providers/play_on_screen/screen_native_viewers.dart:95` | Play from a phone: the native 360° player and immersive viewer closed through the Android channel | right: the computers pop their 360° player route in the branch before it |
| `lib/providers/play_on_screen/phone_relay.provider.dart:215` | Play on (release 53): the foreground service that keeps the phone's relay sending with its screen off, on Android | right: the computers never send (the sheet is for phones and tablets), they take the last branch, no keep alive |
| `lib/providers/play_on_screen/phone_relay.provider.dart:217` | Play on: the screen of an iPhone kept on while its relay sends | right: idem, the computers take the branch after it |

## Desktop gates added outside these lines

The wiring points of phase 1, and of the video of phase 2, that do not replace one of the lines above, each guarded by `CurrentPlatform.isDesktop`
or `deviceFeaturesProvider` so that the phones run exactly as before:

| File | Hand over |
|---|---|
| `lib/extensions/platform_extensions.dart` | `isWindows`, `isMacOS`, `isLinux`, `isDesktop` from `defaultTargetPlatform`, constants of the compiler in profile and release (`vm:platform-const-if`), so that the phone builds drop every desktop branch with the classes only it creates |
| `lib/main.dart` | `runImmich(beforeStart:)` shared with `lib/main_desktop.dart`; `PlatformApis` for the lock, sync and permission APIs; `desktopOverrides()` in the root scope (storage, file media, asset media, permission and share handler repositories); no `SystemChrome` or notifications set up; `desktopAppShell` around the app |
| `lib/utils/bootstrap.dart` | no `PhotoManager.setIgnorePermissionCheck` |
| `lib/data/db/main/database.dart` | `databaseDirectory()`: the support folder of the app on the computers |
| `lib/widgets/settings/beta_sync_settings/sync_status_and_actions.dart` | the database export reads `databaseDirectory()` |
| `lib/providers/infrastructure/platform.provider.dart` | every API through `PlatformApis` |
| `lib/domain/services/background_worker.service.dart`, `lib/presentation/widgets/network/network_media_tile.widget.dart`, `lib/providers/network/phone_share.provider.dart`, `lib/services/view_intent.service.dart` | the direct constructions through `PlatformApis` |
| `lib/infrastructure/loaders/local_image_request.dart` | accepts the encoded answer `{pointer, length}` |
| `lib/infrastructure/network/network_discovery_probes.dart` | `desktopLanAddressesOf` for the subnets to scan; on Windows, mDNS through the DNS-SD functions of dnsapi (`windowsDnsSdBrowse`, `lib/desktop/network/windows_dns_sd.dart`) instead of bonsoir_windows, which crashed the app |
| `lib/providers/network/phone_share.provider.dart` | on Windows, the share announced through dnsapi (`windowsShareAdvertise`) on the network it listens on only, instead of bonsoir on every interface |
| `lib/presentation/widgets/asset_viewer/panorama_viewer.widget.dart` | gyroscope button gated by `deviceFeaturesProvider`; mouse wheel zoom; the 360° badge (`PanoramaBadge`) on the library tile of a 360° video on the computers, by the viewer's own rule (`isEquirectangularProvider`: the server's exif, the 360 scan of a library without a server, the user's choice; desktop parity lot F1, item 6), the phones keeping the web's rule (photos only) |
| `lib/presentation/widgets/tv/remote_keys.dart` | zoom key sets with the keyboard keys on the computers |
| `lib/presentation/widgets/asset_viewer/video_viewer.widget.dart`, `lib/presentation/pages/network/network_video.page.dart` | `DesktopVideoView` (media_kit, `lib/desktop/video`) instead of `NativeVideoPlayerView`, handing the pages a controller of the same type; the placeholder of phase 1 where libmpv is missing |
| `lib/widgets/asset_viewer/video_controls.dart`, `lib/presentation/widgets/network/network_video_controls.widget.dart` | the audio track menu of the desktop player (`DesktopAudioTrackButton`) for a video with several tracks |
| `lib/providers/app_life_cycle.provider.dart` | the media bridge is not bound again on "resumed", which a computer reports each time its window gets the focus back: that would cut the videos streamed through it |
| `lib/pages/common/settings.page.dart`, `lib/widgets/common/app_bar_dialog/app_bar_dialog.dart` | "This computer" section, its `ComputerSettings` built behind the gate too so that the phone builds leave it out; free up space and notifications not offered |
| `lib/widgets/settings/backup_settings/backup_settings.dart` | backup while the app is open, no cellular options |
| `lib/presentation/pages/library.page.dart`, `lib/widgets/asset_viewer/detail_panel/exif_map.dart` | maps through `deviceFeaturesProvider.maps`; "On this computer" on the card of the device albums |
| `lib/presentation/pages/local_album.page.dart`, `lib/pages/backup/backup_album_selection.page.dart` | `FoldersEntry`: the way to the folders page, the banner while no folder is chosen |
| `lib/widgets/common/local_album_sliver_app_bar.dart`, `lib/presentation/widgets/panorama_360/panorama_360_filter_bar.widget.dart` | "On this computer" instead of "On this device" |
| `lib/presentation/widgets/camera/camera_live_view.widget.dart` | `DesktopCameraLiveView` (media_kit, `lib/desktop/video/camera_live_view.dart`) instead of the Android view, with the same states; the live view announced for later where libmpv is missing; a battery or solar camera (no RTSP) is told that its media port live view comes later, a mains camera without a camera account still asks for one; a camera of another brand (release 48) keeps its rtsps:// address on the computers (FFmpeg opens it over TLS, `liveProtocols` lists rtsps and tls), while the phones, the TV and the Quest take `phonePlayableAddress` (a UniFi Protect link on its plain port 7447, another RTSPS link told it plays on a computer only) |
| `lib/infrastructure/ipcam/ip_camera_service.dart` | `currentCameraPlayer`: libmpv on the computers (every codec FFmpeg decodes, RTSPS), read before the iOS term, so that a computer is never told a codec is not played here; Dart RTSP to HLS on iOS, Media3 on Android |
| `lib/presentation/widgets/asset_viewer/spatial_viewer.dart` | Spatial 2.5D of videos in the page of the window on Windows, macOS and Linux (`desktop_spatial_video_api.dart`, `spatialVideoRendererExists`: the passes of media_kit_360 drawn by renderer C on Windows and Linux, by Metal on macOS); where libmpv did not load, the phones' "not available on this device" |
| `lib/widgets/forms/login/login_form.dart` | OAuth through `deviceFeaturesProvider.oauth`, with a line saying so |
| `lib/presentation/widgets/local_session/local_session_permission_banner.dart` | `FoldersBanner` instead of the gallery permission |
| `lib/widgets/settings/ssl_client_cert_settings.dart` | `importClientCertificate` from a file instead of the system picker |
| `lib/presentation/pages/network/phone_share.page.dart` | computer wording, `confirmComputerShare` before starting |
| `lib/repositories/asset_media.repository.dart` | "Save to a folder" on Linux instead of the share sheet; the name of a shared download made safe for the computer |
| `lib/repositories/upload.repository.dart` | `openSharedRead` on Windows, so that a file being uploaded can still be renamed, moved or deleted |
| `lib/services/immich_logger.service.dart`, `lib/pages/common/app_log.page.dart` | "Save logs to a file"; file names without colons |
| `lib/utils/action_button.utils.dart` | "Delete from device" not offered |
| `lib/routing/router.dart` | `FoldersRoute`, registered on the computers only so that the phone builds leave out the folders page and the library behind it |
| `lib/presentation/widgets/timeline/fixed/segment.model.dart`, `lib/presentation/widgets/timeline/timeline.widget.dart` | the selection by keyboard and mouse (`lib/desktop/selection`): Control, Shift and the clicks while selecting go to `desktopTimelineClick`, a long press anchors the next Shift click, a right click on a tile opens the menu of the selection (`withDesktopTimelineTile`), the grid outside the remote control layout in `withDesktopTimelineSelection` for Control A and Escape |
| `lib/presentation/widgets/timeline/multi_select_status_button.widget.dart` | "12 selected" instead of the bare count, with the keys and clicks of a selection as its hint |
| `lib/presentation/pages/network/network_browser.page.dart` | the same on the photos and videos of a share folder (`withDesktopNetworkSelection`, `desktopNetworkClick`, `desktopNetworkAnchor`, `withDesktopNetworkTile`), the hint on the count |
| `lib/presentation/widgets/bottom_sheet/general_bottom_sheet.widget.dart`, `lib/presentation/widgets/bottom_sheet/local_album_bottom_sheet.widget.dart` | `withDesktopSelectionActions`: "Upload to Immich" first, "Make 3D (AI)" then "Make a splat scene (AI)" added last |
| `lib/presentation/actions/upload.action.dart` | the body of "Upload to Immich" as `uploadAssetsToImmich` (its progress dialog, its message at the end), called for its selection by the page of the files opened with the program (`lib/desktop/files/opened_files_actions.dart`, desktop build 41); `uploadAssets` reads the cancel token's controller before the upload, so that its end message still comes when a new drop has replaced that page meanwhile, and clears the token only while it is its own (desktop build 42; the same code on the phones, the TV and the Quest, where it behaves as before unless the page goes away or two uploads overlap); the action of the phones, the TV and the Quest otherwise unchanged |
