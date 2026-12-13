import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import DevPilotPetCore
@testable import DevPilotPetUI

@Suite("DevPilotPetKit Market, Codex Adapter & Hardening")
struct PetMarketTests {

  @Test func urlPolicyEnforcesHTTPSAllowlistAndPublicIPChecks() throws {
    let allowed = ["raw.githubusercontent.com", "codexpet.top"]

    // Valid built-in URLs pass.
    let ok = try PetMarketURLPolicy.validateURL(
      URL(string: "https://raw.githubusercontent.com/legeling/awesome-codex-pet/main/pets.json")!,
      allowedHosts: allowed
    )
    #expect(ok.host == "raw.githubusercontent.com")

    // Insecure scheme, userinfo, local hosts, IP literals, and non-allowlisted hosts fail closed.
    let badURLs = [
      "http://raw.githubusercontent.com/pets.json",
      "https://user:pass@raw.githubusercontent.com/pets.json",
      "https://localhost/pets.json",
      "https://printer.local/pets.json",
      "https://metadata.internal/pets.json",
      "https://127.0.0.1/pets.json",
      "https://169.254.169.254/latest/meta-data",
      "https://[::1]/pets.json",
      "https://0x7f000001/pets.json",
      "https://evil.example.com/pets.json",
    ]
    for raw in badURLs {
      let url = URL(string: raw)!
      #expect(throws: (any Error).self) {
        _ = try PetMarketURLPolicy.validateURL(url, allowedHosts: allowed)
      }
    }

    // Peer IP publicness checks (PET-MKT-C1).
    let privateIPs = [
      "", "0.0.0.0", "10.0.0.1", "100.64.0.1", "127.0.0.1", "169.254.169.254",
      "172.16.0.1", "172.31.255.254", "192.168.1.10", "224.0.0.1",
      "::", "::1", "fc00::1", "fd12:3456::1", "fe80::1%en0", "::ffff:127.0.0.1",
      "::ffff:10.0.0.5", "64:ff9b::192.168.1.1", "2001:db8::1", "not-an-ip",
    ]
    for ip in privateIPs {
      #expect(!PetMarketURLPolicy.isPublicIPAddress(ip), "Expected non-public IP: \(ip)")
    }
    for ip in ["1.1.1.1", "8.8.8.8", "185.199.108.133", "2606:4700:4700::1111"] {
      #expect(PetMarketURLPolicy.isPublicIPAddress(ip), "Expected public IP: \(ip)")
    }
  }

  @Test func codexAdapterTranscodesV1AndV2AndBlocksDecompressionBombs() throws {
    // V1 (8x9): 384x468 (48x52 cells) and V2 (8x11): 384x572 (48x52 cells)
    let v1PNG = try makeSyntheticRGBAImagePNG(width: 384, height: 468)
    let v2PNG = try makeSyntheticRGBAImagePNG(width: 384, height: 572)

    let packV1 = try CodexPetAdapter.transcode(
      spritesheetData: v1PNG,
      packID: "codex.firefly-test",
      displayName: "流萤 · Firefly\u{001B}[31m",
      author: "legeling",
      license: "CC BY-NC 4.0",
      spriteVersionHint: 1,
      sourceURL: "https://raw.githubusercontent.com/legeling/awesome-codex-pet/main/pets/firefly/spritesheet.webp"
    )
    #expect(packV1.manifest.sourceSize == PetSize(width: 48, height: 52))
    #expect(packV1.manifest.spritesheet.columns == 8)
    #expect(packV1.manifest.spritesheet.rows == 9)
    #expect(packV1.manifest.displayName == "流萤 · Firefly")
    #expect(packV1.manifest.states["edgePeek"]?.frames == [24, 25, 26, 27])
    #expect(packV1.manifest.states["working"]?.frames == [56, 57, 58, 59, 60, 61])
    #expect(packV1.manifest.contentDigestSHA256?.count == 64)

    // V2 11-row sheet crops standard 9 rows cleanly into 384x468.
    let packV2 = try CodexPetAdapter.transcode(
      spritesheetData: v2PNG,
      packID: "codex.v2-test",
      displayName: "V2 Pet",
      author: "tester",
      license: "MIT",
      spriteVersionHint: 2
    )
    #expect(packV2.manifest.spritesheet.rows == 9)
    let (_, dims) = try PetPackValidator.inspectPNG(packV2.sanitizedSpritesPNG, stripAncillaryChunks: false)
    #expect(dims.width == 384 && dims.height == 468)

    // Oversized valid PNG exceeding maxSourceDimension (4096) must be blocked at preflight BEFORE decode (PET-MKT-C2).
    let oversizedPNG = try makeSyntheticRGBAImagePNG(width: 4100, height: 16)
    #expect(throws: CodexPetAdapterError.decompressionBombBlocked) {
      _ = try CodexPetAdapter.preflightImage(
        data: oversizedPNG,
        maxBytes: PetMarketURLPolicy.maxSpritesheetBytes,
        maxDimension: CodexPetAdapter.maxSourceDimension,
        maxPixels: CodexPetAdapter.maxSourcePixels
      )
    }
    // Oversized pixel count (> 8 MP, e.g. 3000x3000 = 9 MP) must also be blocked at preflight.
    let tooManyPixelsPNG = try makeSyntheticRGBAImagePNG(width: 3000, height: 3000)
    #expect(throws: CodexPetAdapterError.decompressionBombBlocked) {
      _ = try CodexPetAdapter.preflightImage(
        data: tooManyPixelsPNG,
        maxBytes: PetMarketURLPolicy.maxSpritesheetBytes,
        maxDimension: CodexPetAdapter.maxSourceDimension,
        maxPixels: CodexPetAdapter.maxSourcePixels
      )
    }

    // PetSpriteLayer preflight also blocks >512px spritesheets before decode.
    let oversized = try makeSyntheticRGBAImagePNG(width: 600, height: 600)
    let layer = PetSpriteLayer()
    #expect(!layer.loadSpritesheet(data: oversized))
    #expect(!layer.hasLoadedImage)

    // Preview thumbnail sanitizer shrinks 384x416 -> <= 96x104 clean PNG.
    let rawThumb = try makeSyntheticRGBAImagePNG(width: 192, height: 208)
    let cleanThumb = try CodexPetAdapter.sanitizePreviewThumbnail(data: rawThumb)
    let (_, thumbDims) = try PetPackValidator.inspectPNG(cleanThumb, stripAncillaryChunks: false)
    #expect(thumbDims.width <= 96 && thumbDims.height <= 104)
  }

  @Test func importerEnforcesBuiltInCollisionExplicitReplaceAndCodexSymlinkSafety() throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-pet-mkt-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let petsDir = tempRoot.appendingPathComponent("Pets", isDirectory: true)
    let importer = PetPackImporter(petsDirectory: petsDir)

    let pngV1 = try makeSyntheticRGBAImagePNG(width: 384, height: 468)

    // 1. Built-in ID collision must fail closed (PET-MKT-C3).
    let collisionPack = try CodexPetAdapter.transcode(
      spritesheetData: pngV1,
      packID: "devpilot.pip.aloha",
      displayName: "Spoofed Pip",
      author: "attacker",
      license: "MIT"
    )
    #expect(throws: PetPackImportError.builtInIDCollision("devpilot.pip.aloha")) {
      _ = try importer.importTranscodedPack(collisionPack, allowReplace: true)
    }

    // 2. First install succeeds; second install without allowReplace fails closed.
    let validPack = try CodexPetAdapter.transcode(
      spritesheetData: pngV1,
      packID: "codex.demo-pet",
      displayName: "Demo Pet",
      author: "tester",
      license: "MIT"
    )
    let installed = try importer.importTranscodedPack(validPack, allowReplace: false)
    #expect(installed.id == "codex.demo-pet")
    #expect(throws: PetPackImportError.packAlreadyExists("codex.demo-pet")) {
      _ = try importer.importTranscodedPack(validPack, allowReplace: false)
    }

    // Missing digest on allowReplace: true MUST fail closed (PET-MKT-C3-REPLACE-IDENTITY-TOCTOU).
    #expect(throws: PetPackImportError.replaceDigestMismatch) {
      _ = try importer.importTranscodedPack(
        validPack, allowReplace: true, expectedExistingDigest: nil)
    }
    // Wrong digest guard fails; matching digest + allowReplace succeeds atomically.
    #expect(throws: PetPackImportError.replaceDigestMismatch) {
      _ = try importer.importTranscodedPack(
        validPack, allowReplace: true, expectedExistingDigest: "deadbeef")
    }
    let currentDigest = importer.installedPackDigest(id: "codex.demo-pet")
    #expect(currentDigest == validPack.manifest.contentDigestSHA256)
    let replaced = try importer.importTranscodedPack(
      validPack,
      allowReplace: true,
      expectedExistingDigest: currentDigest
    )
    #expect(replaced.id == "codex.demo-pet")

    // 3. Read-only ~/.codex/pets scanner & symlink safety (PET-MKT-H1).
    let codexRoot = tempRoot.appendingPathComponent("codex-home/pets", isDirectory: true)
    let goodPetDir = codexRoot.appendingPathComponent("mochi", isDirectory: true)
    let badTraversalDir = codexRoot.appendingPathComponent("evil-traversal", isDirectory: true)
    let symlinkPetDir = codexRoot.appendingPathComponent("evil-symlink", isDirectory: true)
    try FileManager.default.createDirectory(at: goodPetDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: badTraversalDir, withIntermediateDirectories: true)

    try Data(#"{"id":"mochi","displayName":"麻薯","spritesheetPath":"spritesheet.png","spriteVersionNumber":1}"#.utf8)
      .write(to: goodPetDir.appendingPathComponent("pet.json"))
    try pngV1.write(to: goodPetDir.appendingPathComponent("spritesheet.png"))

    try Data(#"{"id":"evil","displayName":"Evil","spritesheetPath":"../mochi/spritesheet.png"}"#.utf8)
      .write(to: badTraversalDir.appendingPathComponent("pet.json"))
    try FileManager.default.createSymbolicLink(at: symlinkPetDir, withDestinationURL: goodPetDir)

    let discovered = importer.scanLocalCodexPets(in: codexRoot)
    #expect(discovered.count == 1)
    #expect(discovered.first?.folderName == "mochi")

    // Direct symlink import must fail closed.
    #expect(throws: (any Error).self) {
      _ = try importer.importLocalCodexPet(folderName: "evil-symlink", from: codexRoot)
    }

    // Valid Codex folder imports cleanly without touching the source folder.
    let importedLocal = try importer.importLocalCodexPet(folderName: "mochi", from: codexRoot)
    #expect(importedLocal.displayName == "麻薯")
    #expect(FileManager.default.fileExists(atPath: goodPetDir.appendingPathComponent("pet.json").path))
  }

  @Test func catalogParserPaginationAndCustomTapStoreWorkDeterministically() throws {
    // Awesome Codex Pet bilingual array parsing + unsafe host filtering.
    let awesomeJSON = Data(
      #"""
      [
        {
          "slug": "firefly--lingxiaotian",
          "name": "Firefly",
          "localized_names": { "en": "Firefly", "zh": "流萤" },
          "author": "legeling",
          "primary_category": "Game Characters",
          "license": "CC BY-NC 4.0",
          "description": "Soft white and mint.",
          "spriteVersionNumber": 1
        },
        {
          "slug": "../escape",
          "name": "Bad Slug"
        },
        {
          "slug": "bad-host",
          "name": "Bad Host",
          "spritesheetUrl": "https://evil.example.com/sprite.webp"
        }
      ]
      """#.utf8)
    let awesomeEntries = try PetMarketCatalogParser.parse(
      data: awesomeJSON, source: .awesomeCodexPet)
    #expect(awesomeEntries.count == 1)
    #expect(awesomeEntries[0].displayName == "流萤 · Firefly")
    #expect(awesomeEntries[0].category == "游戏角色")
    #expect(awesomeEntries[0].previewURLString == "https://codexpet.top/assets/previews/firefly--lingxiaotian/webp/idle.webp")

    // Petdex 5,500-item pagination & search (PET-MKT-V3).
    var synthetic: [PetMarketEntry] = []
    synthetic.reserveCapacity(5_500)
    for idx in 0..<5_500 {
      synthetic.append(
        PetMarketEntry(
          id: "petdex.pet-\(idx)",
          sourceID: "petdex",
          slug: "pet-\(idx)",
          displayName: idx == 4_200 ? "机甲小白" : "Agent Pet \(idx)",
          author: "tester",
          license: "Community",
          category: idx % 2 == 0 ? "人物角色" : "奇幻生物",
          spritesheetURLString: "https://assets.petdex.dev/pets/pet-\(idx)/sprite.webp"
        )
      )
    }
    let page0 = PetMarketQuery.filterAndPaginate(
      entries: synthetic, searchText: "", category: nil, page: 0, pageSize: 24)
    #expect(page0.items.count == 24)
    #expect(page0.totalMatches == 5_500)
    #expect(page0.totalPages == 230)

    let hit = PetMarketQuery.filterAndPaginate(
      entries: synthetic, searchText: "机甲小白", category: nil, page: 0, pageSize: 24)
    #expect(hit.items.count == 1)
    #expect(hit.items[0].id == "petdex.pet-4200")

    // Custom Tap store persistence + corrupt fail-closed recovery.
    let suiteName = "devpilot.pet.reg.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = PetMarketRegistryStore(defaults: defaults)
    let added = try store.addCustomSource(
      name: "Team Pets", urlString: "https://pets.example.org/registry.json")
    #expect(store.allSources.contains(where: { $0.id == added.id }))
    try store.removeCustomSource(id: added.id)
    #expect(!store.allSources.contains(where: { $0.id == added.id }))

    defaults.set(Data("{corrupt".utf8), forKey: PetMarketRegistryStore.defaultKey)
    let corruptStore = PetMarketRegistryStore(defaults: defaults)
    #expect(corruptStore.requiresRecovery)
    #expect(throws: PetPreferencesError.corruptStorageRequiresExplicitReset) {
      _ = try corruptStore.addCustomSource(name: "X", urlString: "https://pets.example.org/a.json")
    }
    corruptStore.resetCorruptStorage()
    #expect(!corruptStore.requiresRecovery)
  }

  @MainActor
  @Test func normalizedDisplayGeometryAndFilterSelectionHoldAcrossScalesAndEdges() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let classic = PetSize(width: 32, height: 32)
    let codex = PetSize(width: 48, height: 52)

    // PET-MKT-V1: 32x32 keeps exact integer 104x104 at 3x; 48x52 normalizes to 97x104 at 3x.
    #expect(PetPanelController.panelSize(for: classic, scale: 3) == NSSize(width: 104, height: 104))
    #expect(PetPanelController.panelSize(for: codex, scale: 3) == NSSize(width: 97, height: 104))

    // PET-MKT-V1: Filter selection.
    let layer = PetSpriteLayer()
    layer.configureRendering(forCellSize: classic)
    #expect(!layer.usesLinearFiltering)
    #expect(layer.magnificationFilter == .nearest)
    layer.configureRendering(forCellSize: codex)
    #expect(layer.usesLinearFiltering)
    #expect(layer.magnificationFilter == .linear)

    // PET-MKT-V2: Expanded frame strictly contains the visible collapsed sliver on both edges for scales 2..4.
    for size in [classic, codex] {
      for scale in 2...4 {
        for corner in [PetAnchorCorner.bottomRight, .bottomLeft, .topRight, .topLeft] {
          let prefs = PetPreferences(
            enabled: true, scale: scale, anchorCorner: corner, miniEdgePeek: true)
          let geo = PetPanelController.stageGeometry(
            preferences: prefs, sourceSize: size, in: screen)
          let visibleSliver = geo.collapsedFrame.intersection(screen)
          #expect(!visibleSliver.isEmpty)
          #expect(geo.expandedFrame.contains(visibleSliver))
          #expect(abs(visibleSliver.width - geo.visibleSliverWidth) <= 1.0)
        }
      }
    }
  }

  @MainActor
  @Test func idleAndEdgePeekSettleToZeroFPSAfterBurstWindowToSaveHostCPU() {
    let suite = "devpilot.pet.idle.perf.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let stage = PetStageCoordinator(
      store: PetPreferencesStore(defaults: defaults),
      repository: PetPackRepository(builtIn: BuiltInPetPacks.load(), imported: []),
      importer: PetPackImporter(
        petsDirectory: FileManager.default.temporaryDirectory
          .appendingPathComponent("devpilot-pet-idle-\(UUID().uuidString)", isDirectory: true)),
      radarDirectory: FileManager.default.temporaryDirectory
        .appendingPathComponent("devpilot-radar-idle-\(UUID().uuidString)", isDirectory: true),
      clock: { now }
    )
    defer { stage.shutdown() }

    // 1. Enabling pet starts idle breathing burst.
    stage.setPreferences(PetPreferences(enabled: true, miniEdgePeek: false))
    #expect(stage.isAnimationTaskRunning)

    // 2. After idleAnimationBurstSeconds (15s), idle settles to static 0 fps (zero WindowServer IPC).
    now = now.addingTimeInterval(PetStageCoordinator.idleAnimationBurstSeconds + 1)
    stage.send(.tick(now: now), at: now)
    #expect(!stage.isAnimationTaskRunning)

    // 3. Entering collapsed Mini edge-peek starts a 4s waving burst, then settles to static 0 fps.
    stage.setPreferences(PetPreferences(enabled: true, miniEdgePeek: true))
    #expect(stage.isAnimationTaskRunning)
    now = now.addingTimeInterval(PetStageCoordinator.edgePeekWaveBurstSeconds + 1)
    stage.send(.tick(now: now), at: now)
    #expect(!stage.isAnimationTaskRunning)
  }

  // MARK: - Synthetic Test Fixtures

  private func makeSyntheticRGBAImagePNG(width: Int, height: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo)!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.7, blue: 0.9, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let img = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    #expect(CGImageDestinationFinalize(dest))
    return data as Data
  }
}
