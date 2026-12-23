// Unit tests of what the 360° player reads of a stitched raw video that stops (lot IOS-INSV-STALL,
// Runner/Spherical/StitchStall.swift): the verdict from the ticks the player takes twice a second, the words the user
// reads when it ends, and the line of the log the app exports. Compiled with that file by run.sh (swiftc, no
// simulator, no Xcode project target); pure Foundation, so the same tests run in the swift:6.1 container of the build
// host. The ticks come from the separation run of the lot on an arm64 simulator (run ids in the cases below) and
// from the earlier runs of 22 Dec 2026 (E3 51074861736 and run 2b 51118802287).

import Foundation

var failures = 0
var checks = 0
var currentTest = ""

func check(_ condition: Bool, _ message: @autoclosure () -> String = "", line: Int = #line) {
  checks += 1
  if !condition {
    failures += 1
    print("FAIL \(currentTest) line \(line): \(message())")
  }
}

var tests: [(String, () -> Void)] = []
func test(_ name: String, _ body: @escaping () -> Void) { tests.append((name, body)) }

let english: [String: String] = [:]
let french: [String: String] = [
  "rawDecoderBehind": "Cet appareil ne parvient pas à décoder en temps réel les deux flux de cette vidéo.",
  "rawHintDecoder":
    "Exportez-la en MP4 360° depuis l'application de la caméra, puis ajoutez ce fichier à votre bibliothèque : il se "
    + "lit dans la vue 360°.",
  "rawSlowLink": "Cette vidéo demande {need} et la connexion en fournit {got}.",
  "rawHintSlow": "Réessayez avec une connexion plus rapide, ou exportez-la en MP4 360° depuis l'application de la caméra.",
  "rawSourceGone": "Le serveur n’envoie plus cette vidéo.",
  "rawHintServer": "Vérifiez que votre serveur est joignable, puis rouvrez la vidéo.",
  "rawDecoderBehindOne": "Cet appareil ne parvient pas à décoder cette vidéo en temps réel.",
  "playbackMbps": "{value} Mbit/s",
  "playbackKbps": "{value} kbit/s",
]

// MARK: - The rule, on the ticks recorded in the simulator

func tick(
  _ at: Double, _ state: StitchTick.State, comp: Bool, clock: Double, loaded: Double?, bytes: Int?, link: Double?,
  frames: Int, streak: Int, trying: Bool = true, remote: Bool = true
) -> StitchTick {
  StitchTick(
    at: at, state: state, composition: comp, remote: remote, trying: trying, clock: clock, loadedEnd: loaded,
    duration: 0, bytes: bytes.map { Int64($0) }, linkBitrate: link, frames: frames, missingStreak: streak)
}

extension StitchTick {
  func with(duration: Double) -> StitchTick {
    var copy = self
    copy.duration = duration
    return copy
  }
}

/// The verdict after each tick, as the player reads them: on the ticks so far
func verdicts(_ ticks: [StitchTick], _ context: StitchStallContext) -> [(at: Double, verdict: StitchVerdict)] {
  (1...ticks.count).map { (at: ticks[$0 - 1].at, verdict: StitchStallRule.verdict(Array(ticks[0..<$0]), context: context)) }
}

func failures(_ list: [(at: Double, verdict: StitchVerdict)]) -> [(at: Double, verdict: StitchVerdict)] {
  list.filter { $0.verdict == .decoderBehind || $0.verdict == .sourceFailed }
}

// The recordings (media.sh): two640.insv, two HEVC 640 x 640 tracks, 6.36 Mbit/s of video, within the simulator's
// software decoder (2 x 640 x 640 x 30 over 1920 x 1080 x 30 = 0.40); E3's big8k.insv, two HEVC 3840 x 3840 tracks,
// 192 Mbit/s, 14.2 times that decoder; run 2b's small-end.insv, two HEVC 1024 x 1024 tracks, 17 Mbit/s, 1.01 times
// the decoder of the Intel simulator. The link of a composition is the one its direct item observed before it.
let two640 = StitchStallContext(mediaBitrate: 6_360_000, decoderLoad: 0.395, earlierLinkBitrate: nil)
let big8k = StitchStallContext(mediaBitrate: 192_000_000, decoderLoad: 14.2, earlierLinkBitrate: nil)
let small1024Intel = StitchStallContext(mediaBitrate: 17_000_000, decoderLoad: 1.011, earlierLinkBitrate: 5_208_036)

func with(_ context: StitchStallContext, link: Double) -> StitchStallContext {
  var copy = context
  copy.earlierLinkBitrate = link
  return copy
}

test("a fast link: the direct item and the composition play, nothing is judged a failure (n5, n0)") {
  let direct = verdicts(fastBaselineDirect, two640)
  check(failures(direct).isEmpty, "\(failures(direct))")
  check(direct.last?.verdict == .playing, "\(String(describing: direct.last))")
  let composition = verdicts(fastBaselineComposition, with(two640, link: 190_853_528))
  check(failures(composition).isEmpty, "\(failures(composition))")
}

test("half and a quarter of the bit rate: AVFoundation waiting for the media is loading, never a failure (n1, n2)") {
  for (name, ticks) in [("half", halfDirect), ("quarter", quarterDirect)] {
    let list = verdicts(ticks, two640)
    check(failures(list).isEmpty, "\(name): \(failures(list))")
    let waiting = zip(ticks, list).filter { $0.0.state == .waiting }
    check(!waiting.isEmpty && waiting.allSatisfy { $0.1.verdict == .loading }, "\(name): \(waiting.map { $0.1 })")
  }
}

test("a starved composition with a still clock is loading where 3.4.10 showed the error (n2, E3 d4)") {
  let quarter = verdicts(quarterComposition, with(two640, link: 1_324_131))
  check(failures(quarter).isEmpty, "\(failures(quarter))")
  check(quarter.last?.verdict == .loading, "\(String(describing: quarter.last))")
  let d4 = verdicts(e3d4Composition, with(big8k, link: 4_543_623))
  check(failures(d4).isEmpty, "\(failures(d4))")
  check(d4.last?.verdict == .loading, "\(String(describing: d4.last))")
}

test("a starved composition whose clock runs past a still picture is loading: n1, and the counter example s1 of run 2b") {
  // The rule judges once no frame came for frameTimeout seconds; until then the item plays as far as it knows
  let half = verdicts(halfComposition, with(two640, link: 1_797_047))
  check(failures(half).isEmpty, "\(failures(half))")
  let stuckFrom = halfComposition.first { $0.frames == halfComposition.last?.frames }?.at ?? 0
  let judged = half.filter { $0.at >= stuckFrom + StitchStallRule.frameTimeout }
  check(!judged.isEmpty && judged.allSatisfy { $0.verdict == .loading }, "\(judged)")
  // In s1 3.4.10 failed between the ticks of 25.60 and 26.60 s, 4.5 s after the last frame: the same state then,
  // the clock still running at its pace
  var failedAt = run2bS1Composition[run2bS1Composition.count - 1]
  failedAt.at = 26.10
  failedAt.clock = 8.94
  let s1 = verdicts(run2bS1Composition + [failedAt], small1024Intel)
  check(failures(s1).isEmpty, "\(failures(s1))")
  check(s1.last?.verdict == .loading, "\(String(describing: s1.last))")
}

test("the decoder pattern on a fast link is still a decoder behind (E3 c1)") {
  let c1 = verdicts(e3c1Composition, with(big8k, link: 134_538_317))
  check(c1.last?.verdict == .decoderBehind, "\(String(describing: c1.last))")
  let first = c1.first { $0.verdict == .decoderBehind }
  // 3.4.10 showed the error at 20.23 s of this run: the rule says so no later
  check(first.map { $0.at <= 20.3 } == true, "\(String(describing: first))")
}

test("a direct item whose clock reaches the end of what is loaded on a slow link is loading (E3 d4)") {
  let d4 = verdicts(e3d4Direct, big8k)
  let past = zip(e3d4Direct, d4).filter { $0.0.state == .playing && ($0.0.loadedEnd ?? 0) - $0.0.clock < 0.3 }
  check(!past.isEmpty && past.allSatisfy { $0.1.verdict == .loading }, "\(past.map { ($0.0.at, $0.1.verdict) })")
  check(failures(d4).isEmpty, "\(failures(d4))")
}

test("a source that stops sending fails after deadAfter seconds without progress, not before (n4)") {
  let list = verdicts(deadDirect, two640)
  let lastBytes = deadDirect.first { $0.bytes == deadDirect.last?.bytes }?.at ?? 0
  let early = list.filter { $0.at < lastBytes + StitchStallRule.deadAfter - 0.01 }
  check(failures(early).isEmpty, "\(failures(early))")
  check(list.last?.verdict == .sourceFailed, "\(String(describing: list.last)), bytes still since \(lastBytes)")
  let failedAt = list.first { $0.verdict == .sourceFailed }?.at ?? 0
  check(abs(failedAt - lastBytes - StitchStallRule.deadAfter) <= 1, "failed at \(failedAt), bytes still since \(lastBytes)")
}

test("a local file keeps the watchdog of 3.4.8: no frame for frameTimeout seconds while it plays moves on") {
  let ticks = (0...10).map {
    tick(Double($0) * 0.5, .playing, comp: false, clock: Double($0) * 0.5, loaded: 12, bytes: nil, link: nil, frames: 3,
      streak: 0, remote: false).with(duration: 12)
  }
  check(StitchStallRule.verdict(Array(ticks[0...8]), context: two640) == .playing)
  check(StitchStallRule.verdict(ticks, context: two640) == .decoderBehind)
}

test("a local file that waits with no frame while AVFoundation says it keeps up moves on, as in 3.4.10 (review 1, A5)") {
  // 3.4.10's watchdog counted the ticks of a local item that was not paused, waiting included, while
  // isPlaybackLikelyToKeepUp or isPlaybackBufferFull
  let ticks = (0...20).map {
    tick(Double($0) * 0.5, .waiting, comp: false, clock: 0, loaded: 12, bytes: nil, link: nil, frames: 0, streak: 0,
      remote: false).with(duration: 12)
  }
  check(StitchStallRule.verdict(Array(ticks[0...8]), context: two640) == .playing, "before frameTimeout")
  check(StitchStallRule.verdict(ticks, context: two640) == .decoderBehind, "waiting 10 s with no frame")
  let unsure = ticks.map {
    var copy = $0
    copy.keepUp = false
    return copy
  }
  check(StitchStallRule.verdict(unsure, context: two640) == .playing, "AVFoundation not ready to keep up: not judged")
}

test("the user's pause is not judged, the player's own pause is loading until enough is loaded ahead") {
  let paused = tick(1, .paused, comp: false, clock: 2, loaded: 2.2, bytes: 10, link: 1e6, frames: 60, streak: 0,
    trying: false).with(duration: 12)
  check(StitchStallRule.verdict([paused], context: two640) == .playing)
  var waiting = paused
  waiting.trying = true
  check(StitchStallRule.verdict([waiting], context: two640) == .loading)
  check(!StitchStallRule.mayResume(waiting))
  waiting.loadedEnd = 5.1
  check(StitchStallRule.mayResume(waiting), "3 s loaded ahead")
  waiting.clock = 11.5
  waiting.loadedEnd = 12
  check(StitchStallRule.mayResume(waiting), "the rest of the recording")
}

// An X4 8K recording on an iPhone 14: two 3840 x 3840 HEVC tracks, 200 Mbit/s, 0.83 of the table's decoders (review 1)
let x4iPhone14 = StitchStallContext(mediaBitrate: 200_000_000, decoderLoad: 0.83, earlierLinkBitrate: nil)

/// [count] ticks every 0.5 s from [from], the clock and the frames running at 30 fps from [clock] and [frames]
func playingTicks(
  from: Double, count: Int, clock: Double, frames: Int, comp: Bool = false, loaded: Double?, bytes: Int?,
  link: Double?, remote: Bool = true
) -> [StitchTick] {
  (0..<count).map {
    tick(from + Double($0) * 0.5, .playing, comp: comp, clock: clock + Double($0) * 0.5, loaded: loaded,
      bytes: bytes, link: link, frames: frames + $0 * 15, streak: 0, remote: remote).with(duration: 600)
  }
}

test("a long pause of the user, then play: the first tick after it is no source gone (review 1, A1)") {
  // 10 s played on a fast link, the user pauses 60 s with the buffer stable, then plays: the first tick comes 30 ms
  // after play, before the clock moved 0.05 s and before a new frame
  var ticks = playingTicks(from: 0, count: 20, clock: 0, frames: 0, loaded: 60, bytes: 1_000_000_000, link: 400e6)
  let played = ticks[ticks.count - 1]
  for index in 0..<120 {
    var paused = played
    paused.at = played.at + 0.5 * Double(index + 1)
    paused.state = .paused
    paused.trying = false
    ticks.append(paused)
  }
  var resumed = played
  resumed.at = ticks[ticks.count - 1].at + 0.5
  resumed.clock += 0.03
  check(StitchStallRule.verdict(ticks + [resumed], context: x4iPhone14) == .playing, "first tick after play")
  // The same while AVFoundation weighs its buffer for a moment
  resumed.state = .waiting
  check(StitchStallRule.verdict(ticks + [resumed], context: x4iPhone14) == .loading, "AVFoundation waiting")
  check(StitchStallRule.secondsWithoutProgress(ticks + [resumed]) < 1, "the pause is not counted")
}

test("a pair from the server through the composition, a long pause, then play before a new frame (review 1, A2b)") {
  let pair = StitchStallContext(mediaBitrate: 120_000_000, decoderLoad: 0.47, earlierLinkBitrate: nil)
  var ticks = playingTicks(from: 0, count: 20, clock: 0, frames: 0, comp: true, loaded: 600, bytes: nil, link: nil)
  let played = ticks[ticks.count - 1]
  for index in 0..<100 {
    var paused = played
    paused.at = played.at + 0.5 * Double(index + 1)
    paused.state = .paused
    paused.trying = false
    ticks.append(paused)
  }
  var resumed = played
  resumed.at = ticks[ticks.count - 1].at + 0.5
  resumed.clock += 0.4
  check(StitchStallRule.verdict(ticks + [resumed], context: pair) == .playing, "first tick after play")
}

test("a gap with no tick, the app in the background, is no time without progress (review 1, A2)") {
  // The player paused itself while the media loads, then 60 s in the background: no display link, no tick
  var ticks = (0..<10).map {
    tick(Double($0) * 0.5, .paused, comp: false, clock: 5, loaded: 5.5, bytes: 100_000_000 + $0 * 5_000_000,
      link: 80e6, frames: 150, streak: 0).with(duration: 600)
  }
  var back = ticks[ticks.count - 1]
  back.at += 60
  ticks.append(back)
  check(StitchStallRule.verdict(ticks, context: x4iPhone14) == .loading, "back from the background")
  // Playing before the background, playing again after it, no new frame yet: neither a dead source nor frames stuck
  for remote in [true, false] {
    var played = playingTicks(
      from: 0, count: 20, clock: 0, frames: 0, loaded: 60, bytes: remote ? 1_000_000_000 : nil,
      link: remote ? 400e6 : nil, remote: remote)
    var again = played[played.count - 1]
    again.at += 60
    played.append(again)
    check(!StitchStallRule.framesStuck(played), "remote \(remote): frames stuck across the gap")
    check(StitchStallRule.verdict(played, context: x4iPhone14) == .playing, "remote \(remote)")
  }
}

test("the player's own pause holds while the app is only inactive, then plays on once the media is there (review 2)") {
  // The player paused itself at the end of what is loaded; Control Center opens (the app inactive: the ticks do not
  // try), the media comes meanwhile, then the app is active again
  var ticks = (0..<10).map {
    tick(Double($0) * 0.5, .paused, comp: false, clock: 5, loaded: 5.5, bytes: 100_000_000 + $0 * 5_000_000,
      link: 80e6, frames: 150, streak: 0).with(duration: 600)
  }
  for index in ticks.indices { ticks[index].ownPause = true }
  check(StitchStallRule.verdict(ticks, context: x4iPhone14) == .loading, "the player's own pause")
  for index in 0..<120 {
    var inactive = ticks[9]
    inactive.at = 5 + Double(index) * 0.5
    inactive.trying = false
    inactive.loadedEnd = min(9, 5.5 + Double(index) * 0.1)
    ticks.append(inactive)
  }
  check(StitchStallRule.verdict(ticks, context: x4iPhone14) == .loading, "inactive 60 s: the wait holds")
  var active = ticks[ticks.count - 1]
  active.at += 0.5
  active.trying = true
  check(StitchStallRule.verdict(ticks + [active], context: x4iPhone14) == .loading, "active again: still the wait")
  check(StitchStallRule.secondsWithoutProgress(ticks + [active]) < 1, "the inactive time is not counted")
  check(StitchStallRule.mayResume(active), "active again with 4 s loaded ahead: it plays on by itself")
  // A pause of the user is never the player's: inactive after it, nothing to wait for
  var user = ticks[ticks.count - 1]
  user.ownPause = false
  check(StitchStallRule.verdict(Array(ticks.dropLast()) + [user], context: x4iPhone14) == .playing, "the user's pause")
}

test("a source that dies fails deadAfter seconds after its last byte, a pause of the user or not (review 1, A6)") {
  // AVFoundation waits, the bytes stop 10 s in
  var ticks: [StitchTick] = []
  var failedAt: Double?
  for index in 0..<200 {
    ticks.append(
      tick(Double(index) * 0.5, .waiting, comp: false, clock: 2, loaded: 3, bytes: min(index, 20) * 1_000_000,
        link: 1.6e6, frames: 60, streak: 0).with(duration: 600))
    if failedAt == nil, StitchStallRule.verdict(ticks, context: x4iPhone14) == .sourceFailed {
      failedAt = ticks[ticks.count - 1].at
    }
  }
  check(failedAt.map { abs($0 - 10 - StitchStallRule.deadAfter) <= 0.5 } == true, "\(String(describing: failedAt))")
  // The user pauses 30 s while it is gone, then plays: the wait starts again from the play, and still ends
  var paused = Array(ticks[0..<40])
  let last = paused[paused.count - 1]
  for index in 0..<60 {
    var next = last
    next.at = last.at + 0.5 * Double(index + 1)
    next.state = .paused
    next.trying = false
    paused.append(next)
  }
  let resumedAt = paused[paused.count - 1].at + 0.5
  var afterPause: Double?
  for index in 0..<120 {
    var next = last
    next.at = resumedAt + 0.5 * Double(index)
    paused.append(next)
    if afterPause == nil, StitchStallRule.verdict(paused, context: x4iPhone14) == .sourceFailed {
      afterPause = next.at
    }
  }
  check(
    afterPause.map { abs($0 - resumedAt - StitchStallRule.deadAfter) <= 0.5 } == true,
    "\(String(describing: afterPause)), played again at \(resumedAt)")
}

test("a composition paused while its media loads waits for the link to bring 5 s of the recording, 3 to 30 s") {
  check(abs(StitchStallRule.compositionWait(link: 1_324_131, mediaBitrate: 6_360_000) - 24.0) < 0.1)
  check(StitchStallRule.compositionWait(link: nil, mediaBitrate: 6_360_000) == 5)
  check(StitchStallRule.compositionWait(link: 190_000_000, mediaBitrate: 6_360_000) == 3)
  check(StitchStallRule.compositionWait(link: 4_543_623, mediaBitrate: 192_000_000) == 30)
}

test("a composition whose source is gone fails: its running clock is no progress, its frames are") {
  // The clock of a composition runs without its media (n1): only frames tell that the media still comes
  let gone = (0...100).map {
    tick(Double($0) * 0.5, .playing, comp: true, clock: 2 + Double($0) * 0.5, loaded: 12.2, bytes: nil, link: nil,
      frames: 74, streak: 0).with(duration: 60)
  }
  let list = verdicts(gone, with(two640, link: 1_797_047))
  check(list.first { $0.verdict == .sourceFailed }.map { abs($0.at - StitchStallRule.deadAfter) <= 0.5 } == true,
    "\(String(describing: list.first { $0.verdict == .sourceFailed }))")
  var coming = gone
  for index in 60...100 { coming[index].frames = 75 }
  check(StitchStallRule.verdict(coming, context: with(two640, link: 1_797_047)) == .loading, "a frame at 30 s")
}

test("decoders that give a third of the frames of two 3840 x 3840 streams: it plays on, the user is told (iOS 26.2, n7, n3)") {
  // The red run 51160926255 (iOS 26.2) of two3840.insv, 2 x 60 Mbit/s, at the head the lot started from (3.4.10's
  // player): it never showed the error, the video played at a third of its frames with the lens tracks left alone (n7),
  // or through the composition (n3, 24 frames over 6 s of clock, to its end). So it plays on, choppy, with the notice
  // of a decoder behind (the follow-up of 23 Dec: no new error where 3.4.10 played on)
  let two3840 = StitchStallContext(mediaBitrate: 120_000_000, decoderLoad: 14.2, earlierLinkBitrate: nil)
  let direct = verdicts(decoderDirect262, two3840)
  let first = direct.first { $0.verdict == .decoderSlow }
  check(first.map { $0.at <= 16 } == true, "\(String(describing: first))")
  check(failures(direct).isEmpty, "\(failures(direct))")
  let composition = verdicts(decoderComposition262, with(two3840, link: 116_058_562))
  check(composition.contains { $0.verdict == .decoderSlow }, "\(composition)")
  check(failures(composition).isEmpty, "\(failures(composition))")
}

/// Ticks every 0.5 s of a direct item playing on a link of [link] bits per second, 10 s loaded ahead, whose compositor
/// gives [share] of the frames of a recording at [frameRate]
func shareTicks(_ range: Range<Int>, share: Double, frameRate: Double, link: Double) -> [StitchTick] {
  var ticks: [StitchTick] = []
  for index in range {
    let at = Double(index) * 0.5
    let frames = Int(at * frameRate * share)
    let next = tick(
      at, .playing, comp: false, clock: at, loaded: at + 10, bytes: index * 20_000_000, link: link, frames: frames,
      streak: 0)
    ticks.append(next.with(duration: 600))
  }
  return ticks
}

test("decoders that give some of the frames on a fast link: it plays on with the notice, as 3.4.10 did (A3)") {
  // Review 1 note 4 and review 2 note 2: 45 % of the frames of an X4 8K on a link faster than the video (a GPU or a
  // decoder slower than the clock, Low Power Mode); 3.4.10 played on, choppy
  func share(_ share: Double, link: Double = 400e6, frameRate: Double = 30) -> StitchVerdict {
    let ticks = shareTicks(0..<16, share: share, frameRate: frameRate, link: link)
    var context = x4iPhone14
    context.frameRate = frameRate
    return StitchStallRule.verdict(ticks, context: context)
  }
  check(share(0.45) == .decoderSlow, "45 %: \(share(0.45))")
  check(share(0.2) == .decoderSlow, "20 %: \(share(0.2))")
  check(share(0.6) == .playing, "60 %: \(share(0.6))")
  // A recording at 120 fps whose frames the device composes at 30 a second
  check(share(0.25, frameRate: 120) == .decoderSlow, "120 fps: \(share(0.25, frameRate: 120))")
  // The link a little slower than the video is still the shorter resource: loading, as before (review 1, A4)
  check(share(0.3, link: 166e6) == .loading, "A4: \(share(0.3, link: 166e6))")
}

test("no stitched frame at all for frameTimeout seconds is still the error 3.4.10 showed, after the notice or not") {
  // 45 % of the frames for 7.5 s, then none while the clock runs on 10 s loaded ahead: 3.4.10's watchdog (no frame
  // for 4.5 s while it keeps up) ended there, so does the rule
  var ticks = shareTicks(0..<16, share: 0.45, frameRate: 30, link: 400e6)
  check(StitchStallRule.verdict(ticks, context: x4iPhone14) == .decoderSlow, "while some frames come")
  let frozen = ticks[ticks.count - 1].frames
  for var next in shareTicks(16..<30, share: 0.45, frameRate: 30, link: 400e6) {
    next.frames = frozen
    ticks.append(next)
  }
  let list = verdicts(ticks, x4iPhone14)
  let failed = list.first { $0.verdict == .decoderBehind }
  check(failed.map { abs($0.at - 7.5 - StitchStallRule.frameTimeout) <= 0.5 } == true, "\(String(describing: failed))")
  check(!list.contains { $0.verdict == .sourceFailed })
  // The same through a composition (an X3 pair from the server): its frames stop, the error comes
  let pair = StitchStallContext(mediaBitrate: 120_000_000, decoderLoad: 0.47, earlierLinkBitrate: 400e6)
  let composition = ticks.map {
    var copy = $0
    copy.composition = true
    copy.bytes = nil
    copy.linkBitrate = nil
    copy.loadedEnd = 600
    return copy
  }
  check(StitchStallRule.verdict(Array(composition.prefix(16)), context: pair) == .decoderSlow, "composition, some frames")
  check(StitchStallRule.verdict(composition, context: pair) == .decoderBehind, "composition, no frame for 6.5 s")
}

test("a quarter of the bit rate with the lens tracks left alone: AVFoundation waits, then plays it all (iOS 26.2, n8)") {
  let list = verdicts(quarterDirectNoC262, two640)
  check(failures(list).isEmpty, "\(failures(list))")
}

test("the share of the frames the clock asks for") {
  // Before the end, where nothing is asked of the item any more
  let fast = StitchStallRule.frameShare(fastBaselineDirect.filter { $0.trying }, frameRate: 30)
  check(fast.map { $0 > 0.9 } == true, "\(String(describing: fast))")
  let quarter = StitchStallRule.frameShare(quarterDirectNoC262.filter { $0.trying }, frameRate: 30)
  check(quarter.map { $0 > 0.9 } == true, "\(String(describing: quarter))")
  check(StitchStallRule.frameShare(Array(decoderDirect262.prefix(26)), frameRate: 30).map { $0 < 0.5 } == true)
  check(StitchStallRule.frameShare(Array(fastBaselineDirect.prefix(3)), frameRate: 30) == nil, "too little clock")
}

// MARK: - Ticks recorded in the simulator (tools/fixtures.py of the lot notes)

/// n7-vc-two3840-noenable.out, harness time 2 to 19 s (direct), duration 6.2 s
let decoderDirect262: [StitchTick] = [
  tick(2.36, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 799403, link: 34170461, frames: 0, streak: 0),
  tick(3.31, .playing, comp: false, clock: 0.00, loaded: 1.9, bytes: 35009195, link: 366999683, frames: 1, streak: 0),
  tick(3.81, .playing, comp: false, clock: 0.00, loaded: 1.4, bytes: 37131389, link: 198258525, frames: 1, streak: 0),
  tick(4.31, .playing, comp: false, clock: 0.00, loaded: 1.6, bytes: 38769789, link: 156154249, frames: 5, streak: 0),
  tick(4.81, .playing, comp: false, clock: 0.00, loaded: 1.9, bytes: 41529766, link: 133483421, frames: 7, streak: 0),
  tick(5.31, .playing, comp: false, clock: 0.03, loaded: 2.0, bytes: 48476582, link: 126962082, frames: 10, streak: 0),
  tick(5.81, .playing, comp: false, clock: 0.53, loaded: 1.2, bytes: 61125030, link: 142718987, frames: 15, streak: 0),
  tick(6.31, .playing, comp: false, clock: 1.03, loaded: 1.2, bytes: 61494866, link: 136982127, frames: 20, streak: 0),
  tick(6.81, .waiting, comp: false, clock: 1.07, loaded: 1.1, bytes: 68596134, link: 123049132, frames: 20, streak: 0),
  tick(7.31, .waiting, comp: false, clock: 1.07, loaded: 1.1, bytes: 75519570, link: 120075200, frames: 24, streak: 0),
  tick(7.81, .waiting, comp: false, clock: 1.07, loaded: 1.1, bytes: 88692306, link: 132477329, frames: 24, streak: 0),
  tick(8.31, .playing, comp: false, clock: 1.45, loaded: 2.0, bytes: 88692306, link: 132477329, frames: 27, streak: 0),
  tick(8.84, .playing, comp: false, clock: 1.94, loaded: 2.0, bytes: 90412158, link: 112086204, frames: 30, streak: 0),
  tick(9.80, .playing, comp: false, clock: 2.38, loaded: 2.7, bytes: 96769151, link: 104538604, frames: 37, streak: 0),
  tick(10.31, .waiting, comp: false, clock: 2.60, loaded: 2.7, bytes: 97146450, link: 102772026, frames: 37, streak: 0),
  tick(10.81, .waiting, comp: false, clock: 2.60, loaded: 2.8, bytes: 97605202, link: 94435299, frames: 41, streak: 0),
  tick(11.31, .waiting, comp: false, clock: 2.60, loaded: 2.8, bytes: 98850386, link: 88792476, frames: 45, streak: 0),
  tick(11.81, .playing, comp: false, clock: 2.67, loaded: 3.0, bytes: 102585938, link: 87907404, frames: 46, streak: 0),
  tick(12.31, .waiting, comp: false, clock: 2.94, loaded: 3.0, bytes: 105862738, link: 85854081, frames: 53, streak: 0),
  tick(12.81, .waiting, comp: false, clock: 2.94, loaded: 3.4, bytes: 108811858, link: 84537998, frames: 57, streak: 0),
  tick(13.31, .playing, comp: false, clock: 3.27, loaded: 3.4, bytes: 109270610, link: 80895387, frames: 63, streak: 0),
  tick(13.81, .waiting, comp: false, clock: 3.31, loaded: nil, bytes: 135878226, link: 96330405, frames: 63, streak: 0),
  tick(14.30, .playing, comp: false, clock: 3.70, loaded: nil, bytes: 142431826, link: 96269948, frames: 65, streak: 0),
  tick(14.81, .playing, comp: false, clock: 4.16, loaded: nil, bytes: 153015578, link: 99812126, frames: 65, streak: 0),
  tick(15.30, .playing, comp: false, clock: 4.61, loaded: nil, bytes: 169596186, link: 106259375, frames: 65, streak: 0),
  tick(15.81, .playing, comp: false, clock: 5.09, loaded: nil, bytes: 173004058, link: 104052028, frames: 65, streak: 0),
  tick(16.31, .playing, comp: false, clock: 5.50, loaded: nil, bytes: 202363718, link: 117427894, frames: 65, streak: 0),
  tick(16.81, .playing, comp: false, clock: 5.50, loaded: nil, bytes: 206689562, link: 116108193, frames: 65, streak: 0),
  tick(17.31, .playing, comp: false, clock: 5.50, loaded: 6.0, bytes: 213439770, link: 117050227, frames: 65, streak: 0),
  tick(17.81, .playing, comp: false, clock: 5.50, loaded: 6.0, bytes: 213439770, link: 117050227, frames: 68, streak: 0),
  tick(18.31, .playing, comp: false, clock: 5.63, loaded: 6.0, bytes: 215602458, link: 109629138, frames: 71, streak: 0),
  tick(18.81, .waiting, comp: false, clock: 5.87, loaded: 6.1, bytes: 218813722, link: 109796307, frames: 78, streak: 0),
].map { $0.with(duration: 6.2) }
/// n8-vc-two640-quarter-noenable.out, harness time 2 to 70 s (direct), duration 12.2 s
let quarterDirectNoC262: [StitchTick] = [
  tick(2.86, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 118704, link: 1069372, frames: 0, streak: 0),
  tick(3.86, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 282544, link: 1193730, frames: 0, streak: 0),
  tick(4.86, .waiting, comp: false, clock: 0.00, loaded: 0.1, bytes: 430000, link: 1186905, frames: 1, streak: 0),
  tick(5.86, .waiting, comp: false, clock: 0.00, loaded: 0.2, bytes: 626608, link: 1284061, frames: 1, streak: 0),
  tick(6.86, .waiting, comp: false, clock: 0.00, loaded: 0.6, bytes: 757680, link: 1234531, frames: 1, streak: 0),
  tick(7.86, .waiting, comp: false, clock: 0.00, loaded: 0.9, bytes: 921520, link: 1246822, frames: 1, streak: 0),
  tick(8.86, .waiting, comp: false, clock: 0.00, loaded: 1.1, bytes: 1101744, link: 1273911, frames: 1, streak: 0),
  tick(9.86, .waiting, comp: false, clock: 0.00, loaded: 1.3, bytes: 1281968, link: 1294108, frames: 1, streak: 0),
  tick(10.86, .waiting, comp: false, clock: 0.00, loaded: 1.5, bytes: 1445808, link: 1295313, frames: 1, streak: 0),
  tick(11.86, .waiting, comp: false, clock: 0.00, loaded: 1.8, bytes: 1609648, link: 1295952, frames: 1, streak: 0),
  tick(12.86, .waiting, comp: false, clock: 0.00, loaded: 2.0, bytes: 1773488, link: 1296584, frames: 1, streak: 0),
  tick(13.86, .waiting, comp: false, clock: 0.00, loaded: 2.0, bytes: 1871792, link: 1280270, frames: 1, streak: 0),
  tick(14.86, .waiting, comp: false, clock: 0.00, loaded: 2.2, bytes: 2035632, link: 1282098, frames: 1, streak: 0),
  tick(15.86, .waiting, comp: false, clock: 0.00, loaded: 2.4, bytes: 2215856, link: 1293160, frames: 1, streak: 0),
  tick(16.86, .waiting, comp: false, clock: 0.00, loaded: 2.7, bytes: 2379696, link: 1293948, frames: 1, streak: 0),
  tick(17.86, .waiting, comp: false, clock: 0.00, loaded: 2.9, bytes: 2543536, link: 1294605, frames: 1, streak: 0),
  tick(18.86, .waiting, comp: false, clock: 0.00, loaded: 3.1, bytes: 2707376, link: 1295213, frames: 1, streak: 0),
  tick(19.86, .waiting, comp: false, clock: 0.00, loaded: 3.4, bytes: 2887600, link: 1302786, frames: 1, streak: 0),
  tick(20.86, .waiting, comp: false, clock: 0.00, loaded: 3.6, bytes: 3035056, link: 1295688, frames: 1, streak: 0),
  tick(21.86, .waiting, comp: false, clock: 0.00, loaded: 3.8, bytes: 3198896, link: 1296027, frames: 1, streak: 0),
  tick(22.86, .waiting, comp: false, clock: 0.00, loaded: 4.0, bytes: 3379120, link: 1302524, frames: 1, streak: 0),
  tick(23.86, .waiting, comp: false, clock: 0.00, loaded: 4.0, bytes: 3542960, link: 1302370, frames: 1, streak: 0),
  tick(24.86, .waiting, comp: false, clock: 0.00, loaded: 4.3, bytes: 3706800, link: 1302118, frames: 1, streak: 0),
  tick(25.86, .waiting, comp: false, clock: 0.00, loaded: 4.5, bytes: 3887024, link: 1307788, frames: 1, streak: 0),
  tick(26.86, .waiting, comp: false, clock: 0.00, loaded: 4.8, bytes: 4018096, link: 1296926, frames: 1, streak: 0),
  tick(27.86, .waiting, comp: false, clock: 0.00, loaded: 5.0, bytes: 4214704, link: 1307171, frames: 1, streak: 0),
  tick(28.86, .waiting, comp: false, clock: 0.00, loaded: 5.2, bytes: 4362160, link: 1302198, frames: 1, streak: 0),
  tick(29.86, .waiting, comp: false, clock: 0.00, loaded: 5.5, bytes: 4526000, link: 1302301, frames: 1, streak: 0),
  tick(30.86, .waiting, comp: false, clock: 0.00, loaded: 5.7, bytes: 4722608, link: 1311532, frames: 1, streak: 0),
  tick(31.86, .waiting, comp: false, clock: 0.00, loaded: 5.9, bytes: 4886448, link: 1311339, frames: 1, streak: 0),
  tick(32.86, .waiting, comp: false, clock: 0.00, loaded: 6.0, bytes: 5066672, link: 1315352, frames: 1, streak: 0),
  tick(33.86, .waiting, comp: false, clock: 0.00, loaded: 6.1, bytes: 5246896, link: 1319099, frames: 1, streak: 0),
  tick(34.86, .waiting, comp: false, clock: 0.00, loaded: 6.4, bytes: 5394352, link: 1314665, frames: 1, streak: 0),
  tick(35.86, .waiting, comp: false, clock: 0.00, loaded: 6.6, bytes: 5525424, link: 1306688, frames: 1, streak: 0),
  tick(36.86, .waiting, comp: false, clock: 0.00, loaded: 6.9, bytes: 5705648, link: 1310430, frames: 1, streak: 0),
  tick(37.86, .waiting, comp: false, clock: 0.00, loaded: 7.2, bytes: 5885872, link: 1313917, frames: 1, streak: 0),
  tick(38.86, .waiting, comp: false, clock: 0.00, loaded: 7.4, bytes: 6033328, link: 1310047, frames: 1, streak: 0),
  tick(39.86, .waiting, comp: false, clock: 0.00, loaded: 7.6, bytes: 6213552, link: 1313366, frames: 1, streak: 0),
  tick(40.86, .waiting, comp: false, clock: 0.00, loaded: 7.8, bytes: 6361008, link: 1309762, frames: 1, streak: 0),
  tick(41.86, .waiting, comp: false, clock: 0.00, loaded: 7.9, bytes: 6524848, link: 1309658, frames: 1, streak: 0),
  tick(42.86, .waiting, comp: false, clock: 0.00, loaded: 8.0, bytes: 6721456, link: 1315968, frames: 1, streak: 0),
  tick(43.86, .waiting, comp: false, clock: 0.00, loaded: 8.3, bytes: 6868912, link: 1312541, frames: 1, streak: 0),
  tick(44.86, .waiting, comp: false, clock: 0.00, loaded: 8.5, bytes: 7065520, link: 1318424, frames: 1, streak: 0),
  tick(45.86, .waiting, comp: false, clock: 0.00, loaded: 8.9, bytes: 7229360, link: 1318152, frames: 1, streak: 0),
  tick(46.86, .waiting, comp: false, clock: 0.00, loaded: 9.1, bytes: 7425968, link: 1323721, frames: 1, streak: 0),
  tick(47.86, .waiting, comp: false, clock: 0.00, loaded: 9.2, bytes: 7589808, link: 1323317, frames: 1, streak: 0),
  tick(48.86, .waiting, comp: false, clock: 0.00, loaded: 9.6, bytes: 7786416, link: 1328571, frames: 1, streak: 0),
  tick(49.86, .playing, comp: false, clock: 0.39, loaded: 9.9, bytes: 7933872, link: 1325316, frames: 21, streak: 0),
  tick(50.86, .playing, comp: false, clock: 1.39, loaded: 9.9, bytes: 8130480, link: 1330113, frames: 47, streak: 0),
  tick(51.86, .playing, comp: false, clock: 2.39, loaded: 10.0, bytes: 8310704, link: 1332287, frames: 80, streak: 0),
  tick(52.86, .playing, comp: false, clock: 3.39, loaded: 10.2, bytes: 8458160, link: 1329120, frames: 110, streak: 0),
  tick(53.86, .playing, comp: false, clock: 4.39, loaded: 10.5, bytes: 8605616, link: 1326148, frames: 140, streak: 0),
  tick(54.86, .playing, comp: false, clock: 5.39, loaded: 10.8, bytes: 8753072, link: 1323266, frames: 170, streak: 0),
  tick(55.86, .playing, comp: false, clock: 6.39, loaded: 10.9, bytes: 8916912, link: 1322783, frames: 200, streak: 0),
  tick(56.86, .playing, comp: false, clock: 7.39, loaded: 11.2, bytes: 9113520, link: 1331426, frames: 230, streak: 0),
  tick(57.86, .playing, comp: false, clock: 8.39, loaded: 11.4, bytes: 9293744, link: 1334113, frames: 260, streak: 0),
  tick(58.86, .playing, comp: false, clock: 9.39, loaded: 11.4, bytes: 9473968, link: 1336772, frames: 289, streak: 0),
  tick(59.86, .playing, comp: false, clock: 10.39, loaded: 11.6, bytes: 9703344, link: 1345601, frames: 321, streak: 0),
  tick(60.86, .playing, comp: false, clock: 11.39, loaded: 11.8, bytes: 9899952, link: 1349520, frames: 351, streak: 0),
  tick(61.86, .waiting, comp: false, clock: 11.74, loaded: 12.0, bytes: 10096560, link: 1355977, frames: 361, streak: 0),
  tick(62.86, .waiting, comp: false, clock: 11.74, loaded: 12.0, bytes: 10293168, link: 1358926, frames: 361, streak: 0),
  tick(63.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10489776, link: 1362714, frames: 361, streak: 0, trying: false),
  tick(64.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10571696, link: 1363755, frames: 363, streak: 0, trying: false),
  tick(65.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10571696, link: 1363755, frames: 363, streak: 0, trying: false),
  tick(66.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10571696, link: 1363755, frames: 363, streak: 0, trying: false),
  tick(67.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10571696, link: 1363755, frames: 363, streak: 0, trying: false),
  tick(68.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10571696, link: 1363755, frames: 363, streak: 0, trying: false),
  tick(69.86, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 10571696, link: 1363755, frames: 363, streak: 0, trying: false),
].map { $0.with(duration: 12.2) }
/// n3-vc-two3840-fast.out, harness time 7 to 16 s (composition), duration 6.2 s
let decoderComposition262: [StitchTick] = [
  tick(7.84, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(8.34, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(8.84, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(9.34, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(9.86, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 2, streak: 0),
  tick(10.35, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 4, streak: 0),
  tick(10.84, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 7, streak: 0),
  tick(11.34, .playing, comp: true, clock: 2.12, loaded: 6.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(11.84, .playing, comp: true, clock: 2.54, loaded: 6.2, bytes: nil, link: nil, frames: 16, streak: 0),
  tick(12.34, .playing, comp: true, clock: 3.04, loaded: 6.2, bytes: nil, link: nil, frames: 21, streak: 0),
  tick(12.84, .playing, comp: true, clock: 3.54, loaded: 6.2, bytes: nil, link: nil, frames: 23, streak: 0),
  tick(13.34, .playing, comp: true, clock: 4.04, loaded: 6.2, bytes: nil, link: nil, frames: 23, streak: 0),
  tick(13.84, .playing, comp: true, clock: 4.54, loaded: 6.2, bytes: nil, link: nil, frames: 23, streak: 0),
  tick(14.34, .playing, comp: true, clock: 5.04, loaded: 6.2, bytes: nil, link: nil, frames: 23, streak: 0),
  tick(14.84, .playing, comp: true, clock: 5.54, loaded: 6.2, bytes: nil, link: nil, frames: 23, streak: 0),
  tick(15.34, .playing, comp: true, clock: 6.04, loaded: 6.2, bytes: nil, link: nil, frames: 24, streak: 0),
  tick(15.84, .paused, comp: true, clock: 6.17, loaded: 6.2, bytes: nil, link: nil, frames: 24, streak: 0, trying: false),
].map { $0.with(duration: 6.2) }

/// n0-vc-two640-fast.out, harness time 4 to 16 s (composition), duration 12.2 s
let fastBaselineComposition: [StitchTick] = [
  tick(4.26, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(4.76, .playing, comp: true, clock: 1.88, loaded: 12.2, bytes: nil, link: nil, frames: 15, streak: 0),
  tick(5.26, .playing, comp: true, clock: 2.38, loaded: 12.2, bytes: nil, link: nil, frames: 30, streak: 0),
  tick(5.76, .playing, comp: true, clock: 2.88, loaded: 12.2, bytes: nil, link: nil, frames: 45, streak: 0),
  tick(6.26, .playing, comp: true, clock: 3.38, loaded: 12.2, bytes: nil, link: nil, frames: 60, streak: 0),
  tick(6.76, .playing, comp: true, clock: 3.88, loaded: 12.2, bytes: nil, link: nil, frames: 75, streak: 0),
  tick(7.26, .playing, comp: true, clock: 4.38, loaded: 12.2, bytes: nil, link: nil, frames: 90, streak: 0),
  tick(7.76, .playing, comp: true, clock: 4.88, loaded: 12.2, bytes: nil, link: nil, frames: 105, streak: 0),
  tick(8.26, .playing, comp: true, clock: 5.38, loaded: 12.2, bytes: nil, link: nil, frames: 122, streak: 0),
  tick(8.76, .playing, comp: true, clock: 5.88, loaded: 12.2, bytes: nil, link: nil, frames: 138, streak: 0),
  tick(9.26, .playing, comp: true, clock: 6.38, loaded: 12.2, bytes: nil, link: nil, frames: 153, streak: 0),
  tick(9.76, .playing, comp: true, clock: 6.88, loaded: 12.2, bytes: nil, link: nil, frames: 168, streak: 0),
  tick(10.26, .playing, comp: true, clock: 7.38, loaded: 12.2, bytes: nil, link: nil, frames: 181, streak: 0),
  tick(10.76, .playing, comp: true, clock: 7.88, loaded: 12.2, bytes: nil, link: nil, frames: 198, streak: 0),
  tick(11.26, .playing, comp: true, clock: 8.38, loaded: 12.2, bytes: nil, link: nil, frames: 213, streak: 0),
  tick(11.76, .playing, comp: true, clock: 8.88, loaded: 12.2, bytes: nil, link: nil, frames: 228, streak: 0),
  tick(12.26, .playing, comp: true, clock: 9.38, loaded: 12.2, bytes: nil, link: nil, frames: 243, streak: 0),
  tick(12.76, .playing, comp: true, clock: 9.88, loaded: 12.2, bytes: nil, link: nil, frames: 257, streak: 0),
  tick(13.26, .playing, comp: true, clock: 10.38, loaded: 12.2, bytes: nil, link: nil, frames: 271, streak: 0),
  tick(13.76, .playing, comp: true, clock: 10.88, loaded: 12.2, bytes: nil, link: nil, frames: 286, streak: 0),
  tick(14.26, .playing, comp: true, clock: 11.38, loaded: 12.2, bytes: nil, link: nil, frames: 301, streak: 0),
  tick(14.76, .playing, comp: true, clock: 11.88, loaded: 12.2, bytes: nil, link: nil, frames: 315, streak: 0),
  tick(15.26, .paused, comp: true, clock: 12.17, loaded: 12.2, bytes: nil, link: nil, frames: 315, streak: 0, trying: false),
  tick(15.76, .paused, comp: true, clock: 12.17, loaded: 12.2, bytes: nil, link: nil, frames: 315, streak: 0, trying: false),
].map { $0.with(duration: 12.2) }
/// n5-vc-two640-noenable.out, harness time 2 to 16 s (direct), duration 12.2 s
let fastBaselineDirect: [StitchTick] = [
  tick(2.23, .waiting, comp: false, clock: 0.00, loaded: 0.1, bytes: 3075568, link: 80313756, frames: 1, streak: 0),
  tick(2.73, .playing, comp: false, clock: 0.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 11, streak: 0),
  tick(3.23, .playing, comp: false, clock: 0.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 26, streak: 0),
  tick(3.72, .playing, comp: false, clock: 1.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 41, streak: 0),
  tick(4.22, .playing, comp: false, clock: 1.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 58, streak: 0),
  tick(4.73, .playing, comp: false, clock: 2.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 73, streak: 0),
  tick(5.72, .playing, comp: false, clock: 3.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 103, streak: 0),
  tick(6.22, .playing, comp: false, clock: 3.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 118, streak: 0),
  tick(6.72, .playing, comp: false, clock: 4.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 133, streak: 0),
  tick(7.22, .playing, comp: false, clock: 4.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 148, streak: 0),
  tick(7.72, .playing, comp: false, clock: 5.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 163, streak: 0),
  tick(8.22, .playing, comp: false, clock: 5.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 177, streak: 0),
  tick(8.72, .playing, comp: false, clock: 6.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 191, streak: 0),
  tick(9.22, .playing, comp: false, clock: 6.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 206, streak: 0),
  tick(9.72, .playing, comp: false, clock: 7.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 221, streak: 0),
  tick(10.22, .playing, comp: false, clock: 7.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 238, streak: 0),
  tick(10.72, .playing, comp: false, clock: 8.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 252, streak: 0),
  tick(11.22, .playing, comp: false, clock: 8.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 268, streak: 0),
  tick(11.72, .playing, comp: false, clock: 9.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 282, streak: 0),
  tick(12.22, .playing, comp: false, clock: 9.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 297, streak: 0),
  tick(12.72, .playing, comp: false, clock: 10.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 313, streak: 0),
  tick(13.22, .playing, comp: false, clock: 10.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 328, streak: 0),
  tick(13.72, .playing, comp: false, clock: 11.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 343, streak: 0),
  tick(14.23, .playing, comp: false, clock: 11.65, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 357, streak: 0),
  tick(14.72, .playing, comp: false, clock: 12.15, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 363, streak: 0),
  tick(15.22, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 363, streak: 0, trying: false),
  tick(15.72, .paused, comp: false, clock: 12.17, loaded: 12.2, bytes: 9794828, link: 161337649, frames: 363, streak: 0, trying: false),
].map { $0.with(duration: 12.2) }
/// n1-vc-two640-half.out, harness time 2 to 24 s (direct), duration 12.2 s
let halfDirect: [StitchTick] = [
  tick(2.19, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 79116, link: 1222812, frames: 0, streak: 0),
  tick(3.18, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 292108, link: 1582893, frames: 1, streak: 1),
  tick(4.19, .waiting, comp: false, clock: 0.00, loaded: 0.3, bytes: 521484, link: 1681490, frames: 1, streak: 1),
  tick(5.19, .waiting, comp: false, clock: 0.00, loaded: 0.7, bytes: 701708, link: 1610605, frames: 1, streak: 1),
  tick(6.19, .waiting, comp: false, clock: 0.00, loaded: 0.9, bytes: 898316, link: 1599990, frames: 1, streak: 1),
  tick(7.19, .waiting, comp: false, clock: 0.00, loaded: 1.2, bytes: 1144076, link: 1664861, frames: 1, streak: 1),
  tick(8.68, .waiting, comp: false, clock: 0.00, loaded: 1.8, bytes: 1570060, link: 1792147, frames: 1, streak: 1),
  tick(9.68, .waiting, comp: false, clock: 0.00, loaded: 1.9, bytes: 1799436, link: 1793228, frames: 1, streak: 1),
  tick(10.69, .waiting, comp: false, clock: 0.00, loaded: 1.9, bytes: 1963276, link: 1782316, frames: 1, streak: 1),
  tick(11.69, .waiting, comp: false, clock: 0.00, loaded: 2.4, bytes: 2225420, link: 1813394, frames: 1, streak: 1),
  tick(12.69, .waiting, comp: false, clock: 0.00, loaded: 2.9, bytes: 2503948, link: 1850508, frames: 1, streak: 1),
  tick(13.69, .waiting, comp: false, clock: 0.00, loaded: 3.4, bytes: 2733324, link: 1848652, frames: 1, streak: 1),
  tick(14.69, .waiting, comp: false, clock: 0.00, loaded: 3.5, bytes: 2946316, link: 1836223, frames: 1, streak: 1),
  tick(15.69, .waiting, comp: false, clock: 0.00, loaded: 3.9, bytes: 3175692, link: 1835329, frames: 1, streak: 1),
  tick(16.69, .waiting, comp: false, clock: 0.00, loaded: 4.0, bytes: 3405068, link: 1834671, frames: 1, streak: 1),
  tick(17.69, .waiting, comp: false, clock: 0.00, loaded: 4.1, bytes: 3601676, link: 1817552, frames: 1, streak: 1),
  tick(18.69, .waiting, comp: false, clock: 0.00, loaded: 4.4, bytes: 3814668, link: 1810135, frames: 1, streak: 1),
  tick(19.69, .waiting, comp: false, clock: 0.00, loaded: 4.9, bytes: 4076812, link: 1825767, frames: 1, streak: 1),
  tick(20.69, .waiting, comp: false, clock: 0.00, loaded: 5.1, bytes: 4306188, link: 1825792, frames: 1, streak: 1),
  tick(21.69, .playing, comp: false, clock: 0.01, loaded: 5.6, bytes: 4535564, link: 1825666, frames: 3, streak: 3),
  tick(22.69, .playing, comp: false, clock: 1.01, loaded: 5.8, bytes: 4666636, link: 1787998, frames: 40, streak: 40),
  tick(23.69, .playing, comp: false, clock: 2.01, loaded: 6.0, bytes: 4945164, link: 1797047, frames: 70, streak: 70),
].map { $0.with(duration: 12.2) }
/// n1-vc-two640-half.out, harness time 24 to 41 s (composition), duration 12.2 s
let halfComposition: [StitchTick] = [
  tick(24.79, .paused, comp: true, clock: 0.00, loaded: nil, bytes: nil, link: nil, frames: 0, streak: 0, trying: false),
  tick(25.68, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(26.18, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(26.68, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(27.18, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(27.68, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(28.19, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 2, streak: 0),
  tick(29.19, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(29.69, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(30.19, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(31.19, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(31.69, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(32.19, .playing, comp: true, clock: 2.14, loaded: 12.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(32.69, .playing, comp: true, clock: 2.49, loaded: 12.2, bytes: nil, link: nil, frames: 19, streak: 0),
  tick(33.19, .playing, comp: true, clock: 2.99, loaded: 12.2, bytes: nil, link: nil, frames: 34, streak: 0),
  tick(33.69, .playing, comp: true, clock: 3.49, loaded: 12.2, bytes: nil, link: nil, frames: 49, streak: 0),
  tick(34.19, .playing, comp: true, clock: 3.99, loaded: 12.2, bytes: nil, link: nil, frames: 56, streak: 0),
  tick(34.69, .playing, comp: true, clock: 4.49, loaded: 12.2, bytes: nil, link: nil, frames: 66, streak: 0),
  tick(35.19, .playing, comp: true, clock: 4.99, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(35.69, .playing, comp: true, clock: 5.49, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(36.19, .playing, comp: true, clock: 5.99, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(36.69, .playing, comp: true, clock: 6.49, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(37.19, .playing, comp: true, clock: 6.99, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(37.68, .playing, comp: true, clock: 7.49, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(38.19, .playing, comp: true, clock: 7.99, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(38.69, .playing, comp: true, clock: 8.49, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(39.19, .playing, comp: true, clock: 8.99, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(39.69, .playing, comp: true, clock: 9.49, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(40.19, .playing, comp: true, clock: 9.99, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
  tick(40.68, .playing, comp: true, clock: 10.49, loaded: 12.2, bytes: nil, link: nil, frames: 74, streak: 0),
].map { $0.with(duration: 12.2) }
/// n2-vc-two640-quarter.out, harness time 2 to 39 s (direct), duration 12.2 s
let quarterDirect: [StitchTick] = [
  tick(2.17, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 62732, link: 899242, frames: 0, streak: 0),
  tick(3.17, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 193804, link: 1013342, frames: 0, streak: 0),
  tick(4.17, .waiting, comp: false, clock: 0.00, loaded: 0.1, bytes: 374028, link: 1179006, frames: 1, streak: 1),
  tick(5.17, .waiting, comp: false, clock: 0.00, loaded: 0.5, bytes: 554252, link: 1250987, frames: 1, streak: 1),
  tick(6.17, .waiting, comp: false, clock: 0.00, loaded: 0.6, bytes: 718092, link: 1261100, frames: 1, streak: 1),
  tick(7.17, .waiting, comp: false, clock: 0.00, loaded: 0.9, bytes: 865548, link: 1245185, frames: 1, streak: 1),
  tick(8.17, .waiting, comp: false, clock: 0.00, loaded: 1.1, bytes: 1062156, link: 1290123, frames: 1, streak: 1),
  tick(9.17, .waiting, comp: false, clock: 0.00, loaded: 1.5, bytes: 1225996, link: 1292035, frames: 1, streak: 1),
  tick(10.17, .waiting, comp: false, clock: 0.00, loaded: 1.5, bytes: 1406220, link: 1308527, frames: 1, streak: 1),
  tick(11.17, .waiting, comp: false, clock: 0.00, loaded: 1.9, bytes: 1586444, link: 1321953, frames: 1, streak: 1),
  tick(12.17, .waiting, comp: false, clock: 0.00, loaded: 1.9, bytes: 1750284, link: 1320211, frames: 1, streak: 1),
  tick(13.17, .waiting, comp: false, clock: 0.00, loaded: 2.1, bytes: 1930508, link: 1330025, frames: 1, streak: 1),
  tick(14.17, .waiting, comp: false, clock: 0.00, loaded: 2.2, bytes: 2094348, link: 1327297, frames: 1, streak: 1),
  tick(15.17, .waiting, comp: false, clock: 0.00, loaded: 2.5, bytes: 2274572, link: 1335041, frames: 1, streak: 1),
  tick(16.17, .waiting, comp: false, clock: 0.00, loaded: 2.9, bytes: 2454796, link: 1341848, frames: 1, streak: 1),
  tick(17.17, .waiting, comp: false, clock: 0.00, loaded: 3.1, bytes: 2602252, link: 1331114, frames: 1, streak: 1),
  tick(18.17, .waiting, comp: false, clock: 0.00, loaded: 3.2, bytes: 2766092, link: 1329267, frames: 1, streak: 1),
  tick(19.17, .waiting, comp: false, clock: 0.00, loaded: 3.5, bytes: 2913548, link: 1320375, frames: 1, streak: 1),
  tick(20.17, .waiting, comp: false, clock: 0.00, loaded: 3.8, bytes: 3093772, link: 1326663, frames: 1, streak: 1),
  tick(21.17, .waiting, comp: false, clock: 0.00, loaded: 3.9, bytes: 3241228, link: 1318721, frames: 1, streak: 1),
  tick(22.17, .waiting, comp: false, clock: 0.00, loaded: 3.9, bytes: 3405068, link: 1317724, frames: 1, streak: 1),
  tick(23.17, .waiting, comp: false, clock: 0.00, loaded: 4.2, bytes: 3536140, link: 1320384, frames: 1, streak: 1),
  tick(24.17, .waiting, comp: false, clock: 0.00, loaded: 4.4, bytes: 3732748, link: 1331436, frames: 1, streak: 1),
  tick(25.17, .waiting, comp: false, clock: 0.00, loaded: 4.7, bytes: 3880204, link: 1324644, frames: 1, streak: 1),
  tick(26.17, .waiting, comp: false, clock: 0.00, loaded: 4.9, bytes: 4044044, link: 1323847, frames: 1, streak: 1),
  tick(27.17, .waiting, comp: false, clock: 0.00, loaded: 5.1, bytes: 4207884, link: 1323147, frames: 1, streak: 1),
  tick(28.17, .waiting, comp: false, clock: 0.00, loaded: 5.4, bytes: 4371724, link: 1322407, frames: 1, streak: 1),
  tick(29.17, .waiting, comp: false, clock: 0.00, loaded: 5.6, bytes: 4551948, link: 1326368, frames: 1, streak: 1),
  tick(30.17, .waiting, comp: false, clock: 0.00, loaded: 5.8, bytes: 4699404, link: 1321000, frames: 1, streak: 1),
  tick(31.17, .waiting, comp: false, clock: 0.00, loaded: 6.0, bytes: 4879628, link: 1324817, frames: 1, streak: 1),
  tick(32.17, .waiting, comp: false, clock: 0.00, loaded: 6.0, bytes: 5059852, link: 1328426, frames: 1, streak: 1),
  tick(33.17, .waiting, comp: false, clock: 0.00, loaded: 6.2, bytes: 5207308, link: 1323474, frames: 1, streak: 1),
  tick(34.17, .waiting, comp: false, clock: 0.00, loaded: 6.5, bytes: 5371148, link: 1322834, frames: 1, streak: 1),
  tick(35.17, .waiting, comp: false, clock: 0.00, loaded: 6.8, bytes: 5534988, link: 1322264, frames: 1, streak: 1),
  tick(36.17, .waiting, comp: false, clock: 0.00, loaded: 7.1, bytes: 5731596, link: 1329386, frames: 1, streak: 1),
  tick(37.17, .waiting, comp: false, clock: 0.00, loaded: 7.3, bytes: 5895436, link: 1328570, frames: 1, streak: 1),
  tick(38.17, .playing, comp: false, clock: 0.78, loaded: 7.4, bytes: 6026508, link: 1320810, frames: 31, streak: 31),
].map { $0.with(duration: 12.2) }
/// n2-vc-two640-quarter.out, harness time 39 to 45 s (composition), duration 12.2 s
let quarterComposition: [StitchTick] = [
  tick(40.17, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(40.67, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(41.17, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(41.67, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(42.17, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(42.67, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(43.17, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(43.67, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(44.17, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(44.67, .playing, comp: true, clock: 1.59, loaded: 12.2, bytes: nil, link: nil, frames: 0, streak: 0),
].map { $0.with(duration: 12.2) }
/// n4-vc-two640-dead.out, harness time 2 to 75 s (direct), duration 12.2 s
let deadDirect: [StitchTick] = [
  tick(2.42, .waiting, comp: false, clock: 0.00, loaded: nil, bytes: 62732, link: 1029381, frames: 0, streak: 0),
  tick(3.37, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 242956, link: 1405546, frames: 0, streak: 0),
  tick(3.87, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 341260, link: 1444631, frames: 1, streak: 1),
  tick(4.37, .waiting, comp: false, clock: 0.00, loaded: 0.3, bytes: 488716, link: 1631818, frames: 1, streak: 1),
  tick(4.87, .waiting, comp: false, clock: 0.00, loaded: 0.6, bytes: 603404, link: 1666563, frames: 1, streak: 1),
  tick(5.37, .waiting, comp: false, clock: 0.00, loaded: 0.6, bytes: 701708, link: 1651023, frames: 1, streak: 1),
  tick(5.87, .waiting, comp: false, clock: 0.00, loaded: 0.7, bytes: 816396, link: 1672522, frames: 1, streak: 1),
  tick(6.37, .waiting, comp: false, clock: 0.00, loaded: 0.9, bytes: 947468, link: 1719097, frames: 1, streak: 1),
  tick(6.87, .waiting, comp: false, clock: 0.00, loaded: 1.0, bytes: 1078540, link: 1754920, frames: 1, streak: 1),
  tick(7.37, .waiting, comp: false, clock: 0.00, loaded: 1.2, bytes: 1176844, link: 1738403, frames: 1, streak: 1),
  tick(7.87, .waiting, comp: false, clock: 0.00, loaded: 1.4, bytes: 1324300, link: 1790233, frames: 1, streak: 1),
  tick(8.37, .waiting, comp: false, clock: 0.00, loaded: 1.6, bytes: 1422604, link: 1772422, frames: 1, streak: 1),
  tick(8.87, .waiting, comp: false, clock: 0.00, loaded: 1.8, bytes: 1537292, link: 1776022, frames: 1, streak: 1),
  tick(9.37, .waiting, comp: false, clock: 0.00, loaded: 1.9, bytes: 1684748, link: 1814745, frames: 1, streak: 1),
  tick(9.87, .waiting, comp: false, clock: 0.00, loaded: 1.9, bytes: 1783052, link: 1799003, frames: 1, streak: 1),
  tick(10.37, .waiting, comp: false, clock: 0.00, loaded: 2.0, bytes: 1881356, link: 1785033, frames: 1, streak: 1),
  tick(10.87, .waiting, comp: false, clock: 0.00, loaded: 2.2, bytes: 2012428, link: 1801820, frames: 1, streak: 1),
  tick(11.37, .waiting, comp: false, clock: 0.00, loaded: 2.4, bytes: 2110732, link: 1789043, frames: 1, streak: 1),
  tick(11.87, .waiting, comp: false, clock: 0.00, loaded: 2.4, bytes: 2209036, link: 1777767, frames: 1, streak: 1),
  tick(12.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(12.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(13.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(13.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(14.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(14.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(15.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(15.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(16.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(16.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(17.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(17.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(18.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(18.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(19.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(19.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(20.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(20.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(21.38, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(21.88, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(22.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(22.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(23.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(23.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(24.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(24.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(25.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(25.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(26.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(26.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(27.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(27.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(28.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(28.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(29.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(29.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(30.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(30.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(31.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(31.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(32.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(32.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(33.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(33.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(34.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(34.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(35.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(35.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(36.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(36.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(37.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(37.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(38.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(38.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(39.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(39.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(40.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(40.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(41.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(41.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(42.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(42.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(43.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(43.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(44.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(44.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(45.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(45.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(46.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(46.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(47.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(47.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(48.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(48.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(49.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(49.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(50.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(50.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(51.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(51.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(52.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(52.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(53.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(53.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(54.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(54.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(55.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(55.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(56.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(56.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(57.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(57.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(58.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(58.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(59.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(59.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(60.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(60.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(61.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(61.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(62.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(62.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(63.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(63.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(64.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(64.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(65.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(65.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(66.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(66.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(67.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(67.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(68.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(68.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(69.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(69.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(70.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(70.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(71.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(71.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(72.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(72.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(73.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(73.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(74.37, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
  tick(74.87, .waiting, comp: false, clock: 0.00, loaded: 2.6, bytes: 2225420, link: 1746334, frames: 1, streak: 1),
].map { $0.with(duration: 12.2) }
/// d4-vc-big8k-r5.out, harness time 60 to 72 s (direct), duration 190.2 s
let e3d4Direct: [StitchTick] = [
  tick(60.22, .waiting, comp: false, clock: 0.00, loaded: 1.4, bytes: 33030144, link: 4529911, frames: 1, streak: 1),
  tick(61.23, .playing, comp: false, clock: 0.00, loaded: 1.3, bytes: 33423360, link: 4512468, frames: 10, streak: 10),
  tick(62.22, .playing, comp: false, clock: 0.00, loaded: 1.3, bytes: 34013184, link: 4523252, frames: 10, streak: 10),
  tick(63.23, .playing, comp: false, clock: 0.00, loaded: 1.3, bytes: 34668544, link: 4527452, frames: 10, streak: 10),
  tick(64.23, .playing, comp: false, clock: 0.00, loaded: 1.5, bytes: 35389440, link: 4545636, frames: 10, streak: 10),
  tick(66.25, .playing, comp: false, clock: 1.34, loaded: 1.4, bytes: 36438016, link: 4536203, frames: 40, streak: 40),
  tick(68.22, .playing, comp: false, clock: 2.67, loaded: nil, bytes: 37486592, link: 4528221, frames: 40, streak: 40),
  tick(69.22, .playing, comp: false, clock: 3.63, loaded: nil, bytes: 38141952, link: 4536060, frames: 40, streak: 40),
  tick(70.23, .playing, comp: false, clock: 4.60, loaded: nil, bytes: 38731776, link: 4548065, frames: 40, streak: 40),
  tick(71.28, .playing, comp: false, clock: 5.55, loaded: nil, bytes: 39321600, link: 4543623, frames: 40, streak: 40),
].map { $0.with(duration: 190.2) }
/// d4-vc-big8k-r5.out, harness time 74 to 81 s (composition), duration 190.2 s
let e3d4Composition: [StitchTick] = [
  tick(75.22, .playing, comp: true, clock: 6.00, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(76.22, .playing, comp: true, clock: 6.00, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(77.23, .playing, comp: true, clock: 6.00, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(79.22, .playing, comp: true, clock: 6.00, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(80.22, .playing, comp: true, clock: 6.00, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
].map { $0.with(duration: 190.2) }
/// c1-vc-big8k-fast.out, harness time 2 to 7 s (direct), duration 190.2 s
let e3c1Direct: [StitchTick] = [
  tick(2.23, .waiting, comp: false, clock: 0.00, loaded: 0.0, bytes: 4128092, link: 125483873, frames: 0, streak: 0),
  tick(3.25, .playing, comp: false, clock: 0.00, loaded: 1.2, bytes: 53411164, link: 591471634, frames: 3, streak: 3),
  tick(5.23, .playing, comp: false, clock: 0.35, loaded: 1.4, bytes: 67533704, link: 171900451, frames: 15, streak: 15),
  tick(6.23, .playing, comp: false, clock: 1.31, loaded: 1.4, bytes: 72055688, link: 134538317, frames: 42, streak: 42),
].map { $0.with(duration: 190.2) }
/// c1-vc-big8k-fast.out, harness time 7 to 21 s (composition), duration 190.2 s
let e3c1Composition: [StitchTick] = [
  tick(7.22, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(8.22, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(9.23, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(10.23, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(11.23, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 1, streak: 0),
  tick(12.23, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 5, streak: 0),
  tick(13.23, .playing, comp: true, clock: 1.54, loaded: 190.2, bytes: nil, link: nil, frames: 9, streak: 0),
  tick(14.23, .playing, comp: true, clock: 2.06, loaded: 190.2, bytes: nil, link: nil, frames: 15, streak: 0),
  tick(15.22, .playing, comp: true, clock: 3.06, loaded: 190.2, bytes: nil, link: nil, frames: 21, streak: 0),
  tick(16.22, .playing, comp: true, clock: 4.06, loaded: 190.2, bytes: nil, link: nil, frames: 21, streak: 0),
  tick(17.22, .playing, comp: true, clock: 5.06, loaded: 190.2, bytes: nil, link: nil, frames: 21, streak: 0),
  tick(18.22, .playing, comp: true, clock: 6.06, loaded: 190.2, bytes: nil, link: nil, frames: 21, streak: 0),
  tick(19.22, .playing, comp: true, clock: 7.06, loaded: 190.2, bytes: nil, link: nil, frames: 21, streak: 0),
  tick(20.23, .playing, comp: true, clock: 8.06, loaded: 190.2, bytes: nil, link: nil, frames: 21, streak: 0),
].map { $0.with(duration: 190.2) }
/// s1-vc-small-r40.out, harness time 11 to 27 s (composition), duration 10.2 s
let run2bS1Composition: [StitchTick] = [
  tick(12.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(13.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 0, streak: 0),
  tick(14.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 6, streak: 0),
  tick(15.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 8, streak: 0),
  tick(16.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 8, streak: 0),
  tick(17.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 8, streak: 0),
  tick(18.60, .playing, comp: true, clock: 2.21, loaded: 10.2, bytes: nil, link: nil, frames: 8, streak: 0),
  tick(19.60, .playing, comp: true, clock: 2.44, loaded: 10.2, bytes: nil, link: nil, frames: 12, streak: 0),
  tick(20.60, .playing, comp: true, clock: 3.44, loaded: 10.2, bytes: nil, link: nil, frames: 32, streak: 0),
  tick(21.60, .playing, comp: true, clock: 4.44, loaded: 10.2, bytes: nil, link: nil, frames: 35, streak: 0),
  tick(22.60, .playing, comp: true, clock: 5.44, loaded: 10.2, bytes: nil, link: nil, frames: 35, streak: 0),
  tick(23.60, .playing, comp: true, clock: 6.44, loaded: 10.2, bytes: nil, link: nil, frames: 35, streak: 0),
  tick(24.60, .playing, comp: true, clock: 7.44, loaded: 10.2, bytes: nil, link: nil, frames: 35, streak: 0),
  tick(25.60, .playing, comp: true, clock: 8.44, loaded: 10.2, bytes: nil, link: nil, frames: 35, streak: 0),
].map { $0.with(duration: 10.2) }


// MARK: - The words

test("a decoder that cannot follow says so, with what to do") {
  let text = StitchStopWords.text(
    verdict: .decoderBehind, linkBitrate: 300_000_000, mediaBitrate: 200_000_000, silent: false, labels: english)
  check(
    text
      == "This device cannot decode the two streams of this video in real time.\nExport it from the camera's app as "
      + "a 360° MP4 and add that file to your library: it plays in the 360° view.", "\(String(describing: text))")
}

test("a decoder that cannot follow a video of one stream does not speak of two (review 1)") {
  let text = StitchStopWords.text(
    verdict: .decoderBehind, linkBitrate: nil, mediaBitrate: nil, silent: false, twoStreams: false, labels: english)
  check(
    text
      == "This device cannot decode this video in real time.\nExport it from the camera's app as a 360° MP4 and add "
      + "that file to your library: it plays in the 360° view.", "\(String(describing: text))")
  let inFrench = StitchStopWords.text(
    verdict: .decoderBehind, linkBitrate: nil, mediaBitrate: nil, silent: false, twoStreams: false, labels: french)
  check(inFrench?.hasPrefix("Cet appareil ne parvient pas à décoder cette vidéo en temps réel.\n") == true,
    "\(String(describing: inFrench))")
}

test("decoders behind that play on: the notice says why and what to do, in the user's language (follow-up of 23 Dec)") {
  let two = StitchStopWords.text(
    verdict: .decoderSlow, linkBitrate: 400_000_000, mediaBitrate: 200_000_000, silent: false, labels: english)
  check(
    two
      == "This device cannot decode the two streams of this video in real time.\nExport it from the camera's app as "
      + "a 360° MP4 and add that file to your library: it plays in the 360° view.", "\(String(describing: two))")
  let one = StitchStopWords.text(
    verdict: .decoderSlow, linkBitrate: nil, mediaBitrate: nil, silent: false, twoStreams: false, labels: french)
  check(one?.hasPrefix("Cet appareil ne parvient pas à décoder cette vidéo en temps réel.\nExportez-la") == true,
    "\(String(describing: one))")
}

test("a source that failed on a slow link gives both rates") {
  let text = StitchStopWords.text(
    verdict: .sourceFailed, linkBitrate: 4_500_000, mediaBitrate: 192_400_000, silent: false, labels: english)
  check(
    text
      == "This video needs 192 Mbit/s and the connection delivers 4.5 Mbit/s.\nTry again on a faster connection, or "
      + "export it from the camera's app as a 360° MP4.", "\(String(describing: text))")
}

test("the words come from Flutter, in the user's language") {
  let text = StitchStopWords.text(
    verdict: .sourceFailed, linkBitrate: 1_550_000, mediaBitrate: 6_200_000, silent: false, labels: french)
  check(
    text?.hasPrefix("Cette vidéo demande 6.2 Mbit/s et la connexion en fournit 1.6 Mbit/s.\nRéessayez") == true
      || text?.hasPrefix("Cette vidéo demande 6,2 Mbit/s et la connexion en fournit 1,6 Mbit/s.\nRéessayez") == true,
    "\(String(describing: text))")
  let decoder = StitchStopWords.text(
    verdict: .decoderBehind, linkBitrate: nil, mediaBitrate: nil, silent: false, labels: french)
  check(decoder?.hasPrefix("Cet appareil ne parvient pas") == true, "\(String(describing: decoder))")
}

test("a server that stopped sending, or a failure with no measure, does not guess a rate") {
  let silent = StitchStopWords.text(
    verdict: .sourceFailed, linkBitrate: 3_000_000, mediaBitrate: 6_200_000, silent: true, labels: english)
  // What to do for a server that stopped is to check it, not a faster connection (review 1)
  check(
    silent == "The server stopped sending this video.\nCheck that your server can be reached, then open the video again.",
    "\(String(describing: silent))")
  let silentFrench = StitchStopWords.text(
    verdict: .sourceFailed, linkBitrate: 3_000_000, mediaBitrate: 6_200_000, silent: true, labels: french)
  check(
    silentFrench == "Le serveur n’envoie plus cette vidéo.\nVérifiez que votre serveur est joignable, puis rouvrez la vidéo.",
    "\(String(describing: silentFrench))")
  let unknown = StitchStopWords.text(
    verdict: .sourceFailed, linkBitrate: nil, mediaBitrate: 6_200_000, silent: false, labels: english)
  check(unknown?.hasSuffix("\nCheck that your server can be reached, then open the video again.") == true,
    "\(String(describing: unknown))")
  let fast = StitchStopWords.text(
    verdict: .sourceFailed, linkBitrate: 90_000_000, mediaBitrate: 6_200_000, silent: false, labels: english)
  check(fast?.hasPrefix("The server stopped sending this video.") == true, "a fast link is not called slow")
}

test("playing and loading are not failures: no words") {
  check(StitchStopWords.text(verdict: .playing, linkBitrate: nil, mediaBitrate: nil, silent: false, labels: english) == nil)
  check(StitchStopWords.text(verdict: .loading, linkBitrate: nil, mediaBitrate: nil, silent: false, labels: english) == nil)
}

test("rates as the details of a video write them") {
  let posix = Locale(identifier: "en_US_POSIX")
  check(StitchStopWords.rate(4_500_000, labels: english, locale: posix) == "4.5 Mbit/s")
  check(StitchStopWords.rate(3_000_000, labels: english, locale: posix) == "3 Mbit/s")
  check(StitchStopWords.rate(211_300_000, labels: english, locale: posix) == "211 Mbit/s")
  check(StitchStopWords.rate(640_000, labels: english, locale: posix) == "640 kbit/s")
  check(StitchStopWords.rate(1_550_000, labels: french, locale: Locale(identifier: "fr_FR")) == "1,6 Mbit/s")
}

// MARK: - The line of the log

test("the failure line holds what tells a slow link from a decoder, and no name") {
  let facts = StitchFailureFacts(
    clock: 5.55, loadedEnd: 1.4, observedBitrate: 4_500_000, stalls: 9, mediaBitrate: 192_000_000, verdict: .loading,
    errorDomain: "NSURLErrorDomain", errorCode: -1001)
  check(
    facts.line
      == "time 5.55 s, loaded to 1.40 s, link 4.5 Mbit/s, 9 stalls, media 192.0 Mbit/s, verdict loading, error "
      + "NSURLErrorDomain -1001", facts.line)
  var wrapped = facts
  wrapped.errorDomain = "AVFoundationErrorDomain"
  wrapped.errorCode = -11800
  wrapped.underlyingDomain = "NSURLErrorDomain"
  wrapped.underlyingCode = -1001
  check(wrapped.line.hasSuffix("error AVFoundationErrorDomain -11800 (NSURLErrorDomain -1001)"), wrapped.line)
  check(!wrapped.line.contains("http") && !wrapped.line.contains(".insv"), "no URL, no file name")
  let empty = StitchFailureFacts()
  check(
    empty.line
      == "time unknown, nothing loaded at the clock, link unknown, stalls unknown, media rate unknown, verdict none, "
      + "no AVFoundation error", empty.line)
}

test("the line of decoders behind that play on keeps the verdict and the share of the frames (follow-up of 23 Dec)") {
  var facts = StitchFailureFacts(
    clock: 4.5, loadedEnd: 14.5, observedBitrate: 400_000_000, stalls: 0, mediaBitrate: 200_000_000,
    verdict: .decoderSlow)
  facts.frameShare = 0.4467
  check(
    facts.line
      == "time 4.50 s, loaded to 14.50 s, link 400.0 Mbit/s, 0 stalls, media 200.0 Mbit/s, verdict decoder behind "
      + "(playing on), 45 % of the frames, no AVFoundation error", facts.line)
  facts.verdict = .decoderBehind
  check(facts.line.contains("verdict decoder behind, 45 % of the frames, "), facts.line)
}

// MARK: - Run

for (name, body) in tests {
  currentTest = name
  let before = failures
  body()
  print("\(failures == before ? "ok  " : "FAIL") \(name)")
}
print("\(tests.count) tests, \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
