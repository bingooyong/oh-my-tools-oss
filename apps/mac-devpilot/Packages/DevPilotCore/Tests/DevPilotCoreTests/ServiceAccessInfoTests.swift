import DevPilotCore
import Foundation
import Testing

@Suite("Service access metadata")
struct ServiceAccessInfoTests {
  private func service(ports: [Int] = [8091], url: String) -> ServiceDefinition {
    ServiceDefinition(
      id: "fixture.web", name: "Fixture Web",
      config: .tmuxProcess(
        .init(
          tmuxSession: "fixture-web", workingDirectory: "/tmp/synthetic-web", executable: "node",
          arguments: [], unsetEnvironment: [], environment: [:], logFile: "/tmp/synthetic-web.log",
          expectedPorts: ports, health: .init(url: url))))
  }

  @Test func usesConfiguredPortAndOriginInsteadOfHealthPath() {
    let access = ServiceAccessInfo(service: service(url: "http://127.0.0.1:8091/api/health"))
    #expect(access.configuredPorts == [8091])
    #expect(access.browserURL?.absoluteString == "http://127.0.0.1:8091/")
  }

  @Test func multiplePortsAreMetadataAndDoNotChangeHTTPDestination() {
    let access = ServiceAccessInfo(
      service: service(ports: [8091, 22, 8091, 5432], url: "http://localhost:8081/health"))
    #expect(access.configuredPorts == [22, 5432, 8091])
    #expect(access.browserURL?.absoluteString == "http://localhost:8081/")
  }

  @Test(
    arguments: [
      ("http://localhost/health", "http://localhost:80/"),
      ("https://localhost/health", "https://localhost:443/"),
      ("https://[::1]:9443/health", "https://[::1]:9443/"),
      ("http://127.0.0.2:8081/a%2Fb", "http://127.0.0.2:8081/"),
    ])
  func preservesLoopbackHostAndSchemeWithExplicitEffectivePort(input: String, expected: String) {
    let access = ServiceAccessInfo(service: service(ports: [], url: input))
    #expect(access.configuredPorts.isEmpty)
    #expect(access.browserURL?.absoluteString == expected)
  }

  @Test(
    arguments: [
      "https://example.com:8091/", "file:///tmp/index.html", "http://user:secret@localhost:8091/",
      "http://localhost:8091/?token=synthetic", "http://localhost:8091/#fragment",
      "http://localhost:0/", "not a URL",
    ])
  func rejectsInvalidOrNonLocalBrowserTargets(url: String) {
    let access = ServiceAccessInfo(service: service(url: url))
    #expect(access.configuredPorts == [8091])
    #expect(access.browserURL == nil)
  }

  @Test func colimaHasNoFabricatedPortOrURL() {
    let access = ServiceAccessInfo(service: ServiceCatalogRecipes.colima())
    #expect(access.configuredPorts.isEmpty)
    #expect(access.browserURL == nil)
  }
}
