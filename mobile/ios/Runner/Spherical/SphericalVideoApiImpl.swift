import Flutter
import UIKit

/// Opens 360° videos in [SphericalVideoViewController], full screen over the Flutter view. Pigeon calls it on the
/// main thread.
///
/// The full screen presentation hides the Flutter view, which sends the app lifecycle to paused, and closing the
/// player brings it back to resumed: that is what lets the asset viewer restart its own player, as on Android.
///
/// [events] tells Flutter when the player closes, with the stereo layout and the coverage it showed last, so that the
/// corrections of the user can be remembered for the asset.
///
/// The fallback URL of [open] is the server's transcoded stream: the player switches to it when the device cannot
/// decode the original or when the original fails.
///
/// The raw projection of [open] describes a raw camera file the player stitches itself (see [RawProjection]): version
/// 1 is the dual fisheye calibration of a frame that holds the two fisheye circles side by side (see
/// [DualFisheyeCalibration]), version 2 a recording whose lenses are in one frame, in two tracks or in two files (see
/// [RawStitchSpec]). A projection the player rejects leaves the video as it is.
class SphericalVideoApiImpl: SphericalVideoApi {
  private let events: SphericalVideoEvents

  /// The gyroscope choice the next player opens with (issue 20): what Flutter told last (see [setMotion]), or what the
  /// user chose in the last player; off until then, the photo viewer's default. Main thread.
  static var nextMotion = false

  init(events: SphericalVideoEvents) {
    self.events = events
  }

  func open(
    url: String,
    headers: [String: String],
    title: String,
    closeLabel: String?,
    errorMessage: String?,
    stereoLayout: StereoLayout,
    stereoLabels: [String: String],
    coverage: SphereCoverage,
    fallbackUrl: String?,
    rawProjection: String?
  ) throws {
    guard let videoUrl = URL(string: url) else {
      throw PigeonError(code: "INVALID_URL", message: "Cannot read the video URL \(url)", details: nil)
    }
    // An unreadable fallback, or the original itself, is no fallback
    var fallback = fallbackUrl.flatMap { URL(string: $0) }
    if fallback == videoUrl {
      fallback = nil
    }
    let noViewController = PigeonError(
      code: "NO_VIEW_CONTROLLER",
      message: "No view controller to show the 360° player",
      details: nil
    )
    guard let presenter = topViewController() else {
      throw noViewController
    }
    // A second tap while the player slides in
    if presenter is SphericalVideoViewController && !presenter.isBeingDismissed {
      return
    }
    // UIKit drops a presentation made during a transition or over another one: the error lets Flutter resume its player
    if presenter.isBeingPresented || presenter.isBeingDismissed || presenter.presentedViewController != nil {
      throw noViewController
    }

    // An unreadable or rejected projection leaves the frame as it is, rather than no video at all
    var raw: RawProjection?
    if let rawProjection {
      do {
        raw = try RawProjection.parse(rawProjection)
      } catch {
        NativeLog.player("RawStitch: rawProjection rejected: \(error), the 360° video plays unstitched", warning: true)
      }
    }

    let player = SphericalVideoViewController(
      url: videoUrl,
      stabilizationKey: url,
      fallbackUrl: fallback,
      headers: headers,
      title: title,
      closeLabel: closeLabel,
      errorMessage: errorMessage,
      stereoLayout: stereoLayout,
      stereoLabels: stereoLabels,
      coverage: coverage,
      raw: raw,
      motionEnabled: Self.nextMotion,
      events: events
    )
    player.modalPresentationStyle = .fullScreen
    player.modalTransitionStyle = .crossDissolve
    presenter.present(player, animated: true)
  }

  private func topViewController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  /// The gyroscope choice of the 360° viewers (one setting with the photo viewer), told right before [open]: the next
  /// player opens with the turns of the phone moving the view, or with touch alone
  func setMotion(enabled: Bool) throws {
    Self.nextMotion = enabled
  }

  /// The stabilisation of a raw 360° video with the motion track of its camera (issue 14), for the player of [url]
  /// that plays it or is about to (see StabilizationInbox): the setting, whether Flutter reads a track, then its table.
  /// A table sent but refused (lengths, order, norms) counts as no track: the player shows the video as it is, and no
  /// switch that would do nothing.
  func setStabilization(
    url: String,
    enabled: Bool,
    hasTrack: Bool,
    presentationTimesUs: FlutterStandardTypedData?,
    corrections: FlutterStandardTypedData?,
    summary: String?
  ) throws {
    var table: StabilizationTable?
    if presentationTimesUs != nil || corrections != nil {
      table = StabilizationTable.of(
        timesUs: presentationTimesUs.map { Self.values($0.data, as: Int64.self) },
        corrections: corrections.map { Self.values($0.data, as: Double.self) }
      ) { reason in
        NativeLog.player("Stabilisation table refused: \(reason)", warning: true)
      }
    }
    let usable = hasTrack && (table != nil || (presentationTimesUs == nil && corrections == nil))
    StabilizationInbox.shared.post(
      StabilizationInbox.Message(url: url, enabled: enabled, hasTrack: usable, table: table, summary: summary))
  }

  /// The values of a typed list of Flutter (Int64List, Float64List): native byte order, as the standard codec
  /// writes them; copied, so that the alignment of the bytes does not matter
  private static func values<T: Numeric>(_ data: Data, as type: T.Type) -> [T] {
    var values = [T](repeating: 0, count: data.count / MemoryLayout<T>.stride)
    _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    return values
  }
}
