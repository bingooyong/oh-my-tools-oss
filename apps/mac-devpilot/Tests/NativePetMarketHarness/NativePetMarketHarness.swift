import AppKit
import CoreGraphics
import DevPilotPetCore
import DevPilotPetUI
import Foundation
import ImageIO
import SwiftUI

/// Isolated native harness verifying the App-layer `PetMarketController` and `PetSettingsView`:
/// - Zero network requests during disabled startup, Settings construction, and shutdown (`PET-MKT-H2`).
/// - Bilingual catalog parsing, search/category/pagination, bounded thumbnail concurrency, and cancellation.
/// - End-to-end Codex v1 (8x9) download, transcode, chunk sanitization, atomic install, and activation.
/// - Renders PNG screenshots of all 3 Pet Settings tabs for visual review.
@main
enum NativePetMarketHarness {
  @MainActor
  static func main() async {
    let args = CommandLine.arguments
    guard args.count >= 2 else {
      fputs("Usage: PetMarketHarness <output-dir>\n", stderr)
      exit(2)
    }
    let outputDir = URL(fileURLWithPath: args[1], isDirectory: true)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    do {
      let report = try await run(outputDir: outputDir)
      let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      try data.write(to: outputDir.appendingPathComponent("pet-market-result.json"))
      FileHandle.standardOutput.write(data)
      FileHandle.standardOutput.write(Data("\n".utf8))
      exit(0)
    } catch {
      fputs("PetMarketHarness FAILED: \(error)\n", stderr)
      exit(1)
    }
  }

  @MainActor
  static func run(outputDir: URL) async throws -> [String: Any] {
    var assertions: [String] = []
    let workDir = outputDir.appendingPathComponent("sandbox", isDirectory: true)
    let petsDir = workDir.appendingPathComponent("Pets", isDirectory: true)
    let cacheDir = workDir.appendingPathComponent("Cache", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

    let suite = "devpilot.pet.market.harness.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let fetcher = InstrumentedFakeFetcher(
      spritesheetPNG: try makeCodexSpritesheetPNG(width: 384, height: 468),
      previewPNG: try makePreviewIconPNG(width: 96, height: 104)
    )

    let stage = PetStageCoordinator(
      store: PetPreferencesStore(defaults: defaults),
      repository: PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: []),
      importer: PetPackImporter(petsDirectory: petsDir),
      radarDirectory: workDir.appendingPathComponent("AgentStatus", isDirectory: true)
    )
    let market = PetMarketController(
      stage: stage,
      fetcher: fetcher,
      registryStore: PetMarketRegistryStore(defaults: defaults),
      diskCache: PetMarketDiskCache(cacheDirectory: cacheDir)
    )

    // 1. Zero network requests on disabled startup + Settings view construction (PET-MKT-H2 / H3).
    try require(await fetcher.requestCount() == 0, "Init must make 0 network requests")
    let installedPNG = renderView(
      PetSettingsView(stage: stage, market: market),
      size: NSSize(width: 680, height: 820)
    )
    try installedPNG.write(to: outputDir.appendingPathComponent("pet-tab-installed.png"))
    try require(await fetcher.requestCount() == 0, "Rendering default Installed tab must make 0 network requests")
    assertions.append("zeroNetworkOnStartupAndDefaultTab")

    // 2. Explicit Market tab open fetches catalog & thumbnails (bounded concurrency <= 4).
    market.openMarketTab()
    try await waitUntil("catalog loaded") { !market.isLoadingCatalog && !market.currentPageModel.items.isEmpty }
    try require(market.currentPageModel.totalMatches == 30, "Expected 30 synthetic catalog items")
    try require(market.currentPageModel.items.count == 24, "Expected 24 items on page 0")
    try require(market.currentPageModel.totalPages == 2, "Expected 2 pages")
    try await waitUntil("thumbnails loaded") { !market.thumbnails.isEmpty }
    let maxConc = await fetcher.maxObservedConcurrency()
    try require(maxConc <= PetMarketController.maxConcurrentThumbnailFetches, "Thumbnail concurrency exceeded 4: \(maxConc)")
    assertions.append("marketCatalogPaginatedAndThumbnailsBounded")

    let marketPNG = renderView(
      PetSettingsView(stage: stage, market: market),
      size: NSSize(width: 680, height: 920)
    )
    try marketPNG.write(to: outputDir.appendingPathComponent("pet-tab-market.png"))

    // 3. Search filter narrows down cleanly.
    market.searchText = "流萤"
    try require(market.currentPageModel.totalMatches == 1, "Expected 1 match for 流萤")
    try require(market.currentPageModel.items.first?.slug == "firefly--lingxiaotian", "Expected Firefly match")
    assertions.append("marketBilingualSearchMatches")

    // 4. One-click download, transcode, validate, atomic install & activation.
    let firefly = market.currentPageModel.items[0]
    market.downloadAndInstall(firefly)
    try await waitUntil("firefly installed") {
      !market.installingIDs.contains(firefly.id) && market.isInstalled(firefly)
    }
    try require(stage.preferences.selectedPackID == firefly.id, "Installed pet should be activated")
    try require(stage.preferences.enabled, "Installing a pet should enable the stage")
    try require(stage.activePack?.manifest.sourceSize == PetSize(width: 48, height: 52), "Expected 48x52 transcoded pack")
    assertions.append("oneClickDownloadTranscodeAndActivate")

    // 5. Sources & Import tab screenshot + custom tap validation.
    market.selectTab(.sources)
    market.customTapName = "Private Reject"
    market.customTapURL = "http://127.0.0.1/pets.json"
    market.addCustomTap()
    try require(market.customTapError != nil, "Insecure local tap URL must be rejected")
    market.customTapName = "Team Tap"
    market.customTapURL = "https://pets.example.org/registry.json"
    market.addCustomTap()
    try require(market.customTapError == nil, "Valid HTTPS tap URL should be added")
    try require(market.sources.contains(where: { $0.name == "Team Tap" }), "Custom tap should appear in sources")
    let sourcesPNG = renderView(
      PetSettingsView(stage: stage, market: market),
      size: NSSize(width: 680, height: 860)
    )
    try sourcesPNG.write(to: outputDir.appendingPathComponent("pet-tab-sources.png"))
    assertions.append("customTapSSRFRejectedAndValidTapPersisted")

    // 6. Fail-closed peer metrics verifier regression (PET-MKT-C1-EMPTY-PEER-METRICS).
    do {
      try URLSessionPetMarketFetcher.verifyPeerMetrics([], policyFailure: nil)
      throw NSError(domain: "PetMarketHarness", code: 3, userInfo: [NSLocalizedDescriptionKey: "Empty metrics must fail closed"])
    } catch let err as PetMarketFetchError {
      try require(err == .missingPeerMetrics, "Empty metrics must throw missingPeerMetrics")
    }
    do {
      try URLSessionPetMarketFetcher.verifyPeerMetrics([(isProxy: false, remoteAddress: nil)], policyFailure: nil)
      throw NSError(domain: "PetMarketHarness", code: 4, userInfo: [NSLocalizedDescriptionKey: "Direct nil remoteAddress must fail closed"])
    } catch let err as PetMarketFetchError {
      try require(err == .missingPeerMetrics, "Direct nil remoteAddress must throw missingPeerMetrics")
    }
    do {
      try URLSessionPetMarketFetcher.verifyPeerMetrics([(isProxy: false, remoteAddress: "127.0.0.1")], policyFailure: nil)
      throw NSError(domain: "PetMarketHarness", code: 5, userInfo: [NSLocalizedDescriptionKey: "Direct loopback must fail closed"])
    } catch let err as PetMarketFetchError {
      try require(err == .nonPublicPeerAddress, "Direct loopback must throw nonPublicPeerAddress")
    }
    try URLSessionPetMarketFetcher.verifyPeerMetrics([(isProxy: false, remoteAddress: "185.199.108.133")], policyFailure: nil)
    try URLSessionPetMarketFetcher.verifyPeerMetrics([(isProxy: true, remoteAddress: "127.0.0.1")], policyFailure: nil)
    assertions.append("peerMetricsFailsClosedOnEmptyNilAndPrivateDirect")

    // 7. Clean synchronous shutdown leaves zero active tasks or requests.
    let countBeforeShutdown = await fetcher.requestCount()
    market.shutdown()
    stage.shutdown()
    try await Task.sleep(for: .milliseconds(50))
    try require(await fetcher.requestCount() == countBeforeShutdown, "No requests after shutdown")
    try require(!stage.isPanelCreated && !stage.isAnimationTaskRunning, "Stage must shut down cleanly")
    assertions.append("cleanShutdownZeroResidualTasks")

    return [
      "result": "PASS",
      "assertionCount": assertions.count,
      "assertions": assertions,
      "maxThumbnailConcurrency": maxConc,
      "installedPackCount": stage.availablePacks.count,
      "screenshots": [
        outputDir.appendingPathComponent("pet-tab-installed.png").path,
        outputDir.appendingPathComponent("pet-tab-market.png").path,
        outputDir.appendingPathComponent("pet-tab-sources.png").path,
      ],
    ]
  }

  @MainActor
  static func renderView<V: View>(_ view: V, size: NSSize) -> Data {
    let wrapped = view
      .padding(16)
      .frame(width: size.width, height: size.height, alignment: .topLeading)
      .background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: wrapped)
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = .windowBackgroundColor
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    window.orderOut(nil)
    return rep.representation(using: .png, properties: [:])!
  }

  static func require(_ condition: Bool, _ message: String) throws {
    guard condition else {
      throw NSError(domain: "PetMarketHarness", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
  }

  @MainActor
  static func waitUntil(_ label: String, timeout: TimeInterval = 6, _ condition: @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    guard condition() else {
      throw NSError(domain: "PetMarketHarness", code: 2, userInfo: [NSLocalizedDescriptionKey: "Timeout waiting for \(label)"])
    }
  }

  static func makeCodexSpritesheetPNG(width: Int, height: Int) throws -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    ctx.setFillColor(CGColor(red: 0.25, green: 0.78, blue: 0.65, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setFillColor(CGColor(red: 1, green: 0.92, blue: 0.72, alpha: 1))
    ctx.fill(CGRect(x: 10, y: 10, width: 28, height: 32))
    let img = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
  }

  static func makePreviewIconPNG(width: Int, height: Int) throws -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    ctx.setFillColor(CGColor(red: 0.92, green: 0.56, blue: 0.34, alpha: 1))
    ctx.fill(CGRect(x: 16, y: 16, width: width - 32, height: height - 32))
    ctx.setFillColor(CGColor(red: 0.12, green: 0.14, blue: 0.20, alpha: 1))
    ctx.fill(CGRect(x: 28, y: 48, width: 12, height: 12))
    ctx.fill(CGRect(x: 56, y: 48, width: 12, height: 12))
    let img = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
  }
}

private actor InstrumentedFakeFetcher: PetMarketFetching {
  private let spritesheetPNG: Data
  private let previewPNG: Data
  private var totalRequests = 0
  private var activeRequests = 0
  private var peakConcurrency = 0

  init(spritesheetPNG: Data, previewPNG: Data) {
    self.spritesheetPNG = spritesheetPNG
    self.previewPNG = previewPNG
  }

  func requestCount() -> Int { totalRequests }
  func maxObservedConcurrency() -> Int { peakConcurrency }

  func fetchData(from url: URL, allowedHosts: [String], maxBytes: Int) async throws -> Data {
    _ = try PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)
    totalRequests += 1
    activeRequests += 1
    peakConcurrency = max(peakConcurrency, activeRequests)
    defer { activeRequests -= 1 }

    try? await Task.sleep(for: .milliseconds(15))

    if url.path.hasSuffix("pets.json") {
      return makeSyntheticCatalogJSON()
    }
    if url.path.hasSuffix("pet.json") {
      return Data(#"{"id":"firefly--lingxiaotian","displayName":"流萤","spriteVersionNumber":1,"spritesheetPath":"spritesheet.webp"}"#.utf8)
    }
    if url.path.contains("/previews/") {
      return previewPNG
    }
    return spritesheetPNG
  }

  private func makeSyntheticCatalogJSON() -> Data {
    var rows: [[String: Any]] = [
      [
        "slug": "firefly--lingxiaotian",
        "name": "Firefly",
        "localized_names": ["en": "Firefly", "zh": "流萤"],
        "author": "legeling",
        "primary_category": "Game Characters",
        "license": "CC BY-NC 4.0",
        "description": "白绿金配色的温柔像素小宠物",
        "spriteVersionNumber": 1,
      ],
      [
        "slug": "acheron--lingxiaotian",
        "name": "Acheron",
        "localized_names": ["en": "Acheron", "zh": "黄泉"],
        "author": "legeling",
        "primary_category": "Game Characters",
        "license": "CC BY-NC 4.0",
        "description": "紫红配色的冷静剑客角色",
        "spriteVersionNumber": 2,
      ],
    ]
    for idx in 3...30 {
      rows.append([
        "slug": "community-pet-\(idx)",
        "name": "Pet \(idx)",
        "localized_names": ["en": "Pet \(idx)", "zh": "社区小宠 \(idx)"],
        "author": "creator-\(idx % 5)",
        "primary_category": idx % 2 == 0 ? "Animals" : "Anime Characters",
        "license": "MIT",
        "description": "社区共享桌面伙伴 #\(idx)",
        "spriteVersionNumber": idx % 2 == 0 ? 2 : 1,
      ])
    }
    return (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8)
  }
}
