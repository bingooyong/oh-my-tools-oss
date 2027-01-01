import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers
import zlib

public struct ClipboardBackupProgress: Equatable, Sendable {
  public let completed: Int
  public let total: Int
  public let phase: String

  public init(completed: Int, total: Int, phase: String) {
    self.completed = max(0, completed)
    self.total = max(0, total)
    self.phase = phase
  }

  public var fraction: Double {
    guard total > 0 else { return completed > 0 ? 1.0 : 0.0 }
    return min(max(Double(completed) / Double(total), 0.0), 1.0)
  }
}

public enum ClipboardBackup {
  public enum Failure: LocalizedError, Equatable, Sendable {
    case invalidPassword
    case invalidFile
    case unsupportedFormat
    case authenticationFailed
    case invalidEntry
    case legacyTextRequiresConsent
    case limitExceeded
    case historyChanged
    case destinationExists
    case fileUnavailable

    public var errorDescription: String? {
      switch self {
      case .invalidPassword: "备份密码至少需要 8 个字符。"
      case .invalidFile: "请选择有效的 .dpclip 文件。"
      case .unsupportedFormat: "剪贴板备份格式或版本不受支持。"
      case .authenticationFailed: "密码错误，或剪贴板备份已损坏。"
      case .invalidEntry: "剪贴板备份包含无效或不允许导入的条目。"
      case .legacyTextRequiresConsent: "备份中的文字或整理信息可能包含敏感内容。请确认信任此备份后再导入。"
      case .limitExceeded: "剪贴板备份超过大小或条目数量上限。"
      case .historyChanged: "已保存的剪贴板历史已变化，请重新导出。"
      case .destinationExists: "备份文件已存在，请选择新的文件名或位置。"
      case .fileUnavailable: "无法读写剪贴板备份文件。"
      }
    }
  }

  /// V1 starts with magic/version, 16 random salt bytes and a big-endian UInt32 record count.
  /// Each frame is a big-endian UInt32 length and an AES-GCM combined box (nonce, ciphertext,
  /// tag). The header, frame index and length are authenticated as associated data. A final
  /// authenticated empty frame binds completion even for an archive with zero records.
  private static let magic = Data([0x44, 0x50, 0x43, 0x4C, 0x49, 0x50, 0x00, 0x01])
  private static let saltBytes = 16
  private static let headerBytes = 28
  private static let boxOverhead = 28
  private static let rounds: UInt32 = 600_000
  private static let metadataLimit = ClipboardAnnotation.maximumEncodedBytes + 1024
  private static let frameLimit =
    4 + metadataLimit + ClipboardCapturePolicy.maximumImageBytes + boxOverhead
  private static let fileLimit = 1280 * 1024 * 1024

  public static func export(
    _ entries: [ClipboardEntry], to url: URL, password: String,
    repository: ClipboardHistoryRepository,
    onProgress: (@Sendable (ClipboardBackupProgress) -> Void)? = nil
  ) async throws {
    try await background {
      try validate(url: url, password: password)
      guard entries.count <= ClipboardHistoryRepository.libraryEntries else {
        throw Failure.limitExceeded
      }
      let saved = try await repository.backupEntries()
      let byID = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0) })
      guard
        entries.allSatisfy({ entry in
          entry.isPersisted && byID[entry.id] == entry.withoutPersistedImage()
        })
      else { throw Failure.historyChanged }

      try await writeArchive(
        entries, to: url, password: password, repository: repository, onProgress: onProgress)
    }
  }

  /// Set `allowLegacyText` only after the user explicitly accepts the sensitive-text warning
  /// for the selected backup. All records still require authentication and structural validation.
  public static func read(
    from url: URL, password: String, allowLegacyText: Bool = false,
    onProgress: (@Sendable (ClipboardBackupProgress) -> Void)? = nil
  ) async throws -> [ClipboardEntry] {
    try await background {
      try validate(url: url, password: password)
      return try readArchive(
        from: url, password: password, allowLegacyText: allowLegacyText, onProgress: onProgress)
    }
  }

  private static func background<Result: Sendable>(
    _ operation: @escaping @Sendable () async throws -> Result
  ) async throws -> Result {
    try Task.checkCancellation()
    let task = Task.detached(priority: .userInitiated) {
      try Task.checkCancellation()
      return try await operation()
    }
    return try await withTaskCancellationHandler {
      do {
        return try await task.value
      } catch let failure as Failure {
        throw failure
      } catch is CancellationError {
        throw CancellationError()
      } catch is ClipboardHistoryError {
        throw Failure.historyChanged
      } catch {
        throw Failure.fileUnavailable
      }
    } onCancel: {
      task.cancel()
    }
  }

  private static func validate(url: URL, password: String) throws {
    guard password.count >= 8 else { throw Failure.invalidPassword }
    guard PathResolver.isAbsoluteFileURL(url), !url.hasDirectoryPath,
      url.pathExtension.lowercased() == "dpclip"
    else { throw Failure.invalidFile }
  }

  private static func writeArchive(
    _ entries: [ClipboardEntry], to url: URL, password: String,
    repository: ClipboardHistoryRepository,
    onProgress: (@Sendable (ClipboardBackupProgress) -> Void)?
  ) async throws {
    let totalSteps = entries.count + 2
    onProgress?(ClipboardBackupProgress(completed: 0, total: totalSteps, phase: "derivingKey"))
    let salt = try randomSalt()
    let header = magic + salt + integerBytes(entries.count)
    let key = try deriveKey(password: password, salt: salt)
    onProgress?(ClipboardBackupProgress(completed: 1, total: totalSteps, phase: "writingRecords"))
    try Task.checkCancellation()
    let directory = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard directory >= 0 else { throw Failure.fileUnavailable }
    defer { _ = close(directory) }

    let stagingName = ".dpclip-\(UUID().uuidString)"
    guard mkdirat(directory, stagingName, 0o700) == 0 else { throw Failure.fileUnavailable }
    defer { _ = unlinkat(directory, stagingName, AT_REMOVEDIR) }
    let staging = openat(directory, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard staging >= 0 else { throw Failure.fileUnavailable }
    defer { _ = close(staging) }
    var status = stat()
    guard fstat(staging, &status) == 0, status.st_uid == geteuid(), status.st_mode & 0o077 == 0
    else { throw Failure.fileUnavailable }

    let fileName = "archive"
    let fd = openat(staging, fileName, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw Failure.fileUnavailable }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer {
      try? file.close()
      _ = unlinkat(staging, fileName, 0)
    }
    guard fchmod(fd, 0o600) == 0 else { throw Failure.fileUnavailable }

    try file.write(contentsOf: header)
    var written = header.count
    var limits = RecordLimits()
    let encoder = JSONEncoder()
    for (index, entry) in entries.enumerated() {
      try Task.checkCancellation()
      let payload = try await payload(for: entry, repository: repository)
      try autoreleasepool {
        let metadata = Metadata(entry)
        try metadata.validate()
        try limits.add(entry)
        let encoded = try encoder.encode(metadata)
        guard encoded.count <= metadataLimit else { throw Failure.limitExceeded }
        let plaintext = integerBytes(encoded.count) + encoded + payload
        try writeFrame(
          plaintext, at: index, header: header, key: key, to: file, written: &written)
      }
      onProgress?(
        ClipboardBackupProgress(
          completed: index + 2, total: totalSteps, phase: "writingRecords"))
    }
    try writeFrame(Data(), at: entries.count, header: header, key: key, to: file, written: &written)
    try file.synchronize()
    try file.close()
    try Task.checkCancellation()

    // Let the filesystem reserve the name at publication, including when another writer
    // created a file or symlink after the user chose the destination.
    if renameatx_np(staging, fileName, directory, url.lastPathComponent, UInt32(RENAME_EXCL)) != 0 {
      throw errno == EEXIST ? Failure.destinationExists : Failure.fileUnavailable
    }
    onProgress?(
      ClipboardBackupProgress(completed: totalSteps, total: totalSteps, phase: "completed"))
  }

  private static func payload(
    for entry: ClipboardEntry, repository: ClipboardHistoryRepository
  ) async throws -> Data {
    switch entry.kind {
    case .text:
      guard !entry.text.isEmpty, entry.contentBytes <= ClipboardCapturePolicy.maximumTextBytes
      else { throw Failure.invalidEntry }
      return Data(entry.text.utf8)
    case .image:
      let image = try await repository.image(id: entry.id)
      guard image.pixelWidth == entry.imageWidth, image.pixelHeight == entry.imageHeight,
        image.pngData.count == entry.contentBytes,
        ClipboardEntry.contentHashHex(forImageData: image.pngData) == entry.contentHashHex
      else { throw Failure.historyChanged }
      try autoreleasepool {
        try validatePNG(image.pngData, width: image.pixelWidth, height: image.pixelHeight)
      }
      return image.pngData
    }
  }

  private static func readArchive(
    from url: URL, password: String, allowLegacyText: Bool,
    onProgress: (@Sendable (ClipboardBackupProgress) -> Void)?
  ) throws -> [ClipboardEntry] {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw Failure.fileUnavailable }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }

    var status = stat()
    guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
      throw Failure.invalidFile
    }
    guard status.st_size <= fileLimit else { throw Failure.limitExceeded }
    var remaining = Int(status.st_size)
    let header = try readExactly(headerBytes, from: file, remaining: &remaining)
    guard header.starts(with: magic) else { throw Failure.unsupportedFormat }
    let count = integer(in: header, at: header.count - 4)
    guard count <= ClipboardHistoryRepository.libraryEntries else { throw Failure.limitExceeded }
    guard remaining >= (count + 1) * (4 + boxOverhead) else {
      throw Failure.authenticationFailed
    }
    let totalSteps = count + 2
    onProgress?(ClipboardBackupProgress(completed: 0, total: totalSteps, phase: "derivingKey"))
    let salt = Data(header.dropFirst(magic.count).prefix(saltBytes))
    let key = try deriveKey(password: password, salt: salt)
    onProgress?(ClipboardBackupProgress(completed: 1, total: totalSteps, phase: "readingRecords"))
    var entries: [ClipboardEntry] = []
    entries.reserveCapacity(count)
    var limits = RecordLimits()
    var requiresLegacyConsent = false
    let decoder = JSONDecoder()
    for index in 0..<count {
      try Task.checkCancellation()
      let entry = try autoreleasepool {
        let plaintext = try readFrame(
          at: index, header: header, key: key, file: file,
          remaining: &remaining)
        return try decodeRecord(plaintext, decoder: decoder)
      }
      try limits.add(entry)
      if !allowLegacyText && requiresConsent(for: entry) {
        requiresLegacyConsent = true
      } else {
        entries.append(entry)
      }
      onProgress?(
        ClipboardBackupProgress(
          completed: index + 2, total: totalSteps, phase: "readingRecords"))
    }
    try Task.checkCancellation()
    let footer = try readFrame(
      at: count, header: header, key: key, file: file, remaining: &remaining,
      maximumLength: boxOverhead)
    guard footer.isEmpty, remaining == 0, try file.read(upToCount: 1)?.isEmpty != false
    else { throw Failure.authenticationFailed }
    try Task.checkCancellation()
    if requiresLegacyConsent { throw Failure.legacyTextRequiresConsent }
    onProgress?(
      ClipboardBackupProgress(completed: totalSteps, total: totalSteps, phase: "completed"))
    return entries
  }

  private static func requiresConsent(for entry: ClipboardEntry) -> Bool {
    (entry.kind == .text && !ClipboardCapturePolicy.permitsText(entry.text))
      || (try? entry.annotation.validated(for: entry.kind)) == nil
  }

  private static func decodeRecord(_ plaintext: Data, decoder: JSONDecoder) throws -> ClipboardEntry
  {
    guard plaintext.count >= 4 else { throw Failure.invalidEntry }
    let length = integer(in: plaintext, at: 0)
    guard length > 0, length <= metadataLimit, length <= plaintext.count - 4
    else { throw Failure.invalidEntry }
    guard
      let metadata = try? decoder.decode(
        Metadata.self, from: plaintext.subdata(in: 4..<(4 + length)))
    else { throw Failure.invalidEntry }
    try metadata.validate()
    let body = plaintext.subdata(in: (4 + length)..<plaintext.count)
    return try metadata.entry(with: body)
  }

  private struct Metadata: Codable {
    let id: UUID
    let kind: ClipboardEntryKind
    let copiedAt: Date
    let sourceBundleID: String?
    let isPinned: Bool
    let width: Int
    let height: Int
    let annotation: ClipboardAnnotation

    init(_ entry: ClipboardEntry) {
      id = entry.id
      kind = entry.kind
      copiedAt = entry.copiedAt
      sourceBundleID = entry.sourceBundleID
      isPinned = entry.isPinned
      width = entry.imageWidth
      height = entry.imageHeight
      annotation = entry.annotation
    }

    func validate() throws {
      guard copiedAt.timeIntervalSinceReferenceDate.isFinite,
        sourceBundleID == ClipboardHistoryRepository.validBundleID(sourceBundleID),
        (try? annotation.validatedStructure(for: kind)) == annotation
      else { throw Failure.invalidEntry }
    }

    func entry(with body: Data) throws -> ClipboardEntry {
      let text: String
      let image: ClipboardImage?
      switch kind {
      case .text:
        guard width == 0, height == 0, !body.isEmpty,
          body.count <= ClipboardCapturePolicy.maximumTextBytes
        else { throw Failure.invalidEntry }
        text = String(decoding: body, as: UTF8.self)
        guard text.utf8.elementsEqual(body) else { throw Failure.invalidEntry }
        image = nil
      case .image:
        try validatePNG(body, width: width, height: height)
        text = ""
        image = ClipboardImage(pngData: body, pixelWidth: width, pixelHeight: height)
      }
      var entry = ClipboardEntry(
        id: id, kind: kind, text: text, image: image, copiedAt: copiedAt,
        sourceBundleID: sourceBundleID, isPinned: isPinned, isPersisted: true)
      entry.annotation = annotation
      return entry
    }
  }

  private struct RecordLimits {
    var ids: Set<UUID> = []
    var hashes: Set<String> = []
    var textBytes = 0
    var imageBytes = 0
    var pins = 0
    var pinnedImageBytes = 0

    mutating func add(_ entry: ClipboardEntry) throws {
      guard ids.insert(entry.id).inserted, hashes.insert(entry.contentHashHex).inserted
      else { throw Failure.invalidEntry }
      switch entry.kind {
      case .text:
        textBytes += entry.contentBytes
      case .image:
        imageBytes += entry.contentBytes
      }
      if entry.isPinned {
        pins += 1
        if entry.kind == .image { pinnedImageBytes += entry.contentBytes }
      }
      guard textBytes <= ClipboardHistoryRepository.libraryTextBytes,
        imageBytes <= ClipboardHistoryRepository.libraryImageBytes,
        pins <= ClipboardHistoryRepository.maximumPinnedEntries,
        pinnedImageBytes <= ClipboardHistoryRepository.maximumTotalImageBytes
      else { throw Failure.limitExceeded }
    }
  }

  private static func validatePNG(_ bytes: Data, width: Int, height: Int) throws {
    guard
      ClipboardCapturePolicy.permitsImage(pngData: bytes, pixelWidth: width, pixelHeight: height),
      ClipboardImageSanitizer.strippingTextChunks(bytes) == bytes,
      try hasValidPNGScanlines(bytes, width: width, height: height),
      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      CGImageSourceGetType(source) as String? == UTType.png.identifier,
      CGImageSourceGetCount(source) == 1,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      properties[kCGImagePropertyPixelWidth] as? Int == width,
      properties[kCGImagePropertyPixelHeight] as? Int == height,
      let image = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
      image.width == width, image.height == height,
      !ClipboardImageSanitizer.containsOneTimePasswordQRCode(in: image)
    else { throw Failure.invalidEntry }
  }

  private static func hasValidPNGScanlines(_ png: Data, width: Int, height: Int) throws -> Bool {
    // ImageIO can return an image with statusComplete even when IDAT cannot be inflated.
    // The sanitizer above validates chunk boundaries and the header's location and length.
    guard integer(in: png, at: 16) == width, integer(in: png, at: 20) == height else {
      return false
    }
    let depth = Int(png[24])
    let channels: Int
    switch png[25] {
    case 0, 3: channels = 1
    case 2: channels = 3
    case 4: channels = 2
    case 6: channels = 4
    default: return false
    }
    guard [1, 2, 4, 8, 16].contains(depth), png[26] == 0, png[27] == 0, png[28] <= 1
    else { return false }

    let passes: [(x: Int, y: Int, dx: Int, dy: Int)] =
      png[28] == 0
      ? [(0, 0, 1, 1)]
      : [
        (0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
        (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2),
      ]
    let expectedBytes = passes.reduce(0) { total, pass in
      guard width > pass.x, height > pass.y else { return total }
      let columns = (width - pass.x + pass.dx - 1) / pass.dx
      let rows = (height - pass.y + pass.dy - 1) / pass.dy
      return total + (((columns * channels * depth + 7) / 8) + 1) * rows
    }

    let compressed: Data? = png.withUnsafeBytes { bytes in
      guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return nil }
      var offset = 8
      var idat = Data()
      while offset < png.count {
        let length = integer(in: png, at: offset)
        let chunk = offset + 4
        let checksum = crc32(0, base + chunk, uInt(length + 4))
        guard checksum == integer(in: png, at: chunk + 4 + length) else { return nil }
        if bytes.loadUnaligned(fromByteOffset: chunk, as: UInt32.self).bigEndian == 0x4944_4154 {
          idat.append(base + chunk + 4, count: length)
        }
        offset += length + 12
      }
      return idat
    }
    guard let compressed, !compressed.isEmpty else { return false }

    return try compressed.withUnsafeBytes { input in
      var stream = z_stream()
      guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
      else { return false }
      defer { inflateEnd(&stream) }
      stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
      stream.avail_in = uInt(input.count)
      var buffer = [UInt8](repeating: 0, count: 64 * 1024)
      while true {
        try Task.checkCancellation()
        let code = buffer.withUnsafeMutableBufferPointer { output in
          stream.next_out = output.baseAddress
          stream.avail_out = uInt(output.count)
          return inflate(&stream, Z_NO_FLUSH)
        }
        guard stream.total_out <= expectedBytes else { return false }
        if code == Z_STREAM_END {
          return stream.avail_in == 0 && stream.total_out == expectedBytes
        }
        guard code == Z_OK else { return false }
      }
    }
  }

  private static func writeFrame(
    _ plaintext: Data, at index: Int, header: Data, key: SymmetricKey, to file: FileHandle,
    written: inout Int
  ) throws {
    let length = plaintext.count + boxOverhead
    guard length <= frameLimit, 4 + length <= fileLimit - written else {
      throw Failure.limitExceeded
    }
    let prefix = integerBytes(length)
    let box = try AES.GCM.seal(
      plaintext, using: key, authenticating: header + integerBytes(index) + prefix)
    guard let combined = box.combined else { throw Failure.fileUnavailable }
    try file.write(contentsOf: prefix)
    try file.write(contentsOf: combined)
    written += prefix.count + combined.count
  }

  private static func readFrame(
    at index: Int, header: Data, key: SymmetricKey, file: FileHandle, remaining: inout Int,
    maximumLength: Int = frameLimit
  ) throws -> Data {
    let prefix = try readExactly(4, from: file, remaining: &remaining)
    let length = integer(in: prefix, at: 0)
    guard length <= maximumLength else { throw Failure.limitExceeded }
    guard length >= boxOverhead else { throw Failure.authenticationFailed }
    let combined = try readExactly(length, from: file, remaining: &remaining)
    do {
      let box = try AES.GCM.SealedBox(combined: combined)
      return try AES.GCM.open(
        box, using: key, authenticating: header + integerBytes(index) + prefix)
    } catch {
      throw Failure.authenticationFailed
    }
  }

  private static func readExactly(_ count: Int, from file: FileHandle, remaining: inout Int) throws
    -> Data
  {
    guard count <= remaining else { throw Failure.authenticationFailed }
    var data = Data()
    while data.count < count {
      guard let chunk = try file.read(upToCount: count - data.count), !chunk.isEmpty else {
        throw Failure.authenticationFailed
      }
      data.append(chunk)
    }
    remaining -= count
    return data
  }

  private static func integerBytes(_ number: Int) -> Data {
    withUnsafeBytes(of: UInt32(number).bigEndian) { Data($0) }
  }

  private static func integer(in data: Data, at offset: Int) -> Int {
    data.withUnsafeBytes { bytes in
      Int(UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }
  }

  private static func randomSalt() throws -> Data {
    var salt = [UInt8](repeating: 0, count: saltBytes)
    guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess else {
      throw Failure.fileUnavailable
    }
    return Data(salt)
  }

  private static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
    var derived = [UInt8](repeating: 0, count: 32)
    defer { derived.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }
    let status = salt.withUnsafeBytes { saltBuffer in
      password.withCString { passwordBuffer in
        CCKeyDerivationPBKDF(
          CCPBKDFAlgorithm(kCCPBKDF2), passwordBuffer, password.utf8.count,
          saltBuffer.bindMemory(to: UInt8.self).baseAddress, saltBuffer.count,
          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &derived, derived.count)
      }
    }
    guard status == kCCSuccess else { throw Failure.fileUnavailable }
    return SymmetricKey(data: derived)
  }
}
