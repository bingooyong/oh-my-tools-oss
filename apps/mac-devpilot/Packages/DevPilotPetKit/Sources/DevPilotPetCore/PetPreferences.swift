import Foundation

public struct PetPoint: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

public struct PetPreferences: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 1
  public static let defaultPackID = "devpilot.pip.aloha"

  public var schemaVersion: Int
  public var enabled: Bool
  public var selectedPackID: String
  public var scale: Int
  public var anchorCorner: PetAnchorCorner
  public var customOrigin: PetPoint?
  public var miniEdgePeek: Bool
  public var autoHideAtEdge: Bool
  public var clickThroughWhenIdle: Bool
  public var hideInFullscreen: Bool
  public var muted: Bool
  public var radarBridgeEnabled: Bool
  public var reducedMotion: Bool

  public init(
    schemaVersion: Int = PetPreferences.currentSchemaVersion,
    enabled: Bool = false,
    selectedPackID: String = PetPreferences.defaultPackID,
    scale: Int = 3,
    anchorCorner: PetAnchorCorner = .bottomRight,
    customOrigin: PetPoint? = nil,
    miniEdgePeek: Bool = false,
    autoHideAtEdge: Bool = true,
    clickThroughWhenIdle: Bool = false,
    hideInFullscreen: Bool = true,
    muted: Bool = false,
    radarBridgeEnabled: Bool = true,
    reducedMotion: Bool = false
  ) {
    self.schemaVersion = schemaVersion
    self.enabled = enabled
    self.selectedPackID = selectedPackID
    self.scale = min(4, max(2, scale))
    self.anchorCorner = anchorCorner
    self.customOrigin = customOrigin
    self.miniEdgePeek = miniEdgePeek
    self.autoHideAtEdge = autoHideAtEdge
    self.clickThroughWhenIdle = clickThroughWhenIdle
    self.hideInFullscreen = hideInFullscreen
    self.muted = muted
    self.radarBridgeEnabled = radarBridgeEnabled
    self.reducedMotion = reducedMotion
  }

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case enabled
    case selectedPackID
    case scale
    case anchorCorner
    case customOrigin
    case miniEdgePeek
    case autoHideAtEdge
    case clickThroughWhenIdle
    case hideInFullscreen
    case muted
    case radarBridgeEnabled
    case reducedMotion
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
    self.enabled = try container.decode(Bool.self, forKey: .enabled)
    self.selectedPackID = try container.decode(String.self, forKey: .selectedPackID)
    self.scale = min(4, max(2, try container.decode(Int.self, forKey: .scale)))
    self.anchorCorner = try container.decode(PetAnchorCorner.self, forKey: .anchorCorner)
    self.customOrigin = try container.decodeIfPresent(PetPoint.self, forKey: .customOrigin)
    self.miniEdgePeek = try container.decode(Bool.self, forKey: .miniEdgePeek)
    // Backward-compatible additive preference: older v1 payloads without this key default to true.
    self.autoHideAtEdge = try container.decodeIfPresent(Bool.self, forKey: .autoHideAtEdge) ?? true
    self.clickThroughWhenIdle = try container.decode(Bool.self, forKey: .clickThroughWhenIdle)
    self.hideInFullscreen = try container.decode(Bool.self, forKey: .hideInFullscreen)
    self.muted = try container.decode(Bool.self, forKey: .muted)
    self.radarBridgeEnabled = try container.decode(Bool.self, forKey: .radarBridgeEnabled)
    self.reducedMotion = try container.decode(Bool.self, forKey: .reducedMotion)
  }

  public func normalized() -> PetPreferences {
    var copy = self
    copy.schemaVersion = Self.currentSchemaVersion
    copy.scale = min(4, max(2, copy.scale))
    if copy.selectedPackID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      copy.selectedPackID = Self.defaultPackID
    }
    if let origin = copy.customOrigin, (!origin.x.isFinite || !origin.y.isFinite) {
      copy.customOrigin = nil
    }
    return copy
  }
}

public enum PetPreferencesStorageStatus: Equatable, Sendable {
  case absent
  case loaded
  case corrupt
  case unsupportedVersion
}

public enum PetPreferencesError: Error, Equatable, Sendable {
  case payloadTooLarge
  case corruptStorageRequiresExplicitReset
}

/// Bounded UserDefaults envelope store (`<= 16 KiB`).
/// Preserves corrupt or future-version raw bytes untouched and fails closed to `enabled = false`
/// until `reset()` is explicitly invoked.
public final class PetPreferencesStore: @unchecked Sendable {
  public static let defaultKey = "devpilot.pet.preferences.v1"
  public static let maximumPayloadBytes = 16_384

  private let defaults: UserDefaults
  private let key: String
  private let lock = NSLock()
  private var cachedPreferences: PetPreferences
  private var cachedStatus: PetPreferencesStorageStatus

  public var preferences: PetPreferences {
    lock.withLock { cachedPreferences }
  }

  public var storageStatus: PetPreferencesStorageStatus {
    lock.withLock { cachedStatus }
  }

  public init(defaults: UserDefaults = .standard, key: String = PetPreferencesStore.defaultKey) {
    self.defaults = defaults
    self.key = key
    let (loaded, status) = Self.readFromDefaults(defaults, key: key)
    self.cachedPreferences = loaded
    self.cachedStatus = status
  }

  public func reload() {
    let (loaded, status) = Self.readFromDefaults(defaults, key: key)
    lock.withLock {
      cachedPreferences = loaded
      cachedStatus = status
    }
  }

  public func save(_ next: PetPreferences) throws {
    let normalized = next.normalized()
    try lock.withLock {
      if cachedStatus == .corrupt || cachedStatus == .unsupportedVersion {
        throw PetPreferencesError.corruptStorageRequiresExplicitReset
      }
      let data = try JSONEncoder().encode(normalized)
      guard data.count <= Self.maximumPayloadBytes else {
        throw PetPreferencesError.payloadTooLarge
      }
      defaults.set(data, forKey: key)
      cachedPreferences = normalized
      cachedStatus = .loaded
    }
  }

  public func reset() {
    lock.withLock {
      defaults.removeObject(forKey: key)
      cachedPreferences = PetPreferences()
      cachedStatus = .absent
    }
  }

  private static func readFromDefaults(
    _ defaults: UserDefaults,
    key: String
  ) -> (PetPreferences, PetPreferencesStorageStatus) {
    guard let rawObject = defaults.object(forKey: key) else {
      return (PetPreferences(), .absent)
    }
    guard let data = rawObject as? Data, data.count <= maximumPayloadBytes else {
      return (PetPreferences(enabled: false), .corrupt)
    }
    struct VersionProbe: Decodable { let schemaVersion: Int }
    guard let probe = try? JSONDecoder().decode(VersionProbe.self, from: data) else {
      return (PetPreferences(enabled: false), .corrupt)
    }
    guard probe.schemaVersion == PetPreferences.currentSchemaVersion else {
      return (PetPreferences(enabled: false), .unsupportedVersion)
    }
    guard let decoded = try? JSONDecoder().decode(PetPreferences.self, from: data) else {
      return (PetPreferences(enabled: false), .corrupt)
    }
    return (decoded.normalized(), .loaded)
  }
}
