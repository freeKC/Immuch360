// Unit tests of the pure Foundation code of Runner/Core that iOS alone runs: the lines of the 360° player kept for the
// log the app exports (NativeLog.swift) and the copy of a file picked in the document picker (PickedFileCopy.swift),
// compiled with this file by run.sh (swiftc, no simulator, no Xcode project target). On macOS with Xcode, or anywhere
// a Swift toolchain with Foundation is installed.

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

/// A folder of its own in the temporary files, for one test
func scratch(_ name: String) -> URL {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("core-tests-\(name)-\(UUID().uuidString)")
  try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

/// What a sink got, from any thread
final class Received: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [NativeLogLines.Line] = []

  func add(_ line: NativeLogLines.Line) {
    lock.lock()
    lines.append(line)
    lock.unlock()
  }

  var all: [NativeLogLines.Line] {
    lock.lock()
    defer { lock.unlock() }
    return lines
  }
}

// MARK: - NativeLog

test("the lines wait for Flutter, in order, then go to it as they come") {
  let log = NativeLogLines()
  log.add(.init(kind: "player", warning: false, text: "RawStitch: low tier, 25.00 fps"))
  log.add(.init(kind: "player", warning: true, text: "Cannot play the 360° video: no stitched frame"))
  let received = Received()
  let waited = log.listen { received.add($0) }
  check(waited.map(\.text) == ["RawStitch: low tier, 25.00 fps", "Cannot play the 360° video: no stitched frame"],
    "\(waited)")
  check(received.all.isEmpty, "the lines that waited are given once, by listen")
  log.add(.init(kind: "player", warning: false, text: "RawStitch: enabled lens track 1"))
  check(received.all.map(\.text) == ["RawStitch: enabled lens track 1"], "\(received.all)")
  // Taken once: a second listen gives nothing that went to the sink
  check(log.listen { received.add($0) }.isEmpty)
}

test("without Flutter the last lines are kept, the oldest go first") {
  let log = NativeLogLines()
  for index in 0..<(NativeLogLines.maxPending + 25) {
    log.add(.init(kind: "player", warning: false, text: "line \(index)"))
  }
  let waited = log.listen(nil)
  check(waited.count == NativeLogLines.maxPending, "\(waited.count)")
  check(waited.first?.text == "line 25", "\(String(describing: waited.first))")
  check(waited.last?.text == "line \(NativeLogLines.maxPending + 24)")
  // Without a sink the lines are kept again
  log.add(.init(kind: "player", warning: true, text: "kept"))
  check(log.listen(nil).map(\.text) == ["kept"])
}

test("a line is the report Flutter reads: kind, level and text") {
  let warning = NativeLogLines.Line(kind: "player", warning: true, text: "RawStitch: switching to transcoded").report
  check(warning["kind"] as? String == "player")
  check(warning["level"] as? String == "warning")
  check(warning["text"] as? String == "RawStitch: switching to transcoded")
  let info = NativeLogLines.Line(kind: "player", warning: false, text: "x").report
  check(info["level"] as? String == "info")
  check(info.count == 3, "\(info)")
}

test("a line of the 360° player is kept for the log, a failure as a warning") {
  _ = NativeLog.lines.listen(nil)
  NativeLog.player("RawStitch: direct, 2 source(s), output 2880x1440")
  NativeLog.player("Cannot play the 360° video: no stitched frame", warning: true)
  let waited = NativeLog.lines.listen(nil)
  check(waited == [
    .init(kind: "player", warning: false, text: "RawStitch: direct, 2 source(s), output 2880x1440"),
    .init(kind: "player", warning: true, text: "Cannot play the 360° video: no stitched frame"),
  ], "\(waited)")
}

test("lines from several threads all arrive") {
  let log = NativeLogLines()
  let received = Received()
  _ = log.listen { received.add($0) }
  DispatchQueue.concurrentPerform(iterations: 500) { index in
    log.add(.init(kind: "player", warning: false, text: "\(index)"))
  }
  check(Set(received.all.map(\.text)).count == 500, "\(received.all.count)")
}

// MARK: - PickedFileCopy

test("a picked file gets a name safe for a path") {
  check(PickedFileCopy.safeName("immuch360-settings-2026-12-17.json") == "immuch360-settings-2026-12-17.json")
  check(PickedFileCopy.safeName("a/b\\c:d.json") == "a_b_c_d.json")
  check(PickedFileCopy.safeName("line\nbreak\u{7}.json") == "line_break_.json")
  check(PickedFileCopy.safeName("  ..hidden.json ") == "hidden.json")
  check(PickedFileCopy.safeName(nil) == "file")
  check(PickedFileCopy.safeName(" . ") == "file")
  let long = String(repeating: "é", count: 200) + ".json"
  let safe = PickedFileCopy.safeName(long)
  check(safe.count == PickedFileCopy.maxName, "\(safe.count)")
  check(safe.hasSuffix(".json"), safe)
  // An extension longer than 9 characters is not one
  let noExtension = PickedFileCopy.safeName(String(repeating: "a", count: 130) + ".averylongext")
  check(noExtension.count == PickedFileCopy.maxName && !noExtension.contains("."), noExtension)
}

test("the copy goes into its folder, emptied first, with its size") {
  let base = scratch("copy")
  let source = base.appendingPathComponent("immuch360-settings-2026-12-17.json")
  let text = #"{"format":"immuch360-settings","version":1}"#
  try? text.write(to: source, atomically: true, encoding: .utf8)
  let folder = base.appendingPathComponent("settings_file", isDirectory: true)
  try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  try? "old".write(to: folder.appendingPathComponent("older.json"), atomically: true, encoding: .utf8)
  do {
    let copied = try PickedFileCopy.copy(source, into: base, folder: "settings_file", maxBytes: 4 * 1024 * 1024)
    check(copied.name == "immuch360-settings-2026-12-17.json", copied.name)
    check(copied.size == Int64(text.utf8.count), "\(copied.size)")
    check(copied.path == folder.appendingPathComponent(copied.name).path, copied.path)
    check((try? String(contentsOfFile: copied.path, encoding: .utf8)) == text)
    let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    check(left == [copied.name], "the folder holds the copy only: \(left)")
    // The file the user keeps is not touched
    check(FileManager.default.fileExists(atPath: source.path))
  } catch {
    check(false, "\(error)")
  }
  try? FileManager.default.removeItem(at: base)
}

test("a file over the limit is refused, one at the limit is copied") {
  let base = scratch("limit")
  let source = base.appendingPathComponent("big.json")
  try? Data(repeating: 0x20, count: 1000).write(to: source)
  do {
    _ = try PickedFileCopy.copy(source, into: base, folder: "settings_file", maxBytes: 999)
    check(false, "a file of 1000 bytes passed a limit of 999")
  } catch let failure as PickedFileCopy.Failure {
    check(failure == .tooLarge)
  } catch {
    check(false, "\(error)")
  }
  check(!FileManager.default.fileExists(atPath: base.appendingPathComponent("settings_file/big.json").path))
  check((try? PickedFileCopy.copy(source, into: base, folder: "settings_file", maxBytes: 1000))?.size == 1000)
  try? FileManager.default.removeItem(at: base)
}

test("a file that cannot be read gives the error of the file system") {
  let base = scratch("missing")
  do {
    _ = try PickedFileCopy.copy(
      base.appendingPathComponent("gone.json"), into: base, folder: "settings_file", maxBytes: 100)
    check(false, "a missing file was copied")
  } catch let failure as PickedFileCopy.Failure {
    check(false, "not a size: \(failure)")
  } catch {
    check(true)
  }
  try? FileManager.default.removeItem(at: base)
}

// MARK: - DocumentPickerChannel

test("a picker closed by a swipe down answers Flutter, so that the next Choose a file opens it again") {
  let arguments = CommandLine.arguments
  guard arguments.count >= 2, let channel = try? String(contentsOfFile: arguments[1], encoding: .utf8) else {
    check(false, "run.sh passes the path of DocumentPickerChannel.swift")
    return
  }
  // The sheet of the picker closes without documentPickerWasCancelled when it is pulled down: without an answer the
  // call stays pending and every later one is refused as busy
  check(channel.contains("UIAdaptivePresentationControllerDelegate"), "the channel hears the sheet close")
  check(channel.contains("picker.presentationController?.delegate = self"), "the picker's sheet tells the channel")
  check(channel.contains("func presentationControllerDidDismiss("), "a dismissed sheet answers nil")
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
