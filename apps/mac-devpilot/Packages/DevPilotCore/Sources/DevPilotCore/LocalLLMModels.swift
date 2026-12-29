import Foundation

public enum LocalLLMArchitecture: String, Codable, Equatable, Hashable, Sendable {
  case arm64
  case x86_64

  public static var current: LocalLLMArchitecture {
    #if arch(arm64)
      return .arm64
    #else
      return .x86_64
    #endif
  }

  public var supportsMetalOffload: Bool {
    self == .arm64
  }
}

public enum LocalLLMModelSource: Codable, Equatable, Hashable, Sendable {
  case catalog(id: String)
  case localImport
}

public struct LocalLLMCatalogEntry: Codable, Equatable, Hashable, Sendable, Identifiable {
  public let id: String
  public let displayName: String
  public let family: String
  public let parameterBillions: Double
  public let quantization: String
  public let filename: String
  public let expectedSHA256: String
  public let expectedSizeBytes: UInt64
  public let contextLength: Int
  public let minimumRAMGiB: Int
  public let downloadURL: URL?
  public let summary: String

  public init(
    id: String,
    displayName: String,
    family: String,
    parameterBillions: Double,
    quantization: String,
    filename: String,
    expectedSHA256: String,
    expectedSizeBytes: UInt64,
    contextLength: Int,
    minimumRAMGiB: Int,
    downloadURL: URL? = nil,
    summary: String
  ) {
    self.id = id
    self.displayName = displayName
    self.family = family
    self.parameterBillions = parameterBillions
    self.quantization = quantization
    self.filename = filename
    self.expectedSHA256 = expectedSHA256.lowercased()
    self.expectedSizeBytes = expectedSizeBytes
    self.contextLength = contextLength
    self.minimumRAMGiB = minimumRAMGiB
    self.downloadURL = downloadURL
    self.summary = summary
  }

  /// Curated 1.5B–3B Q4_K_M models suitable for on-device L1 inference on Apple Silicon Macs.
  public static let recommendedCatalog: [LocalLLMCatalogEntry] = [
    LocalLLMCatalogEntry(
      id: "qwen2.5-1.5b-instruct-q4_k_m",
      displayName: "Qwen 2.5 1.5B Instruct (Q4_K_M)",
      family: "Qwen2.5",
      parameterBillions: 1.5,
      quantization: "Q4_K_M",
      filename: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
      expectedSHA256: "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e",
      expectedSizeBytes: 1_117_320_736,
      contextLength: 32_768,
      minimumRAMGiB: 4,
      downloadURL: URL(
        string:
          "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf"
      ),
      summary: "Fastest 1.5B model for quick clipboard tagging and short local Q&A."
    ),
    LocalLLMCatalogEntry(
      id: "qwen2.5-3b-instruct-q4_k_m",
      displayName: "Qwen 2.5 3B Instruct (Q4_K_M)",
      family: "Qwen2.5",
      parameterBillions: 3.0,
      quantization: "Q4_K_M",
      filename: "qwen2.5-3b-instruct-q4_k_m.gguf",
      expectedSHA256: "626b4a6678b86442240e33df819e00132d3ba7dddfe1cdc4fbb18e0a9615c62d",
      expectedSizeBytes: 2_104_932_768,
      contextLength: 32_768,
      minimumRAMGiB: 8,
      downloadURL: URL(
        string:
          "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf"
      ),
      summary: "Balanced 3B Q4_K_M default for higher-accuracy offline organization and @bot."
    ),
    LocalLLMCatalogEntry(
      id: "llama-3.2-3b-instruct-q4_k_m",
      displayName: "Llama 3.2 3B Instruct (Q4_K_M)",
      family: "Llama-3.2",
      parameterBillions: 3.0,
      quantization: "Q4_K_M",
      filename: "llama-3.2-3b-instruct-q4_k_m.gguf",
      expectedSHA256: "6c1a2b41161032677be168d354123594c0e6e67d2b9227c84f296ad037c728ff",
      expectedSizeBytes: 2_019_377_696,
      contextLength: 8_192,
      minimumRAMGiB: 8,
      downloadURL: URL(
        string:
          "https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF/resolve/main/Llama-3.2-3B-Instruct-Q4_K_M.gguf"
      ),
      summary: "Compact 3B English-strong alternative in Q4_K_M quantization."
    ),
  ]

  public func resolvedDownloadURL(useMirror: Bool) -> URL? {
    guard let downloadURL else { return nil }
    guard useMirror,
      downloadURL.host?.lowercased() == "huggingface.co",
      var components = URLComponents(url: downloadURL, resolvingAgainstBaseURL: false)
    else {
      return downloadURL
    }
    components.host = "hf-mirror.com"
    return components.url ?? downloadURL
  }

  public static func catalogEntry(id: String) -> LocalLLMCatalogEntry? {
    recommendedCatalog.first { $0.id == id }
  }
}

public struct LocalLLMModelManifest: Codable, Equatable, Hashable, Sendable {
  public let id: String
  public let displayName: String
  public let filename: String
  public let sha256: String
  public let sizeBytes: UInt64
  public let quantization: String
  public let contextLength: Int
  public let minimumRAMGiB: Int
  public let source: LocalLLMModelSource
  public let importedAt: Date

  public init(
    id: String,
    displayName: String,
    filename: String,
    sha256: String,
    sizeBytes: UInt64,
    quantization: String,
    contextLength: Int,
    minimumRAMGiB: Int,
    source: LocalLLMModelSource,
    importedAt: Date = Date()
  ) {
    self.id = id
    self.displayName = displayName
    self.filename = filename
    self.sha256 = sha256.lowercased()
    self.sizeBytes = sizeBytes
    self.quantization = quantization
    self.contextLength = contextLength
    self.minimumRAMGiB = minimumRAMGiB
    self.source = source
    self.importedAt = importedAt
  }
}

public struct LocalLLMInstalledModel: Equatable, Hashable, Sendable, Identifiable {
  public let manifest: LocalLLMModelManifest
  public let directoryURL: URL
  public let modelFileURL: URL

  public var id: String { manifest.id }

  public init(manifest: LocalLLMModelManifest, directoryURL: URL, modelFileURL: URL) {
    self.manifest = manifest
    self.directoryURL = directoryURL
    self.modelFileURL = modelFileURL
  }
}

public struct LocalLLMRuntimeBinaryInfo: Equatable, Sendable {
  public enum Source: String, Codable, Equatable, Sendable {
    case managedUserData
    case systemToolLocator
    case override
  }

  public let executableURL: URL
  public let source: Source
  public let architecture: LocalLLMArchitecture

  public var supportsMetal: Bool {
    architecture.supportsMetalOffload
  }

  public init(
    executableURL: URL,
    source: Source,
    architecture: LocalLLMArchitecture = .current
  ) {
    self.executableURL = executableURL
    self.source = source
    self.architecture = architecture
  }
}

public enum LocalLLMModelStoreError: Error, Equatable, Sendable {
  case invalidModelID
  case invalidModelFile
  case invalidChecksumFormat
  case checksumMismatch(expected: String, actual: String)
  case modelNotFound(String)
  case alreadyExists(String)
  case manifestCorrupted
  case unsafeStorage
  case runtimeNotFound
  case ioFailed
}
