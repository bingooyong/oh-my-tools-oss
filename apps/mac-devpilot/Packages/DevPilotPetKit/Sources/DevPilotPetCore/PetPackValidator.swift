import Darwin
import Foundation

public enum PetPackValidationError: Error, Equatable, Sendable {
  case invalidManifest(String)
  case invalidFile(String)
  case unsafePath
  case symlink
  case hardlink
  case sizeLimit
  case malformedPNG
  case invalidFrameIndex(Int)
}

public struct ValidatedPetPackPayload: Sendable {
  public let pack: PetPack
  public let sanitizedSpritesPNG: Data
  public let sanitizedPreviewPNG: Data?
  public let licenseData: Data?
}

/// Strict, Foundation-only validator and PNG chunk sanitizer for `.petpack` v1 bundles.
/// Enforces pixel-only packs (no scripts, no SVGs, no symlinks/hardlinks, bounded dimensions)
/// and supports open-source `8x9`, `8x11`, `16x16`, and `32x32` sprite sheets.
public enum PetPackValidator {
  public static let maxFileCount = 32
  public static let maxTotalBytes = 8 * 1024 * 1024
  public static let maxManifestBytes = 64 * 1024
  public static let maxSpritesBytes = 2 * 1024 * 1024
  public static let maxPreviewBytes = 512 * 1024
  public static let maxPNGDimension = 512
  public static let maxCellDimension = 64
  public static let maxCells = 256
  public static let maxPNGChunks = 1024

  private static let allowedFileNames: Set<String> = [
    "pet.json", "sprites.png", "preview.png", "LICENSE", "LICENSE.txt",
  ]
  private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  private static let knownCriticalChunks: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND"]
  private static let retainedAncillaryChunks: Set<String> = [
    "tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "pHYs", "sBIT", "bKGD",
  ]
  private static let rejectedAnimationChunks: Set<String> = ["acTL", "fcTL", "fdAT"]
  private static let rejectedTextChunks: Set<String> = ["tEXt", "iTXt", "zTXt", "eXIf", "tIME"]

  public static func validate(
    directory: URL,
    isBuiltIn: Bool = false,
    stripAncillaryChunks: Bool = false
  ) throws -> PetPack {
    try validatePayload(
      directory: directory,
      isBuiltIn: isBuiltIn,
      stripAncillaryChunks: stripAncillaryChunks
    ).pack
  }

  public static func validatePayload(
    directory: URL,
    isBuiltIn: Bool = false,
    stripAncillaryChunks: Bool = true
  ) throws -> ValidatedPetPackPayload {
    let root = directory.standardizedFileURL
    try assertNotSymlinkOrHardlink(url: root, allowMultiLinkDirectory: true)
    let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL

    let fm = FileManager.default
    let entries = try fm.contentsOfDirectory(
      at: root,
      includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey],
      options: []
    )
    guard !entries.isEmpty, entries.count <= maxFileCount else {
      throw PetPackValidationError.sizeLimit
    }

    var totalBytes = 0
    var fileMap: [String: URL] = [:]
    for entry in entries {
      let name = entry.lastPathComponent
      guard allowedFileNames.contains(name) else {
        throw PetPackValidationError.invalidFile(name)
      }
      try assertNotSymlinkOrHardlink(url: entry, allowMultiLinkDirectory: false)
      let resolvedEntry = entry.resolvingSymlinksInPath().standardizedFileURL
      guard resolvedEntry.deletingLastPathComponent() == resolvedRoot else {
        throw PetPackValidationError.unsafePath
      }
      let values = try entry.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
      guard values.isRegularFile == true else {
        throw PetPackValidationError.invalidFile(name)
      }
      let fileSize = values.fileSize ?? 0
      totalBytes += fileSize
      guard totalBytes <= maxTotalBytes else {
        throw PetPackValidationError.sizeLimit
      }
      if name == "pet.json", fileSize > maxManifestBytes { throw PetPackValidationError.sizeLimit }
      if name == "sprites.png", fileSize > maxSpritesBytes { throw PetPackValidationError.sizeLimit }
      if name == "preview.png", fileSize > maxPreviewBytes { throw PetPackValidationError.sizeLimit }
      fileMap[name] = entry
    }

    guard let manifestURL = fileMap["pet.json"] else {
      throw PetPackValidationError.invalidFile("pet.json")
    }
    guard let spritesURL = fileMap["sprites.png"] else {
      throw PetPackValidationError.invalidFile("sprites.png")
    }

    let manifestData = try readSafeRegularFile(url: manifestURL, maxBytes: maxManifestBytes)
    var manifest: PetPackManifest
    do {
      manifest = try JSONDecoder().decode(PetPackManifest.self, from: manifestData)
    } catch {
      throw PetPackValidationError.invalidManifest("decode")
    }

    guard manifest.schemaVersion == 1 else {
      throw PetPackValidationError.invalidManifest("schemaVersion")
    }
    guard
      manifest.id.range(of: "^[a-z0-9][a-z0-9._-]{2,63}$", options: .regularExpression) != nil
    else {
      throw PetPackValidationError.invalidManifest("id")
    }
    guard
      (1...maxCellDimension).contains(manifest.sourceSize.width),
      (1...maxCellDimension).contains(manifest.sourceSize.height),
      manifest.spritesheet.file == "sprites.png",
      manifest.spritesheet.columns > 0,
      manifest.spritesheet.rows > 0
    else {
      throw PetPackValidationError.invalidManifest("geometry")
    }

    let (totalCells, overflow) = manifest.spritesheet.columns.multipliedReportingOverflow(
      by: manifest.spritesheet.rows)
    guard !overflow, totalCells > 0, totalCells <= maxCells else {
      throw PetPackValidationError.invalidManifest("cellCount")
    }

    manifest.defaultScale = min(4, max(1, manifest.defaultScale))
    manifest.displayName = PetBubbleCatalog.sanitizeDisplayLabel(manifest.displayName)
    manifest.author = PetBubbleCatalog.sanitizeDisplayLabel(manifest.author)
    manifest.license = PetBubbleCatalog.sanitizeDisplayLabel(manifest.license)
    guard !manifest.displayName.isEmpty else {
      throw PetPackValidationError.invalidManifest("displayName")
    }

    manifest.states = try normalizedAndValidatedStates(manifest.states, totalCells: totalCells)

    let rawSprites = try readSafeRegularFile(url: spritesURL, maxBytes: maxSpritesBytes)
    let (sanitizedSprites, dims) = try inspectPNG(
      rawSprites, stripAncillaryChunks: stripAncillaryChunks)
    guard
      dims.width > 0, dims.height > 0,
      dims.width <= maxPNGDimension, dims.height <= maxPNGDimension,
      dims.width % manifest.sourceSize.width == 0,
      dims.height % manifest.sourceSize.height == 0,
      dims.width / manifest.sourceSize.width == manifest.spritesheet.columns,
      dims.height / manifest.sourceSize.height == manifest.spritesheet.rows
    else {
      throw PetPackValidationError.malformedPNG
    }

    var sanitizedPreview: Data?
    if let previewURL = fileMap["preview.png"] {
      let rawPreview = try readSafeRegularFile(url: previewURL, maxBytes: maxPreviewBytes)
      let (cleanPreview, previewDims) = try inspectPNG(
        rawPreview, stripAncillaryChunks: stripAncillaryChunks)
      guard previewDims.width > 0, previewDims.height > 0,
        previewDims.width <= maxPNGDimension, previewDims.height <= maxPNGDimension
      else {
        throw PetPackValidationError.malformedPNG
      }
      sanitizedPreview = cleanPreview
    }

    var licenseData: Data?
    if let licenseURL = fileMap["LICENSE"] ?? fileMap["LICENSE.txt"] {
      let rawLicense = try readSafeRegularFile(url: licenseURL, maxBytes: maxManifestBytes)
      licenseData = rawLicense
    }

    let pack = PetPack(manifest: manifest, directoryURL: root, isBuiltIn: isBuiltIn)
    return ValidatedPetPackPayload(
      pack: pack,
      sanitizedSpritesPNG: sanitizedSprites,
      sanitizedPreviewPNG: sanitizedPreview,
      licenseData: licenseData
    )
  }

  /// Validates PNG chunk structure, bounds, dimensions, and strips (or rejects) non-rendering ancillary chunks.
  public static func inspectPNG(
    _ data: Data,
    stripAncillaryChunks: Bool = true
  ) throws -> (sanitized: Data, dimensions: (width: Int, height: Int)) {
    let bytes = [UInt8](data)
    guard bytes.count > pngSignature.count, bytes.starts(with: pngSignature) else {
      throw PetPackValidationError.malformedPNG
    }

    var output = Data(bytes[0..<pngSignature.count])
    output.reserveCapacity(bytes.count)

    var offset = pngSignature.count
    var chunkCount = 0
    var sawIHDR = false
    var sawIDAT = false
    var sawIEND = false
    var width = 0
    var height = 0

    while offset < bytes.count {
      guard bytes.count - offset >= 12 else { throw PetPackValidationError.malformedPNG }
      let length = Int(readUInt32BE(bytes, at: offset))
      guard length >= 0, length <= bytes.count - offset - 12 else {
        throw PetPackValidationError.malformedPNG
      }
      let typeBytes = Array(bytes[(offset + 4)..<(offset + 8)])
      guard typeBytes.allSatisfy(isASCIILetter),
        let type = String(bytes: typeBytes, encoding: .ascii)
      else {
        throw PetPackValidationError.malformedPNG
      }
      chunkCount += 1
      guard chunkCount <= maxPNGChunks else { throw PetPackValidationError.malformedPNG }

      // Verify PNG CRC-32 across chunk type + data bytes.
      let dataEnd = offset + 8 + length
      let expectedCRC = readUInt32BE(bytes, at: dataEnd)
      let computedCRC = pngCRC32(bytes[(offset + 4)..<dataEnd])
      guard computedCRC == expectedCRC else { throw PetPackValidationError.malformedPNG }

      if !sawIHDR {
        guard type == "IHDR", length == 13 else { throw PetPackValidationError.malformedPNG }
        sawIHDR = true
        width = Int(readUInt32BE(bytes, at: offset + 8))
        height = Int(readUInt32BE(bytes, at: offset + 12))
      } else if type == "IHDR" {
        throw PetPackValidationError.malformedPNG
      }

      // Reject unknown critical chunks (uppercase first byte not in IHDR/PLTE/IDAT/IEND).
      if let first = type.utf8.first, first >= 0x41 && first <= 0x5A,
        !knownCriticalChunks.contains(type)
      {
        throw PetPackValidationError.malformedPNG
      }
      if type == "IDAT" { sawIDAT = true }

      if rejectedAnimationChunks.contains(type) {
        throw PetPackValidationError.malformedPNG
      }
      if !stripAncillaryChunks && rejectedTextChunks.contains(type) {
        throw PetPackValidationError.malformedPNG
      }

      let end = offset + 12 + length
      if type == "IEND" {
        guard length == 0, end == bytes.count else { throw PetPackValidationError.malformedPNG }
        output.append(contentsOf: bytes[offset..<end])
        sawIEND = true
        offset = end
        break
      }

      if retainsChunk(type) {
        output.append(contentsOf: bytes[offset..<end])
      }
      offset = end
    }

    guard sawIHDR, sawIDAT, sawIEND, width > 0, height > 0 else {
      throw PetPackValidationError.malformedPNG
    }
    return (output, (width, height))
  }

  private static func normalizedAndValidatedStates(
    _ input: [String: PetPackState],
    totalCells: Int
  ) throws -> [String: PetPackState] {
    var result: [String: PetPackState] = [:]
    for (key, state) in input {
      guard !state.frames.isEmpty else {
        throw PetPackValidationError.invalidManifest("emptyFrames:\(key)")
      }
      for frameIndex in state.frames {
        guard (0..<totalCells).contains(frameIndex) else {
          throw PetPackValidationError.invalidFrameIndex(frameIndex)
        }
      }
      result[key] = PetPackState(frames: state.frames, fps: min(12, max(0, state.fps)))
    }

    // Open-source Codex Pets / Petdex / OpenPets alias mappings.
    let aliases: [(String, String)] = [
      ("waiting", "needsApproval"),
      ("error", "errorUnhealthy"),
      ("failed", "errorUnhealthy"),
      ("running", "working"),
      ("review", "working"),
      ("success", "celebrating"),
      ("jumping", "celebrating"),
      ("waving", "breakWarning"),
    ]
    for (alias, canonical) in aliases where result[canonical] == nil {
      if let value = result[alias] {
        result[canonical] = value
      }
    }

    guard let idle = result["idle"] else {
      throw PetPackValidationError.invalidManifest("missingIdleState")
    }
    for canonical in [
      "working", "needsApproval", "errorUnhealthy", "secretBlocked",
      "breakWarning", "celebrating", "sleeping",
    ] where result[canonical] == nil {
      result[canonical] = canonical == "secretBlocked"
        ? (result["errorUnhealthy"] ?? idle)
        : idle
    }
    return result
  }

  private static func assertNotSymlinkOrHardlink(url: URL, allowMultiLinkDirectory: Bool) throws {
    var st = stat()
    guard lstat(url.path, &st) == 0 else {
      throw PetPackValidationError.invalidFile(url.lastPathComponent)
    }
    if (st.st_mode & S_IFMT) == S_IFLNK {
      throw PetPackValidationError.symlink
    }
    if !allowMultiLinkDirectory && st.st_nlink > 1 {
      throw PetPackValidationError.hardlink
    }
  }

  private static func retainsChunk(_ type: String) -> Bool {
    if knownCriticalChunks.contains(type) { return true }
    return retainedAncillaryChunks.contains(type)
  }

  /// Opens a file with `O_NOFOLLOW`, validates regular-file/link/size via `fstat` on the descriptor,
  /// and reads bytes directly from the descriptor to eliminate path-swap TOCTOU.
  private static func readSafeRegularFile(url: URL, maxBytes: Int) throws -> Data {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else {
      if errno == ELOOP { throw PetPackValidationError.symlink }
      throw PetPackValidationError.invalidFile(url.lastPathComponent)
    }
    defer { close(fd) }

    var st = stat()
    guard fstat(fd, &st) == 0 else {
      throw PetPackValidationError.invalidFile(url.lastPathComponent)
    }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
      throw PetPackValidationError.invalidFile(url.lastPathComponent)
    }
    guard st.st_nlink == 1 else {
      throw PetPackValidationError.hardlink
    }
    guard st.st_size >= 0, st.st_size <= Int64(maxBytes) else {
      throw PetPackValidationError.sizeLimit
    }

    var result = Data()
    result.reserveCapacity(Int(st.st_size))
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
      let n = read(fd, &buffer, buffer.count)
      if n < 0 {
        if errno == EINTR { continue }
        throw PetPackValidationError.invalidFile(url.lastPathComponent)
      }
      if n == 0 { break }
      result.append(contentsOf: buffer[0..<n])
      guard result.count <= maxBytes else {
        throw PetPackValidationError.sizeLimit
      }
    }
    return result
  }

  private static func pngCRC32(_ slice: ArraySlice<UInt8>) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in slice {
      crc ^= UInt32(byte)
      for _ in 0..<8 {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
      }
    }
    return crc ^ 0xFFFF_FFFF
  }

  private static func isASCIILetter(_ byte: UInt8) -> Bool {
    (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
  }

  private static func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
    (UInt32(bytes[offset]) << 24)
      | (UInt32(bytes[offset + 1]) << 16)
      | (UInt32(bytes[offset + 2]) << 8)
      | UInt32(bytes[offset + 3])
  }
}
