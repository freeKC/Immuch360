// E3 probe of 22 Dec 2026 (branch probe-insv-remote-ios, temporary): this file is the harness of
// .github/ios-sphere-sim at the head of immuch360 with four additions: the error text the app gives the 360° player
// (t.errors.unable_to_play_video, "Unable to play video", panorama_viewer.widget.dart), the "Buffering n%" pill and the
// item's error domain, code and access log in the ticks, and a mode "flat" that plays the URL the way the flat viewer's
// plugin does (packages/native_video_player/ios/Classes/NativeVideoPlayerViewController.swift, loadVideoSource: an
// AVURLAsset with the session cookies and the custom headers, a default AVPlayerItem, an AVPlayerLayer, play()).
// The 360° player of the iOS app in the iOS simulator, without a phone (issue 28). This small app opens the player
// (SphericalVideoViewController, its Swift copied from mobile/ios/Runner by build.sh) as SphericalVideoApiImpl.open
// does, with the rawProjection JSON the Dart side writes for the file, and logs once a second what the player is doing
// (read through Mirror, nothing of the player is changed). Two more modes take the player apart: "probe" plays the
// stitched item of RawStitchItemBuilder without SceneKit and shows the frames the compositor gives in an image view;
// "scene" puts an AVPlayer on a SceneKit plane, its item given before or after the material, or never, to see what
// SceneKit draws in each case. The workflow immuch360-ios-sphere-sim.yml runs the "vc" cases of run.sh only.
//
// Launch arguments: -mode vc|probe|scene -url URL [-projection NAME] [-fallback URL] [-item plain|stitched]
// [-order early|late|none] [-cookie VALUE] [-switchAfter SECONDS -hold SECONDS]. NAME.json is a file of the app bundle.
// -switchAfter: that many seconds after the player shows, once the stitched item has drawn, the server is asked to hold
// every new request for -hold seconds and the item fails as AVFoundation fails it when the network drops, so that the
// player moves to its next source and builds it while the server waits (case s of run.sh: the sphere between two
// sources).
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
    text += ", itemError domain \(error.domain) code \(error.code) '\(error.localizedDescription)'"
    if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
      text += " underlying \(underlying.domain) \(underlying.code) '\(underlying.localizedDescription)'"
    }
  }
  if let access = item.accessLog()?.events.last {
    text += String(
      format: ", access bytes %lld stalls %ld observedBitrate %.0f transferDuration %.1f",
      access.numberOfBytesTransferred, access.numberOfStalls, access.observedBitrate, access.transferDuration)
  }
  if let events = item.errorLog()?.events, !events.isEmpty {
    text += ", errorLog \(events.count) event(s), last"
  }
  if let event = item.errorLog()?.events.last {
    text += " \(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "")"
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
        parts.append("errorLabel shown: \(label.text ?? "")")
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
      let pillChildren = Mirror(reflecting: child.value).children
      if let pillView = pillChildren.first(where: { $0.label == "view" })?.value as? UIView {
        let pillLabel = pillChildren.first(where: { $0.label == "label" })?.value as? UILabel
        parts.append(pillView.isHidden ? "pill hidden" : "pill '\(pillLabel?.text ?? "")'")
      }
    case "spinner":
      if let spinner = child.value as? UIActivityIndicatorView {
        parts.append("spinner \(spinner.isAnimating ? "turning" : "stopped")")
      }
    case "messageLabel":
      if let label = child.value as? UILabel, let text = label.text, !text.isEmpty {
        parts.append("message '\(text)'")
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
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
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
    case "flat":
      openFlat(url)
    case "vc":
      openPlayer(url)
    case "probe":
      Task { await probe(url) }
    case "scene":
      Task { await scene(url) }
    default:
      log("unknown mode \(mode)")
    }
  }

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
      errorMessage: "Unable to play video",
      stereoLayout: .mono,
      stereoLabels: [:],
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


  // MARK: - flat mode: the plugin's player
  private var flatPlayer: AVPlayer?
  private var flatLayer: AVPlayerLayer?
  private var flatObservations: [NSKeyValueObservation] = []

  /// NativeVideoPlayerViewController.loadVideoSource of the vendored plugin, then play() as the viewer does on
  /// onPlaybackReady with the autoplay setting on; its isPlaybackLikelyToKeepUp kick too. The plugin reports to Dart
  /// only AVPlayer.status failures (observeValue on "status"); the item's own failure is logged here as well
  private func openFlat(_ url: URL) {
    var headers = HTTPCookie.requestHeaderFields(with: URLSessionManager.cookieStorage.cookies(for: url) ?? [])
    headers.merge([String: String]()) { _, new in new }
    let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
    let player = AVPlayer()
    let layer = AVPlayerLayer(player: player)
    layer.videoGravity = .resizeAspect
    layer.frame = view.bounds
    view.layer.insertSublayer(layer, at: 0)
    flatLayer = layer
    flatPlayer = player
    probePlayer = player
    let item = AVPlayerItem(asset: asset)
    player.replaceCurrentItem(with: item)
    flatObservations.append(player.observe(\.status, options: [.new]) { observed, _ in
      if observed.status == .failed {
        log("flat: AVPlayer.status failed (the plugin's api.onError): \(String(describing: observed.error))")
      }
    })
    flatObservations.append(item.observe(\.status, options: [.new]) { observed, _ in
      let error = observed.error as NSError?
      log("flat: item status \(describe(observed.status))"
        + (error.map { " error domain \($0.domain) code \($0.code) '\($0.localizedDescription)'" } ?? ""))
    })
    flatObservations.append(item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { observed, _ in
      if observed.isPlaybackLikelyToKeepUp, player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
        DispatchQueue.main.async { player.play() }
      }
    })
    flatObservations.append(layer.observe(\.isReadyForDisplay, options: [.new]) { observed, _ in
      log("flat: layer readyForDisplay \(observed.isReadyForDisplay)")
    })
    NotificationCenter.default.addObserver(
      forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
    ) { note in
      let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
      log("flat: failedToPlayToEnd \(error.map { "\($0.domain) \($0.code) '\($0.localizedDescription)'" } ?? "nil")")
    }
    NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { _ in
      log("flat: playbackStalled")
    }
    player.play()
    log("flat player playing \(url.lastPathComponent)")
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

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
