import CryptoKit
import Foundation
import Photos
import UIKit

/// What Receive by light needs on iPhone and iPad beside its camera (lot VQ5-IOS-RX, pigeon/light_receive_ios_api.dart):
/// the address of vqrx_submit_frame for the camera's sink, the free space of the store, Photos at the access the app
/// already has, the "Save to Files" sheet (a copy, UIDocumentPickerViewController for exporting) and the share sheet
/// for a file kept in the app; in debug builds, the test frame source and what a simulator run reads back. The app
/// never opens a received file that is not a photo or a video, and never shares its Documents folder
/// (UIFileSharingEnabled and LSSupportsOpeningDocumentsInPlace are never set: the database is there on phones).
/// Pigeon calls it on the main thread.
final class LightReceiveIosApiImpl: NSObject, LightReceiveIosApi, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  private let capture: LightCapture
  private var pendingFiles: ((Result<Bool, Error>) -> Void)?

  init(capture: LightCapture) {
    self.capture = capture
    super.init()
  }

  func useSubmitFunction(address: Int64) throws {
    LightFrameSink.useSubmit(address: address)
  }

  func freeBytes(path: String) throws -> Int64 {
    // DiskSpace E174.1 of the privacy manifest: whether the file can be written before Receive
    let url = URL(fileURLWithPath: path)
    guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
      let free = values.volumeAvailableCapacityForImportantUsage
    else { return -1 }
    return free
  }

  // MARK: Photos

  private static func access() -> LightPhotosAccess {
    let readWrite = PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue
    let addOnly = PHPhotoLibrary.authorizationStatus(for: .addOnly).rawValue
    return LightPhotosAccess(rawValue: LightPhotosRule.access(readWrite: readWrite, addOnly: addOnly)) ?? .denied
  }

  func photosAccess() throws -> LightPhotosAccess {
    LightReceiveIosApiImpl.access()
  }

  func requestPhotosAccess(completion: @escaping (Result<LightPhotosAccess, Error>) -> Void) {
    guard LightReceiveIosApiImpl.access() == .notDetermined else {
      completion(.success(LightReceiveIosApiImpl.access()))
      return
    }
    // Read and write, as the backup asks it (NSPhotoLibraryUsageDescription): no new kind of prompt
    PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
      DispatchQueue.main.async { completion(.success(LightReceiveIosApiImpl.access())) }
    }
  }

  func saveToPhotos(
    path: String, video: Bool, album: String?, completion: @escaping (Result<LightPhotosSaved, Error>) -> Void
  ) {
    let url = URL(fileURLWithPath: path)
    // An album only with full access: add-only cannot find or make one, limited finds none
    let collection = album.flatMap { title in
      LightReceiveIosApiImpl.access() == .full ? LightReceiveIosApiImpl.album(titled: title) : nil
    }
    var identifier: String?
    var inAlbum = false
    PHPhotoLibrary.shared().performChanges({
      let options = PHAssetResourceCreationOptions()
      options.shouldMoveFile = false
      options.originalFilename = url.lastPathComponent
      let request = PHAssetCreationRequest.forAsset()
      request.addResource(with: video ? .video : .photo, fileURL: url, options: options)
      guard let placeholder = request.placeholderForCreatedAsset else { return }
      identifier = placeholder.localIdentifier
      if let title = album, LightReceiveIosApiImpl.access() == .full {
        let change: PHAssetCollectionChangeRequest?
        if let collection {
          change = PHAssetCollectionChangeRequest(for: collection)
        } else {
          change = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
        }
        change?.addAssets([placeholder] as NSArray)
        inAlbum = change != nil
      }
    }) { done, error in
      DispatchQueue.main.async {
        if done, let identifier {
          completion(.success(LightPhotosSaved(assetId: identifier, inAlbum: inAlbum, error: nil)))
        } else {
          let reason = error.map { "\(($0 as NSError).domain) \(($0 as NSError).code): \($0.localizedDescription)" }
          NSLog("LightReceive: Photos did not take the file: \(reason ?? "no reason")")
          completion(.success(LightPhotosSaved(assetId: nil, inAlbum: false, error: reason ?? "not saved")))
        }
      }
    }
  }

  /// The album of that title among the user's albums
  private static func album(titled title: String) -> PHAssetCollection? {
    let options = PHFetchOptions()
    options.predicate = NSPredicate(format: "title = %@", title)
    return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
  }

  // MARK: Save to Files and share

  func saveToFiles(path: String, completion: @escaping (Result<Bool, Error>) -> Void) {
    guard pendingFiles == nil, let presenter = LightReceiveIosApiImpl.presenter() else {
      completion(.success(false))
      return
    }
    let picker = UIDocumentPickerViewController(forExporting: [URL(fileURLWithPath: path)], asCopy: true)
    picker.delegate = self
    picker.presentationController?.delegate = self
    pendingFiles = completion
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishFiles(!urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishFiles(false)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finishFiles(false)
  }

  private func finishFiles(_ saved: Bool) {
    guard let completion = pendingFiles else { return }
    pendingFiles = nil
    completion(.success(saved))
  }

  func share(path: String, completion: @escaping (Result<Bool, Error>) -> Void) {
    guard let presenter = LightReceiveIosApiImpl.presenter() else {
      completion(.success(false))
      return
    }
    let sheet = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
    if let popover = sheet.popoverPresentationController {
      // iPad: the sheet points at the middle of the screen
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
      popover.permittedArrowDirections = []
    }
    sheet.completionWithItemsHandler = { _, completed, _, _ in
      DispatchQueue.main.async { completion(.success(completed)) }
    }
    presenter.present(sheet, animated: true)
  }

  /// The top view controller, when it can present: neither being presented nor dismissed, nothing over it
  private static func presenter() -> UIViewController? {
    guard let top = topViewController(), !top.isBeingPresented, !top.isBeingDismissed,
      top.presentedViewController == nil, top.view.window != nil
    else { return nil }
    return top
  }

  private static func topViewController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  // MARK: debug builds

  func useStates(folder: String, hold: Int64, intervalMs: Int64, dropEvery: Int64) throws {
    #if DEBUG
      if folder.isEmpty {
        capture.useStates(nil)
        return
      }
      guard
        let states = LightStates(
          folder: folder, hold: Int(hold), intervalMs: Int(intervalMs), dropEvery: Int(dropEvery))
      else {
        throw PigeonError(code: "no-states", message: "no PGM state in \(folder)", details: nil)
      }
      capture.useStates(states)
    #else
      throw LightReceiveIosApiImpl.debugOnly
    #endif
  }

  func replayCounts() throws -> LightReplayCounts {
    #if DEBUG
      let counts = capture.replayCounts()
      return LightReplayCounts(laps: counts.laps, submitted: counts.submitted, dropped: counts.dropped)
    #else
      throw LightReceiveIosApiImpl.debugOnly
    #endif
  }

  func readPhoto(assetId: String, completion: @escaping (Result<LightPhotosRead, Error>) -> Void) {
    #if DEBUG
      guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject else {
        completion(.success(LightPhotosRead(found: false, albums: [], sha256: nil, bytes: 0)))
        return
      }
      let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
      var albums: [String] = []
      collections.enumerateObjects { collection, _, _ in albums.append(collection.localizedTitle ?? "") }
      guard let resource = PHAssetResource.assetResources(for: asset).first else {
        completion(.success(LightPhotosRead(found: true, albums: albums, sha256: nil, bytes: 0)))
        return
      }
      var data = Data()
      PHAssetResourceManager.default().requestData(for: resource, options: nil) { chunk in
        data.append(chunk)
      } completionHandler: { error in
        DispatchQueue.main.async {
          if let error {
            NSLog("LightReceive: the photo could not be read back: \(error.localizedDescription)")
          }
          let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
          completion(
            .success(
              LightPhotosRead(
                found: true, albums: albums, sha256: error == nil ? digest : nil, bytes: Int64(data.count))))
        }
      }
    #else
      completion(.failure(LightReceiveIosApiImpl.debugOnly))
    #endif
  }

  func presented() throws -> String? {
    #if DEBUG
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
      let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
      guard let presented = window?.rootViewController?.presentedViewController else { return nil }
      return String(describing: type(of: presented))
    #else
      throw LightReceiveIosApiImpl.debugOnly
    #endif
  }

  func dismissPresented(completion: @escaping (Result<Void, Error>) -> Void) {
    #if DEBUG
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
      let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
      guard let root = window?.rootViewController, root.presentedViewController != nil else {
        completion(.success(()))
        return
      }
      root.dismiss(animated: false) {
        // A sheet dismissed by the app tells no delegate: the call that asked it ends as cancelled
        self.finishFiles(false)
        completion(.success(()))
      }
    #else
      completion(.failure(LightReceiveIosApiImpl.debugOnly))
    #endif
  }

  #if !DEBUG
    private static let debugOnly = PigeonError(code: "debug-only", message: "debug builds only", details: nil)
  #endif
}
