// Unit tests of the pure part of the camera of Receive by light on iPhone and iPad (Runner/Core/LightCapturePlan.swift,
// lot VQ5-IOS-RX): the format chosen by dimensions and frame rate ranges (3840 x 2160 at 30, else 1920 x 1080 and slow),
// the exposure (8 ms and ISO 110 held to the ranges, else -2 EV), the preview's size, the thermal scale of the page,
// the frame of vqrx_submit_frame written by offsets and handed through an address, the sink closed before the receiver
// goes, the PGM states of the test frame source and the access to Photos. Compiled with that file by run.sh (swiftc,
// no simulator). The tests also read the text of LightCapture.swift and LightReceiveIosApiImpl.swift, whose
// AVFoundation, Photos and UIKit only an iOS build compiles.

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

let f420: UInt32 = 0x3432_3066
let v420: UInt32 = 0x3432_3076
let bgra: UInt32 = 0x4247_5241

func format(
  _ index: Int, _ width: Int32, _ height: Int32, _ pixel: UInt32 = f420, fps: (Double, Double) = (1, 30),
  binned: Bool = false, iso: (Float, Float) = (32, 2000), exposureNs: (Int64, Int64) = (14_000, 500_000_000)
) -> LightFormatInfo {
  LightFormatInfo(
    index: index, width: width, height: height, pixelFormat: pixel, minFps: fps.0, maxFps: fps.1, binned: binned,
    minISO: iso.0, maxISO: iso.1, minExposureNs: exposureNs.0, maxExposureNs: exposureNs.1)
}

test("3840 x 2160 at 30 where offered: full range, not binned, the lowest top rate") {
  let formats = [
    format(0, 1920, 1080), format(1, 3840, 2160, v420), format(2, 3840, 2160, f420, fps: (1, 60)),
    format(3, 3840, 2160, f420, binned: true), format(4, 3840, 2160, f420), format(5, 3840, 2160, bgra),
  ]
  let chosen = LightCapturePlanner.chooseFormat(formats)
  check(chosen?.format.index == 4, "\(String(describing: chosen))")
  check(chosen?.slow == false)
}

test("no 3840 x 2160 at 30: 1920 x 1080 at 30, said slow; nothing else is taken") {
  let formats = [format(0, 3840, 2160, fps: (1, 24)), format(1, 1920, 1080, v420), format(2, 1280, 720)]
  let chosen = LightCapturePlanner.chooseFormat(formats)
  check(chosen?.format.index == 1, "\(String(describing: chosen))")
  check(chosen?.slow == true)
  check(LightCapturePlanner.chooseFormat([format(0, 1280, 720), format(1, 3840, 2160, bgra)]) == nil)
  check(LightCapturePlanner.chooseFormat([format(0, 1920, 1080, fps: (60, 120))]) == nil, "30 not in the range")
}

test("custom exposure: 8 ms and ISO 110, held to the format's ranges and to the frame") {
  let plan = LightCapturePlanner.plan(formats: [format(0, 3840, 2160)], customSupported: true, minBiasEV: -8, maxBiasEV: 8)
  check(plan?.exposure == .manual(durationNs: 8_000_000, iso: 110), "\(String(describing: plan?.exposure))")
  check(plan?.fps == 30)
  check(plan?.frameDurationNs == 33_333_333)
  let narrow = format(0, 3840, 2160, iso: (200, 400), exposureNs: (10_000_000, 20_000_000))
  check(
    LightCapturePlanner.exposure(
      for: narrow, customSupported: true, minBiasEV: -8, maxBiasEV: 8, frameDurationNs: 33_333_333)
      == .manual(durationNs: 10_000_000, iso: 200))
  let long = format(0, 3840, 2160, exposureNs: (40_000_000, 90_000_000))
  check(
    LightCapturePlanner.exposure(
      for: long, customSupported: true, minBiasEV: -8, maxBiasEV: 8, frameDurationNs: 33_333_333)
      == .manual(durationNs: 33_333_333, iso: 110), "never longer than a frame")
}

test("no custom exposure: automatic, biased -2 EV within the device's range, then locked") {
  let plan = LightCapturePlanner.plan(formats: [format(0, 1920, 1080)], customSupported: false, minBiasEV: -8, maxBiasEV: 8)
  check(plan?.exposure == .automatic(biasEV: -2))
  check(plan?.slow == true)
  check(
    LightCapturePlanner.exposure(
      for: format(0, 1920, 1080), customSupported: false, minBiasEV: -1, maxBiasEV: 1, frameDurationNs: 1)
      == .automatic(biasEV: -1))
  check(LightCapturePlanner.lockAfterSeconds == 1.5)
}

test("the preview: the frame's shape, 1280 x 720 at most, even pixels") {
  func size(_ width: Int, _ height: Int) -> String {
    let preview = LightCapturePlanner.previewSize(width: width, height: height)
    return "\(preview.width)x\(preview.height)"
  }
  check(size(3840, 2160) == "1280x720", size(3840, 2160))
  check(size(1920, 1080) == "1280x720")
  check(size(640, 480) == "640x480")
  let odd = LightCapturePlanner.previewSize(width: 1921, height: 1081)
  check(odd.width % 2 == 0 && odd.height % 2 == 0 && odd.width <= 1280 && odd.height <= 720, "\(odd)")
  check(size(0, 0) == "0x0")
  check(LightCapturePlanner.previewIntervalNs == 66_000_000, "15 a second at most")
}

test("the thermal state on the page's scale: serious and critical are warm, fair is not") {
  check(LightCapturePlanner.thermalLevel(0) == 0)
  check(LightCapturePlanner.thermalLevel(1) == 1)
  check(LightCapturePlanner.thermalLevel(2) == 3)
  check(LightCapturePlanner.thermalLevel(3) == 4)
  check(LightCapturePlanner.thermalLevel(9) == -1)
}

test("vqrx_frame written at the offsets of vorqalux.h, the plane borrowed") {
  check(LightFrameLayout.size == 64)
  let frame = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 8)
  defer { frame.deallocate() }
  let plane = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 1)
  defer { plane.deallocate() }
  LightFrameLayout.write(
    into: frame, plane: UnsafeRawPointer(plane), length: 11, width: 4, height: 3, rowStride: 4, timestampNs: -7,
    frameNumber: 9, droppedBefore: 2)
  check(frame.load(fromByteOffset: 0, as: UInt32.self) == 64)
  check(frame.load(fromByteOffset: 4, as: UInt32.self) == 7, "timestamp, frame number and drops present")
  check(frame.load(fromByteOffset: 8, as: UInt32.self) == 4)
  check(frame.load(fromByteOffset: 12, as: UInt32.self) == 3)
  check(frame.load(fromByteOffset: 16, as: UInt32.self) == 1, "VQ_PIXEL_Y8")
  check(frame.load(fromByteOffset: 20, as: UInt32.self) == 4)
  check(frame.load(fromByteOffset: 24, as: UInt.self) == UInt(bitPattern: plane))
  check(frame.load(fromByteOffset: 32, as: UInt.self) == 11)
  check(frame.load(fromByteOffset: 40, as: Int64.self) == -7)
  check(frame.load(fromByteOffset: 48, as: UInt64.self) == 9)
  check(frame.load(fromByteOffset: 56, as: UInt64.self) == 2)
  LightFrameLayout.write(
    into: frame, plane: UnsafeRawPointer(plane), length: 11, width: 4, height: 3, rowStride: 4, timestampNs: 0,
    frameNumber: 0, droppedBefore: 0)
  check(frame.load(fromByteOffset: 4, as: UInt32.self) == 3, "no drops: the bit is clear")
}

// What the fake vqrx_submit_frame saw (a C function cannot capture)
var submittedHandles: [UInt64] = []
var submittedWidths: [UInt32] = []
var submitAnswer: Int32 = 0
let fakeSubmit: LightSubmitFunction = { handle, frame in
  submittedHandles.append(handle)
  submittedWidths.append(frame!.load(fromByteOffset: 8, as: UInt32.self))
  return submitAnswer
}

test("the sink hands frames through the address Dart gave, counts them, and none once closed") {
  let plane = [UInt8](repeating: 9, count: 64)
  let sink = LightFrameSink()
  LightFrameSink.useSubmit(address: 0)
  check(!LightFrameSink.hasSubmit)
  check(!sink.open(handle: 5), "no address: the camera cannot hand its frames")
  let address = Int64(Int(bitPattern: unsafeBitCast(fakeSubmit, to: UnsafeRawPointer.self)))
  LightFrameSink.useSubmit(address: address)
  check(LightFrameSink.hasSubmit)
  check(sink.open(handle: 5))
  func give() -> Int32? {
    plane.withUnsafeBytes { raw in
      sink.submit(
        plane: raw.baseAddress!, length: 64, width: 8, height: 8, rowStride: 8, timestampNs: 1, frameNumber: 1,
        droppedBefore: 0)
    }
  }
  submitAnswer = 0
  check(give() == 0)
  submitAnswer = -9
  check(give() == -9)
  submitAnswer = 3
  check(give() == 3)
  submitAnswer = -6
  check(give() == -6)
  check(submittedHandles == [5, 5, 5, 5])
  check(submittedWidths == [8, 8, 8, 8])
  check(sink.snapshot() == LightFrameCounts(frames: 4, accepted: 2, queueFull: 1, refused: 1), "\(sink.snapshot())")
  sink.close()
  check(!sink.isOpen)
  check(give() == nil, "closed: nothing reaches a receiver Dart may destroy next")
  check(submittedHandles.count == 4)
  check(sink.open(handle: 6))
  check(sink.snapshot() == LightFrameCounts(), "the counts start again at each start")
  LightFrameSink.useSubmit(address: 0)
}

test("the PGM states of the test frame source, and the state left out at another place each lap") {
  let header = Array("P5\n# a comment\n4 2\n255\n".utf8)
  let parsed = LightPgm.parse(header + [UInt8](repeating: 1, count: 8))
  check(parsed?.width == 4 && parsed?.height == 2 && parsed?.offset == header.count, "\(String(describing: parsed))")
  check(LightPgm.parse(Array("P5 4 2 255\n".utf8) + [1, 2, 3]) == nil, "too short")
  check(LightPgm.parse(Array("P2 4 2 255\n".utf8) + [UInt8](repeating: 1, count: 8)) == nil, "not P5")
  check(LightPgm.parse(Array("P5 4 2 65535\n".utf8) + [UInt8](repeating: 1, count: 16)) == nil, "not 8 bits")
  check(!LightPgm.skips(index: 3, dropEvery: 0, dropOffset: 0))
  let lap0 = (0..<20).filter { LightPgm.skips(index: $0, dropEvery: 10, dropOffset: 0) }
  let lap1 = (0..<20).filter { LightPgm.skips(index: $0, dropEvery: 10, dropOffset: 1) }
  check(lap0 == [0, 10] && lap1 == [1, 11], "\(lap0) \(lap1)")
}

test("the access to Photos: full, limited, add-only, never asked, refused") {
  // PHAuthorizationStatus: notDetermined 0, restricted 1, denied 2, authorized 3, limited 4
  check(LightPhotosRule.access(readWrite: 3, addOnly: 3) == 0)
  check(LightPhotosRule.access(readWrite: 4, addOnly: 3) == 1)
  check(LightPhotosRule.access(readWrite: 2, addOnly: 3) == 2)
  check(LightPhotosRule.access(readWrite: 0, addOnly: 3) == 2, "add only given: nothing to ask")
  check(LightPhotosRule.access(readWrite: 0, addOnly: 0) == 3)
  check(LightPhotosRule.access(readWrite: 2, addOnly: 2) == 4)
  check(LightPhotosRule.access(readWrite: 1, addOnly: 0) == 4, "restricted")
}

let arguments = CommandLine.arguments
func source(_ index: Int) -> String {
  guard arguments.count > index, let text = try? String(contentsOfFile: arguments[index], encoding: .utf8) else {
    return ""
  }
  return text
}

test("the camera: the back wide camera, 420 full range, late frames dropped, the library before the preview") {
  let capture = source(1)
  check(!capture.isEmpty, "LightCapture.swift given as the first argument")
  check(capture.contains("AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)"))
  check(capture.contains("output.alwaysDiscardsLateVideoFrames = true"))
  check(capture.contains("kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: choice.format.pixelFormat)"))
  check(capture.contains("output.setSampleBufferDelegate(self, queue: frameQueue)"))
  check(capture.contains("CVPixelBufferGetBaseAddressOfPlane(pixels, 0)"))
  check(capture.contains("CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)"))
  let submit = capture.range(of: "sink.submit(")
  let preview = capture.range(of: "offerPreview(pixels")
  check(submit != nil && preview != nil && submit!.lowerBound < preview!.lowerBound, "the frame goes first")
  check(capture.contains("previewQueue.async"), "the preview is made off the frames' queue")
  // stop: the sink closed first, then the frames in flight drained before Dart destroys its receiver
  let stop = capture.range(of: "func stop(completion:")
  check(stop != nil)
  if let stop {
    let body = String(capture[stop.lowerBound...].prefix(900))
    check(body.contains("sink.close()"))
    check(body.contains("self.frameQueue.sync {}"))
  }
  check(capture.contains("case .some(.videoDeviceNotAvailableInBackground):"), "the background is the page's own")
  check(capture.contains("ProcessInfo.processInfo.thermalState"))
  check(capture.contains("#if DEBUG"), "the test frame source is in debug builds only")
}

test("the landing: Photos with an album only with full access, Save to Files as a copy, Documents never shared") {
  let api = source(2)
  check(!api.isEmpty, "LightReceiveIosApiImpl.swift given as the second argument")
  check(api.contains("PHPhotoLibrary.requestAuthorization(for: .readWrite)"), "the backup's kind of prompt")
  check(api.contains("LightReceiveIosApiImpl.access() == .full"))
  check(api.contains("UIDocumentPickerViewController(forExporting: [URL(fileURLWithPath: path)], asCopy: true)"))
  check(api.contains("volumeAvailableCapacityForImportantUsageKey"), "DiskSpace E174.1 of the privacy manifest")
  check(!api.contains("UIFileSharingEnabled = "), "never set")
}

for (name, body) in tests {
  currentTest = name
  body()
}
print("\(tests.count) tests, \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
