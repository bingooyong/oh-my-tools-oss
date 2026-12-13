import Foundation
import UniformTypeIdentifiers
import os

public enum FileAction: Sendable {
  case open
  case reveal
  case copyPath
}

public enum FileActionError: Error, Equatable, Sendable {
  case invalidResult
  case rootUnavailable
  case targetChanged
  case unsafeLink
  case unsupportedType
  case executable
  case openFailed
  case revealFailed
  case copyFailed
}

public enum FileActionOutcome: Equatable, Sendable {
  case opened(URL)
  case revealed(URL)
  case copiedPath(String)

  public var origin: ActionOrigin { .fileSearch }
}

/// The index invalidates a ticket when a query is superseded, even while the selected
/// action is waiting for the main actor. Only the current index can issue a ticket.
final class FileActionTicket: Sendable {
  private let valid = OSAllocatedUnfairLock(initialState: true)
  func invalidate() { valid.withLock { $0 = false } }
  var isValid: Bool { valid.withLock { $0 } }
}

public struct FileActionExecutor: Sendable {
  public typealias URLAction = @MainActor @Sendable (URL) -> Bool
  public typealias PathAction = @MainActor @Sendable (String) -> Bool

  private let openURL: URLAction
  private let revealURL: URLAction
  private let copyPath: PathAction

  public init(
    openURL: @escaping URLAction = { _ in true },
    revealURL: @escaping URLAction = { _ in true },
    copyPath: @escaping PathAction = { _ in true }
  ) {
    self.openURL = openURL
    self.revealURL = revealURL
    self.copyPath = copyPath
  }

  @MainActor
  public func execute(
    _ action: FileAction, result: FileSearchResultDTO, in root: FileSearchRoot
  ) throws -> FileActionOutcome {
    let directory = try root.open()
    let components = try FileSearchPath.normalizeRelativePath(result.relativePath)
      .split(separator: "/").map(String.init)
    guard !components.isEmpty else { throw FileActionError.invalidResult }
    var target = directory
    for component in components {
      target = try target.openChild(component, directoryOnly: false)
    }
    guard target.kind == result.kind, target.snapshot == result.snapshot else {
      throw FileActionError.targetChanged
    }
    let url = try FileSearchPath.url(for: result.relativePath, under: root.url)
    switch action {
    case .copyPath:
      guard copyPath(url.path) else { throw FileActionError.copyFailed }
      return .copiedPath(url.path)
    case .open:
      try Self.validateOpen(result)
      guard openURL(url) else { throw FileActionError.openFailed }
      return .opened(url)
    case .reveal:
      guard revealURL(url) else { throw FileActionError.revealFailed }
      return .revealed(url)
    }
  }

  static func validateOpen(_ result: FileSearchResultDTO) throws {
    guard result.kind == .regularFile else { throw FileActionError.unsupportedType }
    guard result.snapshot.permissions & 0o111 == 0 else { throw FileActionError.executable }
    let ext = (result.displayName as NSString).pathExtension.lowercased()
    guard !ext.isEmpty, let type = UTType(filenameExtension: ext), !type.isDynamic,
      !type.conforms(to: .executable), !type.conforms(to: .script),
      !type.conforms(to: .bundle), !type.conforms(to: .package),
      type.conforms(to: .text) || type.conforms(to: .image) || type.conforms(to: .pdf)
    else { throw FileActionError.unsupportedType }
  }

  @MainActor
  func perform(
    _ action: FileAction, url: URL, target: FileSearchDescriptor, ticket: FileActionTicket
  ) throws -> FileActionOutcome {
    do {
      try target.checkBinding()
    } catch FileIdentityError.unsafeLink {
      throw FileActionError.unsafeLink
    } catch {
      throw FileActionError.targetChanged
    }
    try Task.checkCancellation()
    guard ticket.isValid else { throw FileActionError.invalidResult }
    switch action {
    case .copyPath:
      guard copyPath(url.path) else { throw FileActionError.copyFailed }
      return .copiedPath(url.path)
    case .open:
      guard openURL(url) else { throw FileActionError.openFailed }
      return .opened(url)
    case .reveal:
      guard revealURL(url) else { throw FileActionError.revealFailed }
      return .revealed(url)
    }
  }
}
