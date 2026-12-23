import Foundation

// What the 360° player reads of a stitched raw video that stops (lot IOS-INSV-STALL): twice a second a tick of the
// item, a verdict from the ticks (see StitchStallRule), the words the user reads when it ends, and the line the log
// the app exports keeps. Pure Foundation, so that SwiftTests compiles it without UIKit (SwiftTests/stall).

/// One look at the stitched item in the player
struct StitchTick: Equatable {
  /// What AVPlayer does with the item
  enum State: Equatable {
    /// The clock runs
    case playing
    /// AVFoundation waits for more media before it plays (waitingToPlayAtSpecifiedRate)
    case waiting
    /// Paused: by the user (then `trying` is false), or by the player itself while the media loads
    case paused
  }

  /// Seconds, from any monotonic clock
  var at: Double
  var state: State
  /// An AVMutableComposition of the lens tracks: AVFoundation reports its whole duration loaded and keep-up true at
  /// once, and gives it no access log, so neither tells what the link brings
  var composition: Bool
  /// Read over HTTP
  var remote: Bool = true
  /// The player tries to play it: the item is ready, the user wants it to play, the app is in the foreground and the
  /// end is not reached
  var trying: Bool = true
  /// The item's clock, seconds
  var clock: Double
  /// The end of the loaded range that holds the clock (or of the first one after it), nil when none does
  var loadedEnd: Double?
  /// The length of the recording, seconds
  var duration: Double = 0
  /// The bytes of the media read for this item so far, nil without an access log
  var bytes: Int64?
  /// The bit rate AVFoundation observed on the link for this item, bits per second, nil without an access log
  var linkBitrate: Double?
  /// The frames the stitch compositor has given since the item was installed
  var frames: Int
  /// The frames in a row with a lens missing, in direct mode
  var missingStreak: Int
  /// AVFoundation expects the item to keep up, or its buffer is full (isPlaybackLikelyToKeepUp or
  /// isPlaybackBufferFull): what 3.4.10's watchdog asked before it judged a local file
  var keepUp: Bool = true
  /// The player paused it itself while the media loads and the user still wants it to play: a pause that holds while
  /// the player does not try (the app inactive under Control Center or a call), never a pause of the user
  var ownPause: Bool = false
}

/// What the player knows of the recording beside the ticks
struct StitchStallContext: Equatable {
  /// The bit rate of the lens tracks, bits per second (RawStitchItem.mediaBitrate)
  var mediaBitrate: Double?
  /// The pixel rate of the lens tracks over what the decoders of the device decode (VideoDecoderSupport): above 1, the
  /// device is not expected to keep up; nil when not known
  var decoderLoad: Double?
  /// The bit rate an earlier item of this opening observed on the same link (the direct item before the composition)
  var earlierLinkBitrate: Double?
  /// The frame rate of the recording, the frames the compositor gives for each second of the clock
  var frameRate: Double = 30
}

/// What the ticks say of the stitched item
enum StitchVerdict: String, Equatable {
  /// It plays, or nothing is asked of it: nothing to do
  case playing
  /// The media comes more slowly than it plays: wait, it goes on by itself
  case loading
  /// The media is there and no frame came for a while: the decoders cannot keep up, the player moves on or ends
  case decoderBehind = "decoder behind"
  /// The media is there and frames come, fewer than the clock asks for: the decoders cannot keep up, the video plays
  /// on, choppy, as 3.4.10 let it, and the user is told why
  case decoderSlow = "decoder behind (playing on)"
  /// Nothing came for a long time: the server or the link is gone
  case sourceFailed = "source failed"
}

/// The rule that tells a stitched raw video still loading from one whose decoders cannot keep up and from one whose
/// source failed (lot IOS-INSV-STALL), written from the ticks of the separation run on an arm64 simulator (run
/// 51137240607, iOS 18.6) and of the runs of 22 Dec 2026 (E3 51074861736, run 2b 51118802287):
///
/// - AVFoundation waiting for media by itself (waitingToMinimizeStalls) on a remote source is loading, whatever the
///   frames: on a link of a quarter of the bit rate it waited 35 s with 7 s loaded, then played (n2).
/// - A direct item whose clock reaches the end of its loaded range before the end of the recording, on a link that
///   falls shorter than the decoders (below), is loading: in E3 d4 the clock ran from 1.3 to 5.6 s on 1.4 s loaded,
///   "buffer full", and no frame came. The player pauses it there.
/// - A playing remote item whose compositor gives less than half the frames its clock asks for (`frameShare`, over
///   at least 3 s of clock): the resource that falls shorter (below) tells. Two 3840 x 3840 streams the simulator
///   cannot decode gave 0.14 to 0.34 of the frames on a fast link, direct and composition (red run 51160926255, iOS
///   26.2, n7 and n3), where 3.4.10 let them play on without a word; the quarter link gave 1.0 once AVFoundation
///   played (n8). Decoders that fall shorter while frames still come play on (`decoderSlow`): the player ends only
///   where 3.4.10 ended, no frame for `frameTimeout` seconds (below), and tells the user why (follow-up of 23 Dec).
/// - A playing item whose compositor gives no frame for `frameTimeout` seconds: read from a local file, or a direct
///   item with at least `dataAhead` seconds loaded at its clock, the decoders cannot keep up (the media is there).
///   Otherwise the clock does not tell: a composition starved at a quarter of the bit rate kept its clock still (n2,
///   and d4 at a fortieth) and one at half ran it 8 s past a still picture (n1, and run 2b s1 on Intel), as the
///   decoder case does (E3 c1). What tells them apart is which falls shorter: the link (the bit rate of the recording
///   over what AVFoundation observed on the link, this item's or an earlier one's) or the decoders (the pixel rate
///   over what the device decodes). The link falling shorter is loading (n1 3.5 against 0.4, n2 4.8 against 0.4, d4 42
///   against 14, s1 3.3 against 1.0); the decoders falling shorter, or a link measured faster than the recording, is a
///   decoder behind (c1 1.4 against 14).
///   With no measure of the link, a load of the decoders above 1 is a decoder behind, else loading.
/// - A remote source with no progress at all for `deadAfter` seconds (no byte read, nothing more loaded, no frame, a
///   still clock) failed: in n4 the bytes stopped 10 s in and AVFoundation waited for 200 s without a word. 45 s is
///   more than AVFoundation's own request timeout (18 to 21 s in run 2b e1, e2), which, when it fires, fails the item
///   with its own error first.
enum StitchStallRule {
  /// Seconds without a new frame while the item plays, before the rule judges it (the player's watchdog since 3.4.8)
  static let frameTimeout: Double = 4.5
  /// Seconds without any progress before a remote source is taken for gone
  static let deadAfter: Double = 45
  /// Seconds loaded at the clock that make "the media is there"
  static let dataAhead: Double = 1
  /// Seconds loaded ahead before a paused item plays again, or the rest of the recording when shorter
  static let resumeAhead: Double = 3
  /// How close to the end of the loaded range the clock may come before the player pauses
  static let edgeMargin: Double = 0.3
  /// Seconds between two ticks above which the player did not look (the ticks come twice a second while the view
  /// shows): the time between them is not judged
  static let tickGap: Double = 2

  static func verdict(_ ticks: [StitchTick], context: StitchStallContext) -> StitchVerdict {
    guard let last = ticks.last else { return .playing }
    guard last.trying else {
      // The player's own pause for the media holds while the app is only inactive: once it is active again, the rule
      // judges again and the video plays on by itself when the media is there (review 2). Not counted as time without
      // progress (secondsWithoutProgress)
      return last.ownPause ? .loading : .playing
    }
    if last.remote, secondsWithoutProgress(ticks) >= deadAfter {
      return .sourceFailed
    }
    switch last.state {
    case .waiting:
      // AVFoundation waits for the media of a remote source by itself. A local file that waits with no frame while
      // AVFoundation says it keeps up is judged as 3.4.10 did (review 1)
      if last.remote { return .loading }
      return framesStuck(ticks) ? .decoderBehind : .playing
    case .paused:
      // Paused by the player while the media loads (trying is false when the user paused it)
      return .loading
    case .playing:
      break
    }
    let link = last.linkBitrate ?? context.earlierLinkBitrate
    if last.remote, !last.composition, atLoadedEdge(last),
      shorterResource(link: link, context: context) == .loading
    {
      return .loading
    }
    if last.remote, let share = frameShare(ticks, frameRate: context.frameRate), share < minFrameShare {
      // Fewer frames than the clock asks for: the clock runs ahead of the frames, which a composition also does
      // without its media (n1), so the resource that falls shorter tells. Decoders behind while frames come play on,
      // as 3.4.10 let them; no frame at all for frameTimeout seconds is the error 3.4.10 showed
      let shorter = shorterResource(link: link, context: context)
      return shorter == .decoderBehind && !framesStuck(ticks) ? .decoderSlow : shorter
    }
    guard framesStuck(ticks) else { return .playing }
    if !last.remote {
      return .decoderBehind
    }
    if !last.composition, let loadedEnd = last.loadedEnd,
      loadedEnd - last.clock >= dataAhead || loadedEnd >= last.duration - edgeMargin
    {
      return .decoderBehind
    }
    return shorterResource(link: link, context: context)
  }

  /// Whether the item the player paused while its media loads may play again: enough loaded ahead (a direct item's
  /// loaded ranges are true), or the rest of the recording
  static func mayResume(_ last: StitchTick) -> Bool {
    guard let loadedEnd = last.loadedEnd else { return false }
    let wanted = min(resumeAhead, max(0, last.duration - last.clock - edgeMargin))
    return loadedEnd - last.clock >= wanted
  }

  /// Seconds a composition the player paused while its media loads waits before it plays again: its loaded ranges
  /// are not true, so the time the link takes to bring compositionAhead seconds of the recording at the rate
  /// AVFoundation observed (the direct item's), within 3 and 30 s; 5 s when the link was not measured
  static func compositionWait(link: Double?, mediaBitrate: Double?) -> Double {
    guard let link, link > 0, let mediaBitrate, mediaBitrate > 0 else { return 5 }
    return min(30, max(3, compositionAhead * mediaBitrate / link))
  }

  /// The share of the frames the clock asked for that the compositor gave over the last shareWindow seconds, nil with
  /// less than shareClock seconds of clock run: about 1 while it plays, even after long waits on a slow link (n8 on
  /// iOS 26.2: 1.01 to 1.06, n0: 1.00), 0.14 to 0.34 when the decoders do not follow (n7 and n3: two 3840 x 3840
  /// streams at 60 Mbit/s each). A switch of item, a jump of the clock or a reset of the count ends the window
  static func frameShare(_ ticks: [StitchTick], frameRate: Double) -> Double? {
    guard let last = ticks.last, frameRate > 0 else { return nil }
    var clockRun = 0.0
    var frames = 0
    var index = ticks.count - 1
    while index > 0 {
      let later = ticks[index]
      let earlier = ticks[index - 1]
      guard last.at - earlier.at <= shareWindow, later.trying, earlier.composition == later.composition,
        later.frames >= earlier.frames
      else { break }
      let run = later.clock - earlier.clock
      guard run < 2 else { break }
      if run > 0 {
        clockRun += run
        frames += later.frames - earlier.frames
      }
      index -= 1
    }
    guard clockRun >= shareClock else { return nil }
    return Double(frames) / (clockRun * frameRate)
  }

  /// Below this share of frames the clock runs ahead of them
  static let minFrameShare: Double = 0.5
  /// Seconds of ticks the share is measured over, and seconds of clock run it needs
  static let shareWindow: Double = 12
  static let shareClock: Double = 3

  /// Seconds of the recording a paused composition waits for
  static let compositionAhead: Double = 5

  /// The clock of a direct item at the end of what is loaded, before the end of the recording
  static func atLoadedEdge(_ tick: StitchTick) -> Bool {
    guard let loadedEnd = tick.loadedEnd else { return true }
    return tick.clock >= loadedEnd - edgeMargin && loadedEnd < tick.duration - edgeMargin
  }

  /// No new frame for frameTimeout seconds while the item played, ticks in a row (a gap is time the player did not
  /// look: the app in the background). A local file counts as 3.4.10's watchdog did: every tick it was not paused,
  /// waiting included, while AVFoundation said it keeps up
  static func framesStuck(_ ticks: [StitchTick]) -> Bool {
    guard let last = ticks.last else { return false }
    var since = last.at
    var later = last
    for tick in ticks.reversed() {
      let judged = tick.remote ? tick.state == .playing : tick.state != .paused && tick.keepUp
      guard tick.trying, judged, tick.frames == last.frames, later.at - tick.at <= tickGap else { break }
      since = tick.at
      later = tick
    }
    return last.at - since >= frameTimeout
  }

  /// Seconds since the last tick that showed any progress: a frame; for a direct item also a byte read, more loaded or
  /// the clock moving (a composition's clock runs without its media and it has no access log, n1). Only the time the
  /// player tried to play, ticks in a row: the user's pause and a gap with no tick (the app in the background) are no
  /// time without progress, else the first tick after a long pause would read the pause as a source gone (review 1)
  static func secondsWithoutProgress(_ ticks: [StitchTick]) -> Double {
    guard let last = ticks.last else { return 0 }
    var since = last.at
    var later = last
    for tick in ticks.dropLast().reversed() {
      guard tick.trying, later.at - tick.at <= tickGap else { break }
      let direct = !later.composition && !tick.composition
      let progressed =
        later.frames != tick.frames || later.composition != tick.composition
        || direct
          && (abs(later.clock - tick.clock) > 0.05 || later.bytes != tick.bytes
            || (later.loadedEnd ?? 0) > (tick.loadedEnd ?? 0) + 0.05)
      if progressed { break }
      since = tick.at
      later = tick
    }
    return last.at - since
  }

  /// Loading when the link falls shorter of the recording than the decoders do, else a decoder behind
  private static func shorterResource(link: Double?, context: StitchStallContext) -> StitchVerdict {
    let decoderLoad = context.decoderLoad
    if let link, link > 0, let need = context.mediaBitrate, need > 0 {
      let linkLoad = need / link
      // A link faster than the recording is never the cause
      return linkLoad >= 1 && linkLoad >= (decoderLoad ?? 0) ? .loading : .decoderBehind
    }
    if let decoderLoad, decoderLoad > 1 {
      return .decoderBehind
    }
    return .loading
  }
}

/// The facts of a failure, for the line of the log the app exports: what tells a slow link from a decoder that
/// cannot follow. No URL, no name: the line holds numbers and AVFoundation's error domain and code only
struct StitchFailureFacts: Equatable {
  var clock: Double?
  var loadedEnd: Double?
  /// The bit rate AVFoundation observed on its link, bits per second
  var observedBitrate: Double?
  var stalls: Int?
  /// The bit rate of the lens tracks, the sum of their estimated data rates, bits per second
  var mediaBitrate: Double?
  var verdict: StitchVerdict?
  var errorDomain: String?
  var errorCode: Int?
  /// The error under AVFoundation's, where it gives one (the link's NSURLErrorDomain code under an AVFoundation error)
  var underlyingDomain: String? = nil
  var underlyingCode: Int? = nil
  /// The share of the frames the clock asked for that the compositor gave (StitchStallRule.frameShare), when measured
  var frameShare: Double? = nil

  /// "time 5.55 s, loaded to 1.40 s, link 4.5 Mbit/s, 9 stalls, media 192.0 Mbit/s, verdict loading, error
  /// AVFoundationErrorDomain -11800 (NSURLErrorDomain -1001)": each fact that is not known says so
  var line: String {
    var parts: [String] = []
    parts.append(clock.map { "time \(Self.seconds($0))" } ?? "time unknown")
    parts.append(loadedEnd.map { "loaded to \(Self.seconds($0))" } ?? "nothing loaded at the clock")
    parts.append(observedBitrate.map { "link \(Self.mbps($0))" } ?? "link unknown")
    parts.append(stalls.map { "\($0) stalls" } ?? "stalls unknown")
    parts.append(mediaBitrate.map { "media \(Self.mbps($0))" } ?? "media rate unknown")
    parts.append("verdict \(verdict?.rawValue ?? "none")")
    if let frameShare, frameShare.isFinite {
      parts.append("\(Int((frameShare * 100).rounded())) % of the frames")
    }
    if let errorDomain, let errorCode {
      var error = "error \(errorDomain) \(errorCode)"
      if let underlyingDomain, let underlyingCode {
        error += " (\(underlyingDomain) \(underlyingCode))"
      }
      parts.append(error)
    } else {
      parts.append("no AVFoundation error")
    }
    return parts.joined(separator: ", ")
  }

  private static func seconds(_ value: Double) -> String {
    value.isFinite ? String(format: "%.2f s", value) : "unknown"
  }

  private static func mbps(_ bitsPerSecond: Double) -> String {
    bitsPerSecond.isFinite && bitsPerSecond >= 0 ? String(format: "%.1f Mbit/s", bitsPerSecond / 1_000_000) : "unknown"
  }
}

/// The words the user reads when a stitched raw video stops for good, each with a line of what to do
enum StitchStopWords {
  /// What the error box says for [verdict]: [labels] come translated from Flutter (rawVideoLabels and
  /// videoSourceLabels), English is the fallback. A source that failed on a link measured slower than the video
  /// ([linkBitrate] below [mediaBitrate], bits per second) says both rates; one that stopped sending, or failed with
  /// no measure, says so, with a check of the server as what to do. Decoders that cannot follow speak of two streams
  /// for a recording of two ([twoStreams]: two tracks or two files), of the video for one side by side: the words of
  /// the error box, and of the notice while the video plays on (decoderSlow). Nil for a verdict that is not a failure.
  static func text(
    verdict: StitchVerdict, linkBitrate: Double?, mediaBitrate: Double?, silent: Bool, twoStreams: Bool = true,
    labels: [String: String]
  ) -> String? {
    func label(_ key: String, _ fallback: String) -> String {
      guard let text = labels[key], !text.isEmpty else { return fallback }
      return text
    }
    switch verdict {
    case .playing, .loading:
      return nil
    case .decoderBehind, .decoderSlow:
      let reason =
        twoStreams
        ? label("rawDecoderBehind", "This device cannot decode the two streams of this video in real time.")
        : label("rawDecoderBehindOne", "This device cannot decode this video in real time.")
      return reason
        + "\n"
        + label(
          "rawHintDecoder",
          "Export it from the camera's app as a 360° MP4 and add that file to your library: it plays in the 360° view.")
    case .sourceFailed:
      if !silent, let linkBitrate, let mediaBitrate, linkBitrate > 0, linkBitrate < mediaBitrate {
        let template = label("rawSlowLink", "This video needs {need} and the connection delivers {got}.")
        let text = template
          .replacingOccurrences(of: "{need}", with: rate(mediaBitrate, labels: labels))
          .replacingOccurrences(of: "{got}", with: rate(linkBitrate, labels: labels))
        return text + "\n"
          + label("rawHintSlow", "Try again on a faster connection, or export it from the camera's app as a 360° MP4.")
      }
      return label("rawSourceGone", "The server stopped sending this video.") + "\n"
        + label("rawHintServer", "Check that your server can be reached, then open the video again.")
    }
  }

  /// A bit rate as the details of a video write it, in the units of [labels] ("{value} Mbit/s", "{value} kbit/s"):
  /// one decimal below 10 Mbit/s, "3" rather than "3.0", as the Android players write it (BufferingIndicator.kt)
  static func rate(_ bitsPerSecond: Double, labels: [String: String], locale: Locale = .current) -> String {
    if bitsPerSecond < 1_000_000 {
      let template = labels["playbackKbps"].flatMap { $0.contains("{value}") ? $0 : nil } ?? "{value} kbit/s"
      return template.replacingOccurrences(of: "{value}", with: String(Int(max(0, bitsPerSecond) / 1000)))
    }
    let mbps = bitsPerSecond / 1_000_000
    let template = labels["playbackMbps"].flatMap { $0.contains("{value}") ? $0 : nil } ?? "{value} Mbit/s"
    let formatter = NumberFormatter()
    formatter.locale = locale
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = mbps < 10 ? 1 : 0
    let value = formatter.string(from: NSNumber(value: mbps)) ?? String(format: "%.0f", mbps)
    return template.replacingOccurrences(of: "{value}", with: value)
  }
}
