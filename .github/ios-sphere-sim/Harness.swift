// The 360° player of the iOS app in the iOS simulator, without a phone (issue 28). This small app opens the player
// (SphericalVideoViewController, its Swift copied from mobile/ios/Runner by build.sh) as SphericalVideoApiImpl.open
// does, with the rawProjection JSON the Dart side writes for the file, and logs once a second what the player is doing
// (read through Mirror, nothing of the player is changed). Two more modes take the player apart: "probe" plays the
// stitched item of RawStitchItemBuilder without SceneKit and shows the frames the compositor gives in an image view;
// "scene" puts an AVPlayer on a SceneKit plane, its item given before or after the material, or never, to see what
// SceneKit draws in each case. The workflow immuch360-ios-sphere-sim.yml runs the "vc" cases of run.sh only.
//
// Launch arguments: -mode vc|probe|scene|churn -url URL [-projection NAME] [-fallback URL] [-item plain|stitched]
// [-order early|late|none] [-cookie VALUE] [-switchAfter SECONDS -hold SECONDS] [-releases N]. NAME.json is a file of
// the app bundle. "churn" builds the stitched item and releases it while it draws, -releases times.
// -switchAfter: that many seconds after the player shows, once the stitched item has drawn, the server is asked to hold
// every new request for -hold seconds and the item fails as AVFoundation fails it when the network drops, so that the
// player moves to its next source and builds it while the server waits (case s of run.sh: the sphere between two
// sources).
// [-hangAt SECONDS -hangFor SECONDS] and [-crashAt SECONDS]: the self-tests of watch.py, the catcher of run.sh. The main
// thread sleeps in harnessDeliberateHang, or the app stops in harnessDeliberateCrash, that many seconds after the
// launch: the samples must show the one, the crash report the other.
import AVFoundation
import CoreImage
import Metal
import SceneKit
import UIKit

private func argument(_ name: String) -> String? {
  let args = CommandLine.arguments
  guard let index = args.firstIndex(of: "-\(name)"), index + 1 < args.count else { return nil }
  return args[index + 1]
}

private func log(_ text: String) {
  let stamp = String(format: "%.2f", CACurrentMediaTime() - startTime)
  print("HARNESS t=\(stamp) \(text)")
  fflush(stdout)
}

private let startTime = CACurrentMediaTime()

/// watch.py's self-test: the main thread blocked, as a deadlock would block it
@inline(never) func harnessDeliberateHang(_ seconds: Double) {
  log("deliberate hang of the main thread for \(seconds) s (watch.py self-test)")
  Thread.sleep(forTimeInterval: seconds)
  log("deliberate hang over")
}

/// watch.py's self-test: the app stops, as a crash would stop it
@inline(never) func harnessDeliberateCrash() -> Never {
  log("deliberate crash (watch.py self-test)")
  fatalError("deliberate crash of the harness (watch.py self-test)")
}

/// A stored property of [subject] by its name, read through Mirror
private func child(_ subject: Any, _ name: String) -> Any? {
  Mirror(reflecting: subject).children.first { $0.label == name }?.value
}

/// The share of white pixels (the three channels above 235) of [image] between 12 % and 88 % of its height, as
/// check.py counts them on the screenshots; -1 when the image cannot be read
private func whiteShare(_ image: UIImage) -> Double {
  guard let cgImage = image.cgImage else { return -1 }
  let width = 90
  let height = 195
  var pixels = [UInt8](repeating: 0, count: width * height * 4)
  let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
    guard
      let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return false }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return true
  }
  guard drawn else { return -1 }
  var white = 0
  var total = 0
  for y in Int(Double(height) * 0.12)..<Int(Double(height) * 0.88) {
    for x in 0..<width {
      let at = (y * width + x) * 4
      total += 1
      if pixels[at] > 235 && pixels[at + 1] > 235 && pixels[at + 2] > 235 {
        white += 1
      }
    }
  }
  return total > 0 ? Double(white) / Double(total) : -1
}

private func projectionJson() -> String? {
  guard let name = argument("projection"), name != "none" else { return nil }
  guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
    let text = try? String(contentsOf: url, encoding: .utf8)
  else {
    log("no projection \(name).json in the bundle")
    return nil
  }
  return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The asset the player would make for a server URL: the session cookie and the custom headers (none)
private func serverAsset(_ url: URL) -> AVURLAsset {
  if url.isFileURL {
    return AVURLAsset(url: url, options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"])
  }
  let cookies = URLSessionManager.cookieStorage.cookies(for: url) ?? []
  let headers = HTTPCookie.requestHeaderFields(with: cookies)
  return AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
}

private func describe(_ status: AVPlayer.TimeControlStatus) -> String {
  switch status {
  case .paused: return "paused"
  case .waitingToPlayAtSpecifiedRate: return "waiting"
  case .playing: return "playing"
  @unknown default: return "unknown"
  }
}

private func describe(_ status: AVPlayerItem.Status) -> String {
  switch status {
  case .unknown: return "unknown"
  case .readyToPlay: return "readyToPlay"
  case .failed: return "failed"
  @unknown default: return "?"
  }
}

private func describe(player: AVPlayer) -> String {
  var text = "player \(describe(player.timeControlStatus)) rate \(player.rate)"
  if let reason = player.reasonForWaitingToPlay {
    text += " waiting for \(reason.rawValue)"
  }
  guard let item = player.currentItem else { return text + ", no item" }
  text += ", item \(describe(item.status))"
  if let error = item.error {
    text += " error \(error)"
  }
  let time = item.currentTime()
  text += String(format: ", time %.2f", time.isNumeric ? time.seconds : -1)
  text += ", presentationSize \(Int(item.presentationSize.width))x\(Int(item.presentationSize.height))"
  let loaded = item.loadedTimeRanges.map { $0.timeRangeValue }.map {
    String(format: "%.1f-%.1f", $0.start.seconds, $0.end.seconds)
  }
  text += ", loaded \(loaded), keepUp \(item.isPlaybackLikelyToKeepUp), full \(item.isPlaybackBufferFull)"
  text += ", composition \(item.videoComposition != nil)"
  if let compositor = item.customVideoCompositor as? RawStitchCompositor {
    let snapshot = compositor.statistics.snapshot()
    text += ", compositor frames \(snapshot.frames) gpu \(String(format: "%.1f", snapshot.meanGpuMs)) ms"
    text += " missing streak \(snapshot.missingSourceStreak)"
  } else if item.videoComposition != nil {
    text += ", compositor not made yet"
  }
  let tracks = item.tracks.map { "\($0.assetTrack?.trackID ?? -1):\($0.assetTrack?.mediaType.rawValue ?? "?"):\($0.isEnabled ? "on" : "off")" }
  text += ", tracks \(tracks)"
  if let error = item.error as NSError? {
    text += ", itemError domain \(error.domain) code \(error.code)"
  }
  // What AVFoundation drew from the server for this item: the sum over the events of its access log, the observed bit
  // rate and the stalls of the last one (a composition item has none)
  if let events = item.accessLog()?.events, let last = events.last {
    let bytes = events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) }
    text += String(
      format: ", access bytes %lld stalls %ld observedBitrate %.0f indicatedBitrate %.0f",
      bytes, last.numberOfStalls, last.observedBitrate, last.indicatedBitrate)
  } else {
    text += ", access none"
  }
  if let event = item.errorLog()?.events.last {
    text += ", errorLog \(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "")"
  }
  return text
}

/// The private state of the player, read through Mirror
private func describe(viewController: UIViewController) -> String {
  var parts: [String] = []
  for child in Mirror(reflecting: viewController).children {
    guard let label = child.label else { continue }
    switch label {
    case "player":
      if let player = child.value as? AVPlayer {
        parts.append(describe(player: player))
      }
    case "preparingStitch", "failed", "started", "closing", "fallbackPlaying", "reachedEnd", "valveUsed":
      parts.append("\(label) \(child.value)")
    case "stitchAttempt", "stitchAttemptsTried", "stitchFrameWatch", "pendingResume":
      parts.append("\(label) \(child.value)")
    case "errorLabel":
      if let label = child.value as? UILabel, !label.isHidden {
        parts.append("errorLabel shown: \((label.text ?? "").replacingOccurrences(of: "\n", with: " / "))")
      }
    case "videoMaterial":
      if let material = child.value as? SCNMaterial {
        parts.append("material \(material.diffuse.contents.map { "\(type(of: $0))" } ?? "nil")")
      }
    case "firstFrameCover":
      if let cover = child.value as? UIView {
        parts.append("cover \(cover.isHidden ? "hidden" : "shown")")
      }
    case "bufferingIndicator":
      let pill = Mirror(reflecting: child.value).children
      if let pillView = pill.first(where: { $0.label == "view" })?.value as? UIView {
        let pillLabel = pill.first(where: { $0.label == "label" })?.value as? UILabel
        parts.append(pillView.isHidden ? "pill hidden" : "pill '\(pillLabel?.text ?? "")'")
      }
    case "spinner":
      if let spinner = child.value as? UIActivityIndicatorView {
        parts.append("spinner \(spinner.isAnimating ? "turning" : "stopped")")
      }
    case "messageLabel":
      if let label = child.value as? UILabel, let text = label.text, !text.isEmpty {
        // On one line, as the error box: the notice of decoders behind has a second line, what to do
        parts.append("message '\(text.replacingOccurrences(of: "\n", with: " / "))'")
      }
    default:
      continue
    }
  }
  return parts.joined(separator: "; ")
}

/// What the sphere shows between two sources: whether the player has an item, the contents of the material, and the
/// white share of a snapshot of the scene
private func logSwitchGap(_ viewController: UIViewController) {
  let avPlayer = child(viewController, "player") as? AVPlayer
  let material = child(viewController, "videoMaterial") as? SCNMaterial
  let contents = material?.diffuse.contents.map { "\(type(of: $0))" } ?? "nil"
  var share = "no snapshot"
  if let sceneView = child(viewController, "sceneView") as? SCNView {
    share = String(format: "%.1f%%", whiteShare(sceneView.snapshot()) * 100)
  }
  log(
    "switch gap: item \(avPlayer?.currentItem == nil ? "none" : "present"), material \(contents), "
      + "sphere snapshot white \(share)")
}

final class RootViewController: UIViewController {
  private var timer: Timer?
  private var presentedPlayer: UIViewController?
  // probe and scene modes
  private var probePlayer: AVPlayer?
  private var probeOutput: AVPlayerItemVideoOutput?
  private let imageView = UIImageView()
  private let label = UILabel()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(red: 0.1, green: 0.3, blue: 0.1, alpha: 1)
    label.textColor = .yellow
    label.numberOfLines = 0
    label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    label.frame = CGRect(x: 8, y: 40, width: view.bounds.width - 16, height: 200)
    label.autoresizingMask = [.flexibleWidth]
    view.addSubview(label)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard timer == nil else { return }
    if let cookie = argument("cookie"), let url = argument("url").flatMap(URL.init(string:)), let host = url.host {
      let properties: [HTTPCookiePropertyKey: Any] = [
        .name: "immich_access_token", .value: cookie, .domain: host, .path: "/",
      ]
      if let made = HTTPCookie(properties: properties) {
        URLSessionManager.cookieStorage.setCookie(made)
      }
    }
    log("arguments \(CommandLine.arguments.dropFirst())")
    if let device = MTLCreateSystemDefaultDevice() {
      log(
        "Metal device \(device.name), apple7 \(device.supportsFamily(.apple7)), apple5 \(device.supportsFamily(.apple5)), "
          + "memory \(ProcessInfo.processInfo.physicalMemory), tier \(RawStitchOutput.current.name)")
    } else {
      log("no Metal device")
    }
    log("RawStitchRenderer \(RawStitchRenderer.shared == nil ? "nil" : "ready")")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      self?.start()
    }
    if let at = argument("hangAt").flatMap(Double.init) {
      let seconds = argument("hangFor").flatMap(Double.init) ?? 20
      DispatchQueue.main.asyncAfter(deadline: .now() + at) {
        harnessDeliberateHang(seconds)
      }
    }
    if let at = argument("crashAt").flatMap(Double.init) {
      DispatchQueue.main.asyncAfter(deadline: .now() + at) {
        harnessDeliberateCrash()
      }
    }
    // Every half second: the ticks the separation of a slow link from a slow decoder was read from (lot
    // IOS-INSV-STALL)
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      self?.tick()
    }
  }

  private func start() {
    let mode = argument("mode") ?? "vc"
    guard let urlText = argument("url"), let url = URL(string: urlText) else {
      log("no -url")
      return
    }
    switch mode {
    case "vc":
      openPlayer(url)
    case "probe":
      Task { await probe(url) }
    case "scene":
      Task { await scene(url) }
    case "churn":
      Task { await churn(url) }
    default:
      log("unknown mode \(mode)")
    }
  }

  /// The words of a stitched video that cannot go on, as Flutter gives them to the player (lot IOS-INSV-STALL,
/// rawVideoLabels in raw_video.provider.dart, English of i18n/en.json): check.py looks for them in the error box
private let stallLabels: [String: String] = [
  "rawDecoderBehind": "This device cannot decode the two streams of this video in real time.",
  "rawHintDecoder":
    "Export it from the camera's app as a 360° MP4 and add that file to your library: it plays in the 360° view.",
  "rawSlowLink": "This video needs {need} and the connection delivers {got}.",
  "rawHintSlow": "Try again on a faster connection, or export it from the camera's app as a 360° MP4.",
  "rawSourceGone": "The server stopped sending this video.",
  "rawHintServer": "Check that your server can be reached, then open the video again.",
  "rawDecoderBehindOne": "This device cannot decode this video in real time.",
  "loadingRate": "Loading: {got} of the {need} this video needs",
  "playbackMbps": "{value} Mbit/s",
  "playbackKbps": "{value} kbit/s",
]

/// What SphericalVideoApiImpl.open does with the arguments of openPanoramaVideo for a raw video of the server
  private func openPlayer(_ url: URL) {
    var raw: RawProjection?
    if let json = projectionJson() {
      do {
        raw = try RawProjection.parse(json)
        log("rawProjection parsed")
      } catch {
        log("rawProjection rejected: \(error)")
      }
    }
    let player = SphericalVideoViewController(
      url: url,
      stabilizationKey: url.absoluteString,
      fallbackUrl: argument("fallback").flatMap(URL.init(string:)),
      headers: [:],
      title: url.lastPathComponent,
      closeLabel: "Close",
      errorMessage: "This video cannot be played",
      stereoLayout: .mono,
      stereoLabels: stallLabels,
      coverage: .full,
      raw: raw,
      motionEnabled: false,
      events: SphericalVideoEvents()
    )
    player.modalPresentationStyle = .fullScreen
    player.modalTransitionStyle = .crossDissolve
    present(player, animated: true)
    presentedPlayer = player
    log("player presented")
    if let after = argument("switchAfter").flatMap(Double.init) {
      let hold = argument("hold") ?? "15"
      DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
        self?.triggerSwitch(player, url: url, hold: hold)
      }
    }
  }

  /// Case s: once the stitched item has drawn (or after 20 more seconds), the server holds every new request for
  /// [hold] seconds, then the item of the player fails as AVFoundation fails it when the network drops
  /// (AVPlayerItemFailedToPlayToEndTime with a network error): the player moves to its next source, whose build waits
  /// for the server. One second later, what the sphere shows meanwhile is logged
  private func triggerSwitch(_ viewController: UIViewController, url: URL, hold: String, waited: Double = 0) {
    let avPlayer = child(viewController, "player") as? AVPlayer
    let current = avPlayer?.currentItem
    let drawn = (current?.customVideoCompositor as? RawStitchCompositor)?.statistics.snapshot().frames ?? 0
    if drawn == 0 && waited < 20 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
        self?.triggerSwitch(viewController, url: url, hold: hold, waited: waited + 0.25)
      }
      return
    }
    guard let item = current else {
      log("switch: the player has no item at the trigger time")
      return
    }
    let frames = drawn
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
    components.path = "/control/hold/\(hold)"
    components.query = nil
    guard let control = components.url else { return }
    URLSession.shared.dataTask(with: control) { _, response, error in
      DispatchQueue.main.async {
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        log("switch: server asked to hold \(hold) s, answer \(status)\(error.map { " \($0)" } ?? "")")
        let failure = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
        NotificationCenter.default.post(
          name: .AVPlayerItemFailedToPlayToEndTime, object: item,
          userInfo: [AVPlayerItemFailedToPlayToEndTimeErrorKey: failure])
        log("switch: failure posted for the item, compositor frames before it \(frames)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
          logSwitchGap(viewController)
        }
      }
    }.resume()
  }

  private func stitchedItem(_ url: URL) async throws -> AVPlayerItem {
    guard let json = projectionJson(), case .stitched(_, let geometry) = try RawProjection.parse(json) else {
      throw RawStitchError(reason: "no stitched projection")
    }
    let built = try await RawStitchItemBuilder.build(
      geometry: geometry, mainAsset: serverAsset(url), secondAsset: nil, allowDirect: true)
    log(
      "built \(built.mode.rawValue), tracks \(built.sourceTrackIDs), render \(built.renderSizes.first ?? .zero), "
        + "fps \(built.frameRate)")
    if built.mode == .direct {
      // As the player does once the tracks are known (enableLensTracks)
      built.item.preferredForwardBufferDuration = 15
    }
    return built.item
  }

  /// The stitched item played without SceneKit: the frames of the compositor, read by an AVPlayerItemVideoOutput
  private func probe(_ url: URL) async {
    do {
      let item = try await stitchedItem(url)
      let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
      item.add(output)
      probeOutput = output
      let player = AVPlayer(playerItem: item)
      probePlayer = player
      imageView.frame = view.bounds
      imageView.contentMode = .scaleAspectFit
      imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      view.insertSubview(imageView, at: 0)
      player.play()
      log("probe playing")
    } catch {
      log("probe failed: \(error)")
    }
  }

  /// The stitched item released while its frames are on the GPU, as a switch of source or the close of the player
  /// releases it, -releases times (40 by default), each after at least 3 frames and a random part of a frame period.
  /// Round 16 of case s on iOS 26.2 (run 51344214320) died there: SIGSEGV in CVMetalTextureCache::bufferBackingNotInUse
  /// on Metal's completion thread, once the compositor and its texture cache were gone (follow-up of 23 Dec of the lot
  /// IOS-INSV-STALL)
  private func churn(_ url: URL) async {
    let releases = argument("releases").flatMap(Int.init) ?? 40
    let player = AVPlayer()
    player.isMuted = true
    probePlayer = player
    let layer = AVPlayerLayer(player: player)
    layer.frame = view.bounds
    view.layer.insertSublayer(layer, at: 0)
    for index in 1...releases {
      do {
        let item = try await stitchedItem(url)
        item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]))
        player.replaceCurrentItem(with: item)
        player.play()
        let compositor = { item.customVideoCompositor as? RawStitchCompositor }
        var waited = 0.0
        while (compositor()?.statistics.snapshot().frames ?? 0) < 3 && waited < 10 {
          try await Task.sleep(nanoseconds: 20_000_000)
          waited += 0.02
        }
        try await Task.sleep(nanoseconds: UInt64.random(in: 0...40_000_000))
        let frames = compositor()?.statistics.snapshot().frames ?? 0
        player.replaceCurrentItem(with: nil)
        log("churn \(index)/\(releases): the stitched item released after \(frames) frames")
      } catch {
        log("churn \(index)/\(releases): no stitched item: \(error)")
      }
    }
    log("churn done: \(releases) releases")
  }

  /// An AVPlayer drawn by SceneKit on a plane: the item given before the material (early), after it (late), or never
  private func scene(_ url: URL) async {
    let order = argument("order") ?? "early"
    let kind = argument("item") ?? "plain"
    let player = AVPlayer()
    probePlayer = player
    var item: AVPlayerItem?
    do {
      item = kind == "stitched" ? try await stitchedItem(url) : AVPlayerItem(asset: serverAsset(url))
    } catch {
      log("scene item failed: \(error)")
    }
    if order == "early", let item {
      player.replaceCurrentItem(with: item)
    }
    let sceneView = SCNView(frame: view.bounds)
    sceneView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    sceneView.backgroundColor = .black
    let scene = SCNScene()
    let material = SCNMaterial()
    material.diffuse.contents = player
    material.lightingModel = .constant
    material.isDoubleSided = true
    let plane = SCNPlane(width: 2, height: 1)
    plane.materials = [material]
    let node = SCNNode(geometry: plane)
    scene.rootNode.addChildNode(node)
    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.position = SCNVector3(0, 0, 1.6)
    scene.rootNode.addChildNode(camera)
    sceneView.scene = scene
    sceneView.pointOfView = camera
    sceneView.rendersContinuously = true
    sceneView.isPlaying = true
    view.insertSubview(sceneView, at: 0)
    player.play()
    log("scene shown, order \(order), item \(kind)")
    if order == "late" || order == "late-rebind", let item {
      let delay = Double(argument("delay") ?? "2") ?? 2
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        player.replaceCurrentItem(with: item)
        player.play()
        log("scene: item given to the player after the material")
        if order == "late-rebind" {
          // The experiment: the material given the player again once it has its item
          material.diffuse.contents = nil
          material.diffuse.contents = player
          log("scene: the material given the player again")
        }
      }
    }
  }

  private func tick() {
    if let presentedPlayer {
      log(describe(viewController: presentedPlayer))
    } else if let probePlayer {
      log(describe(player: probePlayer))
    }
    guard let output = probeOutput, let item = probePlayer?.currentItem else { return }
    let time = item.currentTime()
    guard let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else {
      log("probe: no pixel buffer at \(time.seconds)")
      return
    }
    let image = CIImage(cvPixelBuffer: buffer)
    let context = CIContext()
    let extent = image.extent
    var mean = [UInt8](repeating: 0, count: 4)
    if let filter = CIFilter(name: "CIAreaAverage", parameters: [
      kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: extent),
    ]), let average = filter.outputImage {
      context.render(
        average, toBitmap: &mean, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8,
        colorSpace: nil)
    }
    log("probe frame \(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer)) at \(String(format: "%.2f", time.seconds)), mean RGBA \(mean)")
    if let cgImage = context.createCGImage(image, from: extent) {
      imageView.image = UIImage(cgImage: cgImage)
    }
    label.text = "probe \(time.seconds) mean \(mean)"
  }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?

  func application(
    _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = RootViewController()
    window.makeKeyAndVisible()
    self.window = window
    return true
  }
}

// Every line reaches NAME.out as it is written: the lines of the player (print, Stubs.swift) waited in the buffer for
// the next line of the harness, and were lost when the app ended (case s on iOS 26.2 at e8a6a0366e)
setvbuf(stdout, nil, _IONBF, 0)
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
