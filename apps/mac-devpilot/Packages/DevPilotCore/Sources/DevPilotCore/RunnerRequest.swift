import Foundation

public enum RunnerRequest: Equatable, Sendable {
  case help
  case version
}

public enum RunnerRequestError: Error, Equatable, Sendable {
  case unsupportedArguments
}

public enum RunnerRequestParser {
  /// DP-01 only exposes metadata requests. DP-05 will add a separately authorized
  /// launch request rather than broadening this parser to arbitrary command arguments.
  public static func parse(arguments: [String]) throws -> RunnerRequest {
    switch arguments {
    case ["--help"]:
      return .help
    case ["--version"]:
      return .version
    default:
      throw RunnerRequestError.unsupportedArguments
    }
  }
}
