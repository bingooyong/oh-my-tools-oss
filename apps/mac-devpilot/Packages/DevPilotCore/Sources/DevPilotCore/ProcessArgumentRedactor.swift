import Darwin
import Foundation

public struct ProcessArgumentsSummary: Equatable, Sendable {
  public enum State: Equatable, Sendable { case notRequested, redacted, unavailable }
  public let state: State
  public let displayText: String?
  public let argumentCount: Int?

  public static let notRequested = Self(state: .notRequested, displayText: nil, argumentCount: nil)
  public static let unavailable = Self(state: .unavailable, displayText: nil, argumentCount: nil)

  // The synthesized initializer is internal: consumers cannot accidentally inject
  // a raw command line through a public initializer.
}

protocol ProcessArgumentReading: Sendable {
  func arguments(for pid: Int32) -> ProcessArgumentsSummary
}

struct NativeProcessArgumentReader: ProcessArgumentReading {
  func arguments(for pid: Int32) -> ProcessArgumentsSummary {
    guard pid > 0 else { return .unavailable }
    var query: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = ProcessArgumentRedactor.maximumBytes
    var buffer = [UInt8](repeating: 0, count: size)
    defer {
      // The kernel buffer may contain environment after argv. Never parse, publish,
      // cache or log it; clear this bounded local storage before returning.
      _ = buffer.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) }
    }
    let result = query.withUnsafeMutableBufferPointer { queryBuffer in
      buffer.withUnsafeMutableBytes {
        sysctl(queryBuffer.baseAddress, UInt32(queryBuffer.count), $0.baseAddress, &size, nil, 0)
      }
    }
    guard result == 0, size <= buffer.count else { return .unavailable }
    return ProcessArgumentRedactor.parseKernelBuffer(buffer, count: size)
  }
}

/// Only the bounded native argc header is read. No executable, argv or environment
/// string is decoded; every reported argument receives the same hidden marker.
enum ProcessArgumentRedactor {
  static let maximumBytes = 65_536
  static let maximumArguments = 128

  /// KERN_PROCARGS2's padding cannot reliably be distinguished from an empty
  /// argv[0]. Do not traverse its string region: doing so could interpret an
  /// environment entry as argv. This reports the kernel's count, not parsed argv.
  static func parseKernelBuffer(_ bytes: [UInt8], count: Int? = nil) -> ProcessArgumentsSummary {
    let limit = count ?? bytes.count
    guard limit >= MemoryLayout<Int32>.size, limit <= bytes.count, limit <= maximumBytes else {
      return .unavailable
    }
    var argc: Int32 = 0
    withUnsafeMutableBytes(of: &argc) { destination in
      destination.copyBytes(from: bytes.prefix(MemoryLayout<Int32>.size))
    }
    guard argc > 0, argc <= maximumArguments else { return .unavailable }
    return ProcessArgumentsSummary(
      state: .redacted,
      displayText: Array(repeating: "[已隐藏]", count: Int(argc)).joined(separator: " "),
      argumentCount: Int(argc))
  }
}
