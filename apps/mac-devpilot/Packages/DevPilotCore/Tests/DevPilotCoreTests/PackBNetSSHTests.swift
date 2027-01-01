import Foundation
import Testing

@testable import DevPilotCore

@Suite("Pack B Network/Proxy Snapshot and SSH Config Parser")
struct PackBNetSSHTests {
  // MARK: - Network / Proxy

  @Test func proxyValueRedactsUserinfoAndSecretScannerMatches() {
    let basic = NetworkProxyInspector.sanitizeProxyValue("http://alice:s3cr3tPass@127.0.0.1:7890")
    #expect(basic.didRedact)
    #expect(basic.value == "http://***@127.0.0.1:7890")
    #expect(!basic.value.contains("s3cr3tPass"))

    let atInPassword = ProxyConfigurationSnapshot.sanitizeProxyValue(
      "http://alice:p@ss@proxy.local:8080/path"
    )
    #expect(atInPassword.didRedact)
    #expect(atInPassword.value == "http://***@proxy.local:8080/path")
    #expect(!atInPassword.value.contains("p@ss"))

    let bareCreds = NetworkProxyInspector.sanitizeProxyValue("alice:secret99@proxy.local:3128")
    #expect(bareCreds.didRedact)
    #expect(bareCreds.value == "***@proxy.local:3128")

    let tokenInQuery = NetworkProxyInspector.sanitizeProxyValue(
      "https://proxy.example.com/pac?token=ghp_EXAMPLE012345678901234567890123"
    )
    #expect(tokenInQuery.didRedact)
    #expect(tokenInQuery.value == "[已脱敏]")

    let clean = NetworkProxyInspector.sanitizeProxyValue("http://127.0.0.1:7890")
    #expect(!clean.didRedact)
    #expect(clean.value == "http://127.0.0.1:7890")
  }

  @Test func proxySnapshotDetectsEnvSystemMismatchAndCountsRedactions() {
    let systemSettings: [String: Any] = [
      "HTTPEnable": 1,
      "HTTPProxy": "127.0.0.1",
      "HTTPPort": 7890,
      "HTTPSEnable": 1,
      "HTTPSProxy": "127.0.0.1",
      "HTTPSPort": 7890,
    ]

    let matching = NetworkProxyInspector.buildProxySnapshot(
      systemSettings: systemSettings,
      environment: [
        "HTTP_PROXY": "http://127.0.0.1:7890",
        "HTTPS_PROXY": "http://127.0.0.1:7890/",
      ]
    )
    #expect(!matching.hasEnvSystemMismatch)
    #expect(matching.redactedCredentialsCount == 0)

    let mismatched = NetworkProxyInspector.buildProxySnapshot(
      systemSettings: systemSettings,
      environment: [
        "HTTP_PROXY": "http://user:pw12345@127.0.0.1:8888",
        "HTTPS_PROXY": "http://127.0.0.1:8888",
      ]
    )
    #expect(mismatched.hasEnvSystemMismatch)
    #expect(mismatched.redactedCredentialsCount == 1)
    #expect(mismatched.envHTTPProxy == "http://***@127.0.0.1:8888")

    let findings = NetworkProxyInspector.buildFindings(
      interfaces: [
        NetworkInterfaceAddress(
          name: "en0", address: "192.168.1.10", isIPv6: false, isVPNTunnel: false, isLoopback: false
        ),
        NetworkInterfaceAddress(
          name: "utun4", address: "10.0.0.2", isIPv6: false, isVPNTunnel: true, isLoopback: false
        ),
      ],
      proxy: mismatched,
      hosts: HostsFileSnapshot(
        customEntryCount: 2,
        entries: [],
        duplicateHostnames: ["dev.local"],
        wasTruncated: false
      )
    )
    #expect(findings.contains(where: { $0.title == "代理配置不一致" && $0.severity == .warning }))
    #expect(findings.contains(where: { $0.title == "代理凭据已脱敏" }))
    #expect(findings.contains(where: { $0.title == "检测到 VPN 隧道" && $0.severity == .info }))
    #expect(findings.contains(where: { $0.title == "hosts 存在重复域名" && $0.severity == .warning }))

    let snapshot = NetworkProxySnapshot(
      capturedAt: Date(timeIntervalSince1970: 0),
      interfaces: [
        NetworkInterfaceAddress(
          name: "lo0", address: "127.0.0.1", isIPv6: false, isVPNTunnel: false, isLoopback: true
        ),
        NetworkInterfaceAddress(
          name: "utun4", address: "10.0.0.2", isIPv6: false, isVPNTunnel: true, isLoopback: false
        ),
        NetworkInterfaceAddress(
          name: "en0", address: "192.168.1.10", isIPv6: false, isVPNTunnel: false, isLoopback: false
        ),
      ],
      proxy: mismatched,
      hosts: HostsFileSnapshot(
        customEntryCount: 2,
        entries: [],
        duplicateHostnames: ["dev.local"],
        wasTruncated: false
      ),
      findings: findings
    )
    #expect(snapshot.primaryIPv4 == "192.168.1.10")
    #expect(snapshot.hasVPNTunnel)
    #expect(!snapshot.redactedSummary.contains("pw12345"))
  }

  @Test func hostsParsingSkipsDefaultsDetectsDuplicatesAndTruncates() {
    let rawHosts = """
      # system defaults
      127.0.0.1 localhost
      255.255.255.255 broadcasthost
      ::1 localhost ip6-localhost ip6-loopback

      # custom entries
      127.0.0.1 api.dev.local localhost # inline comment
      10.0.0.5 db.dev.local api.dev.local
      192.168.1.20 web.dev.local
      """
    let parsed = NetworkProxyInspector.parseHosts(data: Data(rawHosts.utf8), wasTruncated: false)
    #expect(parsed.customEntryCount == 3)
    #expect(parsed.entries.count == 3)
    #expect(parsed.entries[0] == HostsEntry(ip: "127.0.0.1", hostnames: ["api.dev.local"]))
    #expect(parsed.duplicateHostnames == ["api.dev.local"])
    #expect(!parsed.wasTruncated)

    // > 256 KiB truncation
    var oversized = ""
    oversized.reserveCapacity(NetworkProxyInspector.maximumHostsBytes + 1024)
    var index = 0
    while oversized.utf8.count <= NetworkProxyInspector.maximumHostsBytes + 512 {
      oversized += "127.0.0.1 host-\(index).local\n"
      index += 1
    }
    let truncated = NetworkProxyInspector.parseHosts(
      data: Data(oversized.utf8), wasTruncated: false
    )
    #expect(truncated.wasTruncated)
    #expect(truncated.entries.count == NetworkProxyInspector.maximumHostsEntries)
    #expect(truncated.customEntryCount > NetworkProxyInspector.maximumHostsEntries)
  }

  @Test func hostsCaptureRefusesSymlink() throws {
    let tempDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let target = tempDir.appendingPathComponent("real_hosts")
    try "127.0.0.1 secret.local\n".write(to: target, atomically: true, encoding: .utf8)
    let symlinkURL = tempDir.appendingPathComponent("hosts_link")
    try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: target)

    let snapshot = NetworkProxyInspector.capture(
      hostsURL: symlinkURL,
      environment: [:],
      now: Date(timeIntervalSince1970: 0)
    )
    #expect(snapshot.hosts.entries.isEmpty)
    #expect(snapshot.hosts.errorDescription != nil)
  }

  // MARK: - SSH Config Parser

  @Test func sshAliasValidationAndSafeCommand() {
    #expect(SSHConfigParser.isValidAlias("prod-web_01.internal"))
    #expect(SSHConfigParser.safeSSHCommand(for: "prod-web_01.internal") == "ssh prod-web_01.internal")

    for bad in [
      "",
      "-oProxyCommand=id",
      "-J",
      "host;rm -rf /",
      "host$(id)",
      "host`id`",
      "host with space",
      "host/path",
      "host*",
      "host?",
      "!negate",
      String(repeating: "a", count: 129),
    ] {
      #expect(!SSHConfigParser.isValidAlias(bad), "expected invalid alias: \(bad)")
      #expect(SSHConfigParser.safeSSHCommand(for: bad) == nil)
    }
  }

  @Test func sshParserHandlesIncludesTraversalSymlinksSecretsDedupAndIdentityFile() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let sshDir = root.appendingPathComponent(".ssh", isDirectory: true)
    let configD = sshDir.appendingPathComponent("config.d", isDirectory: true)
    try FileManager.default.createDirectory(at: configD, withIntermediateDirectories: true)

    let outsideFile = root.appendingPathComponent("outside.conf")
    try """
      Host leaked-outside
        HostName outside.example.com
      """.write(to: outsideFile, atomically: true, encoding: .utf8)

    // Escaping symlink inside config.d
    let escapingLink = configD.appendingPathComponent("99-escape.conf")
    try FileManager.default.createSymbolicLink(at: escapingLink, withDestinationURL: outsideFile)

    // Missing/non-existent IdentityFile path should never be opened or exposed
    let sentinelKey = root.appendingPathComponent("id_rsa_sentinel")
    try "-----BEGIN OPENSSH PRIVATE KEY-----\nFAKE\n".write(
      to: sentinelKey, atomically: true, encoding: .utf8
    )

    let workConf = configD.appendingPathComponent("10-work.conf")
    try """
      Host bastion
        HostName bastion.work.internal
        User ops
        Port 2222
        IdentityFile \(sentinelKey.path)

      Host dup-host
        HostName first.example.com
        User firstuser

      Host bad-alias;id -badoption
        HostName bad.example.com

      Host *
        ServerAliveInterval 30
      """.write(to: workConf, atomically: true, encoding: .utf8)

    let mainConfig = sshDir.appendingPathComponent("config")
    try """
      Include config.d/*
      Include ../outside.conf

      Host dup-host
        HostName second.example.com
        User seconduser

      Host secret-fields
        HostName ghp_EXAMPLE012345678901234567890123
        User sk-ant-api03-EXAMPLE012345678901234567890
        ProxyJump bastion
        Port 2200
        IdentityFile \(sentinelKey.path)

      Host !ignored
        HostName ignored.example.com
      """.write(to: mainConfig, atomically: true, encoding: .utf8)

    let result = SSHConfigParser.load(sshDirectory: sshDir)

    // Outside include + escaping symlink both rejected
    #expect(result.skippedUnsafeIncludes == 2)
    // bad-alias;id and -badoption rejected; Host * and !ignored skipped silently
    #expect(result.skippedInvalidAliases == 2)
    #expect(!result.wasTruncated)

    // Outside host never leaked
    #expect(!result.hosts.contains(where: { $0.alias == "leaked-outside" }))

    let bastion = try #require(result.hosts.first(where: { $0.alias == "bastion" }))
    #expect(bastion.hostName == "bastion.work.internal")
    #expect(bastion.user == "ops")
    #expect(bastion.port == 2222)
    #expect(bastion.sourceFileName == "config.d/10-work.conf")

    // First-match dedup keeps config.d/10-work.conf definition
    let dup = try #require(result.hosts.first(where: { $0.alias == "dup-host" }))
    #expect(dup.hostName == "first.example.com")
    #expect(dup.user == "firstuser")
    #expect(result.hosts.filter { $0.alias == "dup-host" }.count == 1)

    // Secret-like fields scrubbed while safe fields preserved
    let secretHost = try #require(result.hosts.first(where: { $0.alias == "secret-fields" }))
    #expect(secretHost.hostName == nil)
    #expect(secretHost.user == nil)
    #expect(secretHost.proxyJump == "bastion")
    #expect(secretHost.port == 2200)

    // Filter
    #expect(SSHConfigParser.filter(result.hosts, query: "OPS").map(\.alias) == ["bastion"])
    #expect(SSHConfigParser.filter(result.hosts, query: "work.conf").map(\.alias) == ["bastion", "dup-host"])
    #expect(SSHConfigParser.filter(result.hosts, query: "   ").count == result.hosts.count)
  }

  @Test func sshParserEnforcesIncludeDepthAndByteBudget() throws {
    let sshDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: sshDir) }

    // Depth chain 0 -> 1 -> 2 -> 3 -> 4 -> 5 (depth 5 must be rejected)
    try "Host root\n  HostName r.local\nInclude d1.conf\n".write(
      to: sshDir.appendingPathComponent("config"), atomically: true, encoding: .utf8
    )
    for level in 1...4 {
      try "Host h\(level)\n  HostName h\(level).local\nInclude d\(level + 1).conf\n".write(
        to: sshDir.appendingPathComponent("d\(level).conf"), atomically: true, encoding: .utf8
      )
    }
    try "Host too-deep\n  HostName deep.local\n".write(
      to: sshDir.appendingPathComponent("d5.conf"), atomically: true, encoding: .utf8
    )

    let depthResult = SSHConfigParser.load(sshDirectory: sshDir)
    #expect(depthResult.hosts.contains(where: { $0.alias == "h4" }))
    #expect(!depthResult.hosts.contains(where: { $0.alias == "too-deep" }))
    #expect(depthResult.skippedUnsafeIncludes == 1)

    // Oversized config file triggers truncation
    let bigDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: bigDir) }
    var big = ""
    big.reserveCapacity(SSHConfigParser.maximumTotalBytes + 1024)
    var i = 0
    while big.utf8.count <= SSHConfigParser.maximumTotalBytes + 512 {
      big += "Host node-\(i)\n  HostName node-\(i).internal\n"
      i += 1
    }
    try big.write(to: bigDir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
    let bigResult = SSHConfigParser.load(sshDirectory: bigDir)
    #expect(bigResult.wasTruncated)
    #expect(!bigResult.hosts.isEmpty)
  }

  // MARK: - Helpers

  private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-netssh-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
}
