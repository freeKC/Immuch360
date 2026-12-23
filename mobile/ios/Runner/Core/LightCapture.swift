/*
 * Copyright 2026 APROGSYS
 *
 * Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with
 * the License. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on
 * an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the
 * specific language governing permissions and limitations under the License.
 *
 * Modified for Immuch360 (December 2026): the configuration of the camera (the format, the frame rate, the exposure,
 * the measures then the locks, the frames of plane 0 with their capture time) comes from VORQALUX's iPhone receiver,
 * snapshot 54 (654753d8d6), apps/ios/VORQALUX/Receive/CameraController.swift, rewritten in English. Added: the
 * LightCameraApi of Immuch360's receive page (light_camera_api.dart), the frames handed through the address Dart gives
 * (LightFrameSink), a small preview for a Flutter texture, the thermal state, the losses the page shows, and the test
 * frame source of debug builds.
 */

import AVFoundation
import CoreImage
import Flutter
import UIKit

/// The camera of Receive by light on iPhone and iPad (lot VQ5-IOS-RX): the back wide camera, 3840 x 2160 at 30 frames
/// a second where offered, else 1920 x 1080 (the page says to come closer), bi-planar 420 full range; each frame's
/// luminance plane goes to the receiver Dart opened, on the capture queue, through LightFrameSink, and nothing of it is
/// kept. A preview of 1280 x 720 at most, 15 images a second at most, made on its own queue after the frame went to the
/// library, feeds the page's texture. Pigeon calls it on the main thread. Configuration on [sessionQueue], frames on
/// [frameQueue], the preview on [previewQueue].
///
/// Only one capture session runs at a time on iOS: the QR scanner (QrScanViewController) and the head tracker of
/// Spatial 2.5D (HeadTracker.swift) have their own, on screens of their own that are never open with the receive page;
/// a camera another app holds answers busy.
final class LightCapture: NSObject, LightCameraApi, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let textures: FlutterTextureRegistry
  private let sink = LightFrameSink()
  private let sessionQueue = DispatchQueue(label: "immuch360.light.camera")
  private let frameQueue = DispatchQueue(label: "immuch360.light.frames", qos: .userInteractive)
  private let previewQueue = DispatchQueue(label: "immuch360.light.preview", qos: .utility)

  // sessionQueue
  private var session: AVCaptureSession?
  private var device: AVCaptureDevice?
  private var choice: LightCaptureChoice?

  // main thread
  private var running = false
  private var textureId: Int64?
  private var observers: [NSObjectProtocol] = []

  // Why the camera stopped filming by itself (notifications, main thread; read by lost())
  private let stateLock = NSLock()
  private var filming = false
  private var lostStatus: LightCameraStatus?

  // frameQueue
  private var frameNumber: UInt64 = 0
  private var droppedSinceLast: UInt64 = 0

  // The preview, under previewLock
  private let previewLock = NSLock()
  private var previewTexture: Int64?
  private var previewBuffer: CVPixelBuffer?
  private var previewBusy = false
  private var lastPreviewNs: Int64 = 0
  private var previewSize = (width: 0, height: 0)
  private var previewPool: CVPixelBufferPool?
  private lazy var imageContext = CIContext(options: [.cacheIntermediates: false])

  #if DEBUG
    // The test frame source of a debug build (LightReceiveIosApi.useStates), main thread
    private var states: LightStates?
    private var replay: LightReplay?
  #endif

  init(textures: FlutterTextureRegistry) {
    self.textures = textures
    super.init()
  }

  static func backCamera() -> AVCaptureDevice? {
    AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
  }

  // MARK: LightCameraApi

  func hasCamera() throws -> Bool {
    #if DEBUG
      if states != nil { return true }
    #endif
    return LightCapture.backCamera() != nil
  }

  func hasPermission() throws -> Bool {
    #if DEBUG
      if states != nil { return true }
    #endif
    return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
  }

  func requestPermission(completion: @escaping (Result<Bool, Error>) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      completion(.success(true))
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async { completion(.success(granted)) }
      }
    default:
      completion(.success(false))
    }
  }

  func start(handle: Int64, completion: @escaping (Result<LightCameraStart, Error>) -> Void) {
    if running {
      completion(.success(LightCapture.answer(.busy)))
      return
    }
    setLost(nil, filming: false)
    #if DEBUG
      if let states {
        startReplay(handle: handle, states: states, completion: completion)
        return
      }
    #endif
    guard LightCapture.backCamera() != nil else {
      completion(.success(LightCapture.answer(.noCamera)))
      return
    }
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
      completion(.success(LightCapture.answer(.permissionDenied)))
      return
    }
    guard sink.open(handle: UInt64(bitPattern: handle)) else {
      NSLog("LightCapture: no address of vqrx_submit_frame was given: the camera cannot hand its frames")
      completion(.success(LightCapture.answer(.failed)))
      return
    }
    running = true
    observe()
    sessionQueue.async {
      let status = self.configureAndStart()
      let choice = self.choice
      DispatchQueue.main.async {
        guard status == .started, let choice else {
          NSLog("LightCapture: the camera did not start: \(status)")
          self.sink.close()
          self.unobserve()
          self.running = false
          self.sessionQueue.async { self.teardown() }
          completion(.success(LightCapture.answer(status)))
          return
        }
        let preview = LightCapturePlanner.previewSize(
          width: Int(choice.format.width), height: Int(choice.format.height))
        let texture = self.textures.register(self)
        self.textureId = texture
        self.previewLock.lock()
        self.previewSize = preview
        self.previewPool = nil
        self.previewTexture = texture
        self.previewLock.unlock()
        self.setLost(nil, filming: true)
        let manual: Bool
        if case .manual = choice.exposure { manual = true } else { manual = false }
        NSLog(
          "LightCapture: \(choice.format.width)x\(choice.format.height) at \(Int(choice.fps)) fps, preview "
            + "\(preview.width)x\(preview.height), slow \(choice.slow), manual exposure \(manual)")
        completion(
          .success(
            LightCameraStart(
              status: .started, textureId: texture, width: Int64(choice.format.width),
              height: Int64(choice.format.height), fps: Int64(choice.fps.rounded()), previewWidth: Int64(preview.width),
              previewHeight: Int64(preview.height),
              // The buffers come in the sensor's landscape: a quarter turn shows them upright on a phone held upright
              sensorOrientation: 90, slow: choice.slow, manualExposure: manual)))
      }
    }
  }

  func stop(completion: @escaping (Result<Void, Error>) -> Void) {
    // No frame reaches the receiver once the sink is closed: the session destroys its receiver after this returns
    sink.close()
    setLost(nil, filming: false)
    unobserve()
    #if DEBUG
      replay?.stop()
      replay = nil
    #endif
    sessionQueue.async {
      self.teardown()
      // The frames and the preview in flight end before the stop does
      self.frameQueue.sync {}
      self.previewQueue.sync {}
      DispatchQueue.main.async {
        if let texture = self.textureId {
          self.textures.unregisterTexture(texture)
        }
        self.textureId = nil
        self.previewLock.lock()
        self.previewTexture = nil
        self.previewBuffer = nil
        self.previewPool = nil
        self.previewBusy = false
        self.previewLock.unlock()
        self.running = false
        completion(.success(()))
      }
    }
  }

  func lost() throws -> LightCameraStatus? {
    stateLock.lock()
    defer { stateLock.unlock() }
    return lostStatus
  }

  func counts() throws -> LightCameraCounts {
    let counts = sink.snapshot()
    return LightCameraCounts(
      frames: counts.frames, accepted: counts.accepted, queueFull: counts.queueFull, refused: counts.refused)
  }

  func thermalStatus() throws -> Int64 {
    LightCapturePlanner.thermalLevel(ProcessInfo.processInfo.thermalState.rawValue)
  }

  private static func answer(_ status: LightCameraStatus) -> LightCameraStart {
    LightCameraStart(
      status: status, textureId: nil, width: 0, height: 0, fps: 0, previewWidth: 0, previewHeight: 0,
      sensorOrientation: 0, slow: false, manualExposure: false)
  }

  // MARK: losses

  private func setLost(_ status: LightCameraStatus?, filming: Bool) {
    stateLock.lock()
    lostStatus = status
    self.filming = filming
    stateLock.unlock()
  }

  /// The first loss since the start answered started: a loss before it is the start's own answer
  private func lose(_ status: LightCameraStatus) {
    stateLock.lock()
    defer { stateLock.unlock() }
    if filming && lostStatus == nil {
      lostStatus = status
      NSLog("LightCapture: the camera stopped filming: \(status)")
    }
  }

  private func observe() {
    unobserve()
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(forName: .AVCaptureSessionRuntimeError, object: nil, queue: .main) { [weak self] note in
        guard let self, let session = note.object as? AVCaptureSession, self.isOurs(session) else { return }
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
        NSLog("LightCapture: camera error \(error?.code ?? 0) \(error?.localizedDescription ?? "")")
        self.lose(.failed)
      })
    observers.append(
      center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: nil, queue: .main) { [weak self] note in
        guard let self, let session = note.object as? AVCaptureSession, self.isOurs(session) else { return }
        let raw = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue ?? 0
        let reason = AVCaptureSession.InterruptionReason(rawValue: raw)
        NSLog("LightCapture: the camera was interrupted, reason \(raw)")
        switch reason {
        case .some(.videoDeviceNotAvailableInBackground):
          // The app left the screen: the page stops the camera itself and starts it again at its return (a loss said
          // here would show Retry at the return instead of filming again)
          break
        case .some(.videoDeviceNotAvailableDueToSystemPressure):
          self.lose(.failed)
        default:
          // A call, another app that films, iPad multitasking where the camera is not available
          self.lose(.busy)
        }
      })
  }

  private func unobserve() {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
  }

  private let sessionLock = NSLock()
  private weak var currentSession: AVCaptureSession?

  private func isOurs(_ session: AVCaptureSession) -> Bool {
    sessionLock.lock()
    defer { sessionLock.unlock() }
    return currentSession === session
  }

  // MARK: configuration (sessionQueue)

  private static func ns(_ time: CMTime) -> Int64 {
    guard time.isValid, time.isNumeric else { return 0 }
    return Int64((CMTimeGetSeconds(time) * 1_000_000_000).rounded())
  }

  private func configureAndStart() -> LightCameraStatus {
    guard let camera = LightCapture.backCamera() else { return .noCamera }
    let infos: [LightFormatInfo] = camera.formats.enumerated().map { index, format in
      let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
      let ranges = format.videoSupportedFrameRateRanges
      return LightFormatInfo(
        index: index, width: dimensions.width, height: dimensions.height,
        pixelFormat: CMFormatDescriptionGetMediaSubType(format.formatDescription),
        minFps: ranges.map { $0.minFrameRate }.min() ?? 0, maxFps: ranges.map { $0.maxFrameRate }.max() ?? 0,
        binned: format.isVideoBinned, minISO: format.minISO, maxISO: format.maxISO,
        minExposureNs: LightCapture.ns(format.minExposureDuration),
        maxExposureNs: LightCapture.ns(format.maxExposureDuration))
    }
    guard
      let choice = LightCapturePlanner.plan(
        formats: infos, customSupported: camera.isExposureModeSupported(.custom),
        minBiasEV: camera.minExposureTargetBias, maxBiasEV: camera.maxExposureTargetBias)
    else {
      NSLog("LightCapture: neither 3840x2160 nor 1920x1080 at 30 fps in 420 among \(infos.count) formats")
      return .unsupported
    }
    let session = AVCaptureSession()
    session.beginConfiguration()
    let input: AVCaptureDeviceInput
    do {
      input = try AVCaptureDeviceInput(device: camera)
    } catch {
      session.commitConfiguration()
      NSLog("LightCapture: no input from the camera: \(error.localizedDescription)")
      return .busy
    }
    guard session.canAddInput(input) else {
      session.commitConfiguration()
      return .busy
    }
    session.addInput(input)
    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: choice.format.pixelFormat)]
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: frameQueue)
    guard session.canAddOutput(output) else {
      session.commitConfiguration()
      return .failed
    }
    session.addOutput(output)
    if let connection = output.connection(with: .video), connection.isVideoStabilizationSupported {
      connection.preferredVideoStabilizationMode = .off
    }
    do {
      try camera.lockForConfiguration()
    } catch {
      session.commitConfiguration()
      NSLog("LightCapture: the camera's configuration is locked: \(error.localizedDescription)")
      return .busy
    }
    // After the input is added: the session then keeps this format (its preset becomes inputPriority)
    camera.activeFormat = camera.formats[choice.format.index]
    let frame = CMTime(value: 1, timescale: CMTimeScale(choice.fps.rounded()))
    camera.activeVideoMinFrameDuration = frame
    camera.activeVideoMaxFrameDuration = frame
    if camera.activeFormat.isVideoHDRSupported {
      camera.automaticallyAdjustsVideoHDREnabled = false
      camera.isVideoHDREnabled = false
    }
    if camera.isGeometricDistortionCorrectionSupported { camera.isGeometricDistortionCorrectionEnabled = false }
    if camera.isLowLightBoostSupported { camera.automaticallyEnablesLowLightBoostWhenAvailable = false }
    if camera.isSmoothAutoFocusSupported { camera.isSmoothAutoFocusEnabled = false }
    switch choice.exposure {
    case let .manual(durationNs, iso):
      camera.setExposureModeCustom(
        duration: CMTime(value: durationNs, timescale: 1_000_000_000), iso: iso, completionHandler: nil)
    case let .automatic(bias):
      if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
      camera.setExposureTargetBias(bias, completionHandler: nil)
    }
    LightCapture.measure(camera, exposure: choice.exposure)
    camera.unlockForConfiguration()
    session.commitConfiguration()

    sessionLock.lock()
    currentSession = session
    sessionLock.unlock()
    self.session = session
    self.device = camera
    self.choice = choice
    frameQueue.sync {
      frameNumber = 0
      droppedSinceLast = 0
    }
    session.startRunning()
    guard session.isRunning else {
      NSLog("LightCapture: the session did not run (interrupted \(session.isInterrupted))")
      return session.isInterrupted ? .busy : .failed
    }
    // Focus and white balance measured on the screen, then locked (and the exposure, when automatic)
    sessionQueue.asyncAfter(deadline: .now() + LightCapturePlanner.lockAfterSeconds) { [weak self] in
      guard let self, self.session === session, let camera = self.device else { return }
      LightCapture.lock(camera, exposure: choice.exposure)
    }
    return .started
  }

  /// Focus on the centre and white balance measured continuously (and the exposure, when automatic)
  private static func measure(_ camera: AVCaptureDevice, exposure: LightExposurePlan) {
    let centre = CGPoint(x: 0.5, y: 0.5)
    if camera.isFocusModeSupported(.continuousAutoFocus) {
      if camera.isFocusPointOfInterestSupported { camera.focusPointOfInterest = centre }
      camera.focusMode = .continuousAutoFocus
    } else if camera.isFocusModeSupported(.autoFocus) {
      if camera.isFocusPointOfInterestSupported { camera.focusPointOfInterest = centre }
      camera.focusMode = .autoFocus
    }
    if camera.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
      camera.whiteBalanceMode = .continuousAutoWhiteBalance
    }
    if case .automatic = exposure, camera.isExposureModeSupported(.continuousAutoExposure) {
      if camera.isExposurePointOfInterestSupported { camera.exposurePointOfInterest = centre }
      camera.exposureMode = .continuousAutoExposure
    }
  }

  private static func lock(_ camera: AVCaptureDevice, exposure: LightExposurePlan) {
    do {
      try camera.lockForConfiguration()
    } catch {
      return
    }
    defer { camera.unlockForConfiguration() }
    if camera.isFocusModeSupported(.locked) { camera.focusMode = .locked }
    if camera.isWhiteBalanceModeSupported(.locked) { camera.whiteBalanceMode = .locked }
    if case .automatic = exposure, camera.isExposureModeSupported(.locked) { camera.exposureMode = .locked }
    NSLog("LightCapture: focus and white balance locked")
  }

  private func teardown() {
    if let session {
      if session.isRunning { session.stopRunning() }
      for output in session.outputs {
        (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
      }
    }
    sessionLock.lock()
    currentSession = nil
    sessionLock.unlock()
    session = nil
    device = nil
    choice = nil
  }

  // MARK: frames (frameQueue)

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let timestampNs: Int64 =
      time.isValid
      ? CMTimeConvertScale(time, timescale: 1_000_000_000, method: .roundHalfAwayFromZero).value
      : Int64(DispatchTime.now().uptimeNanoseconds)
    CVPixelBufferLockBaseAddress(pixels, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
    guard CVPixelBufferGetPlaneCount(pixels) >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else {
      return
    }
    let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
    let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
    let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
    guard width >= 2, height >= 2, stride >= width else { return }
    let dropped = droppedSinceLast
    droppedSinceLast = 0
    // The library first: it copies the plane and returns at once
    sink.submit(
      plane: UnsafeRawPointer(base), length: (height - 1) * stride + width, width: width, height: height,
      rowStride: stride, timestampNs: timestampNs, frameNumber: frameNumber, droppedBefore: dropped)
    frameNumber &+= 1
    offerPreview(pixels, at: Int64(DispatchTime.now().uptimeNanoseconds))
  }

  func captureOutput(
    _ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    droppedSinceLast &+= 1
  }

  // MARK: preview

  /// One image for the preview when the last one is done and old enough: made on its own queue, never on the frames'
  private func offerPreview(_ pixels: CVPixelBuffer, at now: Int64) {
    previewLock.lock()
    guard previewTexture != nil, !previewBusy, now - lastPreviewNs >= LightCapturePlanner.previewIntervalNs else {
      previewLock.unlock()
      return
    }
    previewBusy = true
    lastPreviewNs = now
    previewLock.unlock()
    previewQueue.async { [weak self] in self?.renderPreview(pixels) }
  }

  private func renderPreview(_ pixels: CVPixelBuffer) {
    previewLock.lock()
    let size = previewSize
    var pool = previewPool
    previewLock.unlock()
    var made: CVPixelBuffer?
    if size.width > 0 {
      if pool == nil {
        let attributes: [String: Any] = [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
          kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
          kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
      }
      if let pool {
        var buffer: CVPixelBuffer?
        if CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer {
          let scaleX = CGFloat(size.width) / CGFloat(CVPixelBufferGetWidth(pixels))
          let scaleY = CGFloat(size.height) / CGFloat(CVPixelBufferGetHeight(pixels))
          let image = CIImage(cvPixelBuffer: pixels).transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
          imageContext.render(image, to: buffer)
          made = buffer
        }
      }
    }
    previewLock.lock()
    previewPool = previewTexture == nil ? nil : pool
    if let made, previewTexture != nil { previewBuffer = made }
    previewBusy = false
    let texture = previewTexture
    previewLock.unlock()
    if made != nil, let texture {
      textures.textureFrameAvailable(texture)
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    previewLock.lock()
    defer { previewLock.unlock() }
    guard let buffer = previewBuffer else { return nil }
    return Unmanaged.passRetained(buffer)
  }

  // MARK: the test frame source of debug builds

  #if DEBUG
    /// The states of [folder] in place of the camera (LightReceiveIosApi.useStates); nil gives the camera back
    func useStates(_ states: LightStates?) {
      self.states = states
    }

    func replayCounts() -> (laps: Int64, submitted: Int64, dropped: Int64) {
      replay?.counts() ?? (0, 0, 0)
    }

    private func startReplay(
      handle: Int64, states: LightStates, completion: @escaping (Result<LightCameraStart, Error>) -> Void
    ) {
      guard sink.open(handle: UInt64(bitPattern: handle)) else {
        NSLog("LightCapture: no address of vqrx_submit_frame was given: the states cannot be handed")
        completion(.success(LightCapture.answer(.failed)))
        return
      }
      guard let first = states.files.first, let size = LightReplay.size(of: first) else {
        sink.close()
        completion(.success(LightCapture.answer(.unsupported)))
        return
      }
      running = true
      let replay = LightReplay(states: states, sink: sink)
      self.replay = replay
      frameQueue.async { replay.run() }
      setLost(nil, filming: true)
      NSLog("LightCapture: the states of \(states.folder) in place of the camera, \(states.files.count) states")
      completion(
        .success(
          LightCameraStart(
            status: .started, textureId: nil, width: Int64(size.width), height: Int64(size.height),
            fps: Int64(1000 / max(1, states.intervalMs)), previewWidth: 0, previewHeight: 0, sensorOrientation: 0,
            slow: false, manualExposure: false)))
    }
  #endif
}

#if DEBUG
  /// The states the test frame source replays: their files by name, each over [hold] frames [intervalMs] apart
  struct LightStates {
    let folder: String
    let files: [URL]
    let hold: Int
    let intervalMs: Int
    let dropEvery: Int

    init?(folder: String, hold: Int, intervalMs: Int, dropEvery: Int) {
      let url = URL(fileURLWithPath: folder, isDirectory: true)
      guard
        let names = try? FileManager.default.contentsOfDirectory(atPath: folder)
          .filter({ $0.hasSuffix(".pgm") }).sorted(),
        !names.isEmpty
      else { return nil }
      self.folder = folder
      files = names.map { url.appendingPathComponent($0) }
      self.hold = max(1, hold)
      self.intervalMs = max(1, intervalMs)
      self.dropEvery = max(0, dropEvery)
    }
  }

  /// Plays [states] lap after lap through the camera's own sink, as a camera does: each state held over its frames,
  /// frames [LightStates.intervalMs] apart on their clock and in time, one state in dropEvery left out at another place
  /// each lap, until stop()
  final class LightReplay {
    private let states: LightStates
    private let sink: LightFrameSink
    private let lock = NSLock()
    private var stopped = false
    private var laps: Int64 = 0
    private var submitted: Int64 = 0
    private var dropped: Int64 = 0

    init(states: LightStates, sink: LightFrameSink) {
      self.states = states
      self.sink = sink
    }

    static func size(of file: URL) -> (width: Int, height: Int)? {
      guard let data = try? Data(contentsOf: file), let pgm = LightPgm.parse([UInt8](data)) else { return nil }
      return (pgm.width, pgm.height)
    }

    func stop() {
      lock.lock()
      stopped = true
      lock.unlock()
    }

    private var isStopped: Bool {
      lock.lock()
      defer { lock.unlock() }
      return stopped
    }

    func counts() -> (laps: Int64, submitted: Int64, dropped: Int64) {
      lock.lock()
      defer { lock.unlock() }
      return (laps, submitted, dropped)
    }

    func run() {
      var frame: UInt64 = 0
      var lap = 0
      while !isStopped {
        for (index, file) in states.files.enumerated() {
          if isStopped { return }
          if LightPgm.skips(index: index, dropEvery: states.dropEvery, dropOffset: lap) {
            lock.lock()
            dropped += 1
            lock.unlock()
            continue
          }
          guard let data = try? Data(contentsOf: file) else { continue }
          let bytes = [UInt8](data)
          guard let pgm = LightPgm.parse(bytes) else { continue }
          for _ in 0..<states.hold {
            if isStopped { return }
            bytes.withUnsafeBytes { raw in
              guard let base = raw.baseAddress else { return }
              sink.submit(
                plane: base + pgm.offset, length: pgm.width * pgm.height, width: pgm.width, height: pgm.height,
                rowStride: pgm.width, timestampNs: Int64(frame) * Int64(states.intervalMs) * 1_000_000,
                frameNumber: frame, droppedBefore: 0)
            }
            frame &+= 1
            lock.lock()
            submitted += 1
            lock.unlock()
            Thread.sleep(forTimeInterval: Double(states.intervalMs) / 1000)
          }
        }
        lap += 1
        lock.lock()
        laps += 1
        lock.unlock()
      }
    }
  }
#endif
