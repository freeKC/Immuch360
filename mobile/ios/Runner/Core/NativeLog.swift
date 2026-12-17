import Foundation

/// The lines of the native code that reach the log the app exports (its Logs page), where a print alone left them in
/// the system console, out of reach of a user: the 360° player's on iOS, which tell why a raw 360° video does not play
/// (issue 28). Each line is printed as before and kept for Flutter: AppHealthChannel takes the lines kept so far when
/// Flutter listens (AppHealthReports.listen), then hands each new one over as it comes. Before that, the last
/// [maxPending] lines wait. Any thread. Pure Foundation, tested by SwiftTests.
final class NativeLogLines: @unchecked Sendable {
  /// One line: what wrote it ([kind], "player" for the 360° player), a warning or an information, and its text
  struct Line: Equatable, Sendable {
    let kind: String
    let warning: Bool
    let text: String

    /// The report AppHealthReports.write reads on the Flutter side
    var report: [String: Any] { ["kind": kind, "level": warning ? "warning" : "info", "text": text] }
  }

  /// The lines kept while Flutter does not listen: the oldest go first
  static let maxPending = 200

  private let lock = NSLock()
  private var pending: [Line] = []
  private var sink: (@Sendable (Line) -> Void)?

  /// Hands [line] to Flutter, or keeps it until Flutter listens
  func add(_ line: Line) {
    lock.lock()
    guard let sink else {
      pending.append(line)
      if pending.count > Self.maxPending {
        pending.removeFirst(pending.count - Self.maxPending)
      }
      lock.unlock()
      return
    }
    lock.unlock()
    sink(line)
  }

  /// The lines kept so far, in order; from now on each new line goes to [sink] (nil: they are kept again)
  func listen(_ sink: (@Sendable (Line) -> Void)?) -> [Line] {
    lock.lock()
    defer { lock.unlock() }
    self.sink = sink
    let taken = pending
    pending = []
    return taken
  }
}

enum NativeLog {
  static let lines = NativeLogLines()

  /// A line of the 360° player: printed, and written to the log the app exports, as a warning when something fails
  /// or the player leaves a source for another one
  static func player(_ text: String, warning: Bool = false) {
    print(text)
    lines.add(NativeLogLines.Line(kind: "player", warning: warning, text: text))
  }
}
