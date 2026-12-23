import 'package:pigeon/pigeon.dart';

// Receive by light (lot VQ3-ANDROID-RX, plan of 20 December 2026, M4): the camera that films the other screen and the
// landing of the file once checked, behind the receive page, which is the same on every platform. One definition for
// both phones: the Kotlin output (src/lightlink of the phone flavour with the light transfer, a stub in src/nolightlink
// that has no camera), and the Swift output of the iPhone and iPad (lot VQ5-IOS-RX): Runner/Core/LightCapture.swift
// answers LightCameraApi with AVFoundation; LightLandingApi has no Swift side (the iPhone lands in Dart, through Photos
// and the "Save to Files" sheet of light_receive_ios_api.dart), so its generated protocol is never registered there.
//
// The camera hands each frame's luminance plane straight to VORQALUX's receiving library on its own thread, by the
// handle of the receiver Dart opened (com.vorqalux.sdk.internal.RxNative on Android, vqrx_submit_frame through the
// address Dart gives on iOS): frames never cross into Dart. A second, smaller output feeds the preview texture of the
// page.
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/light_camera_api.g.dart',
    kotlinOut: 'android/app/src/main/kotlin/app/alextran/immich/lightlink/LightCamera.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.alextran.immich.lightlink'),
    swiftOut: 'ios/Runner/Core/LightCamera.g.swift',
    // PigeonError is already declared by Messages.g.swift in the same Runner target
    swiftOptions: SwiftOptions(includeErrorClass: false),
    dartOptions: DartOptions(),
    dartPackageName: 'immich_mobile',
  ),
)
enum LightCameraStatus {
  /// The camera films, [LightCameraStart.textureId] shows it
  started,

  /// The camera permission was refused
  permissionDenied,

  /// The device has no back camera
  noCamera,

  /// The camera offers no luminance frames of 1920 x 1080 or more
  unsupported,

  /// The camera is already filming for another page, or another app holds it
  busy,

  /// The camera could not start
  failed,
}

/// What [LightCameraApi.start] chose
class LightCameraStart {
  const LightCameraStart({
    required this.status,
    this.textureId,
    required this.width,
    required this.height,
    required this.fps,
    required this.previewWidth,
    required this.previewHeight,
    required this.sensorOrientation,
    required this.slow,
    required this.manualExposure,
  });

  final LightCameraStatus status;

  /// The preview texture, null without a preview (the camera could not add one)
  final int? textureId;

  /// The frames the library reads, in the sensor's orientation (0 when not started)
  final int width;
  final int height;
  final int fps;
  final int previewWidth;
  final int previewHeight;

  /// Degrees the sensor is turned from the device's natural orientation (0, 90, 180 or 270)
  final int sensorOrientation;

  /// Not 3840 x 2160 at 30 frames a second: the page says to come closer
  final bool slow;

  /// Exposure set by hand (8 ms, ISO 110); false: automatic, darkened, then locked
  final bool manualExposure;
}

/// What the camera did since it started
class LightCameraCounts {
  const LightCameraCounts({
    required this.frames,
    required this.accepted,
    required this.queueFull,
    required this.refused,
  });

  /// Frames the camera gave
  final int frames;

  /// Frames the library took
  final int accepted;

  /// Frames the library's queue was too full to take (dropped and counted, never waited for)
  final int queueFull;

  /// Frames the library refused for another reason
  final int refused;
}

enum LightLandStatus {
  landed,

  /// The storage permission of Android 8 and 9 was refused
  permissionDenied,
  failed,
}

/// Where a received file went on iPhone and iPad (null on Android, where [LightLanded.path] says it)
enum LightLandPlace {
  /// In Photos, in the album "Immuch360" (full access to Photos)
  album,

  /// In Photos without an album: the access the user gave lets the app add photos but not find or make an album
  /// (limited or add-only access)
  photos,

  /// Kept in the app, under its Application Support folder, until the user saves it to Files or shares it: any file
  /// that is not a photo or a video, or a photo or a video when Photos is refused
  kept,

  /// Kept in the app as [kept], a photo or a video that Photos did not take although the app has access to it: a
  /// Matroska or WebM video, which Photos does not import, or a file Photos refused
  notTaken,
}

/// Where a received file went
class LightLanded {
  const LightLanded({required this.status, required this.name, this.path, this.assetId, this.place});

  final LightLandStatus status;

  /// The name it got: the offered one, or a free one beside a file of the same name
  final String name;
  final String? path;

  /// The id of the photo or video in the device's gallery (Photos' local identifier on iOS)
  final String? assetId;

  /// iPhone and iPad: where it went; null on Android
  final LightLandPlace? place;
}

@HostApi()
abstract class LightCameraApi {
  /// Whether the device has a back camera (a computer: a webcam)
  bool hasCamera();

  /// Whether the camera permission is granted
  bool hasPermission();

  /// Asks the camera permission; true when granted
  @async
  bool requestPermission();

  /// Opens the back camera and hands every frame to the receiver [handle] of the light transfer library (on iOS through
  /// the address of vqrx_submit_frame that Dart gave first, LightReceiveIosApi.useSubmitFunction)
  @async
  LightCameraStart start(int handle);

  /// Stops the camera; frames stop reaching the receiver before this returns
  @async
  void stop();

  /// Why the camera stopped filming by itself after [start] answered started, null while it films (and after [stop]):
  /// busy when another app or the system took it (Android does so to an app in the background, iOS interrupts it),
  /// failed when the camera or its service failed. The session asks at each look, then stops the camera and offers
  /// to start it again
  LightCameraStatus? lost();

  LightCameraCounts counts();

  /// How warm the device is: 0 (none) to 6 (shutdown), Android's PowerManager scale (iOS: nominal 0, fair 1, serious 3,
  /// critical 4); -1 where the system does not say
  int thermalStatus();
}

@HostApi()
abstract class LightLandingApi {
  /// Copies [source] out of the library's store: a photo or a video ([media]) to the gallery album "Immuch360", any
  /// other file to Downloads/Immuch360, never over a file of the same name
  @async
  LightLanded land(String source, String name, String mimeType, bool media);
}
