import DevPilotCore
import Foundation

private let version = "0.1.0"

private func printUsage() {
  print("Usage: DevPilotRunner --version | --help")
}

do {
  switch try RunnerRequestParser.parse(arguments: Array(CommandLine.arguments.dropFirst())) {
  case .version:
    print("DevPilotRunner \(version)")
  case .help:
    printUsage()
  }
} catch {
  FileHandle.standardError.write(Data("DevPilotRunner: unsupported request\n".utf8))
  exit(64)
}
