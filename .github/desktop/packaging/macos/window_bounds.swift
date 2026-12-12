// The bounds and the number of the largest normal window of a process and the bounds of the main display, in points of
// the global display space (origin at the top left of the main display), as JSON: what
// .github/desktop/packaging/macos/sphere_shots.py needs to capture that window alone (screencapture -l <number>) and
// to find the video of integration_test/desktop_spherical_macos_test.dart in it. CGWindowList gives the bounds, the
// number and the owner of a window without the Screen Recording permission (its name needs it).
//   xcrun swiftc -O -o window_bounds window_bounds.swift && ./window_bounds <pid>

import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else {
  FileHandle.standardError.write("usage: window_bounds <pid>\n".data(using: .utf8)!)
  exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
  as? [[String: Any]] ?? []
var best: CGRect?
var bestNumber: Int?
for window in windows {
  guard (window[kCGWindowOwnerPID as String] as? Int32) == pid, (window[kCGWindowLayer as String] as? Int) == 0,
    let bounds = window[kCGWindowBounds as String] as? NSDictionary,
    let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
  else { continue }
  if best == nil || rect.width * rect.height > best!.width * best!.height {
    best = rect
    bestNumber = window[kCGWindowNumber as String] as? Int
  }
}
let display = CGDisplayBounds(CGMainDisplayID())
var answer: [String: Any] = [
  "pid": Int(pid),
  "windows": windows.count,
  "display": ["x": display.origin.x, "y": display.origin.y, "width": display.width, "height": display.height],
  "displayPixels": ["width": CGDisplayPixelsWide(CGMainDisplayID()), "height": CGDisplayPixelsHigh(CGMainDisplayID())],
]
if let best {
  answer["window"] = ["x": best.origin.x, "y": best.origin.y, "width": best.width, "height": best.height]
  if let bestNumber {
    answer["windowNumber"] = bestNumber
  }
}
let data = try JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])
print(String(data: data, encoding: .utf8)!)
exit(best == nil ? 1 : 0)
