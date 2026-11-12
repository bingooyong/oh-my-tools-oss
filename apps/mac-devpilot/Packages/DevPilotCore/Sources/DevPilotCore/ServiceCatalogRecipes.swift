import Foundation

/// Recipes seed ordinary definitions. They do not grant trust or execute commands.
public enum ServiceCatalogRecipes {
  public static func colima(id: String = "colima.default", profile: String = "default")
    -> ServiceDefinition
  {
    ServiceDefinition(
      id: id, name: "Colima (\(profile))", config: .colima(ColimaConfiguration(profile: profile)))
  }

  public static func tmux(
    id: String, workingDirectory: String, executable: String = "node"
  ) -> ServiceDefinition {
    ServiceDefinition(
      id: id, name: "新服务", enabled: false,
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: id, workingDirectory: workingDirectory, executable: executable,
          arguments: [], unsetEnvironment: [], environment: [:],
          logFile: "${workingDirectory}/tmp/\(id).log", expectedPorts: [],
          health: HTTPHealthConfiguration(url: "http://127.0.0.1:3000/"))))
  }

  public static func dsh(workingDirectory: String, skipBuild: Bool = true) -> ServiceDefinition {
    ServiceDefinition(
      id: "dsh.web", name: "DeepSeek Harness",
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: "dshweb", workingDirectory: workingDirectory, executable: "pnpm",
          arguments: dshArguments(skipBuild: skipBuild), unsetEnvironment: ["PNPM_HOME"],
          environment: [
            "npm_config_verify_deps_before_run": "false",
            "COREPACK_ENABLE_NETWORK": "0",
            "COREPACK_ENABLE_DOWNLOAD_PROMPT": "0",
          ],
          logFile: "${workingDirectory}/tmp/dev-web.log", expectedPorts: [3080],
          health: HTTPHealthConfiguration(url: "http://127.0.0.1:3080/"))
      ))
  }

  static func dshArguments(skipBuild: Bool) -> [String] {
    ["run", "dev:web"] + (skipBuild ? ["--skip-build"] : [])
      + ["--", "--patch", "${workingDirectory}/tmp/fix-connection.patch.yml"]
  }

  static func hasDshArguments(executable: String, arguments: [String]) -> Bool {
    (executable == "pnpm" || URL(fileURLWithPath: executable).lastPathComponent == "pnpm")
      && (arguments == dshArguments(skipBuild: true)
        || arguments == dshArguments(skipBuild: false))
  }
}
