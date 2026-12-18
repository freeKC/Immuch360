import Cocoa
import CoreGraphics

// Immuch360 (patch 14): what the display of the app's window says of its scale, for the light transfer, whose page must
// be drawn pixel for pixel. In a scaled "looks like" mode that is not the panel's own, the window is drawn at 2x and
// the WindowServer resamples it to the panel: the pixel width of the current mode (its backing size) differs from the
// pixel width of the mode the system flags as native. The app compares the two (lib/domain/services/light_send).
enum DisplayScale {
  /// kDisplayModeNativeFlag of IOKit's graphics types
  private static let nativeFlag: UInt32 = 0x0200_0000

  static func reading() -> [String: Any] {
    var answer: [String: Any] = ["system": "macos"]
    let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main
    guard let screen = screen,
          let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    else {
      return answer
    }
    let display = CGDirectDisplayID(number.uint32Value)
    answer["backingScale"] = Double(screen.backingScaleFactor)
    answer["pointWidth"] = Int(screen.frame.width)
    answer["pointHeight"] = Int(screen.frame.height)
    if let mode = CGDisplayCopyDisplayMode(display) {
      answer["pixelWidth"] = mode.pixelWidth
      answer["pixelHeight"] = mode.pixelHeight
      answer["modeWidth"] = mode.width
      answer["modeHeight"] = mode.height
    }
    let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
    if let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] {
      let native = modes.first { ($0.ioFlags & nativeFlag) != 0 }
      ?? modes.max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
      if let native = native {
        answer["nativeWidth"] = native.pixelWidth
        answer["nativeHeight"] = native.pixelHeight
        answer["nativeFlagged"] = (native.ioFlags & nativeFlag) != 0
      }
    }
    return answer
  }
}
