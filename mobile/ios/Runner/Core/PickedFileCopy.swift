import Foundation

/// Where a file picked in the document picker of iOS is copied (DocumentPickerChannel), as PickedFileCopy.kt does on
/// Android: the folder of the app's temporary files it names, emptied first so that it holds that copy only, under the
/// name of the file made safe for a path (no separator, no control character, at most [maxName] characters, its
/// extension kept). A file larger than the limit is refused before and while it is read. Pure Foundation, tested by
/// SwiftTests.
enum PickedFileCopy {
  static let maxName = 120

  enum Failure: Error, Equatable {
    /// Larger than the limit given
    case tooLarge
  }

  /// [name] as a file name: "file" when it is blank
  static func safeName(_ name: String?) -> String {
    let mapped = String(
      (name ?? "").map { character -> Character in
        if character == "/" || character == "\\" || character == ":" {
          return "_"
        }
        if character.unicodeScalars.contains(where: { $0.value < 32 }) {
          return "_"
        }
        return character
      })
    var cleaned = Substring(mapped.trimmingCharacters(in: .whitespacesAndNewlines))
    while cleaned.first == "." {
      cleaned = cleaned.dropFirst()
    }
    if cleaned.isEmpty {
      return "file"
    }
    let characters = Array(cleaned)
    if characters.count <= maxName {
      return String(cleaned)
    }
    var suffix: [Character] = []
    if let dot = characters.lastIndex(of: "."), dot > 0, characters.count - dot <= 10 {
      suffix = Array(characters[dot...])
    }
    return String(characters.prefix(maxName - suffix.count)) + String(suffix)
  }

  /// Copies [source] into the folder [folder] of [base], which it empties first: the path, the name and the size of the
  /// copy. Throws [Failure.tooLarge] for a file over [maxBytes], and the error of the file system when it cannot read
  /// or write
  static func copy(_ source: URL, into base: URL, folder: String, maxBytes: Int64) throws -> (
    path: String, name: String, size: Int64
  ) {
    if let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) > maxBytes {
      throw Failure.tooLarge
    }
    let files = FileManager.default
    let directory = base.appendingPathComponent(safeName(folder), isDirectory: true)
    if files.fileExists(atPath: directory.path) {
      try files.removeItem(at: directory)
    }
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let handle = try FileHandle(forReadingFrom: source)
    defer { try? handle.close() }
    // One byte more than the limit tells a file that grew past it
    let limit = maxBytes < Int64(Int.max) ? Int(maxBytes) + 1 : Int.max
    let data = try handle.read(upToCount: limit) ?? Data()
    if Int64(data.count) > maxBytes {
      throw Failure.tooLarge
    }
    let target = directory.appendingPathComponent(safeName(source.lastPathComponent))
    try data.write(to: target)
    return (path: target.path, name: target.lastPathComponent, size: Int64(data.count))
  }
}
