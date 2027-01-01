import Darwin
import Foundation
import SystemConfiguration

public struct NetworkInterfaceAddress: Equatable, Sendable {
  public let name: String
  public let address: String
  public let isIPv6: Bool
  public let isVPNTunnel: Bool
  public let isLoopback: Bool

  public init(
    name: String,
    address: String,
    isIPv6: Bool,
    isVPNTunnel: Bool,
    isLoopback: Bool
  ) {
    self.name = name
    self.address = address
    self.isIPv6 = isIPv6
    self.isVPNTunnel = isVPNTunnel
    self.isLoopback = isLoopback
  }
}

public struct ProxyConfigurationSnapshot: Equatable, Sendable {
  public let httpProxy: String?
  public let httpsProxy: String?
  public let socksProxy: String?
  public let pacURL: String?
  public let bypassDomains: [String]
  public let envHTTPProxy: String?
  public let envHTTPSProxy: String?
  public let envAllProxy: String?
  public let envNoProxy: String?
  public let hasEnvSystemMismatch: Bool
  public let redactedCredentialsCount: Int

  public init(
    httpProxy: String? = nil,
    httpsProxy: String? = nil,
    socksProxy: String? = nil,
    pacURL: String? = nil,
    bypassDomains: [String] = [],
    envHTTPProxy: String? = nil,
    envHTTPSProxy: String? = nil,
    envAllProxy: String? = nil,
    envNoProxy: String? = nil,
    hasEnvSystemMismatch: Bool = false,
    redactedCredentialsCount: Int = 0
  ) {
    self.httpProxy = httpProxy
    self.httpsProxy = httpsProxy
    self.socksProxy = socksProxy
    self.pacURL = pacURL
    self.bypassDomains = bypassDomains
    self.envHTTPProxy = envHTTPProxy
    self.envHTTPSProxy = envHTTPSProxy
    self.envAllProxy = envAllProxy
    self.envNoProxy = envNoProxy
    self.hasEnvSystemMismatch = hasEnvSystemMismatch
    self.redactedCredentialsCount = redactedCredentialsCount
  }

  /// Strips `user:pass@` (or any scheme userinfo) to `***@`, and replaces the entire value
  /// with `[已脱敏]` if `ClipboardSecretScanner.shared` still detects a sensitive pattern.
  public static func sanitizeProxyValue(_ raw: String) -> (value: String, didRedact: Bool) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return ("", false) }

    var candidate = trimmed
    var didRedact = false

    if let schemeRange = candidate.range(of: "://") {
      let authorityStart = schemeRange.upperBound
      let authorityEnd =
        candidate[authorityStart...].firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" })
        ?? candidate.endIndex
      if let atIndex = candidate[authorityStart..<authorityEnd].lastIndex(of: "@") {
        candidate.replaceSubrange(authorityStart..<atIndex, with: "***")
        didRedact = true
      }
    } else {
      let authorityEnd =
        candidate.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? candidate.endIndex
      if let atIndex = candidate[..<authorityEnd].lastIndex(of: "@"),
        candidate[..<atIndex].contains(":")
      {
        candidate.replaceSubrange(candidate.startIndex..<atIndex, with: "***")
        didRedact = true
      }
    }

    if ClipboardSecretScanner.shared.firstMatch(in: candidate) != nil {
      return ("[已脱敏]", true)
    }
    return (candidate, didRedact)
  }
}

public struct HostsEntry: Equatable, Sendable {
  public let ip: String
  public let hostnames: [String]

  public init(ip: String, hostnames: [String]) {
    self.ip = ip
    self.hostnames = hostnames
  }
}

public struct HostsFileSnapshot: Equatable, Sendable {
  public let customEntryCount: Int
  public let entries: [HostsEntry]
  public let duplicateHostnames: [String]
  public let wasTruncated: Bool
  public let errorDescription: String?

  public init(
    customEntryCount: Int,
    entries: [HostsEntry],
    duplicateHostnames: [String],
    wasTruncated: Bool,
    errorDescription: String? = nil
  ) {
    self.customEntryCount = customEntryCount
    self.entries = entries
    self.duplicateHostnames = duplicateHostnames
    self.wasTruncated = wasTruncated
    self.errorDescription = errorDescription
  }
}

public struct NetworkDiagnosticFinding: Equatable, Sendable {
  public enum Severity: String, Sendable {
    case info
    case warning
  }

  public let severity: Severity
  public let title: String
  public let detail: String

  public init(severity: Severity, title: String, detail: String) {
    self.severity = severity
    self.title = title
    self.detail = detail
  }
}

public struct NetworkProxySnapshot: Equatable, Sendable {
  public let capturedAt: Date
  public let interfaces: [NetworkInterfaceAddress]
  public let proxy: ProxyConfigurationSnapshot
  public let hosts: HostsFileSnapshot
  public let findings: [NetworkDiagnosticFinding]

  public init(
    capturedAt: Date,
    interfaces: [NetworkInterfaceAddress],
    proxy: ProxyConfigurationSnapshot,
    hosts: HostsFileSnapshot,
    findings: [NetworkDiagnosticFinding]
  ) {
    self.capturedAt = capturedAt
    self.interfaces = interfaces
    self.proxy = proxy
    self.hosts = hosts
    self.findings = findings
  }

  public var primaryIPv4: String? {
    let ipv4 = interfaces.filter { !$0.isIPv6 && !$0.isLoopback }
    if let preferred = ipv4.first(where: {
      !$0.isVPNTunnel && $0.name.hasPrefix("en") && !$0.address.hasPrefix("169.254.")
    }) {
      return preferred.address
    }
    if let routable = ipv4.first(where: {
      !$0.isVPNTunnel && !$0.address.hasPrefix("169.254.")
    }) {
      return routable.address
    }
    return ipv4.first?.address
  }

  public var hasVPNTunnel: Bool {
    interfaces.contains(where: \.isVPNTunnel)
  }

  public var redactedSummary: String {
    var lines: [String] = []
    lines.append("Primary IPv4: \(primaryIPv4 ?? "none")")
    let tunnelNames = Array(Set(interfaces.filter(\.isVPNTunnel).map(\.name))).sorted()
    lines.append("VPN Tunnels: \(tunnelNames.isEmpty ? "none" : tunnelNames.joined(separator: ", "))")
    lines.append("System HTTP Proxy: \(proxy.httpProxy ?? "off")")
    lines.append("System HTTPS Proxy: \(proxy.httpsProxy ?? "off")")
    lines.append("System SOCKS Proxy: \(proxy.socksProxy ?? "off")")
    lines.append("PAC URL: \(proxy.pacURL ?? "off")")
    lines.append("Env HTTP_PROXY: \(proxy.envHTTPProxy ?? "unset")")
    lines.append("Env HTTPS_PROXY: \(proxy.envHTTPSProxy ?? "unset")")
    lines.append("Env ALL_PROXY: \(proxy.envAllProxy ?? "unset")")
    lines.append("Env System Mismatch: \(proxy.hasEnvSystemMismatch ? "yes" : "no")")
    if proxy.redactedCredentialsCount > 0 {
      lines.append("Redacted Credentials: \(proxy.redactedCredentialsCount)")
    }
    lines.append(
      "Hosts Custom Entries: \(hosts.customEntryCount)\(hosts.wasTruncated ? " (truncated)" : "")"
    )
    if !hosts.duplicateHostnames.isEmpty {
      lines.append("Hosts Duplicates: \(hosts.duplicateHostnames.prefix(10).joined(separator: ", "))")
    }
    for finding in findings {
      lines.append("[\(finding.severity.rawValue.uppercased())] \(finding.title): \(finding.detail)")
    }
    return lines.joined(separator: "\n")
  }
}

/// Read-only, +0 TCC network, proxy, and `/etc/hosts` inspector using public system APIs.
public enum NetworkProxyInspector {
  public static let maximumHostsBytes = 256 * 1024
  public static let maximumHostsEntries = 200

  private static let standardHosts: Set<String> = [
    "localhost",
    "broadcasthost",
    "ip6-localhost",
    "ip6-loopback",
  ]

  private static let vpnPrefixes = ["utun", "ipsec", "ppp", "tap", "tun"]

  public static func capture(
    hostsURL: URL = URL(fileURLWithPath: "/etc/hosts"),
    environment: [String: String] = ProcessInfo.processInfo.environment,
    now: Date = Date()
  ) -> NetworkProxySnapshot {
    let interfaces = readInterfaces()
    let systemProxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
    let proxy = buildProxySnapshot(systemSettings: systemProxies, environment: environment)
    let hosts = readHostsFile(at: hostsURL)
    let findings = buildFindings(interfaces: interfaces, proxy: proxy, hosts: hosts)
    return NetworkProxySnapshot(
      capturedAt: now,
      interfaces: interfaces,
      proxy: proxy,
      hosts: hosts,
      findings: findings
    )
  }

  public static func sanitizeProxyValue(_ raw: String) -> (value: String, didRedact: Bool) {
    ProxyConfigurationSnapshot.sanitizeProxyValue(raw)
  }

  public static func parseHosts(data: Data, wasTruncated: Bool) -> HostsFileSnapshot {
    let cappedData =
      data.count > maximumHostsBytes ? Data(data.prefix(maximumHostsBytes)) : data
    let isByteTruncated = wasTruncated || data.count > maximumHostsBytes

    var text = String(decoding: cappedData, as: UTF8.self)
    if isByteTruncated, let lastNewline = text.lastIndex(of: "\n") {
      text = String(text[..<lastNewline])
    } else if isByteTruncated {
      text = ""
    }

    var entries: [HostsEntry] = []
    entries.reserveCapacity(min(maximumHostsEntries, 32))
    var totalCustomEntries = 0
    var hostnameCounts: [String: Int] = [:]

    for rawLine in text.split(whereSeparator: { $0.isNewline }) {
      let withoutComment: Substring
      if let hashIndex = rawLine.firstIndex(of: "#") {
        withoutComment = rawLine[..<hashIndex]
      } else {
        withoutComment = rawLine
      }
      let trimmed = withoutComment.trimmingCharacters(in: .whitespaces)
      guard !trimmed.isEmpty else { continue }

      let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
      guard tokens.count >= 2 else { continue }

      let ip = tokens[0]
      let customNames = tokens.dropFirst().filter { name in
        !standardHosts.contains(name.lowercased())
          && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
      }
      guard !customNames.isEmpty else { continue }

      totalCustomEntries += 1
      for name in customNames {
        hostnameCounts[name.lowercased(), default: 0] += 1
      }
      if entries.count < maximumHostsEntries {
        entries.append(HostsEntry(ip: ip, hostnames: customNames))
      }
    }

    let duplicates = hostnameCounts.compactMap { $0.value > 1 ? $0.key : nil }.sorted()
    let cappedEntries = totalCustomEntries > maximumHostsEntries
    return HostsFileSnapshot(
      customEntryCount: totalCustomEntries,
      entries: entries,
      duplicateHostnames: duplicates,
      wasTruncated: isByteTruncated || cappedEntries,
      errorDescription: nil
    )
  }

  public static func buildFindings(
    interfaces: [NetworkInterfaceAddress],
    proxy: ProxyConfigurationSnapshot,
    hosts: HostsFileSnapshot
  ) -> [NetworkDiagnosticFinding] {
    var findings: [NetworkDiagnosticFinding] = []

    if proxy.hasEnvSystemMismatch {
      findings.append(
        NetworkDiagnosticFinding(
          severity: .warning,
          title: "代理配置不一致",
          detail: "系统代理与终端环境变量代理（HTTP_PROXY/HTTPS_PROXY/ALL_PROXY）存在差异。"
        )
      )
    }

    if proxy.redactedCredentialsCount > 0 {
      findings.append(
        NetworkDiagnosticFinding(
          severity: .warning,
          title: "代理凭据已脱敏",
          detail: "已在 \(proxy.redactedCredentialsCount) 个代理字段中脱敏凭据或敏感内容。"
        )
      )
    }

    let tunnelNames = Array(Set(interfaces.filter(\.isVPNTunnel).map(\.name))).sorted()
    if !tunnelNames.isEmpty {
      let shown = tunnelNames.prefix(4).joined(separator: ", ")
      findings.append(
        NetworkDiagnosticFinding(
          severity: .info,
          title: "检测到 VPN 隧道",
          detail: "活跃隧道接口：\(shown)。"
        )
      )
    }

    if !hosts.duplicateHostnames.isEmpty {
      let shown = hosts.duplicateHostnames.prefix(5).joined(separator: ", ")
      findings.append(
        NetworkDiagnosticFinding(
          severity: .warning,
          title: "hosts 存在重复域名",
          detail: "重复项（\(hosts.duplicateHostnames.count) 个）：\(shown)。"
        )
      )
    }

    if hosts.wasTruncated {
      findings.append(
        NetworkDiagnosticFinding(
          severity: .info,
          title: "hosts 内容已截断",
          detail: "为保护性能，仅解析前 256 KiB 且最多展示 \(maximumHostsEntries) 条自定义记录。"
        )
      )
    }

    if let error = hosts.errorDescription {
      findings.append(
        NetworkDiagnosticFinding(
          severity: .warning,
          title: "hosts 读取受限",
          detail: error
        )
      )
    }

    return findings
  }

  public static func buildProxySnapshot(
    systemSettings: [String: Any],
    environment: [String: String]
  ) -> ProxyConfigurationSnapshot {
    var redactedCount = 0

    func sanitizeOptional(_ raw: String?) -> String? {
      guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return nil
      }
      let result = ProxyConfigurationSnapshot.sanitizeProxyValue(raw)
      if result.didRedact {
        redactedCount += 1
      }
      return result.value.isEmpty ? nil : result.value
    }

    func endpoint(enabledKey: CFString, hostKey: CFString, portKey: CFString, scheme: String)
      -> String?
    {
      guard isEnabled(systemSettings[enabledKey as String]) else { return nil }
      guard let host = systemSettings[hostKey as String] as? String,
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        return nil
      }
      let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
      let raw: String
      if let portNumber = systemSettings[portKey as String] as? NSNumber, portNumber.intValue > 0 {
        raw = "\(scheme)://\(trimmedHost):\(portNumber.intValue)"
      } else {
        raw = "\(scheme)://\(trimmedHost)"
      }
      return sanitizeOptional(raw)
    }

    let httpProxy = endpoint(
      enabledKey: kSCPropNetProxiesHTTPEnable,
      hostKey: kSCPropNetProxiesHTTPProxy,
      portKey: kSCPropNetProxiesHTTPPort,
      scheme: "http"
    )
    let httpsProxy = endpoint(
      enabledKey: kSCPropNetProxiesHTTPSEnable,
      hostKey: kSCPropNetProxiesHTTPSProxy,
      portKey: kSCPropNetProxiesHTTPSPort,
      scheme: "http"
    )
    let socksProxy = endpoint(
      enabledKey: kSCPropNetProxiesSOCKSEnable,
      hostKey: kSCPropNetProxiesSOCKSProxy,
      portKey: kSCPropNetProxiesSOCKSPort,
      scheme: "socks5"
    )

    let pacURL: String?
    if isEnabled(systemSettings[kSCPropNetProxiesProxyAutoConfigEnable as String]) {
      pacURL = sanitizeOptional(
        systemSettings[kSCPropNetProxiesProxyAutoConfigURLString as String] as? String
      )
    } else {
      pacURL = nil
    }

    let rawExceptions = systemSettings[kSCPropNetProxiesExceptionsList as String] as? [String] ?? []
    let bypassDomains = rawExceptions.compactMap { entry -> String? in
      let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      if ClipboardSecretScanner.shared.firstMatch(in: trimmed) != nil {
        redactedCount += 1
        return "[已脱敏]"
      }
      return trimmed
    }

    let envHTTP = sanitizeOptional(environment["HTTP_PROXY"] ?? environment["http_proxy"])
    let envHTTPS = sanitizeOptional(environment["HTTPS_PROXY"] ?? environment["https_proxy"])
    let envAll = sanitizeOptional(environment["ALL_PROXY"] ?? environment["all_proxy"])
    let envNoProxy = sanitizeOptional(environment["NO_PROXY"] ?? environment["no_proxy"])

    let hasMismatch = detectEnvSystemMismatch(
      systemHTTP: httpProxy,
      systemHTTPS: httpsProxy,
      systemSOCKS: socksProxy,
      systemPAC: pacURL,
      envHTTP: envHTTP,
      envHTTPS: envHTTPS,
      envAll: envAll
    )

    return ProxyConfigurationSnapshot(
      httpProxy: httpProxy,
      httpsProxy: httpsProxy,
      socksProxy: socksProxy,
      pacURL: pacURL,
      bypassDomains: bypassDomains,
      envHTTPProxy: envHTTP,
      envHTTPSProxy: envHTTPS,
      envAllProxy: envAll,
      envNoProxy: envNoProxy,
      hasEnvSystemMismatch: hasMismatch,
      redactedCredentialsCount: redactedCount
    )
  }

  // MARK: - Private helpers

  private static func isEnabled(_ value: Any?) -> Bool {
    if let number = value as? NSNumber {
      return number.intValue != 0
    }
    if let bool = value as? Bool {
      return bool
    }
    return false
  }

  private static func normalizeEndpointForComparison(_ raw: String?) -> String? {
    guard let raw, !raw.isEmpty else { return nil }
    var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    while value.hasSuffix("/") {
      value.removeLast()
    }
    if let schemeRange = value.range(of: "://") {
      value = String(value[schemeRange.upperBound...])
    }
    if let atIndex = value.lastIndex(of: "@") {
      value = String(value[value.index(after: atIndex)...])
    }
    return value.isEmpty ? nil : value
  }

  private static func detectEnvSystemMismatch(
    systemHTTP: String?,
    systemHTTPS: String?,
    systemSOCKS: String?,
    systemPAC: String?,
    envHTTP: String?,
    envHTTPS: String?,
    envAll: String?
  ) -> Bool {
    let anySystem =
      systemHTTP != nil || systemHTTPS != nil || systemSOCKS != nil || systemPAC != nil
    let anyEnv = envHTTP != nil || envHTTPS != nil || envAll != nil
    if !anySystem && !anyEnv { return false }
    if anySystem != anyEnv { return true }

    let normSysHTTP = normalizeEndpointForComparison(systemHTTP)
    let normSysHTTPS = normalizeEndpointForComparison(systemHTTPS)
    let normSysSOCKS = normalizeEndpointForComparison(systemSOCKS)
    let normEnvHTTP = normalizeEndpointForComparison(envHTTP ?? envAll)
    let normEnvHTTPS = normalizeEndpointForComparison(envHTTPS ?? envAll)
    let normEnvAll = normalizeEndpointForComparison(envAll)

    if let normSysHTTP, let normEnvHTTP, normSysHTTP != normEnvHTTP {
      return true
    }
    if let normSysHTTPS, let normEnvHTTPS, normSysHTTPS != normEnvHTTPS {
      return true
    }
    if let normSysSOCKS, let normEnvAll, normSysSOCKS != normEnvAll {
      return true
    }
    if (normSysHTTP != nil) != (normEnvHTTP != nil)
      || (normSysHTTPS != nil) != (normEnvHTTPS != nil)
    {
      return true
    }
    return false
  }

  private static func readInterfaces() -> [NetworkInterfaceAddress] {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let first = head else { return [] }
    defer { freeifaddrs(first) }

    var results: [NetworkInterfaceAddress] = []
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let current = cursor {
      let info = current.pointee
      cursor = info.ifa_next

      guard (info.ifa_flags & UInt32(IFF_UP)) != 0,
        let addr = info.ifa_addr
      else {
        continue
      }

      let family = Int32(addr.pointee.sa_family)
      guard family == AF_INET || family == AF_INET6 else { continue }

      var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      let status = getnameinfo(
        addr,
        socklen_t(addr.pointee.sa_len),
        &hostBuffer,
        socklen_t(hostBuffer.count),
        nil,
        0,
        NI_NUMERICHOST
      )
      guard status == 0 else { continue }

      let name = String(cString: info.ifa_name)
      let address = String(
        decoding: hostBuffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) },
        as: UTF8.self
      )
      let loweredName = name.lowercased()
      let isVPN = vpnPrefixes.contains(where: { loweredName.hasPrefix($0) })
      let isLoopback = (info.ifa_flags & UInt32(IFF_LOOPBACK)) != 0

      results.append(
        NetworkInterfaceAddress(
          name: name,
          address: address,
          isIPv6: family == AF_INET6,
          isVPNTunnel: isVPN,
          isLoopback: isLoopback
        )
      )
    }

    return results.sorted { lhs, rhs in
      if lhs.isLoopback != rhs.isLoopback { return !lhs.isLoopback }
      if lhs.isIPv6 != rhs.isIPv6 { return !lhs.isIPv6 }
      if lhs.name != rhs.name { return lhs.name < rhs.name }
      return lhs.address < rhs.address
    }
  }

  private static func readHostsFile(at url: URL) -> HostsFileSnapshot {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else {
      let code = errno
      let message =
        code == ELOOP
        ? "已拒绝读取符号链接形式的 hosts 文件。"
        : "无法打开 hosts 文件（errno=\(code)）。"
      return HostsFileSnapshot(
        customEntryCount: 0,
        entries: [],
        duplicateHostnames: [],
        wasTruncated: false,
        errorDescription: message
      )
    }
    defer { close(fd) }

    var fileStat = stat()
    guard fstat(fd, &fileStat) == 0, (fileStat.st_mode & S_IFMT) == S_IFREG else {
      return HostsFileSnapshot(
        customEntryCount: 0,
        entries: [],
        duplicateHostnames: [],
        wasTruncated: false,
        errorDescription: "hosts 不是常规文件，已拒绝读取。"
      )
    }

    let readLimit = maximumHostsBytes + 1
    var buffer = Data()
    buffer.reserveCapacity(min(Int(max(fileStat.st_size, 0)), readLimit))
    var chunk = [UInt8](repeating: 0, count: 16 * 1024)

    while buffer.count < readLimit {
      let remaining = readLimit - buffer.count
      let toRead = min(chunk.count, remaining)
      let bytesRead = read(fd, &chunk, toRead)
      if bytesRead > 0 {
        buffer.append(contentsOf: chunk[..<bytesRead])
      } else if bytesRead == 0 {
        break
      } else if errno == EINTR {
        continue
      } else if errno == EAGAIN || errno == EWOULDBLOCK {
        break
      } else {
        return HostsFileSnapshot(
          customEntryCount: 0,
          entries: [],
          duplicateHostnames: [],
          wasTruncated: false,
          errorDescription: "读取 hosts 文件失败（errno=\(errno)）。"
        )
      }
    }

    let truncated = buffer.count > maximumHostsBytes
    let payload = truncated ? Data(buffer.prefix(maximumHostsBytes)) : buffer
    return parseHosts(data: payload, wasTruncated: truncated)
  }
}
