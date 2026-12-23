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
 * Modified for Immuch360 (December 2026): the capture values and the choice of the format and of the exposure come
 * from VORQALUX's iPhone receiver, snapshot 54 (654753d8d6), apps/ios/VORQALUX/Logic/CameraPlan.swift and
 * Receive/CameraController.swift, rewritten in English; the frame of vqrx_submit_frame from crates/capi/include/
 * vorqalux.h of the pin (ABI 3.0). Added: the size of the preview, the thermal scale of the page, the frame laid out
 * by offsets for a call through an address, the PGM states of the simulator's test frame source.
 */

import Foundation

/// A format the camera offers, copied from AVCaptureDevice.Format (no AVFoundation here: the choice is tested without a
/// camera, SwiftTests/light_receive)
struct LightFormatInfo: Equatable {
  let index: Int
  let width: Int32
  let height: Int32
  /// The FourCC of its pixel format ("420f", "420v"...)
  let pixelFormat: UInt32
  let minFps: Double
  let maxFps: Double
  let binned: Bool
  let minISO: Float
  let maxISO: Float
  let minExposureNs: Int64
  let maxExposureNs: Int64
}

/// The exposure asked of the camera
enum LightExposurePlan: Equatable {
  /// Duration and ISO set by hand (AVCaptureDevice's custom mode)
  case manual(durationNs: Int64, iso: Float)
  /// Automatic exposure biased by [biasEV], then locked once focus and white balance lock
  case automatic(biasEV: Float)
}

/// What the camera of Receive by light films with
struct LightCaptureChoice: Equatable {
  let format: LightFormatInfo
  let fps: Double
  /// Not 3840 x 2160 at 30 frames a second: the page says to come closer
  let slow: Bool
  let exposure: LightExposurePlan
  var frameDurationNs: Int64 { Int64((1_000_000_000 / fps).rounded()) }
}

enum LightCapturePlanner {
  /// kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ("420f") and VideoRange ("420v")
  static let fullRange: UInt32 = 0x3432_3066
  static let videoRange: UInt32 = 0x3432_3076
  /// 3840 x 2160 where offered, else 1920 x 1080 (then slow)
  static let sizes: [(Int32, Int32)] = [(3840, 2160), (1920, 1080)]
  static let fps = 30.0
  static let exposureNs: Int64 = 8_000_000
  static let iso: Float = 110
  /// The sending screen is brighter than the scene: -2 EV shortens the exposure and keeps its light cells unclipped
  static let fallbackBiasEV: Float = -2
  /// Focus and white balance measured that long, then locked (and the exposure, when automatic)
  static let lockAfterSeconds = 1.5
  /// The largest preview the page gets: it is blurred and darkened by default, a small one is enough
  static let previewMax = (width: 1280, height: 720)
  /// One preview image at most every so many nanoseconds (15 a second): the frames of the library come first
  static let previewIntervalNs: Int64 = 66_000_000

  /// The format: 3840 x 2160, else 1920 x 1080, bi-planar 420 with 30 frames a second in its ranges; on a tie, full
  /// range first, not binned, then the lowest top rate. Chosen by dimensions and frame rate ranges, never by a preset:
  /// the formats differ from one model to another
  static func chooseFormat(_ formats: [LightFormatInfo]) -> (format: LightFormatInfo, slow: Bool)? {
    for (rank, size) in sizes.enumerated() {
      let usable = formats.filter {
        $0.width == size.0 && $0.height == size.1
          && ($0.pixelFormat == fullRange || $0.pixelFormat == videoRange)
          && $0.maxFps >= fps - 0.01 && $0.minFps <= fps + 0.01
      }
      if let best = usable.min(by: better) { return (best, rank > 0) }
    }
    return nil
  }

  private static func better(_ a: LightFormatInfo, _ b: LightFormatInfo) -> Bool {
    let fullA = a.pixelFormat == fullRange
    let fullB = b.pixelFormat == fullRange
    if fullA != fullB { return fullA }
    if a.binned != b.binned { return !a.binned }
    if a.maxFps != b.maxFps { return a.maxFps < b.maxFps }
    return a.index < b.index
  }

  /// 8 ms and ISO 110 held to the format's ranges (and the duration to the frame's) when custom exposure is offered;
  /// else automatic exposure biased by -2 EV, held to the device's bias range
  static func exposure(
    for format: LightFormatInfo, customSupported: Bool, minBiasEV: Float, maxBiasEV: Float, frameDurationNs: Int64
  ) -> LightExposurePlan {
    if customSupported && format.maxExposureNs > 0 && format.maxISO > 0 {
      var duration = min(max(exposureNs, format.minExposureNs), format.maxExposureNs)
      duration = min(duration, frameDurationNs)
      let chosenIso = min(max(iso, format.minISO), format.maxISO)
      return .manual(durationNs: duration, iso: chosenIso)
    }
    return .automatic(biasEV: min(max(fallbackBiasEV, minBiasEV), maxBiasEV))
  }

  static func plan(formats: [LightFormatInfo], customSupported: Bool, minBiasEV: Float, maxBiasEV: Float)
    -> LightCaptureChoice?
  {
    guard let chosen = chooseFormat(formats) else { return nil }
    let frame = Int64((1_000_000_000 / fps).rounded())
    return LightCaptureChoice(
      format: chosen.format, fps: fps, slow: chosen.slow,
      exposure: exposure(
        for: chosen.format, customSupported: customSupported, minBiasEV: minBiasEV, maxBiasEV: maxBiasEV,
        frameDurationNs: frame))
  }

  /// The preview of a [width] x [height] frame: the same shape, at most [previewMax], in even pixels
  static func previewSize(width: Int, height: Int) -> (width: Int, height: Int) {
    guard width > 0, height > 0 else { return (0, 0) }
    let scale = min(1.0, min(Double(previewMax.width) / Double(width), Double(previewMax.height) / Double(height)))
    let w = max(2, Int((Double(width) * scale).rounded()) & ~1)
    let h = max(2, Int((Double(height) * scale).rounded()) & ~1)
    return (w, h)
  }

  /// ProcessInfo.ThermalState (nominal 0, fair 1, serious 2, critical 3) on the scale of the page, Android's
  /// PowerManager (none 0, light 1, moderate 2, severe 3, critical 4): serious and critical say the phone is warm (the
  /// page from 2), fair does not (iOS takes no action there)
  static func thermalLevel(_ state: Int) -> Int64 {
    switch state {
    case 0: return 0
    case 1: return 1
    case 2: return 3
    case 3: return 4
    default: return -1
    }
  }
}

/// vqrx_frame of vorqalux.h (ABI 3.0), laid out by offsets for a call through an address: Swift never imports the
/// library's header nor links its symbols
enum LightFrameLayout {
  static let size = 64
  static let alignment = 8
  static let structSize = 0
  static let present = 4
  static let width = 8
  static let height = 12
  static let pixelFormat = 16
  static let rowStride = 20
  static let data = 24
  static let length = 32
  static let timestampNs = 40
  static let frameNumber = 48
  static let droppedBefore = 56

  /// VQ_PIXEL_Y8, and the bits of VQRX_FRAME_HAS_*
  static let pixelY8: UInt32 = 1
  static let hasTimestamp: UInt32 = 1
  static let hasFrameNumber: UInt32 = 2
  static let hasDroppedBefore: UInt32 = 4

  /// VQ_OK, VQ_SKIPPED, VQ_E_PAUSED, VQ_E_QUEUE_FULL
  static let ok: Int32 = 0
  static let skipped: Int32 = 3
  static let paused: Int32 = -5
  static let queueFull: Int32 = -9

  /// Writes one frame of a luminance plane at [into] (at least [size] bytes, [alignment] aligned)
  static func write(
    into frame: UnsafeMutableRawPointer, plane: UnsafeRawPointer, length: Int, width: Int, height: Int, rowStride: Int,
    timestampNs: Int64, frameNumber: UInt64, droppedBefore: UInt64
  ) {
    var flags = hasTimestamp | hasFrameNumber
    if droppedBefore > 0 { flags |= hasDroppedBefore }
    frame.storeBytes(of: UInt32(size), toByteOffset: structSize, as: UInt32.self)
    frame.storeBytes(of: flags, toByteOffset: present, as: UInt32.self)
    frame.storeBytes(of: UInt32(width), toByteOffset: LightFrameLayout.width, as: UInt32.self)
    frame.storeBytes(of: UInt32(height), toByteOffset: LightFrameLayout.height, as: UInt32.self)
    frame.storeBytes(of: pixelY8, toByteOffset: pixelFormat, as: UInt32.self)
    frame.storeBytes(of: UInt32(rowStride), toByteOffset: LightFrameLayout.rowStride, as: UInt32.self)
    frame.storeBytes(of: UInt(bitPattern: plane), toByteOffset: data, as: UInt.self)
    frame.storeBytes(of: UInt(length), toByteOffset: LightFrameLayout.length, as: UInt.self)
    frame.storeBytes(of: timestampNs, toByteOffset: LightFrameLayout.timestampNs, as: Int64.self)
    frame.storeBytes(of: frameNumber, toByteOffset: LightFrameLayout.frameNumber, as: UInt64.self)
    frame.storeBytes(of: droppedBefore, toByteOffset: LightFrameLayout.droppedBefore, as: UInt64.self)
  }
}

/// vq_status vqrx_submit_frame(vqrx_receiver h, const vqrx_frame *frame)
typealias LightSubmitFunction = @convention(c) (UInt64, UnsafeRawPointer?) -> Int32

/// What a sink handed to the library
struct LightFrameCounts: Equatable {
  var frames: Int64 = 0
  var accepted: Int64 = 0
  var queueFull: Int64 = 0
  var refused: Int64 = 0
}

/// The one way frames reach the library on iOS, for the camera and for the test frame source alike: the receiver's
/// handle Dart gave (open) and the address of vqrx_submit_frame (LightFrameSink.useSubmit); frames are handed under a
/// lock, so that once close() returns none reaches a receiver Dart may destroy next (the session stops the camera
/// before it destroys its receiver)
final class LightFrameSink {
  private static let addressLock = NSLock()
  private static var submitFunction: LightSubmitFunction?

  /// The address Dart gave (Native.addressOf of vqrx_submit_frame); 0 forgets it
  static func useSubmit(address: Int64) {
    addressLock.lock()
    defer { addressLock.unlock() }
    guard let raw = UnsafeRawPointer(bitPattern: Int(truncatingIfNeeded: address)) else {
      submitFunction = nil
      return
    }
    submitFunction = unsafeBitCast(raw, to: LightSubmitFunction.self)
  }

  static var hasSubmit: Bool {
    addressLock.lock()
    defer { addressLock.unlock() }
    return submitFunction != nil
  }

  private let lock = NSLock()
  private var handle: UInt64?
  private var function: LightSubmitFunction?
  private var counts = LightFrameCounts()
  private let frame = UnsafeMutableRawPointer.allocate(
    byteCount: LightFrameLayout.size, alignment: LightFrameLayout.alignment)

  deinit { frame.deallocate() }

  /// Frames go to the receiver [handle] from now on; false when Dart gave no address
  func open(handle: UInt64) -> Bool {
    LightFrameSink.addressLock.lock()
    let submit = LightFrameSink.submitFunction
    LightFrameSink.addressLock.unlock()
    lock.lock()
    defer { lock.unlock() }
    guard let submit else { return false }
    self.handle = handle
    function = submit
    counts = LightFrameCounts()
    return true
  }

  /// No frame reaches the receiver once this returns
  func close() {
    lock.lock()
    handle = nil
    function = nil
    lock.unlock()
  }

  var isOpen: Bool {
    lock.lock()
    defer { lock.unlock() }
    return handle != nil
  }

  func snapshot() -> LightFrameCounts {
    lock.lock()
    defer { lock.unlock() }
    return counts
  }

  /// Hands one luminance plane to the library, which copies it and returns at once: its status, nil when closed
  @discardableResult
  func submit(
    plane: UnsafeRawPointer, length: Int, width: Int, height: Int, rowStride: Int, timestampNs: Int64,
    frameNumber: UInt64, droppedBefore: UInt64
  ) -> Int32? {
    lock.lock()
    defer { lock.unlock() }
    guard let handle, let function else { return nil }
    LightFrameLayout.write(
      into: frame, plane: plane, length: length, width: width, height: height, rowStride: rowStride,
      timestampNs: timestampNs, frameNumber: frameNumber, droppedBefore: droppedBefore)
    let status = function(handle, UnsafeRawPointer(frame))
    counts.frames += 1
    switch status {
    case LightFrameLayout.ok, LightFrameLayout.skipped: counts.accepted += 1
    case LightFrameLayout.queueFull: counts.queueFull += 1
    default: counts.refused += 1
    }
    return status
  }
}

/// A PGM state (P5, 8 bits) of the test frame source: its size and where its pixels start
enum LightPgm {
  static func parse(_ bytes: [UInt8]) -> (width: Int, height: Int, offset: Int)? {
    var fields: [String] = []
    var at = 0
    func space(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0a || byte == 0x0d || byte == 0x09 }
    while fields.count < 4 {
      while at < bytes.count && space(bytes[at]) { at += 1 }
      if at < bytes.count && bytes[at] == 0x23 {
        // A comment line
        while at < bytes.count && bytes[at] != 0x0a { at += 1 }
        continue
      }
      let start = at
      while at < bytes.count && !space(bytes[at]) { at += 1 }
      guard at > start else { return nil }
      fields.append(String(decoding: bytes[start..<at], as: UTF8.self))
    }
    guard fields[0] == "P5", let width = Int(fields[1]), let height = Int(fields[2]), fields[3] == "255",
      width >= 2, height >= 2, at < bytes.count
    else { return nil }
    let offset = at + 1
    guard bytes.count >= offset + width * height else { return nil }
    return (width, height, offset)
  }

  /// Whether the state [index] of a lap is left out: one in [dropEvery], the first at [dropOffset] (0 keeps them all)
  static func skips(index: Int, dropEvery: Int, dropOffset: Int) -> Bool {
    guard dropEvery > 0 else { return false }
    return index % dropEvery == ((dropOffset % dropEvery) + dropEvery) % dropEvery
  }
}

/// Photos' authorization status (PHAuthorizationStatus: notDetermined 0, restricted 1, denied 2, authorized 3, limited
/// 4) of read and write and of add only, as the access the page works with (LightPhotosAccess of
/// light_receive_ios_api.dart: full 0, limited 1, addOnly 2, notDetermined 3, denied 4)
enum LightPhotosRule {
  static func access(readWrite: Int, addOnly: Int) -> Int {
    switch readWrite {
    case 3: return 0
    case 4: return 1
    default: break
    }
    if addOnly == 3 { return 2 }
    if readWrite == 0 { return 3 }
    return 4
  }
}
