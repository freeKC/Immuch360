import 'package:pigeon/pigeon.dart';

// Receive by light on iPhone and iPad (lot VQ5-IOS-RX, plan of 20 December 2026, M4 and D10): what the iPhone needs
// beside LightCameraApi (light_camera_api.dart, answered by Runner/Core/LightCapture.swift). The address of the
// library's vqrx_submit_frame, which Dart loaded: the camera's queue calls it, Swift never links VORQALUX. The free space
// of the library's store. Photos at the access the app already has for its backup (no new kind of prompt). The
// system's "Save to Files" sheet and the share sheet for a file kept in the app. In debug builds only: the test frame
// source of the simulator, which has no camera (PGM states replayed through the camera's own submit path), and what a
// simulator run reads back. iOS only (pigeon-not-on-desktop.json).
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/light_receive_ios_api.g.dart',
    swiftOut: 'ios/Runner/Core/LightReceiveIos.g.swift',
    // PigeonError is already declared by Messages.g.swift in the same Runner target
    swiftOptions: SwiftOptions(includeErrorClass: false),
    dartOptions: DartOptions(),
    dartPackageName: 'immich_mobile',
  ),
)
/// The access to Photos the user gave the app
enum LightPhotosAccess {
  /// Full access: the album "Immuch360" can be found or made
  full,

  /// Limited access (the photos the user chose): the app may add a photo, but finds no album
  limited,

  /// Add only: the app may add a photo, never read one nor find an album
  addOnly,

  /// Not asked yet: the system asks once
  notDetermined,

  /// Refused, or restricted by the device's settings
  denied,
}

/// A photo or a video added to Photos
class LightPhotosSaved {
  const LightPhotosSaved({this.assetId, required this.inAlbum, this.error});

  /// Its local identifier, null when Photos did not take it
  final String? assetId;

  /// Added to the album asked for
  final bool inAlbum;

  /// Why Photos did not take it, or why the album was not used
  final String? error;
}

/// What the test frame source of a debug build did since the camera started
class LightReplayCounts {
  const LightReplayCounts({required this.laps, required this.submitted, required this.dropped});

  /// Whole passes over the states
  final int laps;

  /// Frames handed to the library
  final int submitted;

  /// States left out on purpose (one in dropEvery)
  final int dropped;
}

/// A photo read back from Photos by a debug build (full access)
class LightPhotosRead {
  const LightPhotosRead({required this.found, required this.albums, this.sha256, required this.bytes});

  final bool found;

  /// The titles of the albums that hold it
  final List<String> albums;

  /// The SHA-256 of its original resource, in hexadecimal
  final String? sha256;
  final int bytes;
}

@HostApi()
abstract class LightReceiveIosApi {
  /// The address of vqrx_submit_frame in the library Dart loaded: the camera hands its frames there
  void useSubmitFunction(int address);

  /// The free space of the volume of [path] for a file the app needs (volumeAvailableCapacityForImportantUsage), -1
  /// when the system does not say
  int freeBytes(String path);

  /// The access to Photos the app has now
  LightPhotosAccess photosAccess();

  /// Asks the access to Photos (read and write, as the backup asks it) when it was never asked; the access after it
  @async
  LightPhotosAccess requestPhotosAccess();

  /// Adds the photo or video at [path] to Photos, and to the album [album] (found by its title, made when missing)
  /// when one is given
  @async
  LightPhotosSaved saveToPhotos(String path, bool video, String? album);

  /// The system's "Save to Files" sheet for a copy of [path]: true once the user saved it, false when cancelled
  @async
  bool saveToFiles(String path);

  /// The share sheet for [path]: true when the user shared it
  @async
  bool share(String path);

  /// Debug builds only: the camera films no scene but replays the PGM states of [folder] (P5, 8 bits, by name) lap
  /// after lap through its own submit path, each state over [hold] frames [intervalMs] apart, one state in [dropEvery]
  /// left out at another place each lap (0 keeps them all); an empty [folder] gives the real camera back. The simulator
  /// has no camera: with states, hasCamera answers true and start films them
  void useStates(String folder, int hold, int intervalMs, int dropEvery);

  /// Debug builds only: what the replay of [useStates] did since the last start
  LightReplayCounts replayCounts();

  /// Debug builds only: the photo or video [assetId] read back from Photos (full access)
  @async
  LightPhotosRead readPhoto(String assetId);

  /// Debug builds only: the class of the view controller presented over the app, null when none is
  String? presented();

  /// Debug builds only: dismisses what is presented over the app (a sheet that was asked ends as cancelled)
  @async
  void dismissPresented();
}
