import Darwin
import Foundation

public enum RunnerRequest: Equatable, Sendable {
  case help
  case version
  case managedLaunch(requestID: UUID, socketPath: String)
}

public enum RunnerRequestError: Error, Equatable, Sendable {
  case unsupportedArguments
}

public enum RunnerRequestParser {
  /// Only fixed metadata and authenticated managed launch requests are accepted.
  /// Service executables, arguments and authorization never enter the tmux command parser.
  public static func parse(arguments: [String]) throws -> RunnerRequest {
    switch arguments {
    case ["--help"]:
      return .help
    case ["--version"]:
      return .version
    case let values
    where values.count == 4 && values[0] == "--managed-launch" && values[2] == "--socket":
      guard let id = UUID(uuidString: values[1]), values[1] == id.uuidString.lowercased(),
        values[3] == "/private/tmp/dp-\(getuid())-\(values[1])/s"
      else { throw RunnerRequestError.unsupportedArguments }
      return .managedLaunch(requestID: id, socketPath: values[3])
    default:
      throw RunnerRequestError.unsupportedArguments
    }
  }
}
