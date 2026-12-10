import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing

@testable import DevPilotCore

@Suite("Clipboard image sanitizer")
struct ClipboardImageSanitizerTests {
  /// Obviously synthetic credential shape; none of these bytes may survive stripping.
  private static let token = "ghp_" + String(repeating: "A", count: 36)
  private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  private static let fixtureWidth = 8
  private static let fixtureHeight = 6

  // MARK: - PNG fixtures

  private func makeImage(
    width: Int = ClipboardImageSanitizerTests.fixtureWidth,
    height: Int = ClipboardImageSanitizerTests.fixtureHeight
  ) throws -> CGImage {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(context.makeImage())
  }

  private func encodePNG(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
  }

  private func basePNG() throws -> Data { try encodePNG(try makeImage()) }

  private func crc32(_ bytes: [UInt8]) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in bytes {
      crc ^= UInt32(byte)
      for _ in 0..<8 {
        crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
      }
    }
    return crc ^ 0xFFFF_FFFF
  }

  private func chunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
    let length = UInt32(payload.count)
    let typeBytes = Array(type.utf8)
    var bytes: [UInt8] = [
      UInt8(truncatingIfNeeded: length >> 24), UInt8(truncatingIfNeeded: length >> 16),
      UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length),
    ]
    bytes += typeBytes
    bytes += payload
    let checksum = crc32(typeBytes + payload)
    bytes += [
      UInt8(truncatingIfNeeded: checksum >> 24), UInt8(truncatingIfNeeded: checksum >> 16),
      UInt8(truncatingIfNeeded: checksum >> 8), UInt8(truncatingIfNeeded: checksum),
    ]
    return bytes
  }

  /// Inserts chunks directly after the 13-byte IHDR payload.
  private func inserting(_ chunks: [[UInt8]], into png: Data) -> Data {
    let bytes = [UInt8](png)
    let insertionOffset = 8 + 12 + 13
    var output = Data(bytes[0..<insertionOffset])
    for chunk in chunks { output.append(contentsOf: chunk) }
    output.append(contentsOf: bytes[insertionOffset...])
    return output
  }

  private func chunkTypes(_ png: Data) -> [String] {
    let bytes = [UInt8](png)
    var types: [String] = []
    var offset = 8
    while offset + 12 <= bytes.count {
      let length = Int(
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
          | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3]))
      guard length <= bytes.count - offset - 12 else { break }
      types.append(String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? "")
      offset += 12 + length
    }
    return types
  }

  private var tokenBytes: [UInt8] { Array(Self.token.utf8) }

  // MARK: - Stripping

  @Test func dropsTextBearingChunksAndKeepsRenderingChunks() throws {
    let injected = inserting(
      [
        chunk("tEXt", Array("Comment".utf8) + [0] + tokenBytes),
        chunk("iTXt", Array("Comment".utf8) + [0, 0, 0, 0, 0] + tokenBytes),
        chunk("zTXt", Array("Comment".utf8) + [0, 0] + tokenBytes),
        chunk("eXIf", tokenBytes),
        chunk("tIME", [0, 0, 0, 0, 0, 0, 0]),
        chunk("abCd", tokenBytes),
        chunk("pHYs", [0, 0, 11, 19, 0, 0, 11, 19, 1]),
        chunk("sRGB", [0]),
      ],
      into: try basePNG())

    let stripped = try #require(ClipboardImageSanitizer.strippingTextChunks(injected))
    let types = chunkTypes(stripped)

    for dropped in ["tEXt", "iTXt", "zTXt", "eXIf", "tIME", "abCd"] {
      #expect(!types.contains(dropped))
    }
    #expect(types.contains("IHDR"))
    #expect(types.contains("IDAT"))
    #expect(types.contains("IEND"))
    #expect(types.contains("pHYs"))
    #expect(types.contains("sRGB"))
    #expect(stripped.range(of: Data(tokenBytes)) == nil)
    #expect(stripped.count < injected.count)
    #expect(
      ClipboardCapturePolicy.permitsImage(
        pngData: stripped, pixelWidth: Self.fixtureWidth, pixelHeight: Self.fixtureHeight))

    let source = try #require(CGImageSourceCreateWithData(stripped as CFData, nil))
    let properties = try #require(
      CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    #expect((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue == Self.fixtureWidth)
    #expect((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue == Self.fixtureHeight)
  }

  @Test func stripsEncoderMetadataAndLeavesCleanInputByteIdentical() throws {
    let base = try basePNG()
    let cleaned = try #require(ClipboardImageSanitizer.strippingTextChunks(base))
    // ImageIO itself writes an eXIf chunk, so even an untouched screenshot carries metadata.
    #expect(chunkTypes(base).contains("eXIf"))
    #expect(!chunkTypes(cleaned).contains("eXIf"))
    #expect([UInt8](cleaned.prefix(8)) == Self.signature)
    let again = try #require(ClipboardImageSanitizer.strippingTextChunks(cleaned))
    #expect(again == cleaned)
  }

  @Test func rejectsMalformedInputs() throws {
    let base = try basePNG()
    #expect(ClipboardImageSanitizer.strippingTextChunks(Data()) == nil)
    #expect(ClipboardImageSanitizer.strippingTextChunks(Data(Self.signature)) == nil)

    var badSignature = [UInt8](base)
    badSignature[0] = 0x88
    #expect(ClipboardImageSanitizer.strippingTextChunks(Data(badSignature)) == nil)

    #expect(ClipboardImageSanitizer.strippingTextChunks(base.prefix(base.count - 4)) == nil)
    #expect(ClipboardImageSanitizer.strippingTextChunks(base.prefix(20)) == nil)
    #expect(ClipboardImageSanitizer.strippingTextChunks(base + Data([0, 1, 2, 3])) == nil)

    var overflowingLength = [UInt8](base)
    overflowingLength[8] = 0xFF
    overflowingLength[9] = 0xFF
    overflowingLength[10] = 0xFF
    overflowingLength[11] = 0xFF
    #expect(ClipboardImageSanitizer.strippingTextChunks(Data(overflowingLength)) == nil)

    var missingTerminator = [UInt8](base)
    missingTerminator.removeLast(12)
    #expect(ClipboardImageSanitizer.strippingTextChunks(Data(missingTerminator)) == nil)

    var tooManyChunks = Data(Self.signature)
    tooManyChunks.append(contentsOf: chunk("IHDR", [UInt8](repeating: 0, count: 13)))
    for _ in 0...ClipboardImageSanitizer.maximumChunkCount {
      tooManyChunks.append(contentsOf: chunk("tEXt", tokenBytes))
    }
    tooManyChunks.append(contentsOf: chunk("IEND", []))
    #expect(ClipboardImageSanitizer.strippingTextChunks(tooManyChunks) == nil)
  }

  // MARK: - One-time-password payloads

  @Test(arguments: [
    "otpauth://totp/EXAMPLE?secret=JBSWY3DPEHPK3PXP",
    "OTPAUTH://TOTP/EXAMPLE?secret=JBSWY3DPEHPK3PXP",
    "  otpauth-migration://offline?data=EXAMPLE\n",
  ])
  func detectsOneTimePasswordPayloads(_ payload: String) {
    #expect(ClipboardImageSanitizer.isOneTimePasswordPayload(payload))
  }

  @Test(arguments: ["https://example.com", "otpauthx://example", "not otpauth://", ""])
  func ignoresNonPasswordPayloads(_ payload: String) {
    #expect(!ClipboardImageSanitizer.isOneTimePasswordPayload(payload))
  }

  private func qrImage(for payload: String, scale: CGFloat = 8) throws -> CGImage {
    let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
    filter.setValue(Data(payload.utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    let output = try #require(filter.outputImage)
    let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    return try #require(CIContext().createCGImage(scaled, from: scaled.extent))
  }

  @Test func rejectsOneTimePasswordQRCodeAndAcceptsOtherImages() throws {
    let otpImage = try qrImage(for: "otpauth://totp/EXAMPLE?secret=JBSWY3DPEHPK3PXP")
    #expect(ClipboardImageSanitizer.containsOneTimePasswordQRCode(in: otpImage))

    let webImage = try qrImage(for: "https://example.com")
    #expect(!ClipboardImageSanitizer.containsOneTimePasswordQRCode(in: webImage))

    let plainImage = try makeImage()
    #expect(!ClipboardImageSanitizer.containsOneTimePasswordQRCode(in: plainImage))
  }
}
