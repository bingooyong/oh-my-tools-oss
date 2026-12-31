import CryptoKit
import Darwin
import Foundation

/// Manages on-demand local GGUF models and the `llama-server` runtime binary under
/// `~/Library/Application Support/MacDevPilot/userData/`.
public actor LocalLLMModelStore {
  public static let ggufMagicBytes: [UInt8] = [0x47, 0x47, 0x55, 0x46]  // "GGUF"
  public static let manifestFilename = "manifest.json"
  private static let hashChunkSize = 1_048_576  // 1 MiB streaming buffer

  public nonisolated let userDataDirectory: URL
  public nonisolated var modelsDirectory: URL {
    userDataDirectory.appendingPathComponent("models", isDirectory: true)
  }
  public nonisolated var runtimeDirectory: URL {
    userDataDirectory.appendingPathComponent("runtime", isDirectory: true)
  }
  public nonisolated var llamaServerDirectory: URL {
    runtimeDirectory.appendingPathComponent("llama-server", isDirectory: true)
  }
  public nonisolated var managedLlamaServerURL: URL {
    llamaServerDirectory.appendingPathComponent("llama-server", isDirectory: false)
  }

  public init(userDataDirectory: URL? = nil) throws {
    let resolved: URL
    if let userDataDirectory {
      guard PathResolver.isAbsoluteFileURL(userDataDirectory) else {
        throw LocalLLMModelStoreError.unsafeStorage
      }
      resolved = userDataDirectory.standardizedFileURL
    } else if let defaultDir = Self.defaultUserDataDirectory() {
      resolved = defaultDir
    } else {
      throw LocalLLMModelStoreError.unsafeStorage
    }
    self.userDataDirectory = resolved
  }

  public static func defaultUserDataDirectory() -> URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("MacDevPilot", isDirectory: true)
      .appendingPathComponent("userData", isDirectory: true)
  }

  public func ensureDirectories() throws {
    let fileManager = FileManager.default
    let appDir = userDataDirectory.deletingLastPathComponent()
    for directory in [appDir, userDataDirectory, modelsDirectory, runtimeDirectory, llamaServerDirectory] {
      try Self.ensurePrivateDirectory(directory, fileManager: fileManager)
    }
  }

  public func importLocalGGUF(
    from sourceURL: URL,
    id: String,
    displayName: String? = nil,
    quantization: String = "Q4_K_M",
    contextLength: Int = 8_192,
    minimumRAMGiB: Int = 4,
    expectedSHA256: String? = nil,
    source: LocalLLMModelSource = .localImport,
    overwrite: Bool = false
  ) async throws -> LocalLLMInstalledModel {
    try Self.validateModelID(id)
    if let expectedSHA256 {
      try Self.validateSHA256Hex(expectedSHA256)
    }
    guard PathResolver.isAbsoluteFileURL(sourceURL) else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
    let resolvedSource = sourceURL.resolvingSymlinksInPath().standardizedFileURL
    guard resolvedSource.pathExtension.lowercased() == "gguf" else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
    let values = try? resolvedSource.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values?.isRegularFile == true, let rawSize = values?.fileSize, rawSize > 4 else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
    try Self.validateGGUFHeader(at: resolvedSource)
    let actualSHA = try Self.sha256(of: resolvedSource)
    if let expected = expectedSHA256?.lowercased(), actualSHA != expected {
      throw LocalLLMModelStoreError.checksumMismatch(expected: expected, actual: actualSHA)
    }

    try ensureDirectories()
    let modelDir = modelsDirectory.appendingPathComponent(id, isDirectory: true)
    let fileManager = FileManager.default
    if fileManager.fileExists(atPath: modelDir.path) {
      if overwrite {
        try fileManager.removeItem(at: modelDir)
      } else {
        throw LocalLLMModelStoreError.alreadyExists(id)
      }
    }
    try Self.ensurePrivateDirectory(modelDir, fileManager: fileManager)

    let filename = try Self.sanitizedGGUFFilename(resolvedSource.lastPathComponent)
    let destinationURL = modelDir.appendingPathComponent(filename, isDirectory: false)
    do {
      try fileManager.copyItem(at: resolvedSource, to: destinationURL)
    } catch {
      try? fileManager.removeItem(at: modelDir)
      throw LocalLLMModelStoreError.ioFailed
    }

    let manifest = LocalLLMModelManifest(
      id: id,
      displayName: displayName?.isEmpty == false ? displayName! : id,
      filename: filename,
      sha256: actualSHA,
      sizeBytes: UInt64(rawSize),
      quantization: quantization,
      contextLength: max(512, contextLength),
      minimumRAMGiB: max(1, minimumRAMGiB),
      source: source,
      importedAt: Date()
    )
    let manifestURL = modelDir.appendingPathComponent(Self.manifestFilename, isDirectory: false)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    do {
      let data = try encoder.encode(manifest)
      try data.write(to: manifestURL, options: .atomic)
    } catch {
      try? fileManager.removeItem(at: modelDir)
      throw LocalLLMModelStoreError.ioFailed
    }
    return LocalLLMInstalledModel(
      manifest: manifest, directoryURL: modelDir, modelFileURL: destinationURL)
  }

  public func verifyModel(id: String) throws -> LocalLLMInstalledModel {
    let installed = try installedModel(id: id)
    try Self.validateGGUFHeader(at: installed.modelFileURL)
    let actualSHA = try Self.sha256(of: installed.modelFileURL)
    guard actualSHA == installed.manifest.sha256.lowercased() else {
      throw LocalLLMModelStoreError.checksumMismatch(
        expected: installed.manifest.sha256.lowercased(), actual: actualSHA)
    }
    return installed
  }

  public func installedModel(id: String) throws -> LocalLLMInstalledModel {
    try Self.validateModelID(id)
    let modelDir = modelsDirectory.appendingPathComponent(id, isDirectory: true)
    var dirStat = stat()
    guard lstat(modelDir.path, &dirStat) == 0 else {
      throw LocalLLMModelStoreError.modelNotFound(id)
    }
    guard (dirStat.st_mode & S_IFMT) == S_IFDIR, dirStat.st_uid == getuid() else {
      throw LocalLLMModelStoreError.unsafeStorage
    }
    let manifestURL = modelDir.appendingPathComponent(Self.manifestFilename, isDirectory: false)
    var manifestStat = stat()
    guard lstat(manifestURL.path, &manifestStat) == 0 else {
      throw LocalLLMModelStoreError.modelNotFound(id)
    }
    guard (manifestStat.st_mode & S_IFMT) == S_IFREG, manifestStat.st_uid == getuid() else {
      throw LocalLLMModelStoreError.manifestCorrupted
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let manifest: LocalLLMModelManifest
    do {
      let data = try Data(contentsOf: manifestURL)
      manifest = try decoder.decode(LocalLLMModelManifest.self, from: data)
    } catch {
      throw LocalLLMModelStoreError.manifestCorrupted
    }
    guard manifest.id == id else {
      throw LocalLLMModelStoreError.manifestCorrupted
    }
    let safeFilename = try Self.sanitizedGGUFFilename(manifest.filename)
    let modelFileURL = modelDir.appendingPathComponent(safeFilename, isDirectory: false)
    var modelStat = stat()
    guard lstat(modelFileURL.path, &modelStat) == 0,
      (modelStat.st_mode & S_IFMT) == S_IFREG,
      modelStat.st_uid == getuid()
    else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
    return LocalLLMInstalledModel(
      manifest: manifest, directoryURL: modelDir, modelFileURL: modelFileURL)
  }

  public func listInstalledModels() throws -> [LocalLLMInstalledModel] {
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: modelsDirectory.path) else { return [] }
    let contents = try fileManager.contentsOfDirectory(
      at: modelsDirectory, includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles])
    var results: [LocalLLMInstalledModel] = []
    for entry in contents {
      let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
      guard isDir else { continue }
      let id = entry.lastPathComponent
      if let model = try? installedModel(id: id) {
        results.append(model)
      }
    }
    return results.sorted { $0.id < $1.id }
  }

  public func deleteModel(id: String) throws {
    try Self.validateModelID(id)
    let modelDir = modelsDirectory.appendingPathComponent(id, isDirectory: true)
    guard FileManager.default.fileExists(atPath: modelDir.path) else {
      throw LocalLLMModelStoreError.modelNotFound(id)
    }
    try FileManager.default.removeItem(at: modelDir)
  }

  public func resolveLlamaServerBinary(
    override: URL? = nil,
    architecture: LocalLLMArchitecture = .current
  ) throws -> LocalLLMRuntimeBinaryInfo {
    if let override {
      guard let executable = try? ToolLocator.executable(at: override) else {
        throw LocalLLMModelStoreError.runtimeNotFound
      }
      return LocalLLMRuntimeBinaryInfo(
        executableURL: executable, source: .override, architecture: architecture)
    }
    if let managed = try? ToolLocator.executable(at: managedLlamaServerURL) {
      return LocalLLMRuntimeBinaryInfo(
        executableURL: managed, source: .managedUserData, architecture: architecture)
    }
    if let locator = try? ToolLocator(),
      let located = try? locator.locate("llama-server")
    {
      return LocalLLMRuntimeBinaryInfo(
        executableURL: located.executableURL, source: .systemToolLocator,
        architecture: architecture)
    }
    throw LocalLLMModelStoreError.runtimeNotFound
  }

  public static func sha256(of fileURL: URL) throws -> String {
    guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
      throw LocalLLMModelStoreError.ioFailed
    }
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      let chunk = try handle.read(upToCount: hashChunkSize) ?? Data()
      if chunk.isEmpty { break }
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  public static func validateGGUFHeader(at fileURL: URL) throws {
    guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
    defer { try? handle.close() }
    guard let header = try? handle.read(upToCount: 4),
      header.count == 4,
      Array(header) == ggufMagicBytes
    else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
  }

  static func validateModelID(_ id: String) throws {
    guard !id.isEmpty, id.utf8.count <= 128, id != ".", id != "..",
      !id.contains(".."),
      id.utf8.allSatisfy({
        $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0)
          || (97...122).contains($0)
      })
    else {
      throw LocalLLMModelStoreError.invalidModelID
    }
  }

  private static func validateSHA256Hex(_ hex: String) throws {
    guard hex.count == 64,
      hex.utf8.allSatisfy({
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
      })
    else {
      throw LocalLLMModelStoreError.invalidChecksumFormat
    }
  }

  private static func sanitizedGGUFFilename(_ name: String) throws -> String {
    guard !name.isEmpty, name.utf8.count <= 255,
      !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
      name != ".", name != "..",
      name.lowercased().hasSuffix(".gguf")
    else {
      throw LocalLLMModelStoreError.invalidModelFile
    }
    return name
  }

  private static func ensurePrivateDirectory(_ url: URL, fileManager: FileManager) throws {
    var isDir: ObjCBool = false
    if fileManager.fileExists(atPath: url.path, isDirectory: &isDir) {
      guard isDir.boolValue else { throw LocalLLMModelStoreError.unsafeStorage }
      var status = stat()
      guard lstat(url.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFDIR,
        status.st_uid == getuid()
      else { throw LocalLLMModelStoreError.unsafeStorage }
      return
    }
    try fileManager.createDirectory(
      at: url, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
  }
}
