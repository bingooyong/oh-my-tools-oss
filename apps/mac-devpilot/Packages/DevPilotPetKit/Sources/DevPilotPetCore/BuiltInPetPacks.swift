import Foundation

public enum BuiltInPetPacks {
  public static func load() -> [PetPack] {
    guard let root = Bundle.module.resourceURL?.appendingPathComponent("Pets"),
      let urls = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    else { return [] }
    return urls.filter { $0.pathExtension == "petpack" }
      .compactMap { try? PetPackValidator.validate(directory: $0) }
      .sorted { $0.id < $1.id }
  }
}
public struct PetPackRepository: Sendable {
  public var builtIn: [PetPack]
  public var imported: [PetPack]
  public init(builtIn: [PetPack] = BuiltInPetPacks.load(), imported: [PetPack] = []) {
    self.builtIn = builtIn
    self.imported = imported
  }
  public var all: [PetPack] {
    var result = builtIn
    for pack in imported where !result.contains(where: { $0.id == pack.id }) { result.append(pack) }
    return result
  }
  public func resolve(selectedPackID: String) -> PetPack? {
    all.first(where: { $0.id == selectedPackID }) ?? builtIn.first ?? all.first
  }
}
