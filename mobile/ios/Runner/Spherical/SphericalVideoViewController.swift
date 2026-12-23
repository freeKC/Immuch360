import AVFoundation
import CoreMotion
import SceneKit
import UIKit
import native_video_player
import simd

// The field of view across the longer side of the screen, its limits and the drags: the 360° photo viewer's, see
// SphereLookMath (issue 20)
private let defaultFieldOfView = CGFloat(SphereLookMath.defaultFieldOfView)
private let controlsHideDelay: TimeInterval = 4
private let messageDuration: TimeInterval = 2
// The notices of the stabilisation stay a little longer, as on Android
private let stabilizationNoticeDuration: TimeInterval = 3
// The notices of a raw video the decoders may not follow, or do not, while it plays on: two lines to read
private let rawNoticeDuration: TimeInterval = 6

/// Plays an equirectangular video full screen, from the centre of a sphere textured with the video.
///
/// The controls of the 360° photo viewer (issue 20, see [SphereLookMath]): drags turn the view (the picture follows the
/// finger, so a drag to the left turns the view to the right) up to straight up and straight down, a pinch or a double
/// tap zooms. While the gyroscope button is on, the turns of the phone add to the view and drags still turn it; off,
/// the motion of the phone is not even read. The button starts as the user left it in a 360° viewer of the app, photo
/// or video (one setting, told by Flutter through SphericalVideoApi.setMotion), and changing it here changes that
/// setting. The player follows the rotation of the phone. A tap on the video shows or hides the controls, which also
/// hide on their own while the video plays.
/// The 3D button tells how a stereoscopic video lays out its two eyes: the phone shows the left eye only. The coverage
/// button (360° or 180°) tells whether the video covers the whole sphere or only its front half, as VR180 videos do;
/// the back half is then black. A video with several audio tracks (languages, commentary) shows an audio track button,
/// see [AudioTrackChooser]. While the video loads or stalls, a label tells how far the buffer is filled, see
/// [BufferingIndicator]. Flutter hears about the close through [SphericalVideoEvents], with the layout and the
/// coverage shown last.
///
/// With a fallback URL (the server's transcoded stream), the original gives way to it once: when its codec and size
/// are above what the device decodes (see [VideoDecoderSupport]), read as soon as its tracks are known, or when it
/// fails. The fallback stream starts where the original stopped; the error label only shows if it fails too.
///
/// With a rawProjection of version 1 (a dual fisheye calibration), the frame is the raw recording of a two lens camera
/// (Insta360 .insv): the two fisheye circles side by side. A shader stitches them on the sphere for every pixel,
/// levelled with the gravity the camera measured, see [applyDualFisheye].
///
/// With a rawProjection of version 2 ([RawStitchSpec]), the raw recording may hold its lenses in one side by side
/// frame, in two video tracks of one file (Insta360 X4, X5, X6, DJI Osmo 360, the EAC strips of a GoPro .360) or in
/// two files (Insta360 split pairs): a video composition hands the frames of both lenses, paired by AVFoundation, to
/// [RawStitchCompositor], which stitches them with Metal into an equirectangular frame that the sphere shows as any
/// 360° video. AVPlayer keeps the clock, the sound, the buffering and the seeking. The item is built by
/// [RawStitchItemBuilder]: one file plays directly (its own tracks, read once), else through an AVMutableComposition.
/// When a source fails, the next one plays from where it stopped: the composition after the direct mode, then the
/// server's transcoded streams where they keep the lenses (a side by side frame, or both files of a pair), else the
/// error label. Lens tracks above what the decoder keeps up with go to the transcoded streams before they play, or
/// play anyway with a message.
///
/// A raw recording covers the whole sphere and holds no stereo pair: the coverage and 3D buttons hide, and the coverage
/// and the layout Flutter gave go back to it unchanged.
///
/// A stitched raw recording whose camera wrote a motion track plays stabilised (issue 14): Flutter builds the table of
/// the track while the video plays and sends it through StabilizationInbox, and RawStitchCompositor turns each frame
/// by the correction at its own time (StabilizationTable). A button of the top bar turns it off and on, the setting of
/// the app follows, and a notice tells the user for a few seconds when the video plays stabilised.
final class SphericalVideoViewController: UIViewController, UIGestureRecognizerDelegate {
  private let videoUrl: URL
  // The URL as Flutter gave it, which its messages about the stabilisation name
  private let stabilizationKey: String
  // The server's transcoded stream, nil when there is none
  private let fallbackUrl: URL?
  private let headers: [String: String]
  private let videoTitle: String
  private let closeLabel: String?
  private let errorMessage: String
  private let stereoLabels: [String: String]
  private let events: SphericalVideoEvents
  private let audioTracks: AudioTrackChooser
  // What the rawProjection asks for, nil for an equirectangular video
  private let raw: RawProjection?

  private let player = AVPlayer()
  private let sceneView = SCNView(frame: .zero)
  private let cameraNode = SCNNode()
  private let sphereNode = SCNNode()
  private let videoMaterial = SCNMaterial()
  // The back half of a half sphere
  private let backMaterial = SCNMaterial()
  private let motionManager = CMMotionManager()
  private var displayLink: CADisplayLink?
  private var statusObservation: NSKeyValueObservation?
  private var timeControlObservation: NSKeyValueObservation?
  private var presentationSizeObservation: NSKeyValueObservation?

  private let topBar = UIView()
  private let closeButton = UIButton(type: .system)
  private let titleLabel = UILabel()
  private let coverageButton = UIButton(type: .system)
  private let audioButton = UIButton(type: .system)
  private let stereoButton = UIButton(type: .system)
  private let motionButton = UIButton(type: .system)
  private let stabilizationButton = UIButton(type: .system)
  private let playPauseButton = UIButton(type: .system)
  private let spinner = UIActivityIndicatorView(style: .large)
  private let errorLabel = UILabel()
  // The dark box behind the error label: the sphere may be white or light where the message shows
  private let errorView = UIView()
  private let messageView = UIView()
  private let messageLabel = UILabel()
  // Black over the sphere from the moment a stitched item is given to the player until its compositor has given a
  // frame: SceneKit draws the material of a player whose item has no frame yet white, whatever is behind it (iOS 18.6
  // simulator, the release 59 kit), and a source may give none at all before the message. Touches go through it
  private let firstFrameCover = UIView()
  // The screen refreshes since the cover saw the first frame of the compositor: SceneKit draws it at the next one
  private var refreshesWithFrame = 0
  private let bufferingIndicator: BufferingIndicator

  // Where the view looks, in radians: yaw around the vertical axis, growing to the left, and pitch, growing upwards.
  // Drags, and the gyroscope when its button is on, add to them (see SphereLookMath)
  private var yaw: Float = 0
  private var pitch: Float = 0
  private var fieldOfView = defaultFieldOfView
  private var pinchStartFieldOfView = defaultFieldOfView
  // Where a double tap zoom goes, and when it ends
  private var zoom: (target: CGFloat, ends: CFTimeInterval)?

  /// Where the double tap zoom going on goes, nil when none runs
  private var zoomTarget: CGFloat? {
    guard let zoom, CACurrentMediaTime() < zoom.ends else { return nil }
    return zoom.target
  }
  private var motionEnabled = false
  // The time of the last gyroscope sample used, nil before the first one of a run, and the last sample of a previous
  // run, never used
  private var lastMotionTimestamp: TimeInterval?
  private var staleMotionTimestamp: TimeInterval?
  private var screenOrientation = UIInterfaceOrientation.portrait
  // The guess of Flutter from the dimensions of the video at first, what the 3D button picks once the user taps it
  private var stereoLayout: StereoLayout
  private var stereoLayoutChosen = false
  // The layout Flutter gave, kept while the shape of the frame tells nothing more for the coverage in use
  private let initialStereoLayout: StereoLayout
  // Zero until the first frame is known
  private var frameSize = CGSize.zero
  // What Flutter gave at first, what the coverage button picks once the user taps it
  private var coverage: SphereCoverage

  private var controlsVisible = true
  private var failed = false
  private var reachedEnd = false
  private var started = false
  private var closing = false
  private var idleTimerWasDisabled = false
  private var closedReported = false
  private var audioTracksRequested = false
  // The last tap on play or pause: a switch to the fallback stream keeps the video playing or paused
  private var playRequested = true
  // The original gave way to the fallback stream, which happens once
  private var fallbackPlaying = false
  // Where the fallback stream resumes and whether it plays then, applied once it is ready: an item cannot seek
  // before that. The spinner turns meanwhile.
  private var pendingResume: (time: CMTime?, play: Bool)?

  /// Where the frames of a stitched raw video come from
  private enum StitchAttempt: Equatable {
    /// The original file or files: through the asset itself (direct) or through an AVMutableComposition
    case original(composition: Bool)
    /// The server's transcoded streams, for a side by side frame or both files of a pair
    case transcoded
  }

  // The source of the stitched item in use or being built, and every source tried for this opening
  private var stitchAttempt: StitchAttempt?
  private var stitchAttemptsTried: [StitchAttempt] = []
  private var stitchItem: RawStitchItem?
  // While the item of a stitched raw video is built: the spinner turns
  private var preparingStitch = false
  // Counts the builds, so that a build overtaken by another one (or by the close) is dropped
  private var stitchGeneration = 0
  // The GPU valve lowers the render size once per item
  private var valveUsed = false
  private var heavyNoticeShown = false
  private var lastStatisticsPoll: CFTimeInterval = 0
  // Lot IOS-INSV-STALL: the ticks of the stitched item in the player, twice a second, which StitchStallRule reads; the
  // player paused itself while the media of a remote source loads (the user still wants it to play); the bit rate
  // AVFoundation last observed on the link of this video, kept across the items of the opening
  private var stallTicks: [StitchTick] = []
  private var waitingForMedia = false
  // When the player paused itself, and whether the wait of this stall is in the log already
  private var waitStartedAt: CFTimeInterval = 0
  private var waitLogged = false
  // Decoders behind while the video plays on: the notice once per opening, the line of the log once per source
  private var slowNoticeShown = false
  private var slowLogged = false
  private var lastLinkBitrate: Double?
  private var lastStalls: Int?
  private var tracksObservation: NSKeyValueObservation?
  // Links named .mp4 to local raw files, for iOS 16 and earlier: removed when the player closes
  private var temporaryLinks: [URL] = []
  /// The stabilisation switch and the track of the file, see StabilizationSwitch: on until Flutter sends the setting
  private let stabilization = StabilizationSwitch(enabled: true)

  /// The calibration of a raw frame of version 1, stitched by the shader modifier
  private var dualFisheye: DualFisheyeCalibration? {
    if case .sideBySide(let calibration)? = raw {
      return calibration
    }
    return nil
  }

  private var isRaw: Bool { raw != nil }

  /// The rawProjection of version 2, stitched by RawStitchCompositor
  private var stitched: (spec: RawStitchSpec, geometry: RawStitchGeometry)? {
    if case .stitched(let spec, let geometry)? = raw {
      return (spec: spec, geometry: geometry)
    }
    return nil
  }

  /// [errorMessage] and [stereoLabels] come translated from Flutter, English is the fallback; [stereoLabels] also
  /// holds the labels of the coverage button, of the audio track button, of the buffering label, of the message of a
  /// switch to the fallback stream ("sourceSwitched") and of the message of a raw video heavier than the decoder
  /// ("rawHeavy"), and those of the stabilisation ("stabilization..."). [stabilizationKey] is the URL as Flutter gave
  /// it, which names the video in its messages about the stabilisation. [stereoLayout] is the layout Flutter guessed
  /// from the dimensions of the video, [coverage] how much of the sphere it covers. [fallbackUrl] is the server's
  /// transcoded stream, played with the same headers. [raw] is what the rawProjection asks for, nil for an
  /// equirectangular video. [events] is told once when the player closes.
  init(
    url: URL,
    stabilizationKey: String,
    fallbackUrl: URL?,
    headers: [String: String],
    title: String,
    closeLabel: String?,
    errorMessage: String?,
    stereoLayout: StereoLayout,
    stereoLabels: [String: String],
    coverage: SphereCoverage,
    raw: RawProjection?,
    motionEnabled: Bool = false,
    events: SphericalVideoEvents
  ) {
    self.motionEnabled = motionEnabled
    videoUrl = url
    self.stabilizationKey = stabilizationKey
    self.fallbackUrl = fallbackUrl
    self.headers = headers
    videoTitle = title
    self.closeLabel = closeLabel
    self.errorMessage = errorMessage ?? "This video cannot be played"
    self.stereoLayout = stereoLayout
    initialStereoLayout = stereoLayout
    self.stereoLabels = stereoLabels
    self.coverage = coverage
    self.raw = raw
    self.events = events
    audioTracks = AudioTrackChooser(labels: stereoLabels)
    bufferingIndicator = BufferingIndicator(labels: stereoLabels)
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  deinit {
    motionManager.stopDeviceMotionUpdates()
  }

  override var prefersStatusBarHidden: Bool { true }

  override var prefersHomeIndicatorAutoHidden: Bool { !controlsVisible }

  // The interface follows the phone, within the orientations of the Info.plist (no upside down on iPhone)
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    setUpPlayer()
    setUpScene()
    setUpControls()
    setUpGestures()

    // The gyroscope as the user left it in a 360° viewer, where the phone has one
    motionEnabled = motionEnabled && motionManager.isDeviceMotionAvailable
    motionButton.isHidden = !motionManager.isDeviceMotionAvailable
    // A raw recording always covers the whole sphere and is never a stereo pair
    coverageButton.isHidden = isRaw
    stereoButton.isHidden = isRaw
    updateMotionButton()
    updateCoverageButton()
    applyStereoLayout()
    updateCamera()
    setUpStabilization()

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appDidEnterBackground),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appWillEnterForeground),
      name: UIApplication.willEnterForegroundNotification,
      object: nil
    )
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    guard !started else { return }
    started = true
    idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled

    // Sound even with the ring switch on silent, like the Flutter video player
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    try? AVAudioSession.sharedInstance().setActive(true)

    if motionEnabled {
      startMotion()
    }
    let link = CADisplayLink(target: self, selector: #selector(step(_:)))
    link.add(to: .main, forMode: .common)
    displayLink = link
    // "Buffering 42%" while the video loads or stalls
    bufferingIndicator.start(player)
    player.play()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    stop()
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    // Frees the decoder and the buffered video
    statusObservation?.invalidate()
    timeControlObservation?.invalidate()
    presentationSizeObservation?.invalidate()
    tracksObservation?.invalidate()
    StabilizationInbox.shared.stopListening(owner: self)
    StabilizationInbox.shared.forget(stabilizationKey)
    // A stitched item still being built is dropped
    stitchGeneration += 1
    player.replaceCurrentItem(with: nil)
    sceneView.isPlaying = false
    for link in temporaryLinks {
      try? FileManager.default.removeItem(at: link)
    }
    temporaryLinks = []
    // Lets the music the video interrupted resume
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    reportClosed()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    if let orientation = view.window?.windowScene?.interfaceOrientation, orientation != .unknown {
      screenOrientation = orientation
    }
    // The field of view spans the longer side of the screen, in portrait as in landscape
    let size = view.bounds.size
    let direction: SCNCameraProjectionDirection = size.width > size.height ? .horizontal : .vertical
    cameraNode.camera?.projectionDirection = direction
    // A rotation changes the vertical field of view, and so how far a half sphere lets the view go
    updateCamera()
  }

  // MARK: - Player

  /// Seconds of media buffered ahead for a video read over HTTP
  private static let streamingForwardBufferDuration: TimeInterval = 15

  private func setUpPlayer() {
    // The audio track of the language picked last, where the video has one
    AudioTrackChooser.preferSavedLanguage(player)
    if let stitched {
      if fallbackUrl != nil && stitched.spec.layout == .twoTracks {
        NativeLog.player("RawStitch: the transcoded stream holds one lens of this recording, it is not used")
      }
      if RawStitchRenderer.shared == nil {
        // Once viewDidLoad has made the controls
        Task { @MainActor [weak self] in
          self?.showError("RawStitch: Metal is not available")
        }
      } else {
        // A pair of files only plays through a composition
        startStitch(.original(composition: stitched.spec.layout == .twoFiles))
      }
    } else {
      let asset = loadItem(videoUrl)
      checkDecoder(asset)
    }

    timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
      Task { @MainActor [weak self] in
        self?.playbackStateChanged()
      }
    }
  }

  /// Makes [url] the item of the player, with its observations: the original at first, the fallback stream after a
  /// switch. Returns the asset of the item.
  @discardableResult
  private func loadItem(_ url: URL) -> AVURLAsset {
    let asset = makeAsset(for: url)
    let item = AVPlayerItem(asset: asset)
    if !url.isFileURL {
      // Read over HTTP (the media bridge of a network share, a server): more media buffered ahead, so that a share
      // that answers in bursts does not stall the playback every few seconds. Local files keep the defaults.
      item.preferredForwardBufferDuration = Self.streamingForwardBufferDuration
    }
    install(item)
    return asset
  }

  /// Forgets the observations of the item the player plays, before another one replaces it
  private func detachItem() {
    statusObservation?.invalidate()
    presentationSizeObservation?.invalidate()
    tracksObservation?.invalidate()
    tracksObservation = nil
    if let previous = player.currentItem {
      NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: previous)
      NotificationCenter.default.removeObserver(self, name: .AVPlayerItemFailedToPlayToEndTime, object: previous)
    }
  }

  /// Makes [item] the item of the player, with its observations. A stitched item read directly from its file also
  /// gets its lens tracks enabled, see [enableLensTracks].
  private func install(_ item: AVPlayerItem) {
    // The item replaced, if any, tells nothing more
    detachItem()
    player.replaceCurrentItem(with: item)
    bindPlayerToSphere()
    coverUntilFirstFrame(item)

    statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
      let status = observed.status
      let error = observed.error.map { $0 as NSError }
      let itemId = ObjectIdentifier(observed)
      Task { @MainActor [weak self] in
        // A late change of an item the fallback stream replaced
        guard let self, self.isCurrentItem(itemId) else { return }
        if status == .failed {
          self.itemFailed(error)
        } else if status == .readyToPlay {
          self.itemReady()
        }
      }
    }
    // Zero until the first frame is known
    presentationSizeObservation = item.observe(\.presentationSize, options: [.initial, .new]) {
      [weak self] observed, _ in
      let size = observed.presentationSize
      guard size.width > 0, size.height > 0 else { return }
      let itemId = ObjectIdentifier(observed)
      Task { @MainActor [weak self] in
        guard let self, self.isCurrentItem(itemId) else { return }
        self.frameSizeKnown(size)
      }
    }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(playerItemDidPlayToEnd(_:)),
      name: .AVPlayerItemDidPlayToEndTime,
      object: item
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(playerItemFailedToPlayToEnd(_:)),
      name: .AVPlayerItemFailedToPlayToEndTime,
      object: item
    )
    if let stitchItem, stitchItem.mode == .direct, stitchItem.item === item {
      // The tracks of the item are listed once it loads
      tracksObservation = item.observe(\.tracks, options: [.initial, .new]) { [weak self] observed, _ in
        let itemId = ObjectIdentifier(observed)
        Task { @MainActor [weak self] in
          guard let self, self.isCurrentItem(itemId) else { return }
          self.enableLensTracks()
        }
      }
    }
  }

  /// Gives the sphere the player again once it has a new item. SceneKit takes the frames of the item the player has
  /// when the material gets it, and never those of an item the player gets later: the sphere would stay white (the
  /// look of a material without a picture) and AVFoundation would never ask the stitch compositor for a frame (issue
  /// 28). Giving the same player again is not enough, the material must let go of it first. The stitched item is
  /// built after the scene is set up, and the fallback stream replaces the original there, so every late item comes
  /// through here. Before setUpScene the material has no contents yet: it gets the player there.
  private func bindPlayerToSphere() {
    guard videoMaterial.diffuse.contents != nil else { return }
    videoMaterial.diffuse.contents = nil
    videoMaterial.diffuse.contents = player
  }

  /// Local files play as they are, those with the extension of a raw camera file as MP4 (see [rawFileAsset]). Server
  /// videos take the route of the Flutter video player (native_video_player): through its local proxy when the server
  /// asks for a client certificate or basic auth, else straight to the server with the custom headers and the session
  /// cookies. Those cookies live in the app group storage, which AVFoundation does not read by itself. The fallback
  /// stream and the second file of a raw pair take the same route as the original.
  private func makeAsset(for url: URL) -> AVURLAsset {
    if url.isFileURL {
      if Self.rawFileExtensions.contains(url.pathExtension.lowercased()) {
        return rawFileAsset(url)
      }
      return AVURLAsset(url: url)
    }
    if let proxyUrl = VideoProxyServer.shared.proxyURL(for: url) {
      return AVURLAsset(url: proxyUrl)
    }
    let cookies = URLSessionManager.cookieStorage.cookies(for: url) ?? []
    var httpHeaders = HTTPCookie.requestHeaderFields(with: cookies)
    httpHeaders.merge(headers) { _, custom in custom }
    return AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": httpHeaders])
  }

  /// The extensions of raw camera files, MP4 inside: Insta360 .insv and .lrv, GoPro .360, DJI .osv and .lrf
  private static let rawFileExtensions: Set<String> = ["insv", "360", "osv", "lrv", "lrf"]

  /// AVFoundation picks the type of a local file from its extension, which a raw camera file does not tell: it is
  /// given as MP4, by its MIME type from iOS 17, else through a link named .mp4 in the temporary folder (the file
  /// itself when no link can be made). A hard link comes first: the media server, in another process, may not follow
  /// a symbolic link from the temporary folder to a file elsewhere in the sandbox, while a hard link is the file
  /// itself. It only works on the same volume, hence the symbolic link after it.
  private func rawFileAsset(_ url: URL) -> AVURLAsset {
    if #available(iOS 17.0, *) {
      return AVURLAsset(url: url, options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"])
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("raw360", isDirectory: true)
    let link = folder.appendingPathComponent("\(UUID().uuidString).mp4")
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
      NativeLog.player(
        "RawStitch: no .mp4 link to \(url.lastPathComponent), the file plays as it is: \(error)", warning: true)
      return AVURLAsset(url: url)
    }
    do {
      try FileManager.default.linkItem(at: url, to: link)
      temporaryLinks.append(link)
      NativeLog.player("RawStitch: \(url.lastPathComponent) plays through a hard link named .mp4")
      return AVURLAsset(url: link)
    } catch {
      NativeLog.player("RawStitch: no hard link to \(url.lastPathComponent): \(error)")
    }
    do {
      try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
      temporaryLinks.append(link)
      NativeLog.player("RawStitch: \(url.lastPathComponent) plays through a symbolic link named .mp4")
      return AVURLAsset(url: link)
    } catch {
      NativeLog.player(
        "RawStitch: no .mp4 link to \(url.lastPathComponent), the file plays as it is: \(error)", warning: true)
      return AVURLAsset(url: url)
    }
  }

  /// Whether [itemId] is the item the player plays, and not one the fallback stream replaced
  private func isCurrentItem(_ itemId: ObjectIdentifier) -> Bool {
    guard let item = player.currentItem else { return false }
    return ObjectIdentifier(item) == itemId
  }

  /// Reads the codec and the coded size of the original as soon as its tracks are known, while the item loads, so
  /// that a video above what the device decodes gives way to the fallback stream before it stutters. Without a
  /// fallback, the original plays anyway and the log tells why it may stutter.
  private func checkDecoder(_ asset: AVURLAsset) {
    Task { @MainActor [weak self] in
      guard let format = await VideoDecoderSupport.videoFormat(of: asset) else { return }
      let verdict = VideoDecoderSupport.verdict(for: format)
      guard !verdict.supported else { return }
      guard let self, !self.closing, !self.fallbackPlaying else { return }
      let reason = verdict.reason ?? "above what this device decodes"
      if !self.switchToFallback(because: reason, format: format) {
        NativeLog.player("The 360° video may not play smoothly: \(reason)", warning: true)
      }
    }
  }

  /// The item can play: its audio tracks and, after a switch to the fallback stream, the position and the state
  /// the original was in
  private func itemReady() {
    loadAudioTracks()
    enableLensTracks()
    guard let resume = pendingResume else { return }
    pendingResume = nil
    if let time = resume.time {
      player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    // Not before the player shows, which starts the playback itself, nor in the background, which pauses it
    if resume.play && started && !closing && UIApplication.shared.applicationState != .background {
      player.play()
    }
    playbackStateChanged()
  }

  /// The original gives way to the fallback stream once, the error label shows when there is none or it fails too. A
  /// stitched raw video moves to its next source instead, see [stitchFailed], unless the link failed under the
  /// original of a two track file: its composition would read the same bytes over the same link (see
  /// [linkFailedOnOriginal]).
  private func itemFailed(_ error: NSError?) {
    let reason = error?.localizedDescription
    if stitched != nil {
      if let error, linkFailedOnOriginal(error) {
        sourceFailed("the link failed: \(error.localizedDescription)", error: error, silent: false)
        return
      }
      stitchFailed(reason ?? "unknown error", error: error)
      return
    }
    if switchToFallback(because: "the original failed: \(reason ?? "unknown error")") {
      return
    }
    showError(reason)
  }

  /// Plays the fallback stream in place of the original, from where it stopped and in the state the user left it
  /// (playing or paused). False when there is no fallback, when it already plays, or when the player failed or
  /// closes.
  @discardableResult
  private func switchToFallback(because reason: String, format: CMFormatDescription? = nil) -> Bool {
    guard let fallbackUrl, !fallbackPlaying, !failed, !closing else { return false }
    fallbackPlaying = true
    NativeLog.player("The 360° player switches to the transcoded stream: \(reason)", warning: true)
    let position = player.currentTime()
    let resumeTime: CMTime? = position.isNumeric && position.seconds > 0 ? position : nil
    pendingResume = (time: resumeTime, play: playRequested)
    // Paused until the fallback stream is ready and in place, else it would start from its beginning
    player.pause()
    reachedEnd = false
    // The fallback stream may have other audio tracks: they are read again once it is ready
    audioTracksRequested = false
    audioButton.isHidden = true
    loadItem(fallbackUrl)
    playbackStateChanged()
    showMessage(VideoDecoderSupport.switchedMessage(stereoText("sourceSwitched", fallback: "Playing the transcoded stream"), format: format))
    return true
  }

  private func playbackStateChanged() {
    guard started, !closing else { return }
    let status = player.timeControlStatus
    // Paused by the player itself while the media loads: the user sees it wait, as AVPlayer does
    let paused = status == .paused && !waitingForMedia
    setSymbol(of: playPauseButton, to: paused ? "play.fill" : "pause.fill", pointSize: 28)
    playPauseButton.accessibilityLabel = paused ? "Play" : "Pause"
    // The fallback stream loads paused, see pendingResume; a stitched item is built before it loads
    if (status == .waitingToPlayAtSpecifiedRate || pendingResume != nil || preparingStitch || waitingForMedia)
      && !failed
    {
      spinner.startAnimating()
    } else {
      spinner.stopAnimating()
    }
    // The screen stays awake while the video plays or buffers
    UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled || !paused

    if status == .playing {
      if controlsVisible {
        scheduleControlsHiding()
      }
    } else if paused && !controlsVisible {
      setControlsVisible(true)
    }
  }

  /// Shows the audio track button once the item can play, for a video with a choice of audio tracks
  private func loadAudioTracks() {
    guard !audioTracksRequested, !closing, let item = player.currentItem else { return }
    audioTracksRequested = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      let hasChoice = await self.audioTracks.load(item)
      // Not for an item the fallback stream replaced meanwhile
      guard hasChoice, !self.closing, self.player.currentItem === item else { return }
      self.audioButton.menu = self.audioTracks.menu { [weak self] name in
        self?.audioTrackPicked(name)
      }
      self.audioButton.showsMenuAsPrimaryAction = true
      self.audioButton.accessibilityValue = self.audioTracks.selectedName
      self.audioButton.isHidden = false
    }
  }

  private func audioTrackPicked(_ name: String) {
    audioButton.accessibilityValue = name
    showMessage(name)
    scheduleControlsHiding()
  }

  /// The error box, with [text] when the player knows why in words the user reads (see StitchStopWords), else the
  /// message Flutter gave. The line of the log holds [facts] when the video is stitched (lot IOS-INSV-STALL)
  private func showError(_ reason: String?, text: String? = nil, facts: StitchFailureFacts? = nil) {
    guard !failed, !closing else { return }
    failed = true
    let detail = facts.map { "; \($0.line)" } ?? ""
    NativeLog.player("Cannot play the 360° video: \(reason ?? "unknown error")\(detail)", warning: true)
    if let text {
      errorLabel.text = text
    }
    waitingForMedia = false
    player.pause()
    spinner.stopAnimating()
    bufferingIndicator.stop()
    errorLabel.isHidden = false
    errorView.isHidden = false
    playPauseButton.isHidden = true
    setControlsVisible(true)
  }

  // KVO and these notifications may come from any thread
  @objc private nonisolated func playerItemDidPlayToEnd(_ notification: Notification) {
    Task { @MainActor [weak self] in
      self?.reachedEnd = true
    }
  }

  @objc private nonisolated func playerItemFailedToPlayToEnd(_ notification: Notification) {
    let error = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error).map { $0 as NSError }
    let itemId = (notification.object as? AVPlayerItem).map { ObjectIdentifier($0) }
    Task { @MainActor [weak self] in
      guard let self else { return }
      // A late failure of an item the fallback stream replaced
      if let itemId, !self.isCurrentItem(itemId) {
        return
      }
      self.itemFailed(error)
    }
  }

  @objc private func appDidEnterBackground() {
    // The background pauses every video, as 3.4.10 did: a wait of the player for the media ends with it, so that the
    // video does not start by itself when the app comes back (an inactive moment alone keeps the wait, review 2)
    if waitingForMedia {
      endWaitForMedia(play: false)
    }
    player.pause()
    // No sensor in the background
    motionManager.stopDeviceMotionUpdates()
  }

  // The view stays where it was: the gyroscope only adds the turns made from now on
  @objc private func appWillEnterForeground() {
    guard started, motionEnabled, !closing else { return }
    startMotion()
  }

  /// Stops the playback, the motion and the refresh when the player closes, idempotent
  private func stop() {
    guard !closing else { return }
    closing = true
    NSObject.cancelPreviousPerformRequests(withTarget: self)
    displayLink?.invalidate()
    displayLink = nil
    bufferingIndicator.stop()
    player.pause()
    motionManager.stopDeviceMotionUpdates()
    if started {
      UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled
    }
  }

  /// Tells Flutter, once, the stereo layout and the coverage the player showed last, after the corrections of the user
  private func reportClosed() {
    guard !closedReported else { return }
    closedReported = true
    events.closed(stereoLayout: stereoLayout, coverage: coverage) { result in
      if case .failure(let error) = result {
        NativeLog.player("Cannot tell Flutter that the 360° player closed: \(error.code)", warning: true)
      }
    }
  }

  // MARK: - Scene

  private func setUpScene() {
    let camera = SCNCamera()
    camera.fieldOfView = fieldOfView
    camera.zNear = 0.1
    camera.zFar = 100
    cameraNode.camera = camera
    cameraNode.position = SCNVector3Zero

    // SceneKit draws the current frame of the player straight onto the sphere: no SpriteKit scene in between, so no
    // vertical flip to undo
    let material = videoMaterial
    // Black until the player has an item (the stitched item of a raw video is built after this): a player without an
    // item is drawn white. install gives the material the player once the item is in, see bindPlayerToSphere
    material.diffuse.contents = player.currentItem == nil ? UIColor.black : player
    material.lightingModel = .constant
    material.isDoubleSided = true
    // Clamped, an edge of the frame does not blend with the opposite one, the other eye of a stereoscopic video
    material.diffuse.wrapS = .clamp
    material.diffuse.wrapT = .clamp

    if let dualFisheye {
      applyDualFisheye(dualFisheye)
    }

    // Behind a half sphere there is no picture: black, never the clamped edge of the frame
    backMaterial.diffuse.contents = UIColor.black
    backMaterial.lightingModel = .constant
    backMaterial.isDoubleSided = true

    rebuildSphere()

    let scene = SCNScene()
    scene.rootNode.addChildNode(sphereNode)
    scene.rootNode.addChildNode(cameraNode)

    sceneView.scene = scene
    sceneView.pointOfView = cameraNode
    sceneView.backgroundColor = .black
    // Redraws every frame, the video changes without the scene knowing
    sceneView.rendersContinuously = true
    sceneView.isPlaying = true
    sceneView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(sceneView)
    // Above the sphere, below the spinner, the message and the controls, which setUpControls adds after
    firstFrameCover.backgroundColor = .black
    firstFrameCover.isUserInteractionEnabled = false
    firstFrameCover.isHidden = true
    firstFrameCover.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(firstFrameCover)
    NSLayoutConstraint.activate([
      sceneView.topAnchor.constraint(equalTo: view.topAnchor),
      sceneView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      sceneView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      sceneView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      firstFrameCover.topAnchor.constraint(equalTo: view.topAnchor),
      firstFrameCover.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      firstFrameCover.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      firstFrameCover.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
  }

  /// A stitched item given to the player after the scene draws nothing until its compositor gives a frame: the sphere
  /// stays covered in black until then, never white (see firstFrameCover). SceneKit still draws the scene under the
  /// cover, so AVFoundation keeps asking the compositor for frames. Other items keep the sphere as before.
  private func coverUntilFirstFrame(_ item: AVPlayerItem) {
    guard let stitchItem, stitchItem.item === item, sceneView.superview != nil else { return }
    refreshesWithFrame = 0
    firstFrameCover.isHidden = false
  }

  /// Every screen refresh while the cover shows: it goes once the compositor of the item in the player has given a
  /// frame and SceneKit has had one refresh to draw it. A new item covers the sphere again (install)
  private func updateFirstFrameCover() {
    guard !firstFrameCover.isHidden, let stitchItem, let item = player.currentItem, item === stitchItem.item,
      let compositor = item.customVideoCompositor as? RawStitchCompositor,
      compositor.statistics.snapshot().frames > 0
    else {
      return
    }
    refreshesWithFrame += 1
    if refreshesWithFrame >= 2 {
      firstFrameCover.isHidden = true
    }
  }

  /// Gives the sphere the geometry of the coverage in use. The elements of a geometry take its materials in turn: the
  /// back of a half sphere, its second element, is drawn with the black material. A raw recording covers the whole
  /// sphere, whatever coverage Flutter gave.
  private func rebuildSphere() {
    let shape: SphereCoverage = isRaw ? .full : coverage
    let sphere = Self.makeSphere(radius: 50, rings: 64, segments: 128, coverage: shape)
    switch shape {
    case .full:
      sphere.materials = [videoMaterial]
    case .half:
      sphere.materials = [videoMaterial, backMaterial]
    }
    sphereNode.geometry = sphere
  }

  /// A sphere made to be seen from its centre, with the whole frame on it and not mirrored: the middle of the frame
  /// straight ahead of a camera at rest (towards -z), the right of the frame to its right (+x), the top row at the
  /// zenith. SCNSphere is not used because where its texture seam falls is not documented. SceneKit texture
  /// coordinates start at the top left corner of the image.
  ///
  /// A full sphere is one element, with the frame all around. A half sphere (VR180) is two: the frame over the front
  /// half only, from 90 degrees on the left to 90 degrees on the right, then the back half, for a plain material.
  private static func makeSphere(radius: Float, rings: Int, segments: Int, coverage: SphereCoverage) -> SCNGeometry {
    // Each band of the sphere: the azimuth where it starts, the azimuth it spans and its number of segments. The
    // azimuth is 0 straight ahead and grows to the right.
    let bands: [(start: Float, span: Float, segments: Int)]
    switch coverage {
    case .full:
      bands = [(start: -Float.pi, span: 2 * Float.pi, segments: segments)]
    case .half:
      let halfSegments = max(segments / 2, 1)
      bands = [
        (start: -Float.pi / 2, span: Float.pi, segments: halfSegments),
        (start: Float.pi / 2, span: Float.pi, segments: halfSegments),
      ]
    }

    var vertices: [SCNVector3] = []
    var textureCoordinates: [CGPoint] = []
    var elements: [SCNGeometryElement] = []
    for band in bands {
      // The indices of the band count from its first vertex
      let firstVertex = UInt32(vertices.count)
      for ring in 0...rings {
        let v = Float(ring) / Float(rings)
        // 0 at the zenith, pi at the nadir
        let polar = v * Float.pi
        let y = radius * cos(polar)
        let ringRadius = radius * sin(polar)
        for segment in 0...band.segments {
          let u = Float(segment) / Float(band.segments)
          let azimuth = band.start + u * band.span
          let x = ringRadius * sin(azimuth)
          let z = -ringRadius * cos(azimuth)
          vertices.append(SCNVector3(x: x, y: y, z: z))
          textureCoordinates.append(CGPoint(x: CGFloat(u), y: CGFloat(v)))
        }
      }

      var indices: [UInt32] = []
      indices.reserveCapacity(rings * band.segments * 6)
      let columns = UInt32(band.segments + 1)
      for ring in 0..<UInt32(rings) {
        for segment in 0..<UInt32(band.segments) {
          let topLeft = firstVertex + ring * columns + segment
          let topRight = topLeft + 1
          let bottomLeft = topLeft + columns
          let bottomRight = bottomLeft + 1
          indices.append(contentsOf: [topLeft, bottomLeft, topRight, topRight, bottomLeft, bottomRight])
        }
      }
      elements.append(SCNGeometryElement(indices: indices, primitiveType: .triangles))
    }

    return SCNGeometry(
      sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(textureCoordinates: textureCoordinates)],
      elements: elements
    )
  }

  // MARK: - Stitched raw video

  /// Builds the stitched item of [attempt] and plays it, or moves to the next source when it cannot be built. While it
  /// is built the spinner turns and the player keeps no item.
  private func startStitch(_ attempt: StitchAttempt) {
    guard let stitched, !closing, !failed else { return }
    stitchAttempt = attempt
    stitchAttemptsTried.append(attempt)
    valveUsed = false
    stallTicks = []
    waitingForMedia = false
    waitLogged = false
    slowLogged = false
    bufferingIndicator.hold(nil)
    preparingStitch = true
    stitchGeneration += 1
    let generation = stitchGeneration
    playbackStateChanged()
    limitStitchBuild(generation)
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let built = try await self.buildStitchItem(attempt, spec: stitched.spec, geometry: stitched.geometry)
        guard generation == self.stitchGeneration, !self.closing, !self.failed else { return }
        self.preparingStitch = false
        if case .original = attempt, let next = self.heavyStitchFallback(built) {
          self.switchStitch(to: next, because: "above what the decoder keeps up with", format: built.formats.first)
          return
        }
        self.stitchItem = built
        self.applyStabilizationTable()
        if built.mode == .composition && attempt == .original(composition: false) {
          // The builder fell back to the composition by itself (a disabled lens track, or lens tracks in one
          // alternate group): a failure of this item must not try the composition again
          self.stitchAttempt = .original(composition: true)
        }
        let size = built.renderSizes[0]
        NativeLog.player(
          "RawStitch: \(built.mode.rawValue), \(built.sourceTrackIDs.count) source(s), "
            + "output \(Int(size.width))x\(Int(size.height))")
        self.install(built.item)
        // A switch resumes once the item is ready (see itemReady); not in the background, which pauses the playback
        if self.pendingResume == nil && self.playRequested && self.started
          && UIApplication.shared.applicationState != .background
        {
          self.player.play()
        }
        self.playbackStateChanged()
      } catch {
        guard generation == self.stitchGeneration, !self.closing else { return }
        self.preparingStitch = false
        self.stitchFailed("\(error)")
      }
    }
  }

  /// Seconds the item of a stitched video may take to build. The build only reads the index of the file (a few
  /// requests over HTTP, whatever the size of the recording): under 3 s in the simulator for a 608 MB X5 file served
  /// over HTTP. A server whose disk wakes up, or a home server reached from outside, stays well within a minute
  private static let stitchBuildTimeout: TimeInterval = 60

  /// A build of [generation] still running after stitchBuildTimeout seconds (an asset load that never ends) is
  /// dropped, and the failure path of a build runs: the next source, or the error message. Only while the app is in
  /// the foreground: a build that waited in the background gets its time again.
  private func limitStitchBuild(_ generation: Int) {
    let limit = Self.stitchBuildTimeout
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
      guard let self, generation == self.stitchGeneration, self.preparingStitch, !self.closing, !self.failed else {
        return
      }
      guard UIApplication.shared.applicationState == .active else {
        self.limitStitchBuild(generation)
        return
      }
      // The build still running is dropped whenever it ends: its generation is no longer the current one
      self.stitchGeneration += 1
      self.preparingStitch = false
      self.stitchFailed("the stitched video did not load within \(Int(limit)) s")
    }
  }

  /// The item of [attempt]: the original file (and the second one of a pair), or the server's transcoded streams
  private func buildStitchItem(_ attempt: StitchAttempt, spec: RawStitchSpec, geometry: RawStitchGeometry) async throws
    -> RawStitchItem
  {
    let mainUrl: URL
    let secondUrl: URL?
    let allowDirect: Bool
    switch attempt {
    case .original(let composition):
      mainUrl = videoUrl
      secondUrl = spec.secondUrl.flatMap { URL(string: $0) }
      allowDirect = !composition
    case .transcoded:
      guard let fallbackUrl else {
        throw RawStitchError(reason: "no transcoded stream")
      }
      mainUrl = fallbackUrl
      secondUrl = secondFallbackUrl(spec)
      allowDirect = true
    }
    if spec.layout == .twoFiles && secondUrl == nil {
      throw RawStitchError(reason: "the second file of the pair has no URL")
    }
    let built = try await RawStitchItemBuilder.build(
      geometry: geometry,
      mainAsset: makeAsset(for: mainUrl),
      secondAsset: spec.layout == .twoFiles ? secondUrl.map { makeAsset(for: $0) } : nil,
      allowDirect: allowDirect
    )
    if !mainUrl.isFileURL {
      // Read over HTTP, as in loadItem
      built.item.preferredForwardBufferDuration = Self.streamingForwardBufferDuration
    }
    return built
  }

  /// The transcoded stream of the second file of a pair, nil when there is none or it is the original itself
  private func secondFallbackUrl(_ spec: RawStitchSpec) -> URL? {
    guard let url = spec.secondFallbackUrl.flatMap({ URL(string: $0) }) else { return nil }
    if let second = spec.secondUrl.flatMap({ URL(string: $0) }), second == url {
      return nil
    }
    return url
  }

  /// Whether the server's transcoded streams keep the lenses: a side by side frame keeps both, each file of a pair
  /// keeps its own; the server transcodes one video track of a file, so one lens of the other layouts
  private func canPlayTranscoded(_ spec: RawStitchSpec) -> Bool {
    guard fallbackUrl != nil, !stitchAttemptsTried.contains(.transcoded) else { return false }
    switch spec.layout {
    case .sideBySide:
      return true
    case .twoFiles:
      return secondFallbackUrl(spec) != nil
    case .twoTracks:
      return false
    }
  }

  /// The source to play instead of the original when its lens tracks are above what the decoder keeps up with, nil to
  /// play it anyway (with a message for two streams, once per opening)
  private func heavyStitchFallback(_ built: RawStitchItem) -> StitchAttempt? {
    guard let stitched else { return nil }
    let verdict = VideoDecoderSupport.verdict(forLensFormats: built.formats, frameRate: built.frameRate)
    guard !verdict.supported else { return nil }
    let reason = verdict.reason ?? "above what this device decodes"
    if canPlayTranscoded(stitched.spec) {
      NativeLog.player("RawStitch: the original is too heavy, the transcoded streams play: \(reason)", warning: true)
      return .transcoded
    }
    NativeLog.player("RawStitch: the raw video may not play smoothly: \(reason)", warning: true)
    if built.formats.count == 2 && !heavyNoticeShown {
      heavyNoticeShown = true
      let template = stereoText(
        "rawHeavy",
        fallback: "This raw video may not play smoothly on this device ({codec}, two {width}x{height} streams)")
      showMessage(
        VideoDecoderSupport.switchedMessage(template, format: built.formats.first), duration: rawNoticeDuration)
    }
    return nil
  }

  /// A source of the stitched video failed (its item could not be built, AVFoundation failed it, or a lens track
  /// stays without frames): the next source plays from where it stopped, the error label shows after the last one
  private func stitchFailed(_ reason: String, error: NSError? = nil, verdict: StitchVerdict? = nil) {
    guard let stitched, let attempt = stitchAttempt, !preparingStitch, !failed, !closing else { return }
    let facts = failureFacts(error: error, verdict: verdict)
    NativeLog.player("RawStitch: \(attempt) failed: \(reason); \(facts.line)", warning: true)
    if attempt == .original(composition: false) && stitched.spec.layout == .twoTracks {
      switchStitch(to: .original(composition: true), because: reason, format: nil)
    } else if canPlayTranscoded(stitched.spec) {
      switchStitch(to: .transcoded, because: reason, format: nil)
    } else {
      let text =
        verdict == .decoderBehind
        ? StitchStopWords.text(
          verdict: .decoderBehind, linkBitrate: nil, mediaBitrate: nil, silent: false,
          twoStreams: stitched.spec.layout != .sideBySide, labels: stereoLabels)
        : nil
      showError(reason, text: text, facts: facts)
    }
  }

  /// The source of the stitched video stopped sending (lot IOS-INSV-STALL): the error box says why, with both rates
  /// when the link was measured slower than the video, and no other source is tried, since it would come over the
  /// same link. [silent]: nothing came for a long time, the words of a server that stopped sending
  private func sourceFailed(_ reason: String, error: NSError?, silent: Bool) {
    guard stitched != nil, !failed, !closing else { return }
    let facts = failureFacts(error: error, verdict: .sourceFailed)
    if let attempt = stitchAttempt {
      NativeLog.player("RawStitch: \(attempt) failed: \(reason); \(facts.line)", warning: true)
    }
    let text = StitchStopWords.text(
      verdict: .sourceFailed, linkBitrate: facts.observedBitrate, mediaBitrate: facts.mediaBitrate, silent: silent,
      labels: stereoLabels)
    showError(reason, text: text, facts: facts)
  }

  /// A failure of the link (NSURLErrorDomain) on the original of a two track file read over HTTP: the composition, the
  /// next source, reads the same bytes over the same link
  private func linkFailedOnOriginal(_ error: NSError) -> Bool {
    guard let stitched, stitched.spec.layout == .twoTracks, !videoUrl.isFileURL else { return false }
    guard case .original? = stitchAttempt else { return false }
    let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
    return error.domain == NSURLErrorDomain || underlying?.domain == NSURLErrorDomain
  }

  /// What the log keeps of a failure of the stitched item in the player: its clock, the end of its loaded range, what
  /// AVFoundation observed on the link (the last measure of this opening when the item has no access log), the bit
  /// rate of the lens tracks, the verdict, and AVFoundation's error domain and code
  private func failureFacts(error: NSError?, verdict: StitchVerdict?) -> StitchFailureFacts {
    let item = player.currentItem
    let clock = item.map { $0.currentTime() }.flatMap { $0.isNumeric ? $0.seconds : nil }
    let underlying = error?.userInfo[NSUnderlyingErrorKey] as? NSError
    let link = item.flatMap { Self.linkMeasure($0) }
    return StitchFailureFacts(
      clock: clock,
      loadedEnd: item.flatMap { Self.loadedEnd(of: $0) },
      observedBitrate: link?.bitrate ?? lastLinkBitrate,
      stalls: link?.stalls ?? lastStalls,
      mediaBitrate: stitchItem?.mediaBitrate,
      verdict: verdict,
      errorDomain: error?.domain,
      errorCode: error?.code,
      underlyingDomain: underlying?.domain,
      underlyingCode: underlying?.code,
      frameShare: stitchItem.flatMap {
        StitchStallRule.frameShare(stallTicks, frameRate: stallContext($0).frameRate)
      })
  }

  /// The end of the loaded range of [item] that holds its clock, or of the first one after it
  private static func loadedEnd(of item: AVPlayerItem) -> Double? {
    let clock = item.currentTime()
    guard clock.isNumeric else { return nil }
    let ranges = item.loadedTimeRanges.map { $0.timeRangeValue }.sorted { $0.start < $1.start }
    let range = ranges.first { $0.containsTime(clock) } ?? ranges.first { $0.start > clock }
    return range.map { $0.end.seconds }.flatMap { $0.isFinite ? $0 : nil }
  }

  /// The bytes AVFoundation read for [item] so far, the bit rate it last observed and its stalls, from its access log;
  /// nil without one (an AVMutableComposition has none)
  private static func linkMeasure(_ item: AVPlayerItem) -> (bytes: Int64, bitrate: Double?, stalls: Int?)? {
    guard let events = item.accessLog()?.events, let last = events.last else { return nil }
    let bytes = events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) }
    let bitrate = last.observedBitrate.isFinite && last.observedBitrate > 0 ? last.observedBitrate : nil
    return (bytes: bytes, bitrate: bitrate, stalls: last.numberOfStalls >= 0 ? last.numberOfStalls : nil)
  }

  /// Leaves the item in use for [next], keeping the position and the state the user left it in (playing or paused)
  private func switchStitch(to next: StitchAttempt, because reason: String, format: CMFormatDescription?) {
    NativeLog.player("RawStitch: switching to \(next): \(reason)", warning: true)
    let position = player.currentTime()
    let resumeTime: CMTime? = position.isNumeric && position.seconds > 0 ? position : nil
    pendingResume = (time: resumeTime, play: playRequested)
    player.pause()
    reachedEnd = false
    // The next source may have other audio tracks: they are read again once it is ready
    audioTracksRequested = false
    audioButton.isHidden = true
    // A late failure of the item left behind must not move to yet another source
    detachItem()
    player.replaceCurrentItem(with: nil)
    stitchItem = nil
    if next == .transcoded {
      showMessage(
        VideoDecoderSupport.switchedMessage(
          stereoText("sourceSwitched", fallback: "Playing the transcoded stream"), format: format))
    }
    startStitch(next)
  }

  /// Direct mode: a lens track the item leaves disabled once it is ready is enabled, so that the player decodes it for
  /// the compositor. A track the file marks disabled (the second lens of an Osmo 360 .OSV) already goes through the
  /// composition, see RawStitchItemBuilder. Not before the item is ready: its tracks are listed disabled while it
  /// loads and AVFoundation enables them by itself, and a lens track enabled then never reached the compositor in the
  /// simulator, every frame with a lens missing, while the same item left alone gave both (lot IOS-INSV-STALL,
  /// candidate C: cases n0 and n5 of run 51137240607)
  private func enableLensTracks() {
    guard let stitchItem, stitchItem.mode == .direct, let item = player.currentItem, item === stitchItem.item,
      item.status == .readyToPlay
    else {
      return
    }
    for track in item.tracks {
      guard let trackId = track.assetTrack?.trackID, stitchItem.sourceTrackIDs.contains(trackId), !track.isEnabled
      else {
        continue
      }
      track.isEnabled = true
      NativeLog.player("RawStitch: enabled lens track \(trackId)")
    }
  }

  /// Twice a second while a stitched video is shown, the verdict of StitchStallRule on the ticks of its item (lot
  /// IOS-INSV-STALL): a remote source still loading pauses, shows that it loads and plays on by itself, and never moves
  /// to another source; decoders that give no frame move to the next source, as before, and decoders that give fewer
  /// frames than the clock asks for play on with a notice; a source gone shows the error with its reason. A lens track
  /// without frames in direct mode moves to the next source; while it plays, a GPU slower than the frame rate lowers
  /// the render size once
  private func pollStitchStatistics(_ now: CFTimeInterval) {
    guard stitched != nil, !preparingStitch, !failed, !closing, now - lastStatisticsPoll >= Self.stallTickInterval
    else { return }
    lastStatisticsPoll = now
    guard let stitchItem, let item = player.currentItem, item === stitchItem.item else {
      stallTicks = []
      return
    }
    let compositor = item.customVideoCompositor as? RawStitchCompositor
    // Before AVFoundation makes the compositor, no frame was rendered either
    let snapshot =
      compositor?.statistics.snapshot()
      ?? RawStitchStatistics.Snapshot(frames: 0, meanGpuMs: 0, missingSourceStreak: 0)
    let tick = stallTick(item, stitchItem: stitchItem, frames: snapshot.frames, streak: snapshot.missingSourceStreak, now: now)
    stallTicks.append(tick)
    stallTicks.removeFirst(max(0, stallTicks.count - Self.stallTicksKept))
    let context = stallContext(stitchItem)
    let verdict = StitchStallRule.verdict(stallTicks, context: context)
    switch verdict {
    case .sourceFailed:
      sourceFailed(
        "nothing came for \(Int(StitchStallRule.deadAfter)) s", error: nil, silent: true)
      return
    case .decoderBehind:
      stitchFailed("no stitched frame: the decoders do not keep up", verdict: .decoderBehind)
      return
    case .loading:
      waitForMedia(item, tick: tick, context: context)
      return
    case .playing, .decoderSlow:
      break
    }
    // Playing again, paused by the user, or at the end: the label follows the player again
    bufferingIndicator.hold(nil)
    waitLogged = false
    if waitingForMedia {
      waitingForMedia = false
      playbackStateChanged()
    }
    if verdict == .decoderSlow {
      decodersBehindPlayingOn()
    }
    if stitchItem.mode == .direct && stitchItem.sourceTrackIDs.count == 2 && snapshot.missingSourceStreak >= 45 {
      stitchFailed("a lens track is not decoded")
      return
    }
    guard player.timeControlStatus == .playing, !valveUsed, snapshot.frames >= 90, stitchItem.renderSizes.count > 1
    else {
      return
    }
    // The nominal frame rate, as for the render sizes: the composition's frame duration may be shorter
    let frameMs = 1000 / Double(stitchItem.frameRate)
    guard frameMs.isFinite, frameMs > 0, snapshot.meanGpuMs > 0.85 * frameMs else { return }
    valveUsed = true
    let smaller = stitchItem.renderSizes[1]
    item.videoComposition = RawStitchItemBuilder.videoComposition(
      instruction: stitchItem.instruction, renderSize: smaller, frameDuration: stitchItem.frameDuration)
    compositor?.statistics.reset()
    NativeLog.player(
      "RawStitch: GPU \(String(format: "%.1f", snapshot.meanGpuMs)) ms per frame, render size lowered to "
        + "\(Int(smaller.width))x\(Int(smaller.height))")
  }

  /// The decoders give fewer frames than the clock asks for, on a link that is not the cause, and frames still come:
  /// the video plays on, choppy, as 3.4.10 let it (the user chooses to watch it or not). The user reads why and what
  /// to do once per opening, without anything stopping; the log keeps the verdict with the share of the frames once
  /// per source
  private func decodersBehindPlayingOn() {
    guard let stitched else { return }
    if !slowLogged {
      slowLogged = true
      let facts = failureFacts(error: nil, verdict: .decoderSlow)
      NativeLog.player("RawStitch: the decoders do not keep up, playing on: \(facts.line)", warning: true)
    }
    guard !slowNoticeShown else { return }
    slowNoticeShown = true
    if let text = StitchStopWords.text(
      verdict: .decoderSlow, linkBitrate: nil, mediaBitrate: nil, silent: false,
      twoStreams: stitched.spec.layout != .sideBySide, labels: stereoLabels)
    {
      showMessage(text, duration: rawNoticeDuration)
    }
  }

  /// Seconds between two ticks of the stitched item, and how many the rule keeps (a minute and a half)
  private static let stallTickInterval: CFTimeInterval = 0.5
  private static let stallTicksKept = 180

  /// The tick of [item] now, for StitchStallRule
  private func stallTick(
    _ item: AVPlayerItem, stitchItem: RawStitchItem, frames: Int, streak: Int, now: CFTimeInterval
  ) -> StitchTick {
    let clock = item.currentTime()
    let duration = item.duration
    let link = Self.linkMeasure(item)
    if let bitrate = link?.bitrate {
      lastLinkBitrate = bitrate
    }
    if let stalls = link?.stalls {
      lastStalls = stalls
    }
    let trying =
      item.status == .readyToPlay && pendingResume == nil && playRequested && !reachedEnd
      && UIApplication.shared.applicationState == .active
    let state: StitchTick.State
    switch player.timeControlStatus {
    case .playing:
      state = .playing
    case .waitingToPlayAtSpecifiedRate:
      state = .waiting
    default:
      state = .paused
    }
    return StitchTick(
      at: now,
      state: state,
      composition: stitchItem.mode == .composition,
      remote: !videoUrl.isFileURL,
      // Paused by the user, or by the player for any other reason than the media: nothing to judge
      trying: trying && (state != .paused || waitingForMedia),
      clock: clock.isNumeric ? clock.seconds : 0,
      loadedEnd: Self.loadedEnd(of: item),
      duration: duration.isNumeric ? duration.seconds : 0,
      bytes: link?.bytes,
      linkBitrate: link?.bitrate,
      frames: frames,
      missingStreak: streak,
      keepUp: item.isPlaybackLikelyToKeepUp || item.isPlaybackBufferFull,
      ownPause: waitingForMedia && playRequested)
  }

  /// The bit rate of the recording, the load of the decoders, and the link an earlier item of this opening measured
  private func stallContext(_ stitchItem: RawStitchItem) -> StitchStallContext {
    StitchStallContext(
      mediaBitrate: stitchItem.mediaBitrate,
      decoderLoad: Self.decoderLoad(formats: stitchItem.formats, frameRate: stitchItem.frameRate),
      earlierLinkBitrate: lastLinkBitrate,
      frameRate: stitchItem.frameRate.isFinite && stitchItem.frameRate >= 1 ? Double(stitchItem.frameRate) : 30)
  }

  /// The pixel rate of the lens tracks over what the decoders of this device decode (VideoDecoderSupport's table),
  /// nil for a codec outside the table
  private static func decoderLoad(formats: [CMFormatDescription], frameRate: Float) -> Double? {
    guard let first = formats.first,
      let codec = VideoDecoderCodec(codecType: CMFormatDescriptionGetMediaSubType(first))
    else { return nil }
    let hardware = VideoDecoderSupport.verdict(for: first).hardware
    let budget = VideoDecoderSupport.pixelRate(codec, hardware: hardware)
    let fps = frameRate.isFinite && frameRate >= 1 ? Double(frameRate) : 30
    let pixels = formats.reduce(0.0) {
      let dimensions = CMVideoFormatDescriptionGetDimensions($1)
      return $0 + Double(dimensions.width) * Double(dimensions.height)
    }
    return budget > 0 ? pixels * fps / budget : nil
  }

  /// The media of a remote source comes more slowly than it plays: a direct item pauses at the end of what is loaded
  /// and plays again once StitchStallRule.resumeAhead seconds are loaded ahead (its loaded ranges are true); a
  /// composition whose frames stopped pauses and plays again after StitchStallRule.compositionWait seconds (its
  /// loaded ranges are not true), and pauses again if its frames do not follow. While AVFoundation waits by itself,
  /// it is left to it. The label tells what the link brings against what the video needs once both are known. No
  /// other source is tried: it would come over the same link
  private func waitForMedia(_ item: AVPlayerItem, tick: StitchTick, context: StitchStallContext) {
    if !waitLogged {
      waitLogged = true
      let facts = failureFacts(error: nil, verdict: .loading)
      NativeLog.player("RawStitch: waiting for the media: \(facts.line)")
    }
    switch tick.state {
    case .playing:
      waitingForMedia = true
      waitStartedAt = tick.at
      player.pause()
    case .paused where waitingForMedia:
      let resume =
        tick.composition
        ? tick.at - waitStartedAt
          >= StitchStallRule.compositionWait(
            link: tick.linkBitrate ?? lastLinkBitrate, mediaBitrate: context.mediaBitrate)
        : StitchStallRule.mayResume(tick)
      // Not while the app is inactive (Control Center, a call): the next tick once it is active plays it
      if resume && tick.trying {
        endWaitForMedia(play: true)
        return
      }
    default:
      break
    }
    bufferingIndicator.hold(loadingText(tick: tick, context: context))
    playbackStateChanged()
  }

  /// The wait for the media is over: the label follows the player again, which plays on when [play]
  private func endWaitForMedia(play: Bool) {
    let paused = waitingForMedia
    waitingForMedia = false
    bufferingIndicator.hold(nil)
    if play && paused && playRequested && !reachedEnd && !closing && !failed
      && UIApplication.shared.applicationState != .background
    {
      player.play()
    }
    playbackStateChanged()
  }

  /// What the label says while the media loads: "Loading: 1.2 Mbit/s of the 6.4 Mbit/s this video needs" once both
  /// are known, else "Buffering n%" for the seconds truly loaded ahead (a direct item), else nil (the label follows
  /// the player)
  private func loadingText(tick: StitchTick, context: StitchStallContext) -> String? {
    if let link = tick.linkBitrate ?? lastLinkBitrate, let need = context.mediaBitrate, link > 0, need > 0 {
      return stereoText("loadingRate", fallback: "Loading: {got} of the {need} this video needs")
        .replacingOccurrences(of: "{got}", with: StitchStopWords.rate(link, labels: stereoLabels))
        .replacingOccurrences(of: "{need}", with: StitchStopWords.rate(need, labels: stereoLabels))
    }
    guard !tick.composition, let loadedEnd = tick.loadedEnd else { return nil }
    let ahead = max(0, loadedEnd - tick.clock)
    return bufferingIndicator.bufferingText(
      percent: BufferingIndicator.percent(bufferedAhead: ahead, target: StitchStallRule.resumeAhead))
  }

  // MARK: - Stabilisation

  /// The switch starts at what Flutter said before the player opened, and follows what it says next about this video
  private func setUpStabilization() {
    // Only the Metal stitch turns the frames: an equirectangular video or a frame of version 1 never shows the button
    stabilization.stitched = stitched != nil
    if let message = StabilizationInbox.shared.latest(for: stabilizationKey) {
      applyStabilizationMessage(message)
    }
    StabilizationInbox.shared.listen(owner: self) { [weak self] message in
      guard let self, message.url == self.stabilizationKey else { return }
      self.applyStabilizationMessage(message)
    }
    updateStabilization()
  }

  /// What Flutter says about the stabilisation of this video: the setting, while the user has not pressed the switch
  /// here, and the track of the file (read, being read, none). A table the player refused came as none.
  private func applyStabilizationMessage(_ message: StabilizationInbox.Message) {
    stabilization.onSetting(message.enabled)
    if let table = message.table {
      NativeLog.player("Stabilisation table of \(table.count) frames: \(message.summary ?? "")")
    } else if message.hasTrack {
      NativeLog.player("Stabilisation: Flutter reads the motion track")
    } else {
      NativeLog.player("Stabilisation: no motion track in this file")
    }
    let notice = stabilization.onTrack(hasTrack: message.hasTrack, table: message.table)
    updateStabilization()
    redrawPausedFrame()
    if let notice {
      showStabilizationNotice(notice)
    }
  }

  /// Applies the switch: its button (shown for a file with a track, dimmed when off) and the table the stitch turns the
  /// frames with
  private func updateStabilization() {
    stabilizationButton.tintColor = stabilization.enabled ? UIColor.white : UIColor(white: 1, alpha: 0.4)
    stabilizationButton.accessibilityValue =
      stabilization.enabled
      ? stereoText("stabilizationEnabled", fallback: "Enabled")
      : stereoText("stabilizationDisabled", fallback: "Disabled")
    stabilizationButton.isHidden = !stabilization.buttonVisible
    applyStabilizationTable()
  }

  /// Gives the stitch of the item in use the table of the switch, none when off; set again for each new item (another
  /// source after a failure), whose instruction starts without one
  private func applyStabilizationTable() {
    guard let stitchItem else { return }
    let table = stabilization.activeTable
    if table != nil && stitchAttempt == .transcoded {
      NativeLog.player("Stabilisation: the table of the original turns the frames of the transcoded stream")
    }
    stitchItem.instruction.stabilization.setTable(table) { [weak self] in
      Task { @MainActor [weak self] in
        self?.onFirstStabilizedFrame()
      }
    }
  }

  /// The first frame drawn with the table: the user reads that the video is stabilised, once
  private func onFirstStabilizedFrame() {
    guard !closing, let notice = stabilization.onStabilizedFrame() else { return }
    showStabilizationNotice(notice)
  }

  /// The user pressed the switch: it flips, the setting of the app follows, a paused frame shows the change
  @objc private func stabilizationTapped() {
    let notice = stabilization.toggle()
    NativeLog.player("Stabilisation turned \(stabilization.enabled ? "on" : "off") by the user")
    updateStabilization()
    events.stabilizationChanged(enabled: stabilization.enabled) { result in
      if case .failure(let error) = result {
        NativeLog.player("Flutter did not get the stabilisation switch: \(error.code)", warning: true)
      }
    }
    redrawPausedFrame()
    if let notice {
      showStabilizationNotice(notice)
    }
    scheduleControlsHiding()
  }

  /// [notice] under the top bar for a few seconds, then it fades
  private func showStabilizationNotice(_ notice: StabilizationSwitch.Notice) {
    let text: String
    switch notice {
    case .stabilized:
      text = stereoText("stabilizationOn", fallback: "Stabilized with the camera's gyroscope")
    case .noTrack:
      text = stereoText("stabilizationNoTrack", fallback: "This video has no gyroscope track")
    }
    NativeLog.player("Shown to the user: \(text)")
    showMessage(text, duration: stabilizationNoticeDuration)
  }

  /// A paused stitched video draws its frame again, so that a table that arrives or a switch that flips shows at once:
  /// AVFoundation asks the compositor for a frame only while it plays or seeks
  private func redrawPausedFrame() {
    guard let stitchItem, let item = player.currentItem, item === stitchItem.item, item.status == .readyToPlay,
      player.timeControlStatus == .paused, pendingResume == nil, !closing
    else {
      return
    }
    player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
  }

  // MARK: - Raw dual fisheye

  /// Stitches the two fisheye circles of a raw frame on the sphere: the player stays as it is (the geometry, the
  /// player as the diffuse contents), and a surface shader modifier picks, for every pixel, the point of the frame each
  /// lens sees in its direction (see [dualFisheyeShader]). The calibration becomes the arguments of the modifier.
  private func applyDualFisheye(_ calibration: DualFisheyeCalibration) {
    // The modifier first, so that the material observes the keys of its arguments
    videoMaterial.shaderModifiers = [.surface: Self.dualFisheyeShader]
    let leveling = calibration.levelingMatrix
    for index in 0..<2 {
      // From the view to the lens: G levels the view in the body frame, R_i turns the body into the lens. The
      // columns of the transpose are the rows of the product.
      let rows = (calibration.lensRotation(index) * leveling).transpose
      setShaderArgument("rawLens\(index)Row0", Self.vector4(rows.columns.0))
      setShaderArgument("rawLens\(index)Row1", Self.vector4(rows.columns.1))
      setShaderArgument("rawLens\(index)Row2", Self.vector4(rows.columns.2))
      setShaderArgument("rawLens\(index)Projection", calibration.textureProjection(index))
      let lens = calibration.lenses[index]
      setShaderArgument("rawLens\(index)Distortion", SIMD4<Float>(lens.k1, lens.k2, lens.k3, lens.xi ?? 0))
    }
    let lenses = calibration.lenses
    setShaderArgument("rawTangential", SIMD4<Float>(lenses[0].p1, lenses[0].p2, lenses[1].p1, lenses[1].p2))
    let equidistant: Float = calibration.model == .equidistant ? 1 : 0
    setShaderArgument("rawSettings", SIMD4<Float>(equidistant, calibration.squareWidth, 0, 0))
    NativeLog.player("The 360° player stitches a dual fisheye frame, \(calibration.model.rawValue) lens model")
  }

  /// Every argument of the modifier is a float4, which SceneKit binds from an NSValue of an SCNVector4
  private func setShaderArgument(_ key: String, _ value: SIMD4<Float>) {
    let vector = SCNVector4(x: value.x, y: value.y, z: value.z, w: value.w)
    videoMaterial.setValue(NSValue(scnVector4: vector), forKey: key)
  }

  private static func vector4(_ vector: SIMD3<Float>) -> SIMD4<Float> {
    SIMD4<Float>(vector.x, vector.y, vector.z, 0)
  }

  /// The shader maps the calibration on the proportions of the frame it was written for (the fallback stream may be
  /// smaller, not of other proportions): another shape is not the recording the calibration describes, and the log
  /// tells why the stitch then looks wrong
  private func checkDualFisheyeFrame(_ size: CGSize, calibration: DualFisheyeCalibration) {
    let expected = CGFloat(calibration.frameWidth / calibration.frameHeight)
    let ratio = size.width / size.height
    if abs(ratio - expected) > expected * 0.01 {
      NativeLog.player(
        "The dual fisheye frame is \(Int(size.width))x\(Int(size.height)), the calibration was written for "
          + "\(Int(calibration.frameWidth))x\(Int(calibration.frameHeight))",
        warning: true)
    }
  }

  /// The surface shader modifier (Metal) of a raw dual fisheye frame, after docs 16-dual-fisheye-spec.md section 3.
  ///
  /// The texture coordinates of the sphere are those of an equirectangular frame (see makeSphere), and the contents
  /// transform stays the identity for a raw frame: they give the direction a pixel shows, in the axes of the spec (x
  /// right, y down, z ahead), exactly where an equirectangular video would show it. For each lens, the direction turns
  /// into the frame of the lens, goes through the Mei projection (or the equidistant one) and lands in the frame, in
  /// texture coordinates from its top left corner, as the frame of the player has them. A lens counts only within its
  /// own square and up to 100 degrees off axis; the two samples blend across the seam, from 85 to 95 degrees off axis
  /// (1 - smoothstep). Where neither lens has a weight, the lens nearer the direction gives the pixel. The samples read
  /// the first level of the texture: the point jumps from one lens to the other at the seam, where the derivatives
  /// would pick a blurred level.
  ///
  /// Arguments, all float4, set by setShaderArgument:
  /// - rawLens0Row0, rawLens0Row1, rawLens0Row2 (and rawLens1...): the rows of R_i * G, from the view to lens i, w
  ///   unused. Rows rather than a float3x3 argument, so that no matrix layout convention stands between Swift and
  ///   Metal: the shader takes dot products.
  /// - rawLens0Projection, rawLens1Projection: (fx, fy, cx, cy) in texture coordinates, see
  ///   DualFisheyeCalibration.textureProjection.
  /// - rawLens0Distortion, rawLens1Distortion: (k1, k2, k3, xi), Mei only.
  /// - rawTangential: (p1, p2) of lens 0, then (p1, p2) of lens 1, Mei only.
  /// - rawSettings: (1 for the equidistant model, 0 for Mei; the width of one lens square in texture coordinates;
  ///   unused; unused).
  ///
  /// The body sits in its own block, so that its names cannot clash with those of the code SceneKit puts around it.
  /// The arguments section holds declarations only: SceneKit reads it line by line.
  private static let dualFisheyeShader = """
    #pragma arguments
    float4 rawLens0Row0;
    float4 rawLens0Row1;
    float4 rawLens0Row2;
    float4 rawLens1Row0;
    float4 rawLens1Row1;
    float4 rawLens1Row2;
    float4 rawLens0Projection;
    float4 rawLens1Projection;
    float4 rawLens0Distortion;
    float4 rawLens1Distortion;
    float4 rawTangential;
    float4 rawSettings;
    #pragma body
    {
      float2 sphereUv = _surface.diffuseTexcoord;
      float longitude = (sphereUv.x * 2.0 - 1.0) * M_PI_F;
      float latitude = M_PI_2_F - sphereUv.y * M_PI_F;
      float3 viewDirection = float3(cos(latitude) * sin(longitude), -sin(latitude), cos(latitude) * cos(longitude));
      float4 colorSum = float4(0.0);
      float weightSum = 0.0;
      float nearestAngle = 4.0;
      float2 nearestUv = float2(0.0);
      for (int lensIndex = 0; lensIndex < 2; lensIndex++) {
        bool firstLens = lensIndex == 0;
        float4 row0 = firstLens ? rawLens0Row0 : rawLens1Row0;
        float4 row1 = firstLens ? rawLens0Row1 : rawLens1Row1;
        float4 row2 = firstLens ? rawLens0Row2 : rawLens1Row2;
        float3 lensDirection = normalize(
          float3(dot(row0.xyz, viewDirection), dot(row1.xyz, viewDirection), dot(row2.xyz, viewDirection)));
        float offAxis = acos(clamp(lensDirection.z, -1.0f, 1.0f));
        float2 lensPoint;
        if (rawSettings.x > 0.5) {
          float planar = length(lensDirection.xy);
          lensPoint = planar > 0.000001 ? lensDirection.xy * (offAxis / planar) : float2(0.0);
        } else {
          float4 distortion = firstLens ? rawLens0Distortion : rawLens1Distortion;
          float2 tangential = firstLens ? rawTangential.xy : rawTangential.zw;
          float2 unified = lensDirection.xy / max(lensDirection.z + distortion.w, 0.001f);
          float r2 = dot(unified, unified);
          float radial = 1.0 + r2 * (distortion.x + r2 * (distortion.y + r2 * distortion.z));
          lensPoint = float2(
            radial * unified.x + 2.0 * tangential.x * unified.x * unified.y
              + tangential.y * (r2 + 2.0 * unified.x * unified.x),
            radial * unified.y + tangential.x * (r2 + 2.0 * unified.y * unified.y)
              + 2.0 * tangential.y * unified.x * unified.y);
        }
        float4 projection = firstLens ? rawLens0Projection : rawLens1Projection;
        float2 lensUv = projection.xy * lensPoint + projection.zw;
        float squareStart = float(lensIndex) * rawSettings.y;
        float squareEnd = squareStart + rawSettings.y;
        bool inSquare = lensUv.x >= squareStart && lensUv.x < squareEnd && lensUv.y >= 0.0 && lensUv.y < 1.0;
        float weight = (inSquare && offAxis < 1.7453293) ? 1.0 - smoothstep(1.4835299f, 1.6580628f, offAxis) : 0.0;
        if (weight > 0.0) {
          colorSum += weight * float4(u_diffuseTexture.sample(u_diffuseTextureSampler, lensUv, metal::level(0.0f)));
          weightSum += weight;
        }
        if (offAxis < nearestAngle) {
          nearestAngle = offAxis;
          nearestUv = clamp(lensUv, float2(squareStart, 0.0f), float2(squareEnd, 1.0f));
        }
      }
      if (weightSum > 0.0) {
        _surface.diffuse = colorSum / weightSum;
      } else {
        _surface.diffuse = float4(u_diffuseTexture.sample(u_diffuseTextureSampler, nearestUv, metal::level(0.0f)));
      }
    }
    """

  // MARK: - View direction

  /// The camera looks at [yaw] and [pitch], kept within the poles, or within what a half sphere shows (see
  /// SphereLookMath.maxPitch)
  private func updateCamera() {
    pitch = min(max(pitch, -currentMaxPitch), currentMaxPitch)
    cameraNode.simdOrientation = SphereLookMath.orientation(yaw: yaw, pitch: pitch)
  }

  private var currentMaxPitch: Float {
    let size = view.bounds.size
    let vertical = SphereLookMath.verticalFieldOfView(
      Float(fieldOfView), width: Float(size.width), height: Float(size.height))
    return SphereLookMath.maxPitch(halfSphere: !isRaw && coverage == .half, verticalFieldOfView: vertical)
  }

  /// The gyroscope adds the turns of the phone to the view, as the photo viewer does (see [step])
  private func startMotion() {
    guard motionManager.isDeviceMotionAvailable else { return }
    // The first sample of a run only starts the clock: one of an earlier run was measured before a pause
    lastMotionTimestamp = nil
    staleMotionTimestamp = motionManager.deviceMotion?.timestamp
    motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
    motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical)
  }

  /// Called on every screen refresh: while the gyroscope button is on, each new sample of the phone's rotation rate
  /// turns the view by what it measured since the previous one; off, the motion is not even read
  @objc private func step(_ link: CADisplayLink) {
    updateFirstFrameCover()
    pollStitchStatistics(link.timestamp)
    guard motionEnabled, !closing, let motion = motionManager.deviceMotion, motion.timestamp != staleMotionTimestamp,
      motion.timestamp != lastMotionTimestamp
    else {
      return
    }
    let dt = SphereLookMath.gyroStep(previous: lastMotionTimestamp, current: motion.timestamp)
    lastMotionTimestamp = motion.timestamp
    let rate = motion.rotationRate
    let turned = SphereLookMath.gyro(
      yaw: yaw, pitch: pitch, rateX: Float(rate.x), rateY: Float(rate.y), rateZ: Float(rate.z), dt: dt,
      screen: Self.lookScreen(screenOrientation), maxPitch: currentMaxPitch)
    yaw = turned.yaw
    pitch = turned.pitch
    updateCamera()
  }

  /// How the interface is turned against the portrait of the phone, for the axes of the gyroscope
  private static func lookScreen(_ orientation: UIInterfaceOrientation) -> LookScreen {
    switch orientation {
    case .portraitUpsideDown:
      return .portraitUpsideDown
    // The home button on the right: the top of the phone on the left
    case .landscapeRight:
      return .topOnLeft
    case .landscapeLeft:
      return .topOnRight
    default:
      return .portrait
    }
  }

  // MARK: - Stereo layout

  /// A phone has one picture for both eyes: a stereoscopic video shows its left eye only, the top half of a top and
  /// bottom frame, the left half of a side by side one. Texture coordinates start at the top left corner of the frame,
  /// so halving them keeps that half, stretched over the whole sphere or over its front half.
  private func applyStereoLayout() {
    // The shader of a raw dual fisheye frame reads the whole frame (see applyDualFisheye), a stitched one is mono
    guard !isRaw else {
      videoMaterial.diffuse.contentsTransform = SCNMatrix4Identity
      return
    }
    switch stereoLayout {
    case .mono:
      videoMaterial.diffuse.contentsTransform = SCNMatrix4Identity
    case .topBottom:
      videoMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(1, 0.5, 1)
    case .leftRight:
      videoMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(0.5, 1, 1)
    }
    stereoButton.tintColor = stereoLayout == .mono ? UIColor(white: 1, alpha: 0.4) : UIColor.white
    stereoButton.accessibilityValue = stereoLayoutName(stereoLayout)
  }

  /// AVFoundation does not read the stereo metadata of the file, but the size of the frame tells a stereoscopic video
  /// apart even where Flutter did not know the dimensions
  private func frameSizeKnown(_ size: CGSize) {
    guard !closing else { return }
    frameSize = size
    // A stitched frame is the render size of the composition: nothing to guess
    if stitched != nil {
      return
    }
    if let dualFisheye {
      checkDualFisheyeFrame(size, calibration: dualFisheye)
      return
    }
    guessStereoLayoutFromFrame()
  }

  /// Until the user picks a layout: the stereoscopic layout the shape of the frame tells for the coverage in use, else
  /// the layout Flutter gave. A choice of the user stays.
  private func guessStereoLayoutFromFrame() {
    guard !stereoLayoutChosen, !closing, frameSize.width > 0, frameSize.height > 0 else { return }
    let guess = Self.guessStereoLayout(frameSize, coverage: coverage)
    let layout = guess == .mono ? initialStereoLayout : guess
    guard layout != stereoLayout else { return }
    stereoLayout = layout
    applyStereoLayout()
  }

  /// The guess of Flutter for a full sphere: two 2:1 images one above the other make a square frame, side by side a
  /// 4:1 one. Each eye of a half sphere is square: one above the other they make a 1:2 frame, side by side a 2:1 one.
  private static func guessStereoLayout(_ size: CGSize, coverage: SphereCoverage) -> StereoLayout {
    let ratio = size.width / size.height
    switch coverage {
    case .full:
      if ratio >= 0.9 && ratio <= 1.1 {
        return .topBottom
      }
      if ratio >= 3.6 && ratio <= 4.4 {
        return .leftRight
      }
    case .half:
      if ratio >= 0.45 && ratio <= 0.55 {
        return .topBottom
      }
      if ratio >= 1.8 && ratio <= 2.2 {
        return .leftRight
      }
    }
    return .mono
  }

  private static func nextStereoLayout(after layout: StereoLayout) -> StereoLayout {
    switch layout {
    case .mono:
      return .topBottom
    case .topBottom:
      return .leftRight
    case .leftRight:
      return .mono
    }
  }

  /// A label from Flutter, or its English fallback
  private func stereoText(_ key: String, fallback: String) -> String {
    guard let text = stereoLabels[key], !text.isEmpty else { return fallback }
    return text
  }

  private func stereoLayoutName(_ layout: StereoLayout) -> String {
    switch layout {
    case .mono:
      return stereoText("mono", fallback: "Mono (not 3D)")
    case .topBottom:
      return stereoText("topBottom", fallback: "3D, top and bottom")
    case .leftRight:
      return stereoText("leftRight", fallback: "3D, side by side")
    }
  }

  // MARK: - Coverage

  private func coverageName(_ coverage: SphereCoverage) -> String {
    switch coverage {
    case .full:
      return stereoText("coverage_full", fallback: "360°, full sphere")
    case .half:
      return stereoText("coverage_half", fallback: "180°, half sphere (VR180)")
    }
  }

  /// The button shows the coverage in use, without the fade of a system button
  private func updateCoverageButton() {
    let title = coverage == .half ? "180°" : "360°"
    UIView.performWithoutAnimation {
      self.coverageButton.setTitle(title, for: .normal)
      self.coverageButton.layoutIfNeeded()
    }
    coverageButton.accessibilityValue = coverageName(coverage)
  }

  // MARK: - Gestures

  private func setUpGestures() {
    let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    // A double tap zooms in or back, as in the photo viewer; a single tap waits until it cannot be one
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
    doubleTap.numberOfTapsRequired = 2
    tap.require(toFail: doubleTap)
    let recognizers: [UIGestureRecognizer] = [pan, pinch, tap, doubleTap]
    for recognizer in recognizers {
      recognizer.delegate = self
      sceneView.addGestureRecognizer(recognizer)
    }
  }

  // Turning and zooming at once
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    return !(gestureRecognizer is UITapGestureRecognizer) && !(otherGestureRecognizer is UITapGestureRecognizer)
  }

  @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
    let translation = gesture.translation(in: sceneView)
    gesture.setTranslation(.zero, in: sceneView)
    // The picture follows the finger: a drag to the left turns the view to the right, a drag up turns it down; with the
    // gyroscope on too, as in the photo viewer
    let turned = SphereLookMath.drag(
      yaw: yaw, pitch: pitch, dx: Float(translation.x), dy: Float(translation.y), fieldOfView: Float(fieldOfView),
      maxPitch: currentMaxPitch)
    yaw = turned.yaw
    pitch = turned.pitch
    updateCamera()
  }

  @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
    switch gesture.state {
    case .began:
      stopZoomAnimation()
      pinchStartFieldOfView = fieldOfView
    case .changed:
      guard gesture.scale > 0 else { return }
      setFieldOfView(CGFloat(SphereLookMath.pinch(start: Float(pinchStartFieldOfView), scale: Float(gesture.scale))))
    default:
      break
    }
  }

  @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
    let from = zoomTarget ?? fieldOfView
    let target = CGFloat(SphereLookMath.doubleTap(Float(from)))
    zoom = (target: target, ends: CACurrentMediaTime() + SphereLookMath.zoomAnimationDuration)
    SCNTransaction.begin()
    SCNTransaction.animationDuration = SphereLookMath.zoomAnimationDuration
    // The ease out of the photo viewer (Curves.easeOutCubic)
    SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.33, 1, 0.68, 1)
    fieldOfView = target
    cameraNode.camera?.fieldOfView = target
    SCNTransaction.commit()
    // Zoomed in, a half sphere lets the view go further up and down
    updateCamera()
  }

  private func stopZoomAnimation() {
    guard zoomTarget != nil else { return }
    zoom = nil
    // The camera jumps to where the animation was going: a pinch then starts from there
    SCNTransaction.begin()
    SCNTransaction.animationDuration = 0
    cameraNode.camera?.fieldOfView = fieldOfView
    SCNTransaction.commit()
  }

  private func setFieldOfView(_ value: CGFloat) {
    fieldOfView = value
    cameraNode.camera?.fieldOfView = value
    updateCamera()
  }

  @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
    // The close button stays on screen with an error
    setControlsVisible(!controlsVisible || failed)
  }

  // MARK: - Controls

  private func setUpControls() {
    spinner.color = .white
    // On a dark disc, so that it shows on a white or light sphere too
    spinner.backgroundColor = UIColor(white: 0, alpha: 0.45)
    spinner.layer.cornerRadius = 32
    spinner.hidesWhenStopped = true
    spinner.translatesAutoresizingMaskIntoConstraints = false
    spinner.startAnimating()
    view.addSubview(spinner)

    errorLabel.text = errorMessage
    errorLabel.textColor = .white
    errorLabel.font = .preferredFont(forTextStyle: .body)
    errorLabel.textAlignment = .center
    errorLabel.numberOfLines = 0
    errorLabel.isHidden = true
    errorLabel.translatesAutoresizingMaskIntoConstraints = false
    errorView.backgroundColor = UIColor(white: 0, alpha: 0.6)
    errorView.layer.cornerRadius = 8
    errorView.isHidden = true
    errorView.translatesAutoresizingMaskIntoConstraints = false
    errorView.addSubview(errorLabel)
    view.addSubview(errorView)

    configure(playPauseButton, symbol: "play.fill", pointSize: 28, action: #selector(playPauseTapped))
    playPauseButton.accessibilityLabel = "Play"
    playPauseButton.backgroundColor = UIColor(white: 0, alpha: 0.45)
    playPauseButton.layer.cornerRadius = 32
    view.addSubview(playPauseButton)

    // Stays on screen when the controls hide
    view.addSubview(bufferingIndicator.view)

    topBar.backgroundColor = UIColor(white: 0, alpha: 0.45)
    topBar.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(topBar)

    configure(closeButton, symbol: "xmark", pointSize: 20, action: #selector(closeTapped))
    closeButton.accessibilityLabel = closeLabel ?? "Close"
    topBar.addSubview(closeButton)

    titleLabel.text = videoTitle
    titleLabel.textColor = .white
    titleLabel.font = .preferredFont(forTextStyle: .headline)
    titleLabel.numberOfLines = 1
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    topBar.addSubview(titleLabel)

    // view.3d is in the SF Symbols of iOS 14, the cube is the safety net
    let stereoSymbol = UIImage(systemName: "view.3d") == nil ? "cube" : "view.3d"
    configure(stereoButton, symbol: stereoSymbol, pointSize: 20, action: #selector(stereoTapped))
    stereoButton.accessibilityLabel = stereoText("stereo", fallback: "3D layout")

    // The compass of the photo viewer's gyroscope button (Material "explore"): filled when on, see updateMotionButton
    configure(motionButton, symbol: Self.motionSymbol(on: false), pointSize: 20, action: #selector(motionTapped))
    motionButton.accessibilityLabel = stereoText("motion", fallback: "Gyroscope")

    // The stabilisation with the camera's motion track: hidden unless the video has one, see updateStabilization
    let stabilizationSymbol = UIImage(systemName: "level") == nil ? "camera.metering.center.weighted" : "level"
    configure(stabilizationButton, symbol: stabilizationSymbol, pointSize: 20, action: #selector(stabilizationTapped))
    stabilizationButton.accessibilityLabel = stereoText(
      "stabilization", fallback: "Stabilize with the camera's gyroscope")
    stabilizationButton.isHidden = true

    // A text button, 360° or 180°: see updateCoverageButton
    coverageButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
    coverageButton.tintColor = .white
    coverageButton.translatesAutoresizingMaskIntoConstraints = false
    coverageButton.addTarget(self, action: #selector(coverageTapped), for: .touchUpInside)
    coverageButton.accessibilityLabel = stereoText("coverage", fallback: "Field of view")

    // Opens the menu of the audio tracks; hidden unless the video has a choice of them
    setSymbol(of: audioButton, to: "waveform", pointSize: 20)
    audioButton.tintColor = .white
    audioButton.translatesAutoresizingMaskIntoConstraints = false
    audioButton.accessibilityLabel = audioTracks.buttonLabel
    audioButton.isHidden = true

    // A hidden audio track or gyroscope button gives its room to the title
    let trailingButtons = UIStackView(arrangedSubviews: [
      stabilizationButton, audioButton, coverageButton, stereoButton, motionButton,
    ])
    trailingButtons.axis = .horizontal
    trailingButtons.translatesAutoresizingMaskIntoConstraints = false
    topBar.addSubview(trailingButtons)

    messageView.backgroundColor = UIColor(white: 0, alpha: 0.6)
    messageView.layer.cornerRadius = 8
    messageView.alpha = 0
    messageView.isUserInteractionEnabled = false
    // VoiceOver reads the message out when it shows
    messageView.accessibilityElementsHidden = true
    messageView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(messageView)

    messageLabel.textColor = .white
    messageLabel.font = .preferredFont(forTextStyle: .subheadline)
    messageLabel.textAlignment = .center
    messageLabel.numberOfLines = 0
    messageLabel.translatesAutoresizingMaskIntoConstraints = false
    messageView.addSubview(messageLabel)

    // Below required, else it fights the zero width the stack view gives the button when it hides
    let motionButtonWidth = motionButton.widthAnchor.constraint(equalToConstant: 44)
    motionButtonWidth.priority = UILayoutPriority(999)
    let audioButtonWidth = audioButton.widthAnchor.constraint(equalToConstant: 44)
    audioButtonWidth.priority = UILayoutPriority(999)
    let stabilizationButtonWidth = stabilizationButton.widthAnchor.constraint(equalToConstant: 44)
    stabilizationButtonWidth.priority = UILayoutPriority(999)
    // These two hide for a raw dual fisheye frame
    let coverageButtonWidth = coverageButton.widthAnchor.constraint(equalToConstant: 52)
    coverageButtonWidth.priority = UILayoutPriority(999)
    let stereoButtonWidth = stereoButton.widthAnchor.constraint(equalToConstant: 44)
    stereoButtonWidth.priority = UILayoutPriority(999)

    let safeArea = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      spinner.widthAnchor.constraint(equalToConstant: 64),
      spinner.heightAnchor.constraint(equalToConstant: 64),

      errorView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      errorView.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
      errorView.leadingAnchor.constraint(greaterThanOrEqualTo: safeArea.leadingAnchor, constant: 32),
      errorView.trailingAnchor.constraint(lessThanOrEqualTo: safeArea.trailingAnchor, constant: -32),

      errorLabel.topAnchor.constraint(equalTo: errorView.topAnchor, constant: 12),
      errorLabel.bottomAnchor.constraint(equalTo: errorView.bottomAnchor, constant: -12),
      errorLabel.leadingAnchor.constraint(equalTo: errorView.leadingAnchor, constant: 16),
      errorLabel.trailingAnchor.constraint(equalTo: errorView.trailingAnchor, constant: -16),

      playPauseButton.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
      playPauseButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -24),
      playPauseButton.widthAnchor.constraint(equalToConstant: 64),
      playPauseButton.heightAnchor.constraint(equalToConstant: 64),

      // At the bottom centre, above the play button
      bufferingIndicator.view.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
      bufferingIndicator.view.bottomAnchor.constraint(equalTo: playPauseButton.topAnchor, constant: -12),

      // The bar runs under the status bar area, its content stays in the safe area
      topBar.topAnchor.constraint(equalTo: view.topAnchor),
      topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      topBar.bottomAnchor.constraint(equalTo: safeArea.topAnchor, constant: 56),

      closeButton.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 8),
      closeButton.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -6),
      closeButton.widthAnchor.constraint(equalToConstant: 44),
      closeButton.heightAnchor.constraint(equalToConstant: 44),

      trailingButtons.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -8),
      trailingButtons.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),

      coverageButtonWidth,
      coverageButton.heightAnchor.constraint(equalToConstant: 44),

      stereoButtonWidth,
      stereoButton.heightAnchor.constraint(equalToConstant: 44),

      motionButtonWidth,
      motionButton.heightAnchor.constraint(equalToConstant: 44),

      audioButtonWidth,
      audioButton.heightAnchor.constraint(equalToConstant: 44),

      stabilizationButtonWidth,
      stabilizationButton.heightAnchor.constraint(equalToConstant: 44),

      titleLabel.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 8),
      titleLabel.trailingAnchor.constraint(equalTo: trailingButtons.leadingAnchor, constant: -8),
      titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),

      messageView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 16),
      messageView.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
      messageView.leadingAnchor.constraint(greaterThanOrEqualTo: safeArea.leadingAnchor, constant: 32),
      messageView.trailingAnchor.constraint(lessThanOrEqualTo: safeArea.trailingAnchor, constant: -32),

      messageLabel.topAnchor.constraint(equalTo: messageView.topAnchor, constant: 8),
      messageLabel.bottomAnchor.constraint(equalTo: messageView.bottomAnchor, constant: -8),
      messageLabel.leadingAnchor.constraint(equalTo: messageView.leadingAnchor, constant: 12),
      messageLabel.trailingAnchor.constraint(equalTo: messageView.trailingAnchor, constant: -12),
    ])
  }

  private func configure(_ button: UIButton, symbol: String, pointSize: CGFloat, action: Selector) {
    setSymbol(of: button, to: symbol, pointSize: pointSize)
    button.tintColor = .white
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: action, for: .touchUpInside)
  }

  private func setSymbol(of button: UIButton, to symbol: String, pointSize: CGFloat) {
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
    button.setImage(UIImage(systemName: symbol, withConfiguration: configuration), for: .normal)
  }

  private func updateMotionButton() {
    setSymbol(of: motionButton, to: Self.motionSymbol(on: motionEnabled), pointSize: 20)
    motionButton.tintColor = .white
    motionButton.accessibilityValue = motionEnabled
      ? stereoText("stabilizationEnabled", fallback: "Enabled") : stereoText("stabilizationDisabled", fallback: "Disabled")
  }

  /// The SF Symbol closest to the photo viewer's compass, filled when the gyroscope is on
  private static func motionSymbol(on: Bool) -> String {
    let symbol = on ? "safari.fill" : "safari"
    return UIImage(systemName: symbol) == nil ? "gyroscope" : symbol
  }

  private func setControlsVisible(_ visible: Bool) {
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideControls), object: nil)
    controlsVisible = visible
    UIView.animate(withDuration: 0.2) {
      self.topBar.alpha = visible ? 1 : 0
      self.playPauseButton.alpha = visible ? 1 : 0
    }
    setNeedsUpdateOfHomeIndicatorAutoHidden()
    if visible {
      scheduleControlsHiding()
    }
  }

  private func scheduleControlsHiding() {
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideControls), object: nil)
    // VoiceOver users keep the controls on screen
    if player.timeControlStatus == .playing && !failed && !closing && !UIAccessibility.isVoiceOverRunning {
      perform(#selector(hideControls), with: nil, afterDelay: controlsHideDelay)
    }
  }

  @objc private func hideControls() {
    setControlsVisible(false)
  }

  /// Shows [text] under the top bar for [duration] seconds, then it fades
  private func showMessage(_ text: String, duration: TimeInterval = messageDuration) {
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideMessage), object: nil)
    messageLabel.text = text
    UIView.animate(withDuration: 0.2) {
      self.messageView.alpha = 1
    }
    perform(#selector(hideMessage), with: nil, afterDelay: duration)
    UIAccessibility.post(notification: .announcement, argument: text)
  }

  @objc private func hideMessage() {
    UIView.animate(withDuration: 0.3) {
      self.messageView.alpha = 0
    }
  }

  @objc private func closeTapped() {
    stop()
    dismiss(animated: true)
  }

  @objc private func playPauseTapped() {
    if waitingForMedia {
      // The player paused itself while the media loads: a tap pauses for the user, who then plays again
      waitingForMedia = false
      bufferingIndicator.hold(nil)
      playRequested = false
      player.pause()
      playbackStateChanged()
      return
    }
    if player.timeControlStatus == .paused {
      if reachedEnd {
        reachedEnd = false
        player.seek(to: .zero)
      }
      playRequested = true
      player.play()
    } else {
      playRequested = false
      player.pause()
    }
  }

  /// The gyroscope button: the view stays where it is either way, the setting of the 360° viewers follows
  @objc private func motionTapped() {
    motionEnabled.toggle()
    if motionEnabled {
      startMotion()
    } else {
      motionManager.stopDeviceMotionUpdates()
    }
    updateMotionButton()
    SphericalVideoApiImpl.nextMotion = motionEnabled
    events.motionChanged(enabled: motionEnabled) { result in
      if case .failure(let error) = result {
        NativeLog.player("Cannot tell Flutter that the gyroscope was turned on or off: \(error.code)", warning: true)
      }
    }
    scheduleControlsHiding()
  }

  @objc private func stereoTapped() {
    stereoLayoutChosen = true
    stereoLayout = Self.nextStereoLayout(after: stereoLayout)
    applyStereoLayout()
    showMessage(stereoLayoutName(stereoLayout))
    scheduleControlsHiding()
  }

  /// Switches between the whole sphere and its front half, at once
  @objc private func coverageTapped() {
    coverage = coverage == .full ? .half : .full
    rebuildSphere()
    updateCoverageButton()
    updateCamera()
    // The shape of the frame may tell another stereo layout for the new coverage
    guessStereoLayoutFromFrame()
    showMessage(coverageName(coverage))
    scheduleControlsHiding()
  }
}
