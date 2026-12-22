// The 360° player tests in the iOS simulator (issue 28): stand-ins for what the 360° player takes from Pigeon and from
// the native_video_player plugin, so that the player's own Swift files (copied unchanged from mobile/ios/Runner) compile
// into a small app for the iOS simulator. Nothing here changes what the player does with a video.
import Foundation

enum StereoLayout: Int {
  case mono = 0
  case topBottom = 1
  case leftRight = 2
}

enum SphereCoverage: Int {
  case full = 0
  case half = 1
}

struct PigeonError: Error {
  let code: String
  let message: String?
  let details: Any?
}

struct DecodeVerdict {
  var supported: Bool
  var hardware: Bool
  var maxWidth: Int64
  var maxHeight: Int64
  var reason: String? = nil
  var profile: String? = nil
  var missingProfile: String? = nil
}

/// Flutter's side of the events: the harness only logs them
class SphericalVideoEvents {
  func closed(
    stereoLayout: StereoLayout, coverage: SphereCoverage, completion: @escaping (Result<Void, PigeonError>) -> Void
  ) {
    print("HARNESS: events.closed \(stereoLayout) \(coverage)")
    completion(.success(()))
  }

  func stabilizationChanged(enabled: Bool, completion: @escaping (Result<Void, PigeonError>) -> Void) {
    print("HARNESS: events.stabilizationChanged \(enabled)")
    completion(.success(()))
  }

  func motionChanged(enabled: Bool, completion: @escaping (Result<Void, PigeonError>) -> Void) {
    print("HARNESS: events.motionChanged \(enabled)")
    completion(.success(()))
  }
}

/// The local proxy of native_video_player is only used for client certificates and basic auth: none here
final class VideoProxyServer {
  static let shared = VideoProxyServer()
  func proxyURL(for url: URL) -> URL? { nil }
}

/// The app keeps its session cookies in the app group storage; the harness keeps them in the shared storage
enum URLSessionManager {
  static let cookieStorage = HTTPCookieStorage.shared
}

/// The gyroscope choice the next player opens with (SphericalVideoApiImpl.nextMotion in the app)
enum SphericalVideoApiImpl {
  static var nextMotion = false
}

/// The lines the player writes to the log the app exports (Core/NativeLog.swift sends them to the Logs page through
/// Flutter): the harness prints each one as it would reach that log, for check.py
enum NativeLog {
  static func player(_ text: String, warning: Bool = false) {
    print(text)
    print("HARNESS log \(warning ? "warning" : "info"): \(text)")
  }
}
