import AppKit
import DevPilotCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ClipboardPermission: Equatable {
  case legacy, allowed, ask, denied
}

struct ClipboardBoardMetadata: Equatable {
  var itemTypes: [[String]]
  var boardTypes: [String]
}

/// Raw clipboard image bytes, kept undecoded so the expensive decode can run off the main thread.
enum ClipboardImagePayload: Sendable {
  /// Bytes already normalized to canonical PNG.
  case canonical(ClipboardImage)
  /// Bytes in an arbitrary image format copied from the pasteboard.
  case raw(Data)
}

@MainActor struct ClipboardBoardSnapshot {
  let metadata: ClipboardBoardMetadata
  let readText: () -> Data?
  let readImagePayload: () -> ClipboardImagePayload?
  let readRestoreMarker: () -> Data?

  init(
    metadata: ClipboardBoardMetadata,
    readText: @escaping () -> Data?,
    readImagePayload: @escaping () -> ClipboardImagePayload? = { nil },
    readRestoreMarker: @escaping () -> Data?
  ) {
    self.metadata = metadata
    self.readText = readText
    self.readImagePayload = readImagePayload
    self.readRestoreMarker = readRestoreMarker
  }
}

@MainActor protocol ClipboardPasteboard {
  var changeCount: Int { get }
  var permission: ClipboardPermission { get }
  func snapshot() -> ClipboardBoardSnapshot?
  func restore(text: String, marker: Data) -> Int?
  func restore(image: ClipboardImage, marker: Data) -> Int?
  /// Clears the system pasteboard and returns its new `changeCount`.
  @discardableResult
  func clearContents() -> Int
}

extension ClipboardPasteboard {
  func restore(image: ClipboardImage, marker: Data) -> Int? { nil }
  @discardableResult
  func clearContents() -> Int { changeCount }
}

@MainActor struct SystemClipboardPasteboard: ClipboardPasteboard {
  static let restoreMarkerType = NSPasteboard.PasteboardType("com.macdevpilot.clipboard.restore")
  static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
  static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
  private let pasteboard: @MainActor () -> NSPasteboard

  /// Writes tool/secret output to the system pasteboard with transient (and optionally concealed)
  /// markers plus a self-write marker so MacDevPilot's clipboard watcher never persists it.
  @discardableResult
  static func writeTransient(
    _ text: String, concealed: Bool = false, board: NSPasteboard = .general
  ) -> Bool {
    let item = NSPasteboardItem()
    let marker = Data(UUID().uuidString.utf8)
    guard item.setData(Data(text.utf8), forType: .string),
      item.setData(Data(), forType: transientType),
      item.setData(marker, forType: restoreMarkerType)
    else { return false }
    if concealed {
      _ = item.setData(Data(), forType: concealedType)
    }
    let count = board.prepareForNewContents(with: .currentHostOnly)
    return board.writeObjects([item]) && board.changeCount == count
  }

  init(pasteboard: @escaping @MainActor () -> NSPasteboard = { .general }) {
    self.pasteboard = pasteboard
  }

  var changeCount: Int { pasteboard().changeCount }

  var permission: ClipboardPermission {
    guard #available(macOS 15.4, *) else { return .legacy }
    switch pasteboard().accessBehavior {
    case .alwaysAllow: return .allowed
    case .default, .ask: return .ask
    case .alwaysDeny: return .denied
    @unknown default: return .denied
    }
  }

  func snapshot() -> ClipboardBoardSnapshot? {
    let board = pasteboard()
    return Self.snapshot(boardTypes: board.types) { board.pasteboardItems }
  }

  static func snapshot(
    boardTypes: [NSPasteboard.PasteboardType]?, readItems: () -> [NSPasteboardItem]?
  ) -> ClipboardBoardSnapshot? {
    guard let types = boardTypes else { return nil }
    let items = readItems()
    guard items != nil || types.isEmpty else { return nil }
    let metadata = ClipboardBoardMetadata(
      itemTypes: items?.map { $0.types.map(\.rawValue) } ?? [],
      boardTypes: types.map(\.rawValue))
    let item = items?.count == 1 ? items?.first : nil
    // Keep the inspected item so a later copy cannot substitute its contents.
    return ClipboardBoardSnapshot(
      metadata: metadata,
      readText: { item?.data(forType: .string) },
      readImagePayload: { item.flatMap(Self.imagePayload(from:)) },
      readRestoreMarker: { item?.data(forType: Self.restoreMarkerType) })
  }

  func restore(text: String, marker: Data) -> Int? {
    let item = NSPasteboardItem()
    guard item.setData(Data(text.utf8), forType: .string),
      item.setData(marker, forType: Self.restoreMarkerType)
    else { return nil }
    let board = pasteboard()
    let count = board.prepareForNewContents(with: .currentHostOnly)
    guard board.writeObjects([item]), board.changeCount == count else { return nil }
    return count
  }

  func restore(image: ClipboardImage, marker: Data) -> Int? {
    let item = NSPasteboardItem()
    guard item.setData(image.pngData, forType: .png),
      item.setData(marker, forType: Self.restoreMarkerType)
    else { return nil }
    let board = pasteboard()
    let count = board.prepareForNewContents(with: .currentHostOnly)
    guard board.writeObjects([item]), board.changeCount == count else { return nil }
    return count
  }

  @discardableResult
  func clearContents() -> Int {
    let board = pasteboard()
    board.clearContents()
    return board.changeCount
  }

  private static func selectImageType(from types: [NSPasteboard.PasteboardType])
    -> NSPasteboard.PasteboardType?
  {
    for preferred in ClipboardCapturePolicy.preferredImageTypes {
      if let match = types.first(where: { $0.rawValue.lowercased() == preferred }) {
        return match
      }
    }
    return types.first { UTType($0.rawValue)?.conforms(to: .image) == true }
  }

  private static func imagePayload(from item: NSPasteboardItem) -> ClipboardImagePayload? {
    guard let type = selectImageType(from: item.types),
      let rawData = item.data(forType: type),
      !rawData.isEmpty,
      rawData.count <= ClipboardCapturePolicy.maximumRawImageBytes
    else { return nil }
    return .raw(rawData)
  }
}

/// Outcome of clipboard image normalization.
///
/// The one-time-password QR case is kept apart from a generic rejection so a host can
/// report a *rule label* (for example `otpauth-qr`) without ever touching the image bytes.
enum ClipboardImageNormalizationResult: Sendable {
  case normalized(ClipboardImage)
  case rejectedOneTimePasswordQR
  case rejected
}

/// Turns raw clipboard image bytes into canonical PNG.
///
/// Decoding and PNG re-encoding cost 30-130 ms for a 5K screenshot, so the work runs on a
/// background executor and only the finished bytes cross back to the main thread.
enum ClipboardImageNormalizer {
  static func normalize(_ payload: ClipboardImagePayload) -> ClipboardImage? {
    switch normalizeResult(payload) {
    case .normalized(let image): return image
    case .rejectedOneTimePasswordQR, .rejected: return nil
    }
  }

  /// Same acceptance rules as `normalize(_:)`, but keeps the one-time-password QR rejection
  /// distinguishable so a host can surface a rule label only.
  static func normalizeResult(_ payload: ClipboardImagePayload) -> ClipboardImageNormalizationResult {
    switch payload {
    case .canonical(let image): return decode(image.pngData)
    case .raw(let rawData): return decode(rawData)
    }
  }

  private static func decode(_ rawData: Data) -> ClipboardImageNormalizationResult {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard
      let source = CGImageSourceCreateWithData(rawData as CFData, sourceOptions as CFDictionary),
      CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
      (1...ClipboardCapturePolicy.maximumImageDimension).contains(width),
      (1...ClipboardCapturePolicy.maximumImageDimension).contains(height),
      Int64(width) * Int64(height) <= ClipboardCapturePolicy.maximumImagePixels
    else { return .rejected }

    // A QR code can carry a TOTP seed, so every accepted image is decoded and scanned before it
    // is stored. The decode costs a few milliseconds and already runs off the main actor.
    guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions as CFDictionary)
    else { return .rejected }
    if ClipboardImageSanitizer.containsOneTimePasswordQRCode(in: cgImage) {
      return .rejectedOneTimePasswordQR
    }
    let pixelWidth = cgImage.width
    let pixelHeight = cgImage.height
    guard (1...ClipboardCapturePolicy.maximumImageDimension).contains(pixelWidth),
      (1...ClipboardCapturePolicy.maximumImageDimension).contains(pixelHeight),
      Int64(pixelWidth) * Int64(pixelHeight) <= ClipboardCapturePolicy.maximumImagePixels
    else { return .rejected }

    // PNG fast path: keep the source bytes, minus the chunks that can carry arbitrary text.
    if ClipboardCapturePolicy.permitsImage(
      pngData: rawData, pixelWidth: pixelWidth, pixelHeight: pixelHeight),
      let stripped = ClipboardImageSanitizer.strippingTextChunks(rawData)
    {
      return .normalized(
        ClipboardImage(pngData: stripped, pixelWidth: pixelWidth, pixelHeight: pixelHeight))
    }

    // Re-encode path: canonical PNG, stripped the same way.
    let bitmap = NSBitmapImageRep(cgImage: cgImage)
    guard let pngData = bitmap.representation(using: .png, properties: [:]),
      let stripped = ClipboardImageSanitizer.strippingTextChunks(pngData),
      ClipboardCapturePolicy.permitsImage(
        pngData: stripped, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    else { return .rejected }

    return .normalized(
      ClipboardImage(pngData: stripped, pixelWidth: pixelWidth, pixelHeight: pixelHeight))
  }
}
