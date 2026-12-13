import Foundation

public enum BuiltInPetPacks {
  public static let preferredOrder: [String] = [
    "devpilot.pip.aloha",
    "devpilot.pip.hoodie",
    "devpilot.pip.astro",
    "devpilot.nyan.bit",
  ]

  public static var builtInIDs: Set<String> {
    Set(preferredOrder).union(load().map(\.id))
  }

  public static func load() -> [PetPack] {
    guard let root = Bundle.module.resourceURL?.appendingPathComponent("Pets", isDirectory: true),
      let urls = try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else { return [] }

    let loaded = urls
      .filter { $0.pathExtension == "petpack" }
      .compactMap {
        try? PetPackValidator.validate(directory: $0, isBuiltIn: true, stripAncillaryChunks: false)
      }

    return loaded.sorted { lhs, rhs in
      let li = preferredOrder.firstIndex(of: lhs.id) ?? Int.max
      let ri = preferredOrder.firstIndex(of: rhs.id) ?? Int.max
      if li != ri { return li < ri }
      return lhs.id < rhs.id
    }
  }
}

public struct PetPackRepository: Sendable {
  public var builtIn: [PetPack]
  public var imported: [PetPack]

  public init(
    builtIn: [PetPack] = BuiltInPetPacks.load(),
    imported: [PetPack] = PetPackImporter().listImportedPacks()
  ) {
    self.builtIn = builtIn
    self.imported = imported
  }

  public var all: [PetPack] {
    var result = builtIn
    for pack in imported where !result.contains(where: { $0.id == pack.id }) {
      result.append(pack)
    }
    return result
  }

  public func resolve(selectedPackID: String) -> PetPack? {
    all.first(where: { $0.id == selectedPackID }) ?? builtIn.first ?? all.first
  }
}
