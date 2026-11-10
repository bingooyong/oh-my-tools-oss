import Combine
import Foundation

@MainActor
public final class ServiceDashboardModel: ObservableObject {
  @Published public private(set) var colimaStatus: ColimaMaintenanceStatus?
  @Published public private(set) var dshStatus: DshStatusSnapshot?
  @Published public private(set) var isRefreshingColima = false
  @Published public private(set) var isRefreshingDsh = false
  @Published public private(set) var isStartingColima = false
  @Published public private(set) var isStoppingColima = false
  @Published public private(set) var colimaStartError: DomainError?
  @Published public private(set) var isStartingDsh = false
  @Published public private(set) var isStoppingDsh = false
  @Published public private(set) var isPreparingDshStop = false
  @Published public private(set) var dshOperationError: DshLifecycleError?
  @Published public private(set) var pendingDshStop: DshStopConfirmation?

  private let colima: any ColimaMaintaining
  private let dsh: any DshStatusChecking
  private let dshLifecycle: (any DshLifecycleManaging)?
  private let pollInterval: Duration
  private var colimaRefresh: Task<Void, Never>?
  private var dshRefresh: Task<Void, Never>?
  private var colimaOperation: Task<Void, Never>?
  private var dshOperation: Task<Void, Never>?
  private var dshPreparation: Task<Void, Never>?
  private var dshPreparationGeneration = 0
  private var dshOperationConfiguration: DshLaunchConfiguration?
  private var startupTask: Task<Void, Never>?
  private var colimaGeneration = 0
  private var dshGeneration = 0

  public init(
    colima: any ColimaMaintaining, dsh: any DshStatusChecking,
    dshLifecycle: (any DshLifecycleManaging)? = nil,
    pollInterval: Duration = .seconds(10)
  ) {
    self.colima = colima
    self.dsh = dsh
    self.dshLifecycle = dshLifecycle
    self.pollInterval = max(pollInterval, .milliseconds(100))
  }

  public var canStartColima: Bool {
    colimaStatus?.status == .stopped && !isBusyColima && !isRefreshingColima
  }

  public var canStopColima: Bool {
    colimaStatus?.status == .running && !isBusyColima && !isRefreshingColima
  }

  public var canStartDsh: Bool {
    dshLifecycle != nil && !isBusyDsh && !isRefreshingDsh && pendingDshStop == nil
      && dshStatus?.session == .absent && dshStatus?.port == .absent
  }

  public var canStopDsh: Bool {
    dshLifecycle != nil && !isBusyDsh && !isRefreshingDsh && pendingDshStop == nil
      && dshStatus?.session == .present && dshStatus?.port == .present
  }

  private var isBusyColima: Bool { isStartingColima || isStoppingColima }
  private var isBusyDsh: Bool { isStartingDsh || isStoppingDsh || isPreparingDshStop }

  /// The view owns this task. Dismissing the menu cancels its queries and its next poll.
  public func pollWhileVisible(showColima: Bool = true, showDsh: Bool = true) async {
    while !Task.isCancelled {
      await refreshSelected(showColima: showColima, showDsh: showDsh)
      do {
        try await Task.sleep(for: pollInterval)
      } catch {
        return
      }
    }
  }

  public func refresh() async {
    await refreshSelected(showColima: true, showDsh: true)
  }

  private func refreshSelected(showColima: Bool, showDsh: Bool) async {
    async let colimaResult: Void = refreshColimaIfSelected(showColima)
    async let dshResult: Void = refreshDshIfSelected(showDsh)
    _ = await (colimaResult, dshResult)
  }

  private func refreshColimaIfSelected(_ selected: Bool) async {
    if selected { await refreshColima() }
  }

  private func refreshDshIfSelected(_ selected: Bool) async {
    if selected { await refreshDsh() }
  }

  public func refreshColima() async {
    guard !Task.isCancelled, !isBusyColima else { return }
    while let colimaRefresh {
      await withTaskCancellationHandler {
        await colimaRefresh.value
      } onCancel: {
        colimaRefresh.cancel()
      }
      guard !Task.isCancelled, colimaRefresh.isCancelled else { return }
      // A newly visible menu may join a query cancelled by the old visibility task.
      // The shared task has cleaned up; retry without waiting for the next poll interval.
      guard !isBusyColima else { return }
    }
    colimaGeneration += 1
    let generation = colimaGeneration
    isRefreshingColima = true
    let task = Task {
      let snapshot = await colima.refresh()
      guard generation == colimaGeneration else { return }
      colimaRefresh = nil
      isRefreshingColima = false
      guard !Task.isCancelled, !isBusyColima else { return }
      // Publish before completing the shared task so joined startup callers see ready state.
      colimaStatus = snapshot
      colimaStartError = nil
    }
    colimaRefresh = task
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    guard !Task.isCancelled, task.isCancelled else { return }
    // A cancelled menu waiter must not cancel a surviving startup/manual owner's refresh.
    await refreshColima()
  }

  public func refreshDsh() async {
    guard !Task.isCancelled, !isBusyDsh else { return }
    while let dshRefresh {
      await withTaskCancellationHandler {
        await dshRefresh.value
      } onCancel: {
        dshRefresh.cancel()
      }
      guard !Task.isCancelled, dshRefresh.isCancelled else { return }
      guard !isBusyDsh else { return }
    }
    dshGeneration += 1
    let generation = dshGeneration
    isRefreshingDsh = true
    let task = Task {
      let snapshot = await dsh.refresh()
      guard generation == dshGeneration else { return }
      dshRefresh = nil
      isRefreshingDsh = false
      guard !Task.isCancelled, !isBusyDsh else { return }
      dshStatus = snapshot
    }
    dshRefresh = task
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    guard !Task.isCancelled, task.isCancelled else { return }
    await refreshDsh()
  }

  /// User operations outlive menu visibility, and opposing operations never overlap.
  @discardableResult
  public func startColima() -> Task<Void, Never>? {
    if isStartingColima { return colimaOperation }
    guard canStartColima else { return nil }
    return performColima(start: true)
  }

  @discardableResult
  public func stopColima() -> Task<Void, Never>? {
    if isStoppingColima { return colimaOperation }
    guard canStopColima else { return nil }
    return performColima(start: false)
  }

  private func performColima(start: Bool) -> Task<Void, Never> {
    isStartingColima = start
    isStoppingColima = !start
    colimaStartError = nil
    colimaGeneration += 1
    let task = Task {
      let outcome = start ? await colima.start() : await colima.stop()
      colimaStatus = await colima.refresh()
      switch outcome {
      case .succeeded: colimaStartError = nil
      case .failed(let error): colimaStartError = error
      case .cancelled: colimaStartError = .cancelled
      }
      isStartingColima = false
      isStoppingColima = false
      colimaOperation = nil
    }
    colimaOperation = task
    return task
  }

  @discardableResult
  public func startDsh(configuration: DshLaunchConfiguration) -> Task<Void, Never>? {
    if isStartingDsh, dshOperationConfiguration == configuration { return dshOperation }
    guard canStartDsh, let dshLifecycle else { return nil }
    isStartingDsh = true
    dshOperationError = nil
    dshOperationConfiguration = configuration
    dshGeneration += 1
    let task = Task {
      let outcome = await dshLifecycle.start(configuration: configuration)
      dshStatus = await dsh.refresh()
      recordDshOutcome(outcome)
      isStartingDsh = false
      dshOperationConfiguration = nil
      dshOperation = nil
    }
    dshOperation = task
    return task
  }

  @discardableResult
  public func prepareDshStop(configuration: DshLaunchConfiguration) -> Task<Void, Never>? {
    if isPreparingDshStop, dshOperationConfiguration == configuration { return dshPreparation }
    guard canStopDsh, let dshLifecycle else { return nil }
    isPreparingDshStop = true
    dshOperationConfiguration = configuration
    dshOperationError = nil
    dshPreparationGeneration += 1
    let generation = dshPreparationGeneration
    let task = Task {
      do {
        let confirmation = try await dshLifecycle.prepareStop(configuration: configuration)
        guard generation == dshPreparationGeneration else { return }
        pendingDshStop = confirmation
      } catch {
        guard generation == dshPreparationGeneration else { return }
        dshOperationError = error as? DshLifecycleError ?? .queryFailed
      }
      isPreparingDshStop = false
      dshOperationConfiguration = nil
      dshPreparation = nil
    }
    dshPreparation = task
    return task
  }

  @discardableResult
  public func confirmDshStop(configuration: DshLaunchConfiguration) -> Task<Void, Never>? {
    if isStoppingDsh, dshOperationConfiguration == configuration { return dshOperation }
    guard !isBusyDsh, let confirmation = pendingDshStop, let dshLifecycle else { return nil }
    pendingDshStop = nil
    isStoppingDsh = true
    dshOperationConfiguration = configuration
    dshOperationError = nil
    dshGeneration += 1
    // Supersede a read-only query which may have started while the confirmation was open.
    dshRefresh?.cancel()
    dshRefresh = nil
    isRefreshingDsh = false
    let task = Task {
      let outcome = await dshLifecycle.stop(confirmation, configuration: configuration)
      dshStatus = await dsh.refresh()
      recordDshOutcome(outcome)
      isStoppingDsh = false
      dshOperationConfiguration = nil
      dshOperation = nil
    }
    dshOperation = task
    return task
  }

  public func cancelDshStop() {
    guard !isStoppingDsh else { return }
    dshPreparationGeneration += 1
    dshPreparation?.cancel()
    dshPreparation = nil
    isPreparingDshStop = false
    dshOperationConfiguration = nil
    pendingDshStop = nil
  }

  private func recordDshOutcome(_ outcome: DshOperationResult) {
    switch outcome {
    case .succeeded: dshOperationError = nil
    case .failed(let error): dshOperationError = error
    }
  }

  /// Called once by the app coordinator, never by a menu appearance or preference change.
  public func runStartupActions(preferences: MaintenancePreferences) async {
    if let startupTask {
      await startupTask.value
      return
    }
    let task = Task {
      async let colimaStartup: Void = autoStartColimaIfEnabled(preferences.autoStartColima)
      async let dshStartup: Void = autoStartDshIfEnabled(preferences)
      _ = await (colimaStartup, dshStartup)
    }
    startupTask = task
    await task.value
  }

  private func autoStartColimaIfEnabled(_ enabled: Bool) async {
    guard enabled else { return }
    await refreshColima()
    if let operation = startColima() { await operation.value }
  }

  private func autoStartDshIfEnabled(_ preferences: MaintenancePreferences) async {
    guard preferences.autoStartDsh else { return }
    guard
      let configuration = try? DshLaunchConfiguration(
        workingDirectory: preferences.dshWorkingDirectory, skipBuild: preferences.dshSkipBuild)
    else {
      dshOperationError = .invalidConfiguration
      return
    }
    await refreshDsh()
    if let operation = startDsh(configuration: configuration) { await operation.value }
  }
}

public struct LocalMaintenanceServices: Sendable {
  public let colima: any ColimaMaintaining
  public let dsh: any DshStatusChecking
  public let dshLifecycle: (any DshLifecycleManaging)?

  public init(
    colima: any ColimaMaintaining, dsh: any DshStatusChecking,
    dshLifecycle: (any DshLifecycleManaging)? = nil
  ) {
    self.colima = colima
    self.dsh = dsh
    self.dshLifecycle = dshLifecycle
  }
}

public enum LocalMaintenanceRuntime {
  private static let systemSearchDirectories = [
    "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin",
  ].map { URL(fileURLWithPath: $0, isDirectory: true) }

  public static var searchDirectories: [URL] {
    controlledSearchDirectories(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
  }

  /// Known user install locations only; never evaluate a shell or inherit its PATH/PNPM_HOME.
  public static func controlledSearchDirectories(homeDirectory: URL) -> [URL] {
    guard PathResolver.isAbsoluteFileURL(homeDirectory), !homeDirectory.path.contains(":"),
      !homeDirectory.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return systemSearchDirectories }
    let home = homeDirectory.standardizedFileURL
    let userDirectories = [".local/bin", "Library/pnpm"].map {
      home.appendingPathComponent($0, isDirectory: true)
    }
    let versionsDirectory = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
    guard
      let entries = FileManager.default.enumerator(
        at: versionsDirectory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
    else { return userDirectories + systemSearchDirectories }
    var versions: [(directory: URL, version: [Int])] = []
    var scanned = 0
    for case let directory as URL in entries {
      scanned += 1
      // An unexpectedly large directory is not an unbounded launch-time scan.
      guard scanned <= 256 else { return userDirectories + systemSearchDirectories }
      guard let version = nodeVersion(directory.lastPathComponent),
        let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
        values.isDirectory == true, values.isSymbolicLink != true
      else { continue }
      // Enumeration can return /private/var for a /var home; match the locator/PATH representation.
      let bin = directory.appendingPathComponent("bin", isDirectory: true).standardizedFileURL
      guard (try? bin.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
        continue
      }
      versions.append((bin, version))
    }
    versions.sort { $1.version.lexicographicallyPrecedes($0.version) }
    // Keep room below ToolLocator's 32-directory limit for interpreter discovery.
    return userDirectories + versions.prefix(16).map(\.directory) + systemSearchDirectories
  }

  private static func nodeVersion(_ name: String) -> [Int]? {
    guard name.first == "v", name.utf8.count <= 64 else { return nil }
    let components = name.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
    guard components.count == 3 else { return nil }
    let numbers = components.compactMap { component -> Int? in
      guard component.utf8.allSatisfy({ (48...57).contains($0) }),
        let number = Int(component), String(number) == String(component)
      else { return nil }
      return number
    }
    return numbers.count == 3 ? numbers : nil
  }

  /// Discovery creates capabilities only; it does not launch tools or query services.
  public static func makeServices(searchDirectories: [URL] = searchDirectories)
    -> LocalMaintenanceServices
  {
    do {
      let locator = try ToolLocator(searchDirectories: searchDirectories)
      let environment = try ControlledEnvironment.make(
        homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
        temporaryDirectory: FileManager.default.temporaryDirectory,
        userName: NSUserName(), searchDirectories: searchDirectories)
      var executors: [URL: ProcessExecutor] = [:]
      for name in ["colima", "tmux", "lsof"] {
        let override = name == "lsof" ? URL(fileURLWithPath: "/usr/sbin/lsof") : nil
        guard let tool = try? locator.locate(name, override: override),
          let policy = try? CommandPolicy(allowedExecutableURLs: [tool.executableURL])
        else { continue }
        executors[tool.executableURL] = ProcessExecutor(
          policy: policy, baseEnvironment: environment)
      }
      let executor = MaintenanceExecutor(executors: executors)
      return LocalMaintenanceServices(
        colima: try ColimaMaintenance(executor: executor, locator: locator),
        dsh: DshStatusMonitor(executor: executor, locator: locator),
        dshLifecycle: DshLifecycleController(
          executor: executor, locator: locator, environment: environment))
    } catch {
      return LocalMaintenanceServices(
        colima: UnavailableColimaMaintenance(), dsh: UnavailableDshStatus())
    }
  }

  @MainActor public static func makeModel() -> ServiceDashboardModel {
    let services = makeServices()
    return ServiceDashboardModel(
      colima: services.colima, dsh: services.dsh, dshLifecycle: services.dshLifecycle)
  }
}

private struct MaintenanceExecutor: ProcessExecuting {
  let executors: [URL: ProcessExecutor]

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    guard let executor = executors[command.executableURL.standardizedFileURL] else {
      throw ProcessExecutionError.executableNotAllowed
    }
    return try await executor.execute(command)
  }
}

private struct UnavailableColimaMaintenance: ColimaMaintaining {
  func refresh() async -> ColimaMaintenanceStatus {
    .init(status: .unknown, checkedAt: Date(), error: .invalidRequest)
  }
  func start() async -> OperationOutcome { .failed(.invalidRequest) }
}

private struct UnavailableDshStatus: DshStatusChecking {
  func refresh() async -> DshStatusSnapshot {
    .init(
      session: .unknown, port: .unknown, listenerPIDs: [], httpStatus: nil,
      httpError: .invalidRequest, checkedAt: Date())
  }
}

/// Generates copyable instructions using the same fixed flags as the lifecycle controller.
public enum DshLaunchRecipe {
  public static func defaultWorkingDirectory(
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    userName: String = NSUserName()
  ) -> URL {
    homeDirectory.appendingPathComponent("Code/01Code/github.com", isDirectory: true)
      .appendingPathComponent(userName, isDirectory: true)
      .appendingPathComponent("deepseek-harness", isDirectory: true)
  }

  public static func foregroundCommand(workingDirectory: String, skipBuild: Bool = true) throws
    -> String
  {
    guard workingDirectory.hasPrefix("/"), workingDirectory.utf8.count <= 4_096,
      !workingDirectory.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else { throw DomainError.invalidRequest }
    let directory = URL(fileURLWithPath: workingDirectory, isDirectory: true).standardizedFileURL
    let patch = directory.appendingPathComponent("tmp/fix-connection.patch.yml").path
    let buildOption = skipBuild ? " --skip-build" : ""
    return """
      cd \(quote(directory.path)) &&
      unset PNPM_HOME &&
      env npm_config_verify_deps_before_run=false pnpm run dev:web\(buildOption) -- --patch \(quote(patch))
      """
  }

  private static func quote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
  }
}
