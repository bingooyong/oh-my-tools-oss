import CoreGraphics
import CoreImage
import Foundation

/// Removes the PNG metadata that can smuggle arbitrary text into clipboard history.
///
/// Ancillary chunks such as `tEXt`, `iTXt`, `zTXt` and `eXIf` carry free-form bytes, so a copied
/// screenshot can hide credentials that the text secret guard would otherwise reject. Whole chunks
/// are dropped here, which keeps every retained chunk byte-identical and its CRC valid.
public enum ClipboardImageSanitizer {
  /// Upper bound on walked chunks; anything larger is treated as malformed.
  public static let maximumChunkCount = 1024

  /// Length, type and CRC fields that surround every chunk payload.
  private static let chunkOverhead = 12
  private static let headerLength = 13

  private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

  /// Ancillary chunks kept because dropping them would change how the image renders.
  /// `PLTE` is listed for completeness; it is critical and is retained by that rule anyway.
  private static let retainedAncillaryChunks: Set<String> = [
    "PLTE", "tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "pHYs", "sBIT", "bKGD",
  ]

  /// Returns `png` without text-bearing ancillary chunks, or `nil` when the input is not a
  /// well-formed PNG that this walker fully understands.
  ///
  /// The caller must reject the image or fall back to a full re-encode when this returns `nil`.
  public static func strippingTextChunks(_ png: Data) -> Data? {
    let bytes = [UInt8](png)
    guard bytes.count > signature.count,
      bytes[0..<signature.count].elementsEqual(signature)
    else { return nil }

    var output = Data(bytes[0..<signature.count])
    output.reserveCapacity(bytes.count)

    var offset = signature.count
    var chunkCount = 0
    var sawHeader = false
    var sawTrailer = false

    while offset < bytes.count {
      guard bytes.count - offset >= chunkOverhead else { return nil }
      let length = Int(bigEndianUInt32(bytes, at: offset))
      guard length <= bytes.count - offset - chunkOverhead else { return nil }

      let typeBytes = Array(bytes[(offset + 4)..<(offset + 8)])
      guard typeBytes.allSatisfy(isLetter),
        let type = String(bytes: typeBytes, encoding: .ascii)
      else { return nil }

      chunkCount += 1
      guard chunkCount <= maximumChunkCount else { return nil }

      if !sawHeader {
        guard type == "IHDR", length == headerLength else { return nil }
        sawHeader = true
      }

      let end = offset + chunkOverhead + length
      if type == "IEND" {
        // Nothing may follow the terminator, otherwise hidden bytes would survive the walk.
        guard length == 0, end == bytes.count else { return nil }
        output.append(contentsOf: bytes[offset..<end])
        sawTrailer = true
        offset = end
        break
      }

      if retains(type) {
        output.append(contentsOf: bytes[offset..<end])
      }
      offset = end
    }

    guard sawHeader, sawTrailer else { return nil }
    return output
  }

  /// Reports whether a decoded QR payload is a one-time-password URI carrying a seed.
  public static func isOneTimePasswordPayload(_ string: String) -> Bool {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return trimmed.hasPrefix("otpauth://") || trimmed.hasPrefix("otpauth-migration://")
  }

  /// Reports whether `image` contains a QR code whose message is a one-time-password payload.
  public static func containsOneTimePasswordQRCode(in image: CGImage) -> Bool {
    let context = CIContext()
    guard
      let detector = CIDetector(
        ofType: CIDetectorTypeQRCode, context: context,
        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    else { return false }
    return detector.features(in: CIImage(cgImage: image)).contains { feature in
      guard let qr = feature as? CIQRCodeFeature, let message = qr.messageString else {
        return false
      }
      return isOneTimePasswordPayload(message)
    }
  }

  private static func retains(_ type: String) -> Bool {
    guard let first = type.utf8.first else { return false }
    // Uppercase first letter marks a critical chunk; those are always kept, in order.
    if first >= 0x41, first <= 0x5A { return true }
    return retainedAncillaryChunks.contains(type)
  }

  private static func isLetter(_ byte: UInt8) -> Bool {
    (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
  }

  private static func bigEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
    (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
      | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
  }
}
