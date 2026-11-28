import Foundation

/// Configuration metadata only; a port or URL does not establish a live listener or ownership.
public struct ServiceAccessInfo: Equatable, Sendable {
  public let configuredPorts: [Int]
  public let browserURL: URL?

  public init(service: ServiceDefinition) {
    guard case .tmuxProcess(let configuration) = service.config else {
      configuredPorts = []
      browserURL = nil
      return
    }
    configuredPorts = Array(Set(configuration.expectedPorts.filter { (1...65_535).contains($0) }))
      .sorted()
    guard let validated = try? LoopbackURLPolicy.validate(configuration.health.url),
      var components = URLComponents(url: validated, resolvingAgainstBaseURL: false)
    else {
      browserURL = nil
      return
    }
    // Health endpoints often return JSON. Navigate to the same origin's page instead.
    components.path = "/"
    components.port = components.port ?? (components.scheme?.lowercased() == "https" ? 443 : 80)
    browserURL = components.url
  }
}
