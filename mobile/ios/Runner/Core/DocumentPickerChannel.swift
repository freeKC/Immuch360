import Flutter
import UIKit
import UniformTypeIdentifiers

/// The document picker of iOS for a file the app reads once, Restore of the settings file (IosDocumentPicker in
/// lib/providers/settings_file/settings_file_io.dart): on "pickFile", with the "folder" of the app's temporary files to
/// copy it into and its "maxBytes", the picker opens on the Files app, its iCloud Drive and the other places it lists.
/// The file picked is copied there (PickedFileCopy) and Flutter gets its "path", "name" and "size"; nil when the user
/// goes back. The errors are those of DocumentTreeApi.pickFile on Android: "too_large", "busy" (a picker is open
/// already), "no_picker" (nothing to show it from), "failed". The app's engine only: the picker needs a scene.
final class DocumentPickerChannel: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  static let name = "immuch360/document_picker"

  /// The one picker of the app's engine
  private static var shared: DocumentPickerChannel?

  private var pending: (result: FlutterResult, folder: String, maxBytes: Int64)?

  static func register(messenger: FlutterBinaryMessenger) {
    let picker = DocumentPickerChannel()
    shared = picker
    FlutterMethodChannel(name: name, binaryMessenger: messenger).setMethodCallHandler { call, result in
      picker.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "pickFile" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let arguments = call.arguments as? [String: Any]
    let folder = arguments?["folder"] as? String ?? "picked"
    let maxBytes = (arguments?["maxBytes"] as? NSNumber)?.int64Value ?? Int64.max
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "The file picker is open already", details: nil))
      return
    }
    guard let presenter = Self.topViewController(), !presenter.isBeingPresented, !presenter.isBeingDismissed else {
      result(FlutterError(code: "no_picker", message: "Nothing to show the file picker from", details: nil))
      return
    }
    // A copy of the file: no access to keep to the place it comes from. JSON first, any text too (a settings file a
    // mail or a chat app renamed)
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .text], asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    // Its sheet pulled down closes it without documentPickerWasCancelled: see presentationControllerDidDismiss
    picker.presentationController?.delegate = self
    pending = (result: result, folder: folder, maxBytes: maxBytes)
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let pending else { return }
    self.pending = nil
    guard let url = urls.first else {
      pending.result(nil)
      return
    }
    // The copy the picker made for the app goes once read
    defer { try? FileManager.default.removeItem(at: url) }
    do {
      let copied = try PickedFileCopy.copy(
        url, into: FileManager.default.temporaryDirectory, folder: pending.folder, maxBytes: pending.maxBytes)
      pending.result(["path": copied.path, "name": copied.name, "size": copied.size])
    } catch PickedFileCopy.Failure.tooLarge {
      pending.result(
        FlutterError(code: "too_large", message: "The file is larger than \(pending.maxBytes) bytes", details: nil))
    } catch {
      pending.result(FlutterError(code: "failed", message: "\(error)", details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard let pending else { return }
    self.pending = nil
    pending.result(nil)
  }

  /// The sheet of the picker pulled down: as Cancel, else the call would stay pending and every later one be busy
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard let pending else { return }
    self.pending = nil
    pending.result(nil)
  }

  private static func topViewController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}
