import CryptoKit
import Darwin
import Foundation

public struct HostsBaselineSnapshot: Equatable, Sendable {
  public let rawBytes: Data
  public let decodedText: String
  public let sha256Hex: String
  public let detectedEncoding: String
  public let hadCRLF: Bool
  public let isImmutable: Bool
  public let byteCount: Int

  public init(
    rawBytes: Data,
    decodedText: String,
    sha256Hex: String,
    detectedEncoding: String,
    hadCRLF: Bool,
    isImmutable: Bool,
    byteCount: Int
  ) {
    self.rawBytes = rawBytes
    self.decodedText = decodedText
    self.sha256Hex = sha256Hex
    self.detectedEncoding = detectedEncoding
    self.hadCRLF = hadCRLF
    self.isImmutable = isImmutable
    self.byteCount = byteCount
  }
}

public enum HostsReadError: LocalizedError, Equatable, Sendable {
  case unavailable
  case isSymlink
  case notRegularFile
  case tooLarge
  case unsupportedEncoding
  case containsNUL

  public var errorDescription: String? {
    switch self {
    case .unavailable:
      return "无法读取 hosts 文件。"
    case .isSymlink:
      return "已拒绝读取符号链接形式的 hosts 文件。"
    case .notRegularFile:
      return "目标 hosts 不是常规文件。"
    case .tooLarge:
      return "hosts 文件超过 5 MiB 上限。"
    case .unsupportedEncoding:
      return "hosts 文件包含不受支持的编码或非法字节序列。"
    case .containsNUL:
      return "hosts 文件包含 NUL 控制字节，已拒绝读取。"
    }
  }
}

public enum HostsBaselineReader {
  public static func read(
    from url: URL = URL(fileURLWithPath: "/etc/hosts")
  ) throws -> HostsBaselineSnapshot {
    guard PathResolver.isAbsoluteFileURL(url), !url.path.utf8.contains(0) else {
      throw HostsReadError.unavailable
    }

    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else {
      if errno == ELOOP {
        throw HostsReadError.isSymlink
      }
      throw HostsReadError.unavailable
    }
    defer { _ = close(fd) }

    var fileStat = stat()
    guard fstat(fd, &fileStat) == 0 else {
      throw HostsReadError.unavailable
    }
    guard (fileStat.st_mode & S_IFMT) == S_IFREG else {
      throw HostsReadError.notRegularFile
    }
    guard fileStat.st_size >= 0, fileStat.st_size <= off_t(HostsSizeCaps.maxAggregatedBytes) else {
      throw HostsReadError.tooLarge
    }

    let isImmutable = (fileStat.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE)) != 0
    let readLimit = HostsSizeCaps.maxAggregatedBytes + 1
    var buffer = Data()
    buffer.reserveCapacity(min(Int(fileStat.st_size), HostsSizeCaps.maxAggregatedBytes))
    var chunk = [UInt8](repeating: 0, count: 65_536)

    while buffer.count < readLimit {
      let toRead = min(chunk.count, readLimit - buffer.count)
      let bytesRead = Darwin.read(fd, &chunk, toRead)
      if bytesRead > 0 {
        buffer.append(contentsOf: chunk[..<bytesRead])
      } else if bytesRead == 0 {
        break
      } else if errno == EINTR {
        continue
      } else {
        throw HostsReadError.unavailable
      }
    }

    guard buffer.count <= HostsSizeCaps.maxAggregatedBytes else {
      throw HostsReadError.tooLarge
    }

    let decoded = try decodeStrict(buffer)
    return HostsBaselineSnapshot(
      rawBytes: buffer,
      decodedText: decoded.text,
      sha256Hex: sha256Hex(buffer),
      detectedEncoding: decoded.encoding,
      hadCRLF: decoded.hadCRLF,
      isImmutable: isImmutable,
      byteCount: buffer.count
    )
  }

  public static func decodeStrict(
    _ data: Data
  ) throws -> (text: String, encoding: String, hadCRLF: Bool) {
    let bytes = [UInt8](data)
    let encoding: String
    let rawText: String

    // Check 4-byte UTF-32 BOMs before 2-byte UTF-16LE (FF FE 00 00 prefix overlap).
    if bytes.count >= 4,
      bytes[0] == 0x00, bytes[1] == 0x00, bytes[2] == 0xFE, bytes[3] == 0xFF
    {
      throw HostsReadError.unsupportedEncoding
    }
    if bytes.count >= 4,
      bytes[0] == 0xFF, bytes[1] == 0xFE, bytes[2] == 0x00, bytes[3] == 0x00
    {
      throw HostsReadError.unsupportedEncoding
    }

    if bytes.count >= 3,
      bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF
    {
      encoding = "UTF-8-BOM"
      rawText = try decodeStrictUTF8(bytes[3...])
    } else if bytes.count >= 2,
      bytes[0] == 0xFE, bytes[1] == 0xFF
    {
      encoding = "UTF-16BE"
      rawText = try decodeStrictUTF16(bytes[2...], bigEndian: true)
    } else if bytes.count >= 2,
      bytes[0] == 0xFF, bytes[1] == 0xFE
    {
      encoding = "UTF-16LE"
      rawText = try decodeStrictUTF16(bytes[2...], bigEndian: false)
    } else {
      encoding = "UTF-8"
      rawText = try decodeStrictUTF8(bytes[...])
    }

    let hadCRLF = rawText.utf8.contains(0x0D)
    let normalized = normalizeLineEndings(rawText)
    return (text: normalized, encoding: encoding, hadCRLF: hadCRLF)
  }

  static func sha256Hex(_ data: Data) -> String {
    let digest = SHA256.hash(data: data)
    var hex = String()
    hex.reserveCapacity(64)
    for byte in digest {
      let high = byte >> 4
      let low = byte & 0x0F
      hex.append(Character(UnicodeScalar(high < 10 ? 0x30 + high : 0x61 + (high - 10))))
      hex.append(Character(UnicodeScalar(low < 10 ? 0x30 + low : 0x61 + (low - 10))))
    }
    return hex
  }

  private static func decodeStrictUTF8(_ slice: ArraySlice<UInt8>) throws -> String {
    if slice.contains(0) {
      throw HostsReadError.containsNUL
    }
    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(slice.count)
    var codec = UTF8()
    var iterator = slice.makeIterator()
    while true {
      switch codec.decode(&iterator) {
      case .scalarValue(let scalar):
        if scalar.value == 0 {
          throw HostsReadError.containsNUL
        }
        scalars.append(scalar)
      case .emptyInput:
        return String(scalars)
      case .error:
        throw HostsReadError.unsupportedEncoding
      }
    }
  }

  private static func decodeStrictUTF16(
    _ slice: ArraySlice<UInt8>,
    bigEndian: Bool
  ) throws -> String {
    guard slice.count % 2 == 0 else {
      throw HostsReadError.unsupportedEncoding
    }
    var codeUnits = [UInt16]()
    codeUnits.reserveCapacity(slice.count / 2)
    var idx = slice.startIndex
    while idx < slice.endIndex {
      let b0 = UInt16(slice[idx])
      let b1 = UInt16(slice[slice.index(after: idx)])
      let unit = bigEndian ? ((b0 << 8) | b1) : ((b1 << 8) | b0)
      if unit == 0 {
        throw HostsReadError.containsNUL
      }
      codeUnits.append(unit)
      idx = slice.index(idx, offsetBy: 2)
    }

    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(codeUnits.count)
    var codec = UTF16()
    var iterator = codeUnits.makeIterator()
    while true {
      switch codec.decode(&iterator) {
      case .scalarValue(let scalar):
        if scalar.value == 0 {
          throw HostsReadError.containsNUL
        }
        scalars.append(scalar)
      case .emptyInput:
        return String(scalars)
      case .error:
        throw HostsReadError.unsupportedEncoding
      }
    }
  }

  fileprivate static func normalizeLineEndings(_ text: String) -> String {
    guard text.utf8.contains(0x0D) else { return text }
    var out = String()
    out.reserveCapacity(text.utf8.count)
    let scalars = text.unicodeScalars
    var idx = scalars.startIndex
    while idx < scalars.endIndex {
      let scalar = scalars[idx]
      if scalar.value == 0x0D {
        out.unicodeScalars.append(UnicodeScalar(0x0A)!)
        let next = scalars.index(after: idx)
        if next < scalars.endIndex && scalars[next].value == 0x0A {
          idx = scalars.index(after: next)
        } else {
          idx = next
        }
      } else {
        out.unicodeScalars.append(scalar)
        idx = scalars.index(after: idx)
      }
    }
    return out
  }
}

public enum HostsAggregator {
  public static let startMarker = "# --- MACDEVPILOT_HOSTS_START ---"
  public static let endMarker = "# --- MACDEVPILOT_HOSTS_END ---"

  public enum AggregationError: LocalizedError, Equatable, Sendable {
    case invalidDocument
    case invalidInput
    case payloadTooLarge

    public var errorDescription: String? {
      switch self {
      case .invalidDocument:
        return "hosts 方案文档校验失败。"
      case .invalidInput:
        return "hosts 内容包含非法字节或保留标记。"
      case .payloadTooLarge:
        return "聚合后的 hosts 内容超过 5 MiB 上限。"
      }
    }
  }

  private enum IPFamily {
    case ipv4
    case ipv6
  }

  private static let maxLCSCells = 250_000
  private static let maxDiffOutputLines = 2_000
  private static let summarizedPreviewLines = 20

  public static func aggregate(
    baselineText: String,
    document: HostsWorkspaceDocument
  ) throws -> String {
    guard isValidDocument(document) else {
      throw AggregationError.invalidDocument
    }
    guard !baselineText.utf8.contains(0) else {
      throw AggregationError.invalidInput
    }

    let baseline = HostsBaselineReader.normalizeLineEndings(stripLeadingBOM(baselineText))
    let byID = Dictionary(uniqueKeysWithValues: document.profiles.map { ($0.id, $0) })

    let activeLocalProfiles = document.profiles
      .filter { $0.kind == .local && isEffectivelyEnabled($0, byID: byID) }
      .sorted { lhs, rhs in
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
      }

    var sectionLines: [String] = []
    for profile in activeLocalProfiles {
      let cleaned = HostsBaselineReader.normalizeLineEndings(stripLeadingBOM(profile.content))
      var lines = cleaned.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
      while let last = lines.last, last.isEmpty {
        lines.removeLast()
      }
      let hasNonWhitespace = lines.contains { line in
        line.contains { !$0.isWhitespace }
      }
      guard hasNonWhitespace else { continue }
      for line in lines {
        if line == startMarker || line == endMarker {
          throw AggregationError.invalidInput
        }
      }
      if !sectionLines.isEmpty {
        sectionLines.append("")
      }
      sectionLines.append("# \(profile.title)")
      sectionLines.append(contentsOf: lines)
    }

    let hasActiveContent = !sectionLines.isEmpty
    let managedBlock = hasActiveContent ? ([startMarker] + sectionLines + [endMarker]) : []

    let result: String
    switch document.writeMode {
    case .overwrite:
      if hasActiveContent {
        result = (managedBlock + [""]).joined(separator: "\n")
      } else {
        result = ""
      }

    case .append:
      let baselineLines = baseline.split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init)
      if let blockRange = findMarkerBlock(in: baselineLines) {
        var prefixLines = Array(baselineLines[..<blockRange.startIndex])
        let suffixLines = Array(baselineLines[(blockRange.endIndex + 1)...])
        let hasMeaningfulTail = suffixLines.contains { !$0.isEmpty }

        if hasActiveContent {
          result = (prefixLines + managedBlock + suffixLines).joined(separator: "\n")
        } else if hasMeaningfulTail {
          // Keep an empty anchor block so tail lines remain positioned below managed hosts.
          result = (prefixLines + [startMarker, endMarker] + suffixLines).joined(separator: "\n")
        } else {
          while let last = prefixLines.last, last.isEmpty {
            prefixLines.removeLast()
          }
          result = prefixLines.isEmpty ? "" : (prefixLines + [""]).joined(separator: "\n")
        }
      } else {
        if hasActiveContent {
          var prefixLines = baselineLines
          while let last = prefixLines.last, last.isEmpty {
            prefixLines.removeLast()
          }
          if prefixLines.isEmpty {
            result = (managedBlock + [""]).joined(separator: "\n")
          } else {
            result = (prefixLines + [""] + managedBlock + [""]).joined(separator: "\n")
          }
        } else {
          result = baseline
        }
      }
    }

    let utf8Count = result.utf8.count
    guard !result.utf8.contains(0) else {
      throw AggregationError.invalidInput
    }
    guard utf8Count <= HostsSizeCaps.maxAggregatedBytes else {
      throw AggregationError.payloadTooLarge
    }
    return result
  }

  public static func diagnose(_ text: String) -> [HostsLineDiagnostic] {
    let normalized = HostsBaselineReader.normalizeLineEndings(stripLeadingBOM(text))
    guard !normalized.isEmpty else { return [] }

    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
    var diagnostics: [HostsLineDiagnostic] = []
    var seenIPv4: [String: Int] = [:]
    var seenIPv6: [String: Int] = [:]

    for (index, rawLine) in lines.enumerated() {
      let lineNumber = index + 1
      let codePart: Substring
      if let hashIndex = rawLine.firstIndex(of: "#") {
        codePart = rawLine[..<hashIndex]
      } else {
        codePart = rawLine
      }

      let trimmed = trimASCIIWhitespace(codePart)
      guard !trimmed.isEmpty else { continue }

      let tokens = splitASCIIWhitespace(trimmed)
      guard tokens.count >= 2 else {
        diagnostics.append(
          HostsLineDiagnostic(
            id: "\(lineNumber):invalidSyntax:0",
            lineNumber: lineNumber,
            kind: .invalidSyntax,
            message: "第 \(lineNumber) 行缺少主机名或格式不正确。"
          )
        )
        continue
      }

      guard let family = parseIPFamily(tokens[0]) else {
        diagnostics.append(
          HostsLineDiagnostic(
            id: "\(lineNumber):invalidSyntax:ip",
            lineNumber: lineNumber,
            kind: .invalidSyntax,
            message: "第 \(lineNumber) 行 IP 地址无效：\(tokens[0])"
          )
        )
        continue
      }

      for (tokenOffset, host) in tokens.dropFirst().enumerated() {
        guard isValidHostname(host) else {
          diagnostics.append(
            HostsLineDiagnostic(
              id: "\(lineNumber):invalidSyntax:\(tokenOffset)",
              lineNumber: lineNumber,
              kind: .invalidSyntax,
              message: "第 \(lineNumber) 行主机名无效：\(host)"
            )
          )
          continue
        }

        let canonical = host.lowercased()
        switch family {
        case .ipv4:
          if let firstLine = seenIPv4[canonical] {
            diagnostics.append(
              HostsLineDiagnostic(
                id: "\(lineNumber):duplicateIPv4:\(tokenOffset):\(canonical)",
                lineNumber: lineNumber,
                kind: .duplicateIPv4,
                message: "主机名 \(canonical) 在 IPv4 记录中重复（首次出现在第 \(firstLine) 行）。"
              )
            )
          } else {
            seenIPv4[canonical] = lineNumber
          }
        case .ipv6:
          if let firstLine = seenIPv6[canonical] {
            diagnostics.append(
              HostsLineDiagnostic(
                id: "\(lineNumber):duplicateIPv6:\(tokenOffset):\(canonical)",
                lineNumber: lineNumber,
                kind: .duplicateIPv6,
                message: "主机名 \(canonical) 在 IPv6 记录中重复（首次出现在第 \(firstLine) 行）。"
              )
            )
          } else {
            seenIPv6[canonical] = lineNumber
          }
        }
      }
    }

    return diagnostics
  }

  public static func unifiedDiff(
    before: String,
    after: String,
    contextLines: Int = 3
  ) -> HostsUnifiedDiff {
    let oldText = HostsBaselineReader.normalizeLineEndings(before)
    let newText = HostsBaselineReader.normalizeLineEndings(after)
    if oldText == newText {
      return HostsUnifiedDiff(lines: [], addedCount: 0, removedCount: 0, wasSummarized: false)
    }

    let keepTrailingEmpty = oldText.hasSuffix("\n") != newText.hasSuffix("\n")
    let oldLines = splitLinesForDiff(oldText, keepTrailingEmpty: keepTrailingEmpty)
    let newLines = splitLinesForDiff(newText, keepTrailingEmpty: keepTrailingEmpty)
    let safeContext = max(0, contextLines)

    var prefixCount = 0
    let maxPrefix = min(oldLines.count, newLines.count)
    while prefixCount < maxPrefix, oldLines[prefixCount] == newLines[prefixCount] {
      prefixCount += 1
    }

    var suffixCount = 0
    let maxSuffix = min(oldLines.count - prefixCount, newLines.count - prefixCount)
    while suffixCount < maxSuffix,
      oldLines[oldLines.count - 1 - suffixCount] == newLines[newLines.count - 1 - suffixCount]
    {
      suffixCount += 1
    }

    let midOldStart = prefixCount
    let midOldEnd = oldLines.count - suffixCount
    let midNewStart = prefixCount
    let midNewEnd = newLines.count - suffixCount
    let midOldCount = midOldEnd - midOldStart
    let midNewCount = midNewEnd - midNewStart

    if midOldCount * midNewCount > maxLCSCells {
      return buildSummarizedDiff(
        oldLines: oldLines,
        newLines: newLines,
        prefixCount: prefixCount,
        suffixCount: suffixCount,
        contextLines: safeContext
      )
    }

    // Build LCS DP table on the middle changed window only.
    let rows = midOldCount + 1
    let cols = midNewCount + 1
    var dp = [Int32](repeating: 0, count: rows * cols)
    if midOldCount > 0, midNewCount > 0 {
      for i in stride(from: midOldCount - 1, through: 0, by: -1) {
        let oldLine = oldLines[midOldStart + i]
        for j in stride(from: midNewCount - 1, through: 0, by: -1) {
          if oldLine == newLines[midNewStart + j] {
            dp[i * cols + j] = dp[(i + 1) * cols + (j + 1)] + 1
          } else {
            let down = dp[(i + 1) * cols + j]
            let right = dp[i * cols + (j + 1)]
            dp[i * cols + j] = down >= right ? down : right
          }
        }
      }
    }

    var allOps: [(kind: HostsDiffLine.Kind, oldNum: Int?, newNum: Int?, text: String)] = []
    allOps.reserveCapacity(prefixCount + midOldCount + midNewCount + suffixCount)

    for i in 0..<prefixCount {
      allOps.append((.context, i + 1, i + 1, oldLines[i]))
    }

    var i = 0
    var j = 0
    var addedCount = 0
    var removedCount = 0
    while i < midOldCount || j < midNewCount {
      if i < midOldCount, j < midNewCount,
        oldLines[midOldStart + i] == newLines[midNewStart + j]
      {
        allOps.append(
          (.context, midOldStart + i + 1, midNewStart + j + 1, oldLines[midOldStart + i])
        )
        i += 1
        j += 1
      } else if i < midOldCount,
        j == midNewCount || dp[(i + 1) * cols + j] >= dp[i * cols + (j + 1)]
      {
        allOps.append((.removed, midOldStart + i + 1, nil, oldLines[midOldStart + i]))
        removedCount += 1
        i += 1
      } else {
        allOps.append((.added, nil, midNewStart + j + 1, newLines[midNewStart + j]))
        addedCount += 1
        j += 1
      }
    }

    for k in 0..<suffixCount {
      let oldIdx = midOldEnd + k
      let newIdx = midNewEnd + k
      allOps.append((.context, oldIdx + 1, newIdx + 1, oldLines[oldIdx]))
    }

    // Select only lines within `contextLines` of any change.
    var include = [Bool](repeating: false, count: allOps.count)
    for (idx, op) in allOps.enumerated() where op.kind != .context {
      let start = max(0, idx - safeContext)
      let end = min(allOps.count - 1, idx + safeContext)
      for mark in start...end {
        include[mark] = true
      }
    }

    var emitted: [HostsDiffLine] = []
    var wasSummarized = false
    for (idx, op) in allOps.enumerated() where include[idx] {
      if emitted.count >= maxDiffOutputLines {
        wasSummarized = true
        break
      }
      emitted.append(
        HostsDiffLine(
          id: "\(idx):\(op.kind.rawValue)",
          kind: op.kind,
          oldLineNumber: op.oldNum,
          newLineNumber: op.newNum,
          text: op.text
        )
      )
    }

    return HostsUnifiedDiff(
      lines: emitted,
      addedCount: addedCount,
      removedCount: removedCount,
      wasSummarized: wasSummarized
    )
  }

  /// Toggles `# ` comments across the given 1-based inclusive line range.
  public static func toggleComment(in text: String, lineRange: ClosedRange<Int>) -> String {
    guard !text.isEmpty else { return text }

    let segments = splitLinesPreservingEndings(text)
    guard !segments.isEmpty else { return text }

    let lower = max(1, lineRange.lowerBound) - 1
    let upper = min(segments.count, lineRange.upperBound) - 1
    guard lower <= upper else { return text }

    let targetIndices = (lower...upper).filter { idx in
      segments[idx].content.contains { !$0.isWhitespace }
    }
    guard !targetIndices.isEmpty else { return text }

    let allCommented = targetIndices.allSatisfy { idx in
      let trimmed = trimLeadingASCIIWhitespace(segments[idx].content)
      return trimmed.hasPrefix("#")
    }

    var updated = segments
    for idx in targetIndices {
      let line = updated[idx].content
      if allCommented {
        let leadingEnd = line.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? line.endIndex
        let prefix = line[..<leadingEnd]
        var rest = line[leadingEnd...]
        if rest.first == "#" {
          rest = rest.dropFirst()
          if rest.first == " " {
            rest = rest.dropFirst()
          }
        }
        updated[idx].content = prefix + rest
      } else {
        let leadingEnd = line.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? line.endIndex
        let prefix = line[..<leadingEnd]
        let rest = line[leadingEnd...]
        updated[idx].content = "\(prefix)# \(rest)"
      }
    }

    var result = String()
    result.reserveCapacity(text.count + targetIndices.count * 2)
    for segment in updated {
      result.append(contentsOf: segment.content)
      result.append(contentsOf: segment.ending)
    }
    return result
  }

  public static func isValidDocument(_ document: HostsWorkspaceDocument) -> Bool {
    guard document.version == HostsWorkspaceDocument.currentVersion else { return false }
    guard document.profiles.count <= HostsSizeCaps.maxProfileCount else { return false }

    var byID: [UUID: HostsProfileNode] = [:]
    byID.reserveCapacity(document.profiles.count)
    for profile in document.profiles {
      guard byID[profile.id] == nil else { return false }
      let trimmedTitle = profile.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmedTitle.isEmpty,
        profile.title.count <= HostsSizeCaps.maxTitleLength,
        !profile.title.unicodeScalars.contains(where: {
          CharacterSet.controlCharacters.contains($0) || $0.value == 0
        })
      else {
        return false
      }
      guard profile.content.utf8.count <= HostsSizeCaps.maxEntryBytes,
        !profile.content.utf8.contains(0)
      else {
        return false
      }
      byID[profile.id] = profile
    }

    for profile in document.profiles {
      guard let parentID = profile.parentID else { continue }
      guard let directParent = byID[parentID], directParent.kind == .folder else {
        return false
      }
      var visited: Set<UUID> = [profile.id]
      var cursor: UUID? = parentID
      while let currentID = cursor {
        guard !visited.contains(currentID), let current = byID[currentID] else {
          return false
        }
        guard current.kind == .folder else { return false }
        visited.insert(currentID)
        cursor = current.parentID
      }
    }

    return true
  }

  public static func togglingProfile(
    _ id: UUID,
    in document: HostsWorkspaceDocument
  ) -> HostsWorkspaceDocument {
    guard let index = document.profiles.firstIndex(where: { $0.id == id }) else {
      return document
    }

    var updated = document
    let now = Date()
    let newState = !updated.profiles[index].isEnabled
    updated.profiles[index].isEnabled = newState
    updated.profiles[index].updatedAt = now

    if newState,
      let parentID = updated.profiles[index].parentID,
      let parent = updated.profiles.first(where: { $0.id == parentID }),
      parent.kind == .folder,
      parent.folderMode == .single
    {
      for idx in updated.profiles.indices where idx != index {
        if updated.profiles[idx].parentID == parentID && updated.profiles[idx].isEnabled {
          updated.profiles[idx].isEnabled = false
          updated.profiles[idx].updatedAt = now
        }
      }
    }

    return updated
  }

  // MARK: - Shared line & token helpers

  fileprivate struct LineSegment {
    var content: Substring
    var ending: Substring
  }

  fileprivate static func splitLinesPreservingEndings(_ text: String) -> [LineSegment] {
    var segments: [LineSegment] = []
    let scalars = text.unicodeScalars
    var lineStart = scalars.startIndex
    var idx = scalars.startIndex

    while idx < scalars.endIndex {
      let val = scalars[idx].value
      if val == 0x0D {
        let next = scalars.index(after: idx)
        if next < scalars.endIndex && scalars[next].value == 0x0A {
          let afterLF = scalars.index(after: next)
          segments.append(
            LineSegment(
              content: text[lineStart..<idx],
              ending: text[idx..<afterLF]
            )
          )
          lineStart = afterLF
          idx = afterLF
        } else {
          segments.append(
            LineSegment(
              content: text[lineStart..<idx],
              ending: text[idx..<next]
            )
          )
          lineStart = next
          idx = next
        }
      } else if val == 0x0A {
        let next = scalars.index(after: idx)
        segments.append(
          LineSegment(
            content: text[lineStart..<idx],
            ending: text[idx..<next]
          )
        )
        lineStart = next
        idx = next
      } else {
        idx = scalars.index(after: idx)
      }
    }

    if lineStart < scalars.endIndex {
      segments.append(
        LineSegment(
          content: text[lineStart..<scalars.endIndex],
          ending: text[scalars.endIndex..<scalars.endIndex]
        )
      )
    }

    return segments
  }

  fileprivate static func isValidIPAddress(_ token: Substring) -> Bool {
    parseIPFamily(token) != nil
  }

  private static func parseIPFamily(_ token: Substring) -> IPFamily? {
    let string = String(token)
    guard !string.isEmpty, !string.utf8.contains(0) else { return nil }

    var addr4 = in_addr()
    if string.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
      return .ipv4
    }

    if let percentIndex = string.firstIndex(of: "%") {
      let base = String(string[..<percentIndex])
      let zone = string[string.index(after: percentIndex)...]
      guard !zone.isEmpty, !zone.contains("%"),
        zone.utf8.allSatisfy({ isASCIIAlphaNumeric($0) || $0 == 0x2D || $0 == 0x5F || $0 == 0x2E })
      else {
        return nil
      }
      var addr6 = in6_addr()
      if base.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
        return .ipv6
      }
      return nil
    }

    var addr6 = in6_addr()
    if string.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
      return .ipv6
    }

    return nil
  }

  fileprivate static func isValidHostname(_ token: Substring) -> Bool {
    let bytes = Array(token.utf8)
    guard !bytes.isEmpty, bytes.count <= 253 else { return false }

    var slice = bytes[...]
    if slice.last == 0x2E { // allow optional single trailing dot for FQDN
      guard slice.count > 1 else { return false }
      slice = slice.dropLast()
    }

    guard slice.first != 0x2E else { return false }

    var labelLength = 0
    var labelStart: UInt8 = 0
    var labelEnd: UInt8 = 0

    for byte in slice {
      if byte == 0x2E {
        guard labelLength > 0, labelLength <= 63, labelStart != 0x2D, labelEnd != 0x2D else {
          return false
        }
        labelLength = 0
      } else {
        guard isASCIIAlphaNumeric(byte) || byte == 0x2D || byte == 0x5F else {
          return false
        }
        if labelLength == 0 {
          labelStart = byte
        }
        labelEnd = byte
        labelLength += 1
        guard labelLength <= 63 else { return false }
      }
    }

    return labelLength > 0 && labelLength <= 63 && labelStart != 0x2D && labelEnd != 0x2D
  }

  private static func isASCIIAlphaNumeric(_ byte: UInt8) -> Bool {
    (byte >= 0x30 && byte <= 0x39)
      || (byte >= 0x41 && byte <= 0x5A)
      || (byte >= 0x61 && byte <= 0x7A)
  }

  private static func stripLeadingBOM(_ text: String) -> String {
    guard text.unicodeScalars.first?.value == 0xFEFF else { return text }
    return String(text.unicodeScalars.dropFirst())
  }

  private static func isEffectivelyEnabled(
    _ profile: HostsProfileNode,
    byID: [UUID: HostsProfileNode]
  ) -> Bool {
    guard profile.isEnabled else { return false }
    var cursor = profile.parentID
    var visited: Set<UUID> = [profile.id]
    while let parentID = cursor {
      guard !visited.contains(parentID), let parent = byID[parentID], parent.isEnabled else {
        return false
      }
      visited.insert(parentID)
      cursor = parent.parentID
    }
    return true
  }

  private static func findMarkerBlock(
    in lines: [String]
  ) -> (startIndex: Int, endIndex: Int)? {
    guard let startIndex = lines.firstIndex(of: startMarker) else { return nil }
    guard let endIndex = lines[(startIndex + 1)...].firstIndex(of: endMarker) else { return nil }
    return (startIndex: startIndex, endIndex: endIndex)
  }

  private static func splitLinesForDiff(
    _ text: String,
    keepTrailingEmpty: Bool
  ) -> [String] {
    guard !text.isEmpty else { return [] }
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if !keepTrailingEmpty, text.hasSuffix("\n"), !lines.isEmpty {
      lines.removeLast()
    }
    return lines
  }

  private static func buildSummarizedDiff(
    oldLines: [String],
    newLines: [String],
    prefixCount: Int,
    suffixCount: Int,
    contextLines: Int
  ) -> HostsUnifiedDiff {
    let midOldStart = prefixCount
    let midOldEnd = oldLines.count - suffixCount
    let midNewStart = prefixCount
    let midNewEnd = newLines.count - suffixCount

    var oldFreq: [String: Int] = [:]
    for idx in midOldStart..<midOldEnd {
      oldFreq[oldLines[idx], default: 0] += 1
    }
    var newFreq: [String: Int] = [:]
    for idx in midNewStart..<midNewEnd {
      newFreq[newLines[idx], default: 0] += 1
    }

    var removedCount = 0
    for (line, count) in oldFreq {
      let remaining = count - (newFreq[line] ?? 0)
      if remaining > 0 { removedCount += remaining }
    }
    var addedCount = 0
    for (line, count) in newFreq {
      let extra = count - (oldFreq[line] ?? 0)
      if extra > 0 { addedCount += extra }
    }

    // Pure reorder fallback so non-equal inputs never report an empty diff.
    if addedCount == 0 && removedCount == 0 {
      removedCount = midOldEnd - midOldStart
      addedCount = midNewEnd - midNewStart
    }

    var emitted: [HostsDiffLine] = []
    let leadingContextStart = max(0, prefixCount - contextLines)
    for idx in leadingContextStart..<prefixCount {
      emitted.append(
        HostsDiffLine(
          id: "pre:\(idx)",
          kind: .context,
          oldLineNumber: idx + 1,
          newLineNumber: idx + 1,
          text: oldLines[idx]
        )
      )
    }

    let oldPreviewEnd = min(midOldEnd, midOldStart + summarizedPreviewLines)
    for idx in midOldStart..<oldPreviewEnd {
      emitted.append(
        HostsDiffLine(
          id: "rem:\(idx)",
          kind: .removed,
          oldLineNumber: idx + 1,
          newLineNumber: nil,
          text: oldLines[idx]
        )
      )
    }

    let newPreviewEnd = min(midNewEnd, midNewStart + summarizedPreviewLines)
    for idx in midNewStart..<newPreviewEnd {
      emitted.append(
        HostsDiffLine(
          id: "add:\(idx)",
          kind: .added,
          oldLineNumber: nil,
          newLineNumber: idx + 1,
          text: newLines[idx]
        )
      )
    }

    let trailingContextCount = min(suffixCount, contextLines)
    for offset in 0..<trailingContextCount {
      emitted.append(
        HostsDiffLine(
          id: "post:\(offset)",
          kind: .context,
          oldLineNumber: midOldEnd + offset + 1,
          newLineNumber: midNewEnd + offset + 1,
          text: oldLines[midOldEnd + offset]
        )
      )
    }

    return HostsUnifiedDiff(
      lines: emitted,
      addedCount: addedCount,
      removedCount: removedCount,
      wasSummarized: true
    )
  }

  private static func trimLeadingASCIIWhitespace(_ s: Substring) -> Substring {
    var start = s.startIndex
    while start < s.endIndex && (s[start] == " " || s[start] == "\t") {
      start = s.index(after: start)
    }
    return s[start...]
  }

  private static func trimASCIIWhitespace(_ s: Substring) -> Substring {
    var start = s.startIndex
    var end = s.endIndex
    while start < end && (s[start] == " " || s[start] == "\t") {
      start = s.index(after: start)
    }
    while end > start {
      let prev = s.index(before: end)
      if s[prev] == " " || s[prev] == "\t" {
        end = prev
      } else {
        break
      }
    }
    return s[start..<end]
  }

  private static func splitASCIIWhitespace(_ s: Substring) -> [Substring] {
    var parts: [Substring] = []
    var idx = s.startIndex
    while idx < s.endIndex {
      while idx < s.endIndex && (s[idx] == " " || s[idx] == "\t") {
        idx = s.index(after: idx)
      }
      let tokenStart = idx
      while idx < s.endIndex && s[idx] != " " && s[idx] != "\t" {
        idx = s.index(after: idx)
      }
      if tokenStart < idx {
        parts.append(s[tokenStart..<idx])
      }
    }
    return parts
  }
}

public enum HostsSyntaxHighlighter {
  /// Linear-time single-pass scanner capped at 128 KiB. Guarantees strict text round-trip.
  public static func highlight(_ text: String) -> [(kind: HostsSyntaxTokenKind, text: String)] {
    guard !text.isEmpty else { return [] }
    guard text.utf8.count <= HostsSizeCaps.maxRealtimeHighlightBytes else {
      return [(.plain, text)]
    }

    var tokens: [(kind: HostsSyntaxTokenKind, text: String)] = []
    tokens.reserveCapacity(64)

    for segment in HostsAggregator.splitLinesPreservingEndings(text) {
      let line = segment.content
      if line == HostsAggregator.startMarker || line == HostsAggregator.endMarker {
        append(.marker, line, to: &tokens)
        append(.plain, segment.ending, to: &tokens)
        continue
      }

      let codePart: Substring
      let commentPart: Substring
      if let hashIndex = line.firstIndex(of: "#") {
        codePart = line[..<hashIndex]
        commentPart = line[hashIndex...]
      } else {
        codePart = line
        commentPart = line[line.endIndex..<line.endIndex]
      }

      var ranges: [Range<String.Index>] = []
      var idx = codePart.startIndex
      while idx < codePart.endIndex {
        while idx < codePart.endIndex && (codePart[idx] == " " || codePart[idx] == "\t") {
          idx = codePart.index(after: idx)
        }
        let tokenStart = idx
        while idx < codePart.endIndex && codePart[idx] != " " && codePart[idx] != "\t" {
          idx = codePart.index(after: idx)
        }
        if tokenStart < idx {
          ranges.append(tokenStart..<idx)
        }
      }

      let hasMultipleTokens = ranges.count >= 2
      var cursor = codePart.startIndex
      for (tokenIndex, range) in ranges.enumerated() {
        if cursor < range.lowerBound {
          append(.plain, codePart[cursor..<range.lowerBound], to: &tokens)
        }
        let tokenSlice = codePart[range]
        let kind: HostsSyntaxTokenKind
        if tokenIndex == 0 {
          kind =
            hasMultipleTokens && HostsAggregator.isValidIPAddress(tokenSlice)
            ? .ipAddress : .invalid
        } else {
          kind = HostsAggregator.isValidHostname(tokenSlice) ? .hostname : .invalid
        }
        append(kind, tokenSlice, to: &tokens)
        cursor = range.upperBound
      }
      if cursor < codePart.endIndex {
        append(.plain, codePart[cursor..<codePart.endIndex], to: &tokens)
      }

      if !commentPart.isEmpty {
        append(.comment, commentPart, to: &tokens)
      }
      if !segment.ending.isEmpty {
        append(.plain, segment.ending, to: &tokens)
      }
    }

    return tokens
  }

  private static func append(
    _ kind: HostsSyntaxTokenKind,
    _ slice: Substring,
    to tokens: inout [(kind: HostsSyntaxTokenKind, text: String)]
  ) {
    guard !slice.isEmpty else { return }
    if let lastIndex = tokens.indices.last, tokens[lastIndex].kind == kind {
      tokens[lastIndex].text.append(contentsOf: slice)
    } else {
      tokens.append((kind: kind, text: String(slice)))
    }
  }
}
