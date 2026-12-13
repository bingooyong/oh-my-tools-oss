import CoreGraphics
import Foundation

public struct PetPackState: Codable, Equatable, Sendable {
  public var frames: [Int]
  public var fps: Int
  public init(frames: [Int], fps: Int) { self.frames = frames; self.fps = fps }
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
  public init(schemaVersion: Int, id: String, displayName: String, author: String, license: String, sourceSize: PetSize, defaultScale: Int, spritesheet: PetSpritesheet, states: [String: PetPackState]) {
    self.schemaVersion = schemaVersion; self.id = id; self.displayName = displayName; self.author = author; self.license = license; self.sourceSize = sourceSize; self.defaultScale = defaultScale; self.spritesheet = spritesheet; self.states = states
  }
}
public struct PetSize: Codable, Equatable, Sendable {
  public var width: Int
  public var height: Int
  public init(width: Int, height: Int) { self.width = width; self.height = height }
}
public struct PetSpritesheet: Codable, Equatable, Sendable {
  public var file: String
  public var columns: Int
  public var rows: Int
  public init(file: String = "sprites.png", columns: Int, rows: Int) { self.file = file; self.columns = columns; self.rows = rows }
}
public struct PetPack: Equatable, Sendable {
  public let manifest: PetPackManifest
  public let directoryURL: URL
  public init(manifest: PetPackManifest, directoryURL: URL) { self.manifest = manifest; self.directoryURL = directoryURL }
  public var id: String { manifest.id }
  public var displayName: String { manifest.displayName }
  public var states: [String: PetPackState] { manifest.states }
}
public struct PetSpriteAtlasFrame: Equatable, Sendable {
  public var column: Int
  public var row: Int
  public var columns: Int
  public var rows: Int
  public init(column: Int, row: Int, columns: Int, rows: Int) { self.column = column; self.row = row; self.columns = columns; self.rows = rows }
  public var contentsRect: CGRect {
    let width = 1.0 / Double(columns)
    let height = 1.0 / Double(rows)
    return CGRect(x: Double(column) * width, y: 1.0 - Double(row + 1) * height, width: width, height: height)
  }
}
