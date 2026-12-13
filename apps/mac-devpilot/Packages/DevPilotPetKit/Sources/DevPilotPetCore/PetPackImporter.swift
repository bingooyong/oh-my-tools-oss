import CryptoKit
import Darwin
import Foundation

public enum PetPackImportError: Error, Equatable, Sendable {
  case unsafeDestination
  case cannotRemoveBuiltIn
  case builtInIDCollision(String)
  case packAlreadyExists(String)
  case replaceDigestMismatch
  case codexSourceUnsafe
  case codexManifestInvalid
}

/// Summary of a read-only Codex pet discovered under `~/.codex/pets/` (never mutated; Q-11).
public struct DiscoveredLocalCodexPet: Equatable, Identifiable, Sendable {
  public let id: String
  public let folderName: String
  public let displayName: String
  public let description: String
  public let spritesheetFileName: String
  public let spriteVersion: Int
  public let directoryURL: URL

  public init(
    id: String,
    folderName: String,
    displayName: String,
    description: String,
    spritesheetFileName: String,
    spriteVersion: Int,
    directoryURL: URL
  ) {
    self.id = id
    self.folderName = folderName
    self.displayName = displayName
    self.description = description
    self.spritesheetFileName = spritesheetFileName
    self.spriteVersion = spriteVersion
    self.directoryURL = directoryURL
  }
}

/// Descriptor-anchored, TOCTOU-hardened installer for `.petpack` v1 and Codex v1/v2 packs
/// into `~/Library/Application Support/MacDevPilot/Pets/` (`0700` dirs, `0600` files).
///
/// Enforces `PET-MKT-C3` (directory-FD staging & `renameatx_np` atomic commit, built-in ID
/// collision rejection, explicit replace semantics) and `PET-MKT-H1` (read-only `~/.codex/pets`
/// scanning via `openat(..., O_NOFOLLOW)` with zero writes under `~/.codex`).
public struct PetPackImporter: Sendable {
  public let petsDirectory: URL
  public static let allowedCodexSpriteNames: Set<String> = [
    "spritesheet.webp", "spritesheet.png", "sprite.webp", "sprite.png",
  ]

  public init(petsDirectory: URL = PetPackImporter.defaultPetsDirectory()) {
    self.petsDirectory = petsDirectory
  }

  public static func defaultPetsDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/MacDevPilot/Pets", isDirectory: true)
  }

  public static func defaultCodexPetsDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".codex/pets", isDirectory: true)
  }

  public func listImportedPacks() -> [PetPack] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: petsDirectory.path) else { return [] }
    guard let parentFD = try? openSafeDirectoryFD(petsDirectory, createIfMissing: false) else {
      return []
    }
    close(parentFD)
    guard
      let urls = try? fm.contentsOfDirectory(
        at: petsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else { return [] }
    return urls
      .filter { $0.pathExtension == "petpack" }
      .compactMap {
        try? PetPackValidator.validate(directory: $0, isBuiltIn: false, stripAncillaryChunks: false)
      }
      .sorted { $0.id < $1.id }
  }

  /// Returns the SHA-256 hex digest of an installed pack's `sprites.png` (read descriptor-safely)
  /// so callers replacing an existing pack can bind replacement explicitly to its verified content.
  public func installedPackDigest(id: String) -> String? {
    guard id.range(of: "^[a-z0-9][a-z0-9._-]{2,63}$", options: .regularExpression) != nil else {
      return nil
    }
    guard let parentFD = try? openSafeDirectoryFD(petsDirectory, createIfMissing: false) else {
      return nil
    }
    defer { close(parentFD) }
    let destName = "\(id).petpack"
    let existingFD = openat(parentFD, destName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard existingFD >= 0 else { return nil }
    defer { close(existingFD) }
    return try? computeSpritesDigestAt(dirFD: existingFD)
  }

  /// Imports either a native `.petpack` v1 directory or a Codex pet directory (`pet.json` +
  /// `spritesheet.webp`/`.png`). Built-in IDs are always rejected; replacing an existing imported
  /// pack requires `allowReplace == true` AND a matching `expectedExistingDigest`.
  @discardableResult
  public func importPack(
    from sourceDirectory: URL,
    allowReplace: Bool = false,
    expectedExistingDigest: String? = nil
  ) throws -> PetPack {
    // Auto-detect Codex pet directory when `sprites.png` is absent and `pet.json` declares `spritesheetPath`.
    if looksLikeCodexDirectory(sourceDirectory) {
      let transcoded = try loadAndTranscodeCodexDirectory(sourceDirectory)
      return try importTranscodedPack(
        transcoded,
        allowReplace: allowReplace,
        expectedExistingDigest: expectedExistingDigest
      )
    }

    let payload = try PetPackValidator.validatePayload(
      directory: sourceDirectory, isBuiltIn: false, stripAncillaryChunks: true)
    var manifest = payload.pack.manifest
    let spritesDigest = SHA256.hash(data: payload.sanitizedSpritesPNG)
      .map { String(format: "%02x", $0) }.joined()
    manifest.contentDigestSHA256 = spritesDigest
    return try commitValidatedFiles(
      manifest: manifest,
      spritesPNG: payload.sanitizedSpritesPNG,
      previewPNG: payload.sanitizedPreviewPNG,
      licenseData: payload.licenseData,
      allowReplace: allowReplace,
      expectedExistingDigest: expectedExistingDigest
    )
  }

  /// Atomically installs a pre-transcoded, chunk-sanitized `TranscodedPetPack` from memory.
  @discardableResult
  public func importTranscodedPack(
    _ transcoded: TranscodedPetPack,
    allowReplace: Bool = false,
    expectedExistingDigest: String? = nil
  ) throws -> PetPack {
    return try commitValidatedFiles(
      manifest: transcoded.manifest,
      spritesPNG: transcoded.sanitizedSpritesPNG,
      previewPNG: transcoded.sanitizedPreviewPNG,
      licenseData: transcoded.licenseData,
      allowReplace: allowReplace,
      expectedExistingDigest: expectedExistingDigest
    )
  }

  /// Read-only scan of `~/.codex/pets/` (or an isolated test directory) using `openat(..., O_NOFOLLOW)`.
  /// Never writes or mutates anything inside the scanned directory (`Q-11` / `PET-MKT-H1`).
  public func scanLocalCodexPets(
    in codexPetsDirectory: URL = PetPackImporter.defaultCodexPetsDirectory()
  ) -> [DiscoveredLocalCodexPet] {
    guard let rootFD = try? openSafeReadOnlyCodexRootFD(codexPetsDirectory) else {
      return []
    }
    // `fdopendir` takes ownership of `dupFD`, so close only `rootFD` or let `closedir` close `dirFD`.
    let dupFD = dup(rootFD)
    guard dupFD >= 0, let dir = fdopendir(dupFD) else {
      if dupFD >= 0 { close(dupFD) }
      close(rootFD)
      return []
    }
    defer {
      closedir(dir)
      close(rootFD)
    }

    var results: [DiscoveredLocalCodexPet] = []
    while let entryPtr = readdir(dir) {
      let rawName = withUnsafePointer(to: &entryPtr.pointee.d_name) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
          String(cString: $0)
        }
      }
      if rawName == "." || rawName == ".." || rawName.hasPrefix(".") { continue }
      guard !rawName.contains("/"), !rawName.contains("\\") else { continue }

      let entryFD = openat(rootFD, rawName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
      guard entryFD >= 0 else { continue }
      defer { close(entryFD) }

      var st = stat()
      guard fstat(entryFD, &st) == 0,
        (st.st_mode & S_IFMT) == S_IFDIR,
        st.st_uid == getuid()
      else { continue }

      guard
        let jsonData = try? readRegularFileAt(
          dirFD: entryFD, name: "pet.json", maxBytes: PetMarketURLPolicy.maxPetJSONBytes),
        let meta = try? JSONDecoder().decode(CodexPetMetadata.self, from: jsonData)
      else { continue }

      let spriteName = (meta.spritesheetPath ?? "spritesheet.webp")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard Self.allowedCodexSpriteNames.contains(spriteName) else { continue }
      var spriteStat = stat()
      guard fstatat(entryFD, spriteName, &spriteStat, AT_SYMLINK_NOFOLLOW) == 0,
        (spriteStat.st_mode & S_IFMT) == S_IFREG,
        spriteStat.st_nlink == 1,
        spriteStat.st_size > 0,
        spriteStat.st_size <= Int64(PetMarketURLPolicy.maxSpritesheetBytes)
      else { continue }

      let slug = (meta.id?.isEmpty == false ? meta.id! : rawName)
      let packID = PetMarketCatalogParser.canonicalPackID(sourceID: "local-codex", slug: slug)
      let display = PetBubbleCatalog.sanitizeDisplayLabel(meta.displayName ?? slug, maxLength: 40)
      let desc = PetBubbleCatalog.sanitizeDisplayLabel(meta.description ?? "", maxLength: 96)
      results.append(
        DiscoveredLocalCodexPet(
          id: packID,
          folderName: rawName,
          displayName: display.isEmpty ? slug : display,
          description: desc,
          spritesheetFileName: spriteName,
          spriteVersion: meta.spriteVersionNumber == 2 ? 2 : 1,
          directoryURL: codexPetsDirectory.appendingPathComponent(rawName, isDirectory: true)
        )
      )
      if results.count >= 256 { break }
    }
    return results.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
  }

  /// Imports a single discovered Codex pet by opening it descriptor-relative to the verified root.
  @discardableResult
  public func importLocalCodexPet(
    folderName: String,
    from codexPetsDirectory: URL = PetPackImporter.defaultCodexPetsDirectory(),
    allowReplace: Bool = false,
    expectedExistingDigest: String? = nil
  ) throws -> PetPack {
    guard !folderName.isEmpty, !folderName.contains("/"), !folderName.contains("\\"),
      folderName != ".", folderName != ".."
    else {
      throw PetPackImportError.codexSourceUnsafe
    }
    let rootFD = try openSafeReadOnlyCodexRootFD(codexPetsDirectory)
    defer { close(rootFD) }

    let entryFD = openat(rootFD, folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard entryFD >= 0 else {
      throw errno == ELOOP ? PetPackValidationError.symlink : PetPackImportError.codexSourceUnsafe
    }
    defer { close(entryFD) }

    let transcoded = try transcodeFromOpenCodexFD(entryFD, fallbackSlug: folderName)
    return try importTranscodedPack(
      transcoded,
      allowReplace: allowReplace,
      expectedExistingDigest: expectedExistingDigest
    )
  }

  public func removeImportedPack(id: String) throws {
    guard id.range(of: "^[a-z0-9][a-z0-9._-]{2,63}$", options: .regularExpression) != nil else {
      throw PetPackValidationError.invalidManifest("id")
    }
    if BuiltInPetPacks.builtInIDs.contains(id) {
      throw PetPackImportError.cannotRemoveBuiltIn
    }
    let parentFD = try openSafeDirectoryFD(petsDirectory, createIfMissing: false)
    defer { close(parentFD) }

    let destName = "\(id).petpack"
    var st = stat()
    guard fstatat(parentFD, destName, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return }
    guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else {
      throw PetPackImportError.unsafeDestination
    }
    let targetURL = petsDirectory.appendingPathComponent(destName, isDirectory: true)
    try FileManager.default.removeItem(at: targetURL)
  }

  // MARK: - Descriptor-Anchored Commit (PET-MKT-C3)

  private func commitValidatedFiles(
    manifest: PetPackManifest,
    spritesPNG: Data,
    previewPNG: Data?,
    licenseData: Data?,
    allowReplace: Bool,
    expectedExistingDigest: String?
  ) throws -> PetPack {
    guard !BuiltInPetPacks.builtInIDs.contains(manifest.id) else {
      throw PetPackImportError.builtInIDCollision(manifest.id)
    }
    guard manifest.id.range(of: "^[a-z0-9][a-z0-9._-]{2,63}$", options: .regularExpression) != nil
    else {
      throw PetPackValidationError.invalidManifest("id")
    }

    let parentFD = try openSafeDirectoryFD(petsDirectory, createIfMissing: true)
    defer { close(parentFD) }

    let destName = "\(manifest.id).petpack"
    var existingStat = stat()
    var expectedIdentity: (dev: dev_t, ino: ino_t, uid: uid_t)?
    let destinationExists = fstatat(parentFD, destName, &existingStat, AT_SYMLINK_NOFOLLOW) == 0
    if destinationExists {
      guard (existingStat.st_mode & S_IFMT) == S_IFDIR, existingStat.st_uid == getuid() else {
        throw PetPackImportError.unsafeDestination
      }
      guard allowReplace else {
        throw PetPackImportError.packAlreadyExists(manifest.id)
      }
      // PET-MKT-C3: every replacement MUST supply a non-empty expected existing digest.
      guard let requiredDigest = expectedExistingDigest, !requiredDigest.isEmpty else {
        throw PetPackImportError.replaceDigestMismatch
      }
      let existingFD = openat(parentFD, destName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
      guard existingFD >= 0 else { throw PetPackImportError.unsafeDestination }
      defer { close(existingFD) }
      var openedExistingStat = stat()
      guard fstat(existingFD, &openedExistingStat) == 0,
        (openedExistingStat.st_mode & S_IFMT) == S_IFDIR,
        openedExistingStat.st_uid == getuid(),
        openedExistingStat.st_dev == existingStat.st_dev,
        openedExistingStat.st_ino == existingStat.st_ino
      else {
        throw PetPackImportError.unsafeDestination
      }
      let actualDigest = try computeSpritesDigestAt(dirFD: existingFD)
      guard actualDigest == requiredDigest else {
        throw PetPackImportError.replaceDigestMismatch
      }
      expectedIdentity = (
        dev: openedExistingStat.st_dev,
        ino: openedExistingStat.st_ino,
        uid: openedExistingStat.st_uid
      )
    }

    let stagingName = ".staging-\(UUID().uuidString)"
    guard mkdirat(parentFD, stagingName, 0o700) == 0 else {
      throw PetPackImportError.unsafeDestination
    }
    var cleanupStaging = true
    defer {
      if cleanupStaging {
        try? FileManager.default.removeItem(
          at: petsDirectory.appendingPathComponent(stagingName, isDirectory: true))
      }
    }

    let stagingFD = openat(parentFD, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard stagingFD >= 0 else { throw PetPackImportError.unsafeDestination }
    var stagingStat = stat()
    guard fstat(stagingFD, &stagingStat) == 0,
      (stagingStat.st_mode & S_IFMT) == S_IFDIR,
      stagingStat.st_uid == getuid()
    else {
      close(stagingFD)
      throw PetPackImportError.unsafeDestination
    }

    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      let manifestBytes = try encoder.encode(manifest)
      try writePrivateFileAt(dirFD: stagingFD, name: "pet.json", data: manifestBytes)
      try writePrivateFileAt(dirFD: stagingFD, name: "sprites.png", data: spritesPNG)
      if let previewPNG {
        try writePrivateFileAt(dirFD: stagingFD, name: "preview.png", data: previewPNG)
      }
      if let licenseData {
        try writePrivateFileAt(dirFD: stagingFD, name: "LICENSE", data: licenseData)
      }
    } catch {
      close(stagingFD)
      throw error
    }
    close(stagingFD)

    if destinationExists {
      guard let expectedIdentity else { throw PetPackImportError.unsafeDestination }
      // Re-verify destination identity immediately before atomic swap.
      var preSwapStat = stat()
      guard fstatat(parentFD, destName, &preSwapStat, AT_SYMLINK_NOFOLLOW) == 0,
        (preSwapStat.st_mode & S_IFMT) == S_IFDIR,
        preSwapStat.st_uid == expectedIdentity.uid,
        preSwapStat.st_dev == expectedIdentity.dev,
        preSwapStat.st_ino == expectedIdentity.ino
      else {
        throw PetPackImportError.unsafeDestination
      }
      // Atomic descriptor-relative swap: stagingName <-> destName.
      guard renameatx_np(parentFD, stagingName, parentFD, destName, UInt32(RENAME_SWAP)) == 0 else {
        throw PetPackImportError.unsafeDestination
      }
      // Post-swap check: verify the swapped-out directory now at `stagingName` matches the exact
      // inode/device we validated. If a concurrent swap occurred, roll back and fail closed.
      var swappedOldStat = stat()
      guard fstatat(parentFD, stagingName, &swappedOldStat, AT_SYMLINK_NOFOLLOW) == 0,
        swappedOldStat.st_dev == expectedIdentity.dev,
        swappedOldStat.st_ino == expectedIdentity.ino
      else {
        _ = renameatx_np(parentFD, stagingName, parentFD, destName, UInt32(RENAME_SWAP))
        throw PetPackImportError.unsafeDestination
      }
      // `stagingName` now holds the verified old directory; defer cleans it up cleanly.
    } else {
      guard renameatx_np(parentFD, stagingName, parentFD, destName, UInt32(RENAME_EXCL)) == 0 else {
        if errno == EEXIST {
          throw PetPackImportError.packAlreadyExists(manifest.id)
        }
        throw PetPackImportError.unsafeDestination
      }
      cleanupStaging = false
    }

    // Post-commit inode, ownership, and full tree validation directly through `committedFD`
    // (zero path-based reopen; closes PET-MKT-C3-POSTCOMMIT-PATH-TOCTOU).
    let committedFD = openat(parentFD, destName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard committedFD >= 0 else { throw PetPackImportError.unsafeDestination }
    defer { close(committedFD) }
    var committedStat = stat()
    guard fstat(committedFD, &committedStat) == 0,
      (committedStat.st_mode & S_IFMT) == S_IFDIR,
      committedStat.st_uid == getuid(),
      committedStat.st_dev == stagingStat.st_dev,
      committedStat.st_ino == stagingStat.st_ino
    else {
      throw PetPackImportError.unsafeDestination
    }

    let destinationURL = petsDirectory.appendingPathComponent(destName, isDirectory: true)
    return try validateCommittedDescriptor(
      committedFD,
      directoryURL: destinationURL,
      expectedSpritesPNG: spritesPNG,
      hasPreview: previewPNG != nil
    )
  }

  /// Validates the committed `.petpack` directory strictly through its open directory descriptor
  /// (`fdopendir` + `openat(..., O_NOFOLLOW)`) without ever reopening by path.
  private func validateCommittedDescriptor(
    _ dirFD: Int32,
    directoryURL: URL,
    expectedSpritesPNG: Data,
    hasPreview: Bool
  ) throws -> PetPack {
    let allowedNames: Set<String> = ["pet.json", "sprites.png", "preview.png", "LICENSE"]
    let dupFD = dup(dirFD)
    guard dupFD >= 0, let dir = fdopendir(dupFD) else {
      if dupFD >= 0 { close(dupFD) }
      throw PetPackImportError.unsafeDestination
    }
    defer { closedir(dir) }

    var entryCount = 0
    while let entryPtr = readdir(dir) {
      let name = withUnsafePointer(to: &entryPtr.pointee.d_name) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
          String(cString: $0)
        }
      }
      if name == "." || name == ".." { continue }
      guard allowedNames.contains(name) else {
        throw PetPackValidationError.invalidFile(name)
      }
      entryCount += 1
      guard entryCount <= PetPackValidator.maxFileCount else {
        throw PetPackValidationError.sizeLimit
      }
    }

    let manifestBytes = try readRegularFileAt(
      dirFD: dirFD, name: "pet.json", maxBytes: PetPackValidator.maxManifestBytes)
    guard let committedManifest = try? JSONDecoder().decode(PetPackManifest.self, from: manifestBytes),
      committedManifest.schemaVersion == 1,
      committedManifest.spritesheet.file == "sprites.png"
    else {
      throw PetPackValidationError.invalidManifest("committed")
    }

    let committedSprites = try readRegularFileAt(
      dirFD: dirFD, name: "sprites.png", maxBytes: PetPackValidator.maxSpritesBytes)
    guard committedSprites == expectedSpritesPNG else {
      throw PetPackImportError.unsafeDestination
    }
    let (_, dims) = try PetPackValidator.inspectPNG(committedSprites, stripAncillaryChunks: false)
    guard dims.width == committedManifest.spritesheet.columns * committedManifest.sourceSize.width,
      dims.height == committedManifest.spritesheet.rows * committedManifest.sourceSize.height
    else {
      throw PetPackValidationError.malformedPNG
    }

    if hasPreview {
      let committedPreview = try readRegularFileAt(
        dirFD: dirFD, name: "preview.png", maxBytes: PetPackValidator.maxPreviewBytes)
      let (_, previewDims) = try PetPackValidator.inspectPNG(
        committedPreview, stripAncillaryChunks: false)
      guard previewDims.width > 0, previewDims.height > 0,
        previewDims.width <= PetPackValidator.maxPNGDimension,
        previewDims.height <= PetPackValidator.maxPNGDimension
      else {
        throw PetPackValidationError.malformedPNG
      }
    }

    return PetPack(manifest: committedManifest, directoryURL: directoryURL, isBuiltIn: false)
  }

  // MARK: - Codex Directory Helpers (PET-MKT-H1)

  private func looksLikeCodexDirectory(_ directory: URL) -> Bool {
    let dirFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard dirFD >= 0 else { return false }
    defer { close(dirFD) }

    var spritesPNGStat = stat()
    if fstatat(dirFD, "sprites.png", &spritesPNGStat, AT_SYMLINK_NOFOLLOW) == 0 {
      return false
    }
    guard
      let jsonData = try? readRegularFileAt(
        dirFD: dirFD, name: "pet.json", maxBytes: PetMarketURLPolicy.maxPetJSONBytes),
      let meta = try? JSONDecoder().decode(CodexPetMetadata.self, from: jsonData)
    else { return false }
    let spritePath = meta.spritesheetPath ?? ""
    return Self.allowedCodexSpriteNames.contains(spritePath)
  }

  private func loadAndTranscodeCodexDirectory(_ directory: URL) throws -> TranscodedPetPack {
    let dirFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard dirFD >= 0 else {
      throw errno == ELOOP ? PetPackValidationError.symlink : PetPackImportError.codexSourceUnsafe
    }
    defer { close(dirFD) }
    return try transcodeFromOpenCodexFD(dirFD, fallbackSlug: directory.lastPathComponent)
  }

  private func transcodeFromOpenCodexFD(
    _ entryFD: Int32,
    fallbackSlug: String
  ) throws -> TranscodedPetPack {
    var st = stat()
    guard fstat(entryFD, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
      throw PetPackImportError.codexSourceUnsafe
    }

    let jsonData = try readRegularFileAt(
      dirFD: entryFD, name: "pet.json", maxBytes: PetMarketURLPolicy.maxPetJSONBytes)
    guard let meta = try? JSONDecoder().decode(CodexPetMetadata.self, from: jsonData) else {
      throw PetPackImportError.codexManifestInvalid
    }
    let spriteName = (meta.spritesheetPath ?? "spritesheet.webp")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.allowedCodexSpriteNames.contains(spriteName) else {
      throw PetPackValidationError.invalidFile(spriteName)
    }

    let spriteData = try readRegularFileAt(
      dirFD: entryFD, name: spriteName, maxBytes: PetMarketURLPolicy.maxSpritesheetBytes)

    let slug = (meta.id?.isEmpty == false ? meta.id! : fallbackSlug)
    let packID = PetMarketCatalogParser.canonicalPackID(sourceID: "local-codex", slug: slug)
    return try CodexPetAdapter.transcode(
      spritesheetData: spriteData,
      packID: packID,
      displayName: meta.displayName ?? slug,
      author: meta.author ?? "Codex Pet",
      license: meta.license ?? "Community",
      spriteVersionHint: meta.spriteVersionNumber,
      sourceURL: nil
    )
  }

  private func openSafeReadOnlyCodexRootFD(_ dir: URL) throws -> Int32 {
    let standardized = dir.standardizedFileURL
    // Check immediate parent (e.g. `~/.codex`) and target (`~/.codex/pets`) are not symlinks.
    let parent = standardized.deletingLastPathComponent()
    var parentStat = stat()
    guard lstat(parent.path, &parentStat) == 0,
      (parentStat.st_mode & S_IFMT) == S_IFDIR
    else {
      throw PetPackImportError.codexSourceUnsafe
    }
    let fd = open(standardized.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else {
      throw errno == ELOOP ? PetPackValidationError.symlink : PetPackImportError.codexSourceUnsafe
    }
    var st = stat()
    guard fstat(fd, &st) == 0,
      (st.st_mode & S_IFMT) == S_IFDIR,
      st.st_uid == getuid()
    else {
      close(fd)
      throw PetPackImportError.codexSourceUnsafe
    }
    return fd
  }

  private func openSafeDirectoryFD(_ dir: URL, createIfMissing: Bool) throws -> Int32 {
    let fm = FileManager.default
    if !fm.fileExists(atPath: dir.path) {
      guard createIfMissing else { throw PetPackImportError.unsafeDestination }
      try fm.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw PetPackImportError.unsafeDestination }
    var st = stat()
    guard fstat(fd, &st) == 0,
      (st.st_mode & S_IFMT) == S_IFDIR,
      st.st_uid == getuid()
    else {
      close(fd)
      throw PetPackImportError.unsafeDestination
    }
    return fd
  }

  private func computeSpritesDigestAt(dirFD: Int32) throws -> String {
    let spritesBytes = try readRegularFileAt(
      dirFD: dirFD, name: "sprites.png", maxBytes: PetPackValidator.maxSpritesBytes)
    return SHA256.hash(data: spritesBytes).map { String(format: "%02x", $0) }.joined()
  }

  private func readRegularFileAt(dirFD: Int32, name: String, maxBytes: Int) throws -> Data {
    let fd = openat(dirFD, name, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else {
      if errno == ELOOP { throw PetPackValidationError.symlink }
      throw PetPackValidationError.invalidFile(name)
    }
    defer { close(fd) }

    var st = stat()
    guard fstat(fd, &st) == 0 else { throw PetPackValidationError.invalidFile(name) }
    guard (st.st_mode & S_IFMT) == S_IFREG else { throw PetPackValidationError.invalidFile(name) }
    guard st.st_nlink == 1 else { throw PetPackValidationError.hardlink }
    guard st.st_size >= 0, st.st_size <= Int64(maxBytes) else {
      throw PetPackValidationError.sizeLimit
    }

    var data = Data()
    data.reserveCapacity(Int(st.st_size))
    var buf = [UInt8](repeating: 0, count: 16_384)
    while true {
      let n = read(fd, &buf, buf.count)
      if n < 0 {
        if errno == EINTR { continue }
        throw PetPackValidationError.invalidFile(name)
      }
      if n == 0 { break }
      data.append(contentsOf: buf[0..<n])
      guard data.count <= maxBytes else { throw PetPackValidationError.sizeLimit }
    }
    return data
  }

  private func writePrivateFileAt(dirFD: Int32, name: String, data: Data) throws {
    let fd = openat(dirFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw PetPackImportError.unsafeDestination }
    defer { close(fd) }
    try data.withUnsafeBytes { rawBuf in
      guard let base = rawBuf.baseAddress else { return }
      var remaining = rawBuf.count
      var offset = 0
      while remaining > 0 {
        let written = write(fd, base.advanced(by: offset), remaining)
        if written < 0 {
          if errno == EINTR { continue }
          throw PetPackImportError.unsafeDestination
        }
        offset += written
        remaining -= written
      }
    }
  }
}
