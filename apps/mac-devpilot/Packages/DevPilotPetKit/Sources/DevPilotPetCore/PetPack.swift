import CoreGraphics
import Foundation

public struct PetSize: Codable, Equatable, Sendable {
  public var width: Int
  public var height: Int

  public init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }
}

public struct PetSpritesheet: Codable, Equatable, Sendable {
  public var file: String
  public var columns: Int
  public var rows: Int

  public init(file: String, columns: Int, rows: Int) {
    self.file = file
    self.columns = columns
    self.rows = rows
  }
}

public struct PetPackState: Codable, Equatable, Sendable {
  public var frames: [Int]
  public var fps: Int

  public init(frames: [Int], fps: Int) {
    self.frames = frames
    self.fps = fps
  }
}

public struct PetPackManifest: Codable, Equatable, Sendable {
  public var schemaVersion: Int
  public var id: String
  public var displayName: String
  public var author: String
  public var license: String
  public var sourceSize: PetSize
  public var defaultScale: Int
  public var spritesheet: PetSpritesheet
  public var states: [String: PetPackState]
  public var sourceURL: String?
  public var contentDigestSHA256: String?

  public init(
    schemaVersion: Int = 1,
    id: String,
    displayName: String,
    author: String,
    license: String,
    sourceSize: PetSize,
    defaultScale: Int = 3,
    spritesheet: PetSpritesheet,
    states: [String: PetPackState],
    sourceURL: String? = nil,
    contentDigestSHA256: String? = nil
  ) {
    self.schemaVersion = schemaVersion
    self.id = id
    self.displayName = displayName
    self.author = author
    self.license = license
    self.sourceSize = sourceSize
    self.defaultScale = defaultScale
    self.spritesheet = spritesheet
    self.states = states
    self.sourceURL = sourceURL
    self.contentDigestSHA256 = contentDigestSHA256
  }
}

public struct PetPack: Equatable, Identifiable, Sendable {
  public let manifest: PetPackManifest
  public let directoryURL: URL
  public let isBuiltIn: Bool

  public var id: String { manifest.id }
  public var displayName: String { manifest.displayName }
  public var spritesheetURL: URL { directoryURL.appendingPathComponent(manifest.spritesheet.file) }
  public var previewURL: URL { directoryURL.appendingPathComponent("preview.png") }

  public init(manifest: PetPackManifest, directoryURL: URL, isBuiltIn: Bool = false) {
    self.manifest = manifest
    self.directoryURL = directoryURL
    self.isBuiltIn = isBuiltIn
  }

  /// Resolves the animation frames and bounded FPS for a given `PetPhase`.
  public func animation(for phase: PetPhase) -> PetPackState {
    if let direct = manifest.states[phase.spriteStateKey], !direct.frames.isEmpty {
      return direct
    }
    if phase == .secretBlocked, let err = manifest.states["errorUnhealthy"], !err.frames.isEmpty {
      return err
    }
    if let idle = manifest.states["idle"], !idle.frames.isEmpty {
      return idle
    }
    return PetPackState(frames: [0], fps: 0)
  }

  /// Resolves the dedicated sideways peeking + waving animation used when collapsed at the screen edge.
  /// External packs that do not define `edgePeek` gracefully fall back to their waving (`needsApproval`)
  /// or `idle` frames.
  public func edgePeekAnimation() -> PetPackState {
    if let peek = manifest.states["edgePeek"], !peek.frames.isEmpty {
      return peek
    }
    if let wave = manifest.states["needsApproval"], !wave.frames.isEmpty {
      return wave
    }
    return animation(for: .idle)
  }

  /// Computes the atlas cell rectangle for a row-major frame index.
  public func atlasFrame(forIndex index: Int) -> PetSpriteAtlasFrame {
    let cols = max(1, manifest.spritesheet.columns)
    let rows = max(1, manifest.spritesheet.rows)
    let total = cols * rows
    let safeIndex = min(max(0, index), total - 1)
    return PetSpriteAtlasFrame(
      column: safeIndex % cols,
      row: safeIndex / cols,
      columns: cols,
      rows: rows
    )
  }
}

/// Pure normalized `CALayer.contentsRect` calculator.
/// Core Animation uses a bottom-left origin on macOS (`y = 0` at bottom), while PNG spritesheets
/// store row `0` at the top (`y = 1 - rowHeight`).
public struct PetSpriteAtlasFrame: Equatable, Sendable {
  public let column: Int
  public let row: Int
  public let columns: Int
  public let rows: Int

  public init(column: Int, row: Int, columns: Int, rows: Int) {
    self.column = column
    self.row = row
    self.columns = max(1, columns)
    self.rows = max(1, rows)
  }

  public var contentsRect: CGRect {
    let cellWidth = 1.0 / Double(columns)
    let cellHeight = 1.0 / Double(rows)
    let originX = Double(column) * cellWidth
    let originY = 1.0 - Double(row + 1) * cellHeight
    return CGRect(x: originX, y: originY, width: cellWidth, height: cellHeight)
  }
}
