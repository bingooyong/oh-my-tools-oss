import Darwin
import Foundation
import Testing

@testable import DevPilotCore

/// Opt in with DEVPILOT_FILE_SEARCH_BENCHMARK=1 and run this suite alone in a fresh process.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DEVPILOT_FILE_SEARCH_BENCHMARK"] == "1"))
struct FileSearchPerformanceTests {
  private static func milliseconds() -> Double { ProcessInfo.processInfo.systemUptime * 1_000 }

  private static func footprint() throws -> UInt64 {
    var info = task_vm_info_data_t()
    let capacity = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(capacity)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    try #require(result == KERN_SUCCESS)
    return info.phys_footprint
  }

  private static func hardware(_ key: String) throws -> String {
    var size = 0
    try #require(sysctlbyname(key, nil, &size, nil, 0) == 0 && size > 0)
    var bytes = [UInt8](repeating: 0, count: size)
    try #require(sysctlbyname(key, &bytes, &size, nil, 0) == 0)
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
  }

  private func populate(_ root: String) throws {
    var directories: [String] = []
    for branch in 0..<128 {
      var parent = root
      for depth in 1...8 {
        let prefix = directories.count % 10 == 9 ? "目录" : "d"
        parent += "/\(prefix)\(branch)-\(depth)"
        guard mkdir(parent, 0o700) == 0 else { throw POSIXError(.EIO) }
        directories.append(parent)
      }
    }
    // Coprime stride permutes all leaf slots. The first 128 slots fill the root to fanout 256.
    var firstLink = ""
    for number in 0..<100_000 {
      if number.isMultiple(of: 256) { try Task.checkCancellation() }
      let slot = (number * 7_919 + 42) % 100_000
      let parent = slot < 128 ? root : directories[(slot - 128) % directories.count]
      let prefix = (3_000..<8_000).contains(number) ? ".env" : "item"
      let suffix = number.isMultiple(of: 10) ? "-项目" : ""
      let path = "\(parent)/\(prefix)-\(number % 30)-\(number)\(suffix).txt"
      if number < 2_000 {
        guard symlink(".", path) == 0 else { throw POSIXError(.EIO) }
      } else if number < 3_000 && number % 2 == 1 {
        guard link(firstLink, path) == 0 else { throw POSIXError(.EIO) }
      } else {
        let descriptor = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0, Darwin.close(descriptor) == 0 else { throw POSIXError(.EIO) }
        if number < 3_000 { firstLink = path }
      }
    }
  }

  private func query(_ text: String, on index: FileSearchIndex, extensions: Set<String> = [])
    async throws -> Double
  {
    let start = Self.milliseconds()
    let results = try await index.search(
      FileSearchQuery.parse(text, limit: 20, fileExtensions: extensions))
    let duration = Self.milliseconds() - start
    try #require(results.count == 20)
    return duration
  }

  private func series(_ values: [Double], budget: Double) -> [String: Any] {
    let p95 = values.sorted()[Int(ceil(Double(values.count) * 0.95)) - 1]
    return [
      "samples": values.count, "rawMS": values, "nearestRankP95MS": p95,
      "budgetMS": budget, "status": p95 <= budget ? "PASS" : "OVER_BUDGET",
    ]
  }

  @Test func syntheticMetadataSearch() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-search-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try populate(directory.path)
    let root = try FileSearchRoot.authorize(directory: directory)
    let index = FileSearchIndex(root: root)
    let before = try Self.footprint()
    let start = Self.milliseconds()
    let heartbeat = Task { @MainActor in
      var last = start
      var intervals: [Double] = []
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(100))
        let now = Self.milliseconds()
        intervals.append(now - last)
        last = now
      }
      return intervals
    }
    defer { heartbeat.cancel() }
    let snapshot = try await index.rebuild()
    let build = Self.milliseconds() - start
    let built = try Self.footprint()
    var first: [Double] = []
    var incremental: [Double] = []
    var filtered: [Double] = []
    let extensions = Set(FileSearchTypeGroup.text.extensions)
    for sample in 0..<30 {
      let prefix = "item-\(sample)-"
      first.append(try await query(prefix, on: index))
      incremental.append(try await query(prefix + "2", on: index))
      filtered.append(try await query(prefix, on: index, extensions: extensions))
    }
    heartbeat.cancel()
    let intervals = await heartbeat.value
    let after = try Self.footprint()
    await index.close()
    #expect(snapshot.entryCount == 93_024)
    #expect(snapshot.skippedCount == 8_000)
    #expect(!snapshot.truncated && snapshot.status == .incomplete)
    let architecture = try Self.hardware("hw.machine")
    let measurements: [String: Any] = [
      "revision": ProcessInfo.processInfo.environment["DEVPILOT_BENCHMARK_REVISION"] ?? "unknown",
      "timeUTC": Date().ISO8601Format(), "os": ProcessInfo.processInfo.operatingSystemVersionString,
      "cpu": try Self.hardware("machdep.cpu.brand_string"), "architecture": architecture,
      "scope":
        "SwiftPM Core only, query parse to returned 20 results, OS cache warm after fixture creation",
      "topology": [
        "seed": 42, "depth": 8, "maxFanout": 256, "directories": 1024,
        "leaves": 100_000, "symlinks": 2_000, "hardLinkPairs": 500, "hardExclusions": 5_000,
        "regularFiles": 92_000, "unicodeLeaves": 10_000, "unicodeDirectories": 102,
      ],
      "index": [
        "entries": snapshot.entryCount, "skipped": snapshot.skippedCount,
        "estimatedBytes": snapshot.estimatedBytes, "truncated": snapshot.truncated,
      ],
      "build": ["samples": 1, "rawMS": [build], "budgetMS": 15_000, "status": "SINGLE_SAMPLE"],
      "filtered20": series(filtered, budget: 300),
      "first20": series(first, budget: 300), "incremental": series(incremental, budget: 100),
      "phys_footprint": ["beforeBytes": before, "builtBytes": built, "afterQueriesBytes": after],
      "mainActorHeartbeat": [
        "targetMS": 100, "intervalMS": intervals, "maxGapMS": intervals.max() ?? 0,
      ],
      "status": "PARTIAL",
      "notRun": [
        "30 independent cold builds", "App first paint", "macOS 14 and Intel hardware matrix",
      ],
    ]
    let report = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(
        "build/evidence/FileSearch", isDirectory: true)
    try FileManager.default.createDirectory(at: report, withIntermediateDirectories: true)
    let data = try JSONSerialization.data(
      withJSONObject: [architecture: measurements], options: [.prettyPrinted, .sortedKeys])
    try data.write(to: report.appendingPathComponent("performance.json"), options: .atomic)
  }
}
