import DevPilotCore
import Testing

@Test("runner accepts only exact metadata request forms")
func acceptsExactMetadataRequests() throws {
  #expect(try RunnerRequestParser.parse(arguments: ["--help"]) == .help)
  #expect(try RunnerRequestParser.parse(arguments: ["--version"]) == .version)
}

@Test("runner rejects empty, launch, shell-shaped, and combined requests")
func rejectsUnsupportedRequests() {
  let rejected = [
    [],
    ["launch", "--service-id", "dsh.web"],
    [";", "$(touch)"],
    ["--help", "--version"],
  ]

  for arguments in rejected {
    #expect(throws: RunnerRequestError.unsupportedArguments) {
      try RunnerRequestParser.parse(arguments: arguments)
    }
  }
}
