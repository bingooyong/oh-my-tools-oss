import AppKit
import Foundation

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
  let readRestoreMarker: () -> Data?
}

@MainActor protocol ClipboardPasteboard {
  var changeCount: Int { get }
  var permission: ClipboardPermission { get }
  func snapshot() -> ClipboardBoardSnapshot?
  func restore(text: String, marker: Data) -> Int?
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
      metadata: metadata, readText: { item?.data(forType: .string) },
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
}
