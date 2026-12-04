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

@MainActor struct ClipboardBoardSnapshot {
  let metadata: ClipboardBoardMetadata
  let readText: () -> Data?
  let readImage: () -> ClipboardImage?
  let readRestoreMarker: () -> Data?

  init(
    metadata: ClipboardBoardMetadata,
    readText: @escaping () -> Data?,
    readImage: @escaping () -> ClipboardImage? = { nil },
    readRestoreMarker: @escaping () -> Data?
  ) {
    self.metadata = metadata
    self.readText = readText
    self.readImage = readImage
    self.readRestoreMarker = readRestoreMarker
  }
}

@MainActor protocol ClipboardPasteboard {
  var changeCount: Int { get }
  var permission: ClipboardPermission { get }
  func snapshot() -> ClipboardBoardSnapshot?
  func restore(text: String, marker: Data) -> Int?
  func restore(image: ClipboardImage, marker: Data) -> Int?
}

extension ClipboardPasteboard {
  func restore(image: ClipboardImage, marker: Data) -> Int? { nil }
}

@MainActor struct SystemClipboardPasteboard: ClipboardPasteboard {
  static let restoreMarkerType = NSPasteboard.PasteboardType("com.macdevpilot.clipboard.restore")
  private let pasteboard: @MainActor () -> NSPasteboard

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
      readImage: { item.flatMap(Self.extractImage(from:)) },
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

  private static func extractImage(from item: NSPasteboardItem) -> ClipboardImage? {
    guard let type = selectImageType(from: item.types),
      let rawData = item.data(forType: type),
      !rawData.isEmpty,
      rawData.count <= ClipboardCapturePolicy.maximumRawImageBytes
    else { return nil }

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
    else { return nil }

    if ClipboardCapturePolicy.permitsImage(
      pngData: rawData, pixelWidth: width, pixelHeight: height)
    {
      return ClipboardImage(pngData: rawData, pixelWidth: width, pixelHeight: height)
    }

    guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions as CFDictionary)
    else { return nil }
    let pixelWidth = cgImage.width
    let pixelHeight = cgImage.height
    guard (1...ClipboardCapturePolicy.maximumImageDimension).contains(pixelWidth),
      (1...ClipboardCapturePolicy.maximumImageDimension).contains(pixelHeight),
      Int64(pixelWidth) * Int64(pixelHeight) <= ClipboardCapturePolicy.maximumImagePixels
    else { return nil }

    let bitmap = NSBitmapImageRep(cgImage: cgImage)
    guard let pngData = bitmap.representation(using: .png, properties: [:]),
      ClipboardCapturePolicy.permitsImage(
        pngData: pngData, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    else { return nil }

    return ClipboardImage(pngData: pngData, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
  }
}
