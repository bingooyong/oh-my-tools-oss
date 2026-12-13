import Darwin
import Foundation

public enum PetPackImportError: Error, Equatable, Sendable {
  case unsafeDestination
  case cannotRemoveBuiltIn
}

/// Validates, strips PNG ancillary chunks, and atomically installs third-party `.petpack` directories
/// into `~/Library/Application Support/MacDevPilot/Pets/` (`0700` dirs, `0600` files).
public struct PetPackImporter: Sendable {
  public let petsDirectory: URL

  public init(petsDirectory: URL = PetPackImporter.defaultPetsDirectory()) {
    self.petsDirectory = petsDirectory
  }

  public static func defaultPetsDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/MacDevPilot/Pets", isDirectory: true)
  }

  public func listImportedPacks() -> [PetPack] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: petsDirectory.path) else { return [] }
    guard (try? ensureSafeDirectory(petsDirectory, createIfMissing: false)) != nil else { return [] }
    guard
      let urls = try? fm.contentsOfDirectory(
        at: petsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else { return [] }
    return urls
      .filter { $0.pathExtension == "petpack" }
      .compactMap { try? PetPackValidator.validate(directory: $0, isBuiltIn: false, stripAncillaryChunks: false) }
      .sorted { $0.id < $1.id }
  }

  @discardableResult
  public func importPack(from sourceDirectory: URL) throws -> PetPack {
    let payload = try PetPackValidator.validatePayload(
      directory: sourceDirectory, isBuiltIn: false, stripAncillaryChunks: true)
    try ensureSafeDirectory(petsDirectory, createIfMissing: true)

    let fm = FileManager.default
    let stagingURL = petsDirectory.appendingPathComponent(
      ".staging-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(
      at: stagingURL,
      withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700]
    )
    defer { try? fm.removeItem(at: stagingURL) }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let manifestBytes = try encoder.encode(payload.pack.manifest)
    try writePrivateFile(manifestBytes, to: stagingURL.appendingPathComponent("pet.json"))
    try writePrivateFile(
      payload.sanitizedSpritesPNG, to: stagingURL.appendingPathComponent("sprites.png"))
    if let previewBytes = payload.sanitizedPreviewPNG {
      try writePrivateFile(previewBytes, to: stagingURL.appendingPathComponent("preview.png"))
    }
    if let licenseBytes = payload.licenseData {
      try writePrivateFile(licenseBytes, to: stagingURL.appendingPathComponent("LICENSE"))
    }

    let destinationURL = petsDirectory.appendingPathComponent(
      "\(payload.pack.id).petpack", isDirectory: true)
    if fm.fileExists(atPath: destinationURL.path) {
      var st = stat()
      guard lstat(destinationURL.path, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else {
        throw PetPackImportError.unsafeDestination
      }
      _ = try fm.replaceItemAt(destinationURL, withItemAt: stagingURL)
    } else {
      try fm.moveItem(at: stagingURL, to: destinationURL)
    }
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destinationURL.path)
    return try PetPackValidator.validate(
      directory: destinationURL, isBuiltIn: false, stripAncillaryChunks: false)
  }

  public func removeImportedPack(id: String) throws {
    guard id.range(of: "^[a-z0-9][a-z0-9._-]{2,63}$", options: .regularExpression) != nil else {
      throw PetPackValidationError.invalidManifest("id")
    }
    try ensureSafeDirectory(petsDirectory, createIfMissing: false)
    let targetURL = petsDirectory.appendingPathComponent("\(id).petpack", isDirectory: true)
    let resolvedRoot = petsDirectory.resolvingSymlinksInPath().standardizedFileURL
    let resolvedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL
    guard resolvedTarget.deletingLastPathComponent() == resolvedRoot else {
      throw PetPackImportError.unsafeDestination
    }
    var st = stat()
    guard lstat(targetURL.path, &st) == 0 else { return }
    guard (st.st_mode & S_IFMT) != S_IFLNK else {
      throw PetPackImportError.unsafeDestination
    }
    try FileManager.default.removeItem(at: targetURL)
  }

  private func ensureSafeDirectory(_ dir: URL, createIfMissing: Bool) throws {
    let fm = FileManager.default
    if !fm.fileExists(atPath: dir.path) {
      guard createIfMissing else { return }
      try fm.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    var st = stat()
    guard lstat(dir.path, &st) == 0,
      (st.st_mode & S_IFMT) == S_IFDIR,
      st.st_uid == getuid()
    else {
      throw PetPackImportError.unsafeDestination
    }
  }

  private func writePrivateFile(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}
