// The start of Immuch360 Desktop, run by lib/main_desktop.dart once the Flutter binding exists and before the start
// the phones share (runImmich in main.dart).

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:immich_mobile/desktop/ai/codec/sbs_codec_licenses.dart';
import 'package:immich_mobile/desktop/ai/components/ai_components_folder.dart';
import 'package:immich_mobile/desktop/ai/creator/safe_writer.dart';
import 'package:immich_mobile/desktop/ai/creator/server_original_source.dart';
import 'package:immich_mobile/desktop/ai/splat/splat_work_folder.dart';
import 'package:immich_mobile/desktop/clipboard/clipboard_copy.dart';
import 'package:immich_mobile/desktop/files/open_files.dart';
import 'package:immich_mobile/desktop/library/local_file_exif.dart';
import 'package:immich_mobile/desktop/platform/linux_secret_storage.dart';
import 'package:immich_mobile/desktop/share/desktop_share.dart';
import 'package:immich_mobile/desktop/spatial/head_tracker_licenses.dart';
import 'package:immich_mobile/desktop/splat/splat_window_licenses.dart';
import 'package:immich_mobile/desktop/video/av2_licenses.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/video_licenses.dart';
import 'package:immich_mobile/desktop/window/session_presence.dart';
import 'package:immich_mobile/desktop/window/single_instance.dart';
import 'package:immich_mobile/desktop/window/window_setup.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/domain/services/asset.service.dart' show localFileExifOf;
import 'package:immich_mobile/extensions/platform_extensions.dart';

/// Whether [args] are those desktop_webview_window gives the engine of a title bar: `web_view_title_bar <id>`
bool isWebViewTitleBarEngine(List<String> args) => args.isNotEmpty && args.first == 'web_view_title_bar';

/// A second engine that runs nothing of the app: an empty view, no database, no window setup
void runEmptyEngine() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
}

/// [args] are the command line of the program: the files given to "Open with", or dropped on the program, opened once
/// a session is (see DesktopOpenFilesHandler), like those of the later starts and of the drops on the window
Future<void> startDesktop(List<String> args) async {
  DesktopOpenRequests.add(args);
  // On Linux the session bus is asked for a keyring while the rest of the app starts
  if (CurrentPlatform.isLinux) {
    LinuxSecretStorage.install();
  }
  listenForLaterStarts();
  // The session locked or the display off, for the webcam of Spatial 2.5D (read from the start, so that no message
  // waits)
  DesktopSessionPresence.instance.listen();
  // An AI component removed while it was loaded (a DLL on Windows) is deleted now, before anything loads it
  unawaited(AiComponentsService.freePendingAtStart(desktopAiComponentsFolder));
  // The partial 3D photos a crash or a power cut left in the folders of the user, deleted while the app starts
  unawaited(cleanUpPartFilesAtStart());
  // The copies of the photos of the server a conversion left in the temporary folder, once an hour old
  unawaited(cleanUpAiCopiesAtStart());
  // The work folders of the splat scenes a failure left, once a day old (lot SPF2)
  unawaited(cleanUpSplatWorkAtStart());
  // The files fetched for the clipboard that it no longer holds, once the channel of the runner answers
  cleanUpClipboardCopiesAtStart();
  // Where the mouse went down last, for the place of the Share menu
  trackDesktopSharePointer();
  setUpDesktopVideo();
  // The camera, exposure and date of a DNG of the folders in the info panel, read from its head
  localFileExifOf = localFileExif;
  // The video player's native libraries on the licence page, from the texts the app carries (Windows and macOS)
  registerVideoLicenses();
  // The AV2 decoder, dav2d and the patent licence of AV2, from its folder once installed (the three systems)
  registerAv2Licenses(desktopAiComponentsFolder);
  // The Rust crates of the JPEG codec of the AI features, from the texts the library carries (the three systems)
  registerSbsCodecLicenses();
  // The WebView2 SDK and wil of the splat viewer's window (Windows)
  registerSplatWindowLicenses();
  // The face detector of the head tracking of Spatial 2.5D (libfacedetection, the three systems)
  registerHeadTrackerLicenses();
  await setUpDesktopWindow();
}
