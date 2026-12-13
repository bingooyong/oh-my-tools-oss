import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

public enum CodexPetAdapterError: Error, Equatable, Sendable {
  case payloadTooLarge
  case invalidImageHeader
  case decompressionBombBlocked
  case unsupportedGridGeometry(width: Int, height: Int)
  case transcodeFailed
  case invalidCodexManifest
}

public struct CodexPetMetadata: Codable, Equatable, Sendable {
  public var id: String?
  public var displayName: String?
  public var description: String?
  public var author: String?
  public var license: String?
  public var spritesheetPath: String?
  public var spriteVersionNumber: Int?

  public init(
    id: String? = nil,
    displayName: String? = nil,
    description: String? = nil,
    author: String? = nil,
    license: String? = nil,
    spritesheetPath: String? = nil,
    spriteVersionNumber: Int? = nil
  ) {
    self.id = id
    self.displayName = displayName
    self.description = description
    self.author = author
    self.license = license
    self.spritesheetPath = spritesheetPath
    self.spriteVersionNumber = spriteVersionNumber
  }
}

public struct TranscodedPetPack: Sendable {
  public let manifest: PetPackManifest
  public let sanitizedSpritesPNG: Data
  public let sanitizedPreviewPNG: Data
  public let licenseData: Data
}

/// Pure, zero-network Codex v1 (8x9) and v2 (8x11) spritesheet transcoder & sanitizer.
///
/// Enforces `PET-MKT-C2` decompression-bomb preflight before decoding pixels, downscales
/// `192x208` cells cleanly by exact 4:1 divisor to `48x52` (`384x468` atlas, 72 cells) so
/// every output satisfies existing `PetPackValidator` ceilings (`<= 512x512`, cell `<= 64x64`),
/// and strips all ancillary chunks via `PetPackValidator.inspectPNG`.
public enum CodexPetAdapter {
  public static let codexColumns = 8
  public static let codexV1Rows = 9
  public static let codexV2Rows = 11
  public static let targetCellWidth = 48
  public static let targetCellHeight = 52
  public static let targetColumns = 8
  public static let targetRows = 9
  public static let targetAtlasWidth = targetColumns * targetCellWidth   // 384 (<= 512)
  public static let targetAtlasHeight = targetRows * targetCellHeight    // 468 (<= 512)

  public static let maxSourceDimension = 4096
  public static let maxSourcePixels = 8_388_608  // 8 MP (covers 1536x2288 = 3.51 MP, blocks bombs)
  public static let maxDecodedByteBudget = 33_554_432  // 32 MiB RGBA decoded budget
  public static let maxBitDepth = 16
  public static let maxPreviewDimension = 1024
  public static let maxPreviewFrameCount = 128

  /// Preflights an image header WITHOUT allocating full pixel buffers (`PET-MKT-C2`).
  public static func preflightImage(
    data: Data,
    maxBytes: Int,
    maxDimension: Int,
    maxPixels: Int,
    maxFrames: Int = 1
  ) throws -> (source: CGImageSource, width: Int, height: Int) {
    guard !data.isEmpty, data.count <= maxBytes else {
      throw CodexPetAdapterError.payloadTooLarge
    }
    let sourceOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: false,
      kCGImageSourceShouldCacheImmediately: false,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
      throw CodexPetAdapterError.invalidImageHeader
    }
    let frameCount = CGImageSourceGetCount(source)
    guard frameCount >= 1, frameCount <= maxFrames else {
      throw CodexPetAdapterError.decompressionBombBlocked
    }
    guard
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = props[kCGImagePropertyPixelWidth] as? Int,
      let height = props[kCGImagePropertyPixelHeight] as? Int
    else {
      throw CodexPetAdapterError.invalidImageHeader
    }
    guard width > 0, height > 0, width <= maxDimension, height <= maxDimension else {
      throw CodexPetAdapterError.decompressionBombBlocked
    }
    let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
    guard !overflow, pixels > 0, pixels <= maxPixels else {
      throw CodexPetAdapterError.decompressionBombBlocked
    }
    if let depth = props[kCGImagePropertyDepth] as? Int, depth > maxBitDepth {
      throw CodexPetAdapterError.decompressionBombBlocked
    }
    let (decodedBytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
    guard !byteOverflow, decodedBytes <= maxDecodedByteBudget else {
      throw CodexPetAdapterError.decompressionBombBlocked
    }
    return (source, width, height)
  }

  /// Transcodes a Codex v1 (`8x9`) or v2 (`8x11`) WebP/PNG spritesheet into a pure, validated
  /// `.petpack` v1 payload (`384x468` sprites PNG + `48x52` preview PNG + canonical state map).
  public static func transcode(
    spritesheetData: Data,
    packID: String,
    displayName: String,
    author: String,
    license: String,
    spriteVersionHint: Int? = nil,
    sourceURL: String? = nil
  ) throws -> TranscodedPetPack {
    let (source, width, height) = try preflightImage(
      data: spritesheetData,
      maxBytes: PetMarketURLPolicy.maxSpritesheetBytes,
      maxDimension: maxSourceDimension,
      maxPixels: maxSourcePixels,
      maxFrames: 1
    )

    guard width % codexColumns == 0 else {
      throw CodexPetAdapterError.unsupportedGridGeometry(width: width, height: height)
    }

    let resolvedRows = try resolveCodexRows(
      width: width, height: height, versionHint: spriteVersionHint)
    let srcCellW = width / codexColumns
    let srcCellH = height / resolvedRows
    guard srcCellW >= 16, srcCellH >= 16 else {
      throw CodexPetAdapterError.unsupportedGridGeometry(width: width, height: height)
    }

    let decodeOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: false,
      kCGImageSourceShouldCacheImmediately: false,
    ]
    guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) else {
      throw CodexPetAdapterError.transcodeFailed
    }

    // Crop the first 9 standard animation rows (v1 uses all 9; v2 rows 9..10 are look directions)
    // and downscale smoothly into 384x468 (8 cols x 9 rows of 48x52).
    let cropHeight = srcCellH * targetRows
    let cropRect = CGRect(x: 0, y: 0, width: width, height: cropHeight)
    guard let standardRowsImage = cgImage.cropping(to: cropRect) else {
      throw CodexPetAdapterError.transcodeFailed
    }

    guard let atlasCG = renderRGBA(standardRowsImage, width: targetAtlasWidth, height: targetAtlasHeight)
    else {
      throw CodexPetAdapterError.transcodeFailed
    }

    let previewCrop = CGRect(x: 0, y: 0, width: srcCellW, height: srcCellH)
    guard let firstCell = cgImage.cropping(to: previewCrop),
      let previewCG = renderRGBA(firstCell, width: targetCellWidth, height: targetCellHeight)
    else {
      throw CodexPetAdapterError.transcodeFailed
    }

    guard let rawSpritesPNG = encodePNG(atlasCG), let rawPreviewPNG = encodePNG(previewCG) else {
      throw CodexPetAdapterError.transcodeFailed
    }

    // Pipe through PetPackValidator's strict chunk stripper so ONLY clean rendering chunks survive.
    let (cleanSpritesPNG, spritesDims) = try PetPackValidator.inspectPNG(
      rawSpritesPNG, stripAncillaryChunks: true)
    guard spritesDims.width == targetAtlasWidth, spritesDims.height == targetAtlasHeight else {
      throw CodexPetAdapterError.transcodeFailed
    }
    let (cleanPreviewPNG, previewDims) = try PetPackValidator.inspectPNG(
      rawPreviewPNG, stripAncillaryChunks: true)
    guard previewDims.width == targetCellWidth, previewDims.height == targetCellHeight else {
      throw CodexPetAdapterError.transcodeFailed
    }

    let digest = SHA256.hash(data: cleanSpritesPNG).map { String(format: "%02x", $0) }.joined()
    let safeName = PetBubbleCatalog.sanitizeDisplayLabel(displayName, maxLength: 40)
    let safeAuthor = PetBubbleCatalog.sanitizeDisplayLabel(author, maxLength: 32)
    let safeLicense = PetBubbleCatalog.sanitizeDisplayLabel(license, maxLength: 40)

    let manifest = PetPackManifest(
      schemaVersion: 1,
      id: packID,
      displayName: safeName.isEmpty ? packID : safeName,
      author: safeAuthor.isEmpty ? "Community" : safeAuthor,
      license: safeLicense.isEmpty ? "Community" : safeLicense,
      sourceSize: PetSize(width: targetCellWidth, height: targetCellHeight),
      defaultScale: 3,
      spritesheet: PetSpritesheet(file: "sprites.png", columns: targetColumns, rows: targetRows),
      states: canonicalCodexStates(),
      sourceURL: sourceURL,
      contentDigestSHA256: digest
    )

    let licenseText = """
      Pack: \(manifest.displayName) (\(manifest.id))
      Author: \(manifest.author)
      License: \(manifest.license)
      Source: \(sourceURL ?? "Local Import")
      SHA-256: \(digest)
      """
    return TranscodedPetPack(
      manifest: manifest,
      sanitizedSpritesPNG: cleanSpritesPNG,
      sanitizedPreviewPNG: cleanPreviewPNG,
      licenseData: Data(licenseText.utf8)
    )
  }

  /// Safely decodes frame 0 of an untrusted market preview WebP/PNG into a bounded clean PNG (`<= 96x104`).
  public static func sanitizePreviewThumbnail(
    data: Data,
    maxWidth: Int = 96,
    maxHeight: Int = 104
  ) throws -> Data {
    let (source, width, height) = try preflightImage(
      data: data,
      maxBytes: PetMarketURLPolicy.maxPreviewBytes,
      maxDimension: maxPreviewDimension,
      maxPixels: maxPreviewDimension * maxPreviewDimension,
      maxFrames: maxPreviewFrameCount
    )
    let decodeOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: false,
      kCGImageSourceShouldCacheImmediately: false,
    ]
    guard let frame0 = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) else {
      throw CodexPetAdapterError.transcodeFailed
    }
    let scale = min(Double(maxWidth) / Double(width), Double(maxHeight) / Double(height), 1.0)
    let outW = max(1, Int((Double(width) * scale).rounded()))
    let outH = max(1, Int((Double(height) * scale).rounded()))
    guard let resized = renderRGBA(frame0, width: outW, height: outH),
      let rawPNG = encodePNG(resized)
    else {
      throw CodexPetAdapterError.transcodeFailed
    }
    let (cleanPNG, _) = try PetPackValidator.inspectPNG(rawPNG, stripAncillaryChunks: true)
    return cleanPNG
  }

  /// Maps official Codex v1/v2 `STANDARD_STATES` (8 columns × 9 rows) onto MacDevPilot pet phases.
  public static func canonicalCodexStates() -> [String: PetPackState] {
    [
      "idle": PetPackState(frames: [0, 1, 2, 3, 4, 5], fps: 4),
      "working": PetPackState(frames: [56, 57, 58, 59, 60, 61], fps: 6),      // row 7: running
      "needsApproval": PetPackState(frames: [64, 65, 66, 67, 68, 69], fps: 6), // row 8: review
      "edgePeek": PetPackState(frames: [24, 25, 26, 27], fps: 5),              // row 3: waving
      "breakWarning": PetPackState(frames: [24, 25, 26, 27], fps: 5),          // row 3: waving
      "celebrating": PetPackState(frames: [32, 33, 34, 35, 36], fps: 8),       // row 4: jumping
      "errorUnhealthy": PetPackState(frames: [40, 41, 42, 43, 44, 45, 46, 47], fps: 6), // row 5: failed
      "secretBlocked": PetPackState(frames: [40, 41, 42, 43, 44, 45, 46, 47], fps: 6),  // row 5: failed
      "sleeping": PetPackState(frames: [48], fps: 0),                          // row 6: waiting
    ]
  }

  private static func resolveCodexRows(
    width: Int,
    height: Int,
    versionHint: Int?
  ) throws -> Int {
    let v1Valid = height % codexV1Rows == 0
    let v2Valid = height % codexV2Rows == 0
    if versionHint == 2 && v2Valid { return codexV2Rows }
    if versionHint == 1 && v1Valid { return codexV1Rows }
    // Check aspect ratio against standard 192:208 cell (width/8 : height/rows ≈ 0.923)
    let cellW = Double(width) / Double(codexColumns)
    if v2Valid && v1Valid {
      let ratioV1 = cellW / (Double(height) / Double(codexV1Rows))
      let ratioV2 = cellW / (Double(height) / Double(codexV2Rows))
      return abs(ratioV2 - 0.923) < abs(ratioV1 - 0.923) ? codexV2Rows : codexV1Rows
    }
    if v2Valid { return codexV2Rows }
    if v1Valid { return codexV1Rows }
    throw CodexPetAdapterError.unsupportedGridGeometry(width: width, height: height)
  }

  private static func renderRGBA(_ image: CGImage, width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0 else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else { return nil }
    context.interpolationQuality = .high
    context.clear(CGRect(x: 0, y: 0, width: width, height: height))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }

  private static func encodePNG(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data as CFMutableData, "public.png" as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
  }
}
