import Flutter

/// The iOS side of the channel of AppHealthReports (lib/utils/app_health.dart), which Android answers in AppHealth.kt:
/// on iOS it carries the lines of the 360° player (NativeLog) to the log the app exports, where a print alone left them
/// in the system console (issue 28). "takeReports" gives the lines kept until Flutter listened, then each new line
/// comes as "report", a map of its "kind", its "level" and its "text". iOS keeps no report of an end of the app, so
/// "reportsWritten" has nothing to forget. The app's engine only: the background engines run no player.
enum AppHealthChannel {
  static let name = "immuch360/app_health"

  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "takeReports":
        let kept = NativeLog.lines.listen { line in
          let report = line.report
          // A channel is used on the main thread, and in the order of the lines
          DispatchQueue.main.async {
            AppHealthChannel.channel?.invokeMethod("report", arguments: report)
          }
        }
        result(kept.map { $0.report })
      case "reportsWritten":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
