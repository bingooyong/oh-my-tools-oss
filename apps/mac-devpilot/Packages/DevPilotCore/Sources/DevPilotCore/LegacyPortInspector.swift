import Foundation

/// Compatibility only. Name, UID, family and scan metadata are intentionally not in the old DTO.
/// A complete result still covers only the current-permission-visible scope; actions must use
/// the rich inventory and a fresh native identity proof, never this lossy adapter.
public struct LegacyPortInspector: PortInspecting {
  private let scanner: any ListenerScanning
  private let scope: PortScanScope

  public init(scanner: any ListenerScanning, scope: PortScanScope = .allVisible) {
    self.scanner = scanner
    self.scope = scope
  }

  public func inspect() async -> PortInspection {
    guard scope.isValid else { return PortInspection(listeners: [], error: .invalidRequest) }
    let result = await scanner.scan(scope: scope)
    guard result.scope == scope else {
      return PortInspection(listeners: [], error: .contradictoryEvidence)
    }
    return PortInspection(
      listeners: result.sockets.map {
        PortListener(
          pid: $0.pid, fileDescriptor: $0.fileDescriptor, address: $0.address,
          port: $0.port, identity: $0.identity)
      }, error: Self.error(for: result))
  }

  private static func error(for result: ListenerScanResult) -> DomainError? {
    if result.isReady { return nil }
    if result.status == .cancelled || result.issues.contains(.cancelled) { return .cancelled }
    if result.issues.contains(.timedOut) { return .timedOut }
    if result.issues.contains(.toolUnavailable) { return .missingTool }
    if result.issues.contains(.invalidScope) { return .invalidRequest }
    if result.issues.contains(.contradictoryIdentity) { return .contradictoryEvidence }
    let parseIssues: Set<ScanIssue> = [
      .malformedRecord, .missingField, .duplicateField, .duplicateRecord, .unsupportedRecord,
    ]
    if result.issues.contains(where: parseIssues.contains) { return .malformedOutput }
    return .queryFailed
  }
}
