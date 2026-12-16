import Foundation
import ImageIO
import Vision

/// Serialize Vision work and bound decoded pixels independently of the size of the stored original.
public actor ClipboardTextRecognizer {
  public enum Failure: Error {
    case empty, tooLong, sensitive
  }

  public init() {}

  public func recognize(_ image: ClipboardImage) throws -> String {
    try Task.checkCancellation()
    return try autoreleasepool {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 4096,
        kCGImageSourceShouldCache: false,
      ]
      guard
        ClipboardCapturePolicy.permitsImage(
          pngData: image.pngData, pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight),
        let source = CGImageSourceCreateWithData(image.pngData as CFData, nil),
        let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
      else { throw ClipboardHistoryError.invalidImage }
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
      request.usesLanguageCorrection = true
      try Task.checkCancellation()
      try VNImageRequestHandler(cgImage: bitmap).perform([request])
      try Task.checkCancellation()
      return try Self.indexableText(
        (request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }
  }

  static func indexableText(_ lines: [String]) throws -> String {
    let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw Failure.empty }
    guard text.utf8.count <= 16_384 else { throw Failure.tooLong }
    guard ClipboardCapturePolicy.permitsText(text) else { throw Failure.sensitive }
    return text
  }
}
