import Foundation
import Testing
@testable import DevPilotCore

struct WorkflowContractsTests {
  @Test func defaultFlagsKeepNewModesDisabled() {
    let flags = PanelFeatureFlags()
    #expect(!flags.fileSearchEnabled)
    #expect(!flags.workflowEnabled)
    #expect(
      PanelRouter.route(input: "/find demo", featureFlags: flags)
        == PanelRoutingResult(mode: .clipboard, text: "/find demo"))
    #expect(
      PanelRouter.route(input: "/wf build", featureFlags: flags)
        == PanelRoutingResult(mode: .clipboard, text: "/wf build"))
  }

  @Test func routesOnlyExactPrefixesAndPreservesRemainder() {
    let result = PanelRouter.route(
      input: "/svc demo", featureFlags: PanelFeatureFlags())
    #expect(result.mode == .service)
    #expect(result.text == "demo")
    #expect(result.matchedPrefix == "/svc ")

    let literal = PanelRouter.route(input: "/svc", featureFlags: PanelFeatureFlags())
    #expect(literal.mode == .clipboard)
    #expect(literal.text == "/svc")
  }

  @Test func selectedModeOwnsAllInputAndMarkedTextDefersRouting() {
    let selected = PanelRouter.route(
      input: "/svc demo", currentMode: .fileSearch,
      featureFlags: PanelFeatureFlags(fileSearchEnabled: true))
    #expect(selected.mode == .fileSearch)
    #expect(selected.text == "/svc demo")
    #expect(selected.matchedPrefix == nil)

    let marked = PanelRouter.route(
      input: "/svc demo", currentMode: .clipboard,
      featureFlags: PanelFeatureFlags(), hasMarkedText: true)
    #expect(marked.deferredForMarkedText)
    #expect(marked.mode == .clipboard)
    #expect(marked.text == "/svc demo")
  }

  @Test func clipboardSearchLockKeepsCommandPrefixesLiteral() {
    let result = PanelRouter.route(
      input: "/svc demo", featureFlags: PanelFeatureFlags(), clipboardSearchLocked: true)
    #expect(result.mode == .clipboard)
    #expect(result.text == "/svc demo")
    #expect(result.matchedPrefix == nil)
  }

  @Test func fileSearchAndWorkflowPrefixesRequireExplicitFlags() {
    let flags = PanelFeatureFlags(fileSearchEnabled: true, workflowEnabled: true)
    let find = PanelRouter.route(input: "/find  demo", featureFlags: flags)
    #expect(find.mode == .fileSearch)
    #expect(find.text == " demo")

    let workflow = PanelRouter.route(input: "/wf summarize", featureFlags: flags)
    #expect(workflow.mode == .workflow)
    #expect(workflow.text == "summarize")
  }

  @Test func bareCommandPrefixMatchesSupportedBareCommandsAndRespectsFlags() {
    let defaultFlags = PanelFeatureFlags()
    #expect(PanelRouter.bareCommandPrefix(for: "@bot", featureFlags: defaultFlags) == "@bot ")
    #expect(PanelRouter.bareCommandPrefix(for: "@BOT", featureFlags: defaultFlags) == "@bot ")
    #expect(PanelRouter.bareCommandPrefix(for: "  @BoT  ", featureFlags: defaultFlags) == "@bot ")
    #expect(PanelRouter.bareCommandPrefix(for: "/svc", featureFlags: defaultFlags) == "/svc ")
    #expect(PanelRouter.bareCommandPrefix(for: "/port", featureFlags: defaultFlags) == "/port ")
    #expect(PanelRouter.bareCommandPrefix(for: "/tool", featureFlags: defaultFlags) == "/tool ")
    #expect(PanelRouter.bareCommandPrefix(for: "/find", featureFlags: defaultFlags) == nil)
    #expect(PanelRouter.bareCommandPrefix(for: "find", featureFlags: defaultFlags) == nil)
    #expect(PanelRouter.bareCommandPrefix(for: "/wf", featureFlags: defaultFlags) == nil)
    #expect(PanelRouter.bareCommandPrefix(for: "@bothello", featureFlags: defaultFlags) == nil)

    let enabledFlags = PanelFeatureFlags(fileSearchEnabled: true, workflowEnabled: true)
    #expect(PanelRouter.bareCommandPrefix(for: "/find", featureFlags: enabledFlags) == "/find ")
    #expect(PanelRouter.bareCommandPrefix(for: "find", featureFlags: enabledFlags) == "/find ")
    #expect(PanelRouter.bareCommandPrefix(for: "/wf", featureFlags: enabledFlags) == "/wf ")
  }

  @Test func routeAcceptsFullWidthSpaceAndTabSeparatorsWithoutMidWordStripping() {
    let flags = PanelFeatureFlags(workflowEnabled: true)

    let fullWidth = PanelRouter.route(input: "@bot　你好", featureFlags: flags)
    #expect(fullWidth.mode == .bot)
    #expect(fullWidth.text == "你好")
    #expect(fullWidth.matchedPrefix == "@bot　")

    let tab = PanelRouter.route(input: "@bot\t你好", featureFlags: flags)
    #expect(tab.mode == .bot)
    #expect(tab.text == "你好")
    #expect(tab.matchedPrefix == "@bot\t")

    let svcTab = PanelRouter.route(input: "/svc\tweb", featureFlags: flags)
    #expect(svcTab.mode == .service)
    #expect(svcTab.text == "web")
    #expect(svcTab.matchedPrefix == "/svc\t")

    let portFullWidth = PanelRouter.route(input: "/port　8080", featureFlags: flags)
    #expect(portFullWidth.mode == .port)
    #expect(portFullWidth.text == "8080")
    #expect(portFullWidth.matchedPrefix == "/port　")

    let toolTab = PanelRouter.route(input: "/tool\tb64", featureFlags: flags)
    #expect(toolTab.mode == .tool)
    #expect(toolTab.text == "b64")
    #expect(toolTab.matchedPrefix == "/tool\t")

    let wfFullWidth = PanelRouter.route(input: "/wf　sum", featureFlags: flags)
    #expect(wfFullWidth.mode == .workflow)
    #expect(wfFullWidth.text == "sum")
    #expect(wfFullWidth.matchedPrefix == "/wf　")

    let midWord = PanelRouter.route(input: "@bothello", featureFlags: flags)
    #expect(midWord.mode == .clipboard)
    #expect(midWord.text == "@bothello")
    #expect(midWord.matchedPrefix == nil)

    let midWordWithSpace = PanelRouter.route(input: "@bothello hi", featureFlags: flags)
    #expect(midWordWithSpace.mode == .clipboard)
    #expect(midWordWithSpace.text == "@bothello hi")
    #expect(midWordWithSpace.matchedPrefix == nil)
  }

  @Test func actionOriginsExposeConservativeSourcePolicy() {
    #expect(ActionOrigin.fileSearch.sensitiveClass == .strict)
    #expect(ActionOrigin.fileSearch.localOnly)
    #expect(ActionOrigin.clipboardFiltered.sensitiveClass == .strict)
    #expect(!ActionOrigin.userLiteral.localOnly)
  }

  @Test func fileSearchDTOsCarryFixedProvenanceAndRoundTrip() throws {
    let rootID = UUID()
    let snapshot = FileIdentitySnapshot(
      device: 4, inode: 9, size: 128, modifiedAtNanoseconds: 123,
      permissions: 0o644, owner: 501)
    let query = try FileSearchQueryDTO(
      rootID: rootID, generation: 7, relativePath: "docs", query: "invoice", limit: 10,
      rootSnapshot: snapshot)
    let result = try FileSearchResultDTO(
      rootID: rootID, generation: 7, relativePath: "docs/invoice.txt", displayName: "invoice.txt",
      kind: .regularFile, snapshot: snapshot)

    #expect(query.origin == .fileSearch)
    #expect(query.sensitiveClass == .strict)
    #expect(query.localOnly)
    #expect(result.origin == .fileSearch)
    #expect(result.sensitiveClass == .strict)
    #expect(result.localOnly)

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    #expect(try decoder.decode(FileSearchQueryDTO.self, from: encoder.encode(query)) == query)
    #expect(try decoder.decode(FileSearchResultDTO.self, from: encoder.encode(result)) == result)
  }

  @Test func fileSearchDTOsRejectInvalidBoundsAndForgedMetadata() throws {
    let snapshot = FileIdentitySnapshot(
      device: 1, inode: 2, size: 3, modifiedAtNanoseconds: 4, permissions: 0o755, owner: 501)
    #expect(throws: FileSearchContractError.invalidLimit) {
      _ = try FileSearchQueryDTO(
        rootID: UUID(), generation: 1, relativePath: ".", query: "x", limit: 0,
        rootSnapshot: snapshot)
    }
    #expect(throws: FileSearchContractError.invalidText) {
      _ = try FileSearchResultDTO(
        rootID: UUID(), generation: 1, relativePath: "bad\0path", displayName: "x",
        kind: .regularFile, snapshot: snapshot)
    }

    let query = try FileSearchQueryDTO(
      rootID: UUID(), generation: 1, relativePath: ".", query: "x", limit: 1,
      rootSnapshot: snapshot)
    var object = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(query)) as? [String: Any])
    object["origin"] = ActionOrigin.userLiteral.rawValue
    let forged = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: FileSearchContractError.invalidMetadata) {
      _ = try JSONDecoder().decode(FileSearchQueryDTO.self, from: forged)
    }
  }

  @Test func confirmationArbiterEnforcesSingleSlotButtonApprovalAndCooldown() throws {
    var arbiter = ConfirmationArbiter()
    let proposal = try arbiter.present(owner: "service", proposal: "stop demo", at: .now)
    #expect(arbiter.state == .awaiting(proposal))
    #expect(throws: ConfirmationArbiterError.occupied) {
      _ = try arbiter.present(owner: "port", proposal: "stop 123", at: .now)
    }
    #expect(throws: ConfirmationArbiterError.returnKeyNotAllowed) {
      _ = try arbiter.approve(proposalID: proposal.id, input: .returnKey, at: .now)
    }

    let approvedAt = Date(timeIntervalSince1970: 10)
    _ = try arbiter.approve(proposalID: proposal.id, input: .button, at: approvedAt)
    #expect(
      arbiter.state == .coolingDown(until: approvedAt.addingTimeInterval(0.4)))
    #expect(throws: ConfirmationArbiterError.coolingDown) {
      _ = try arbiter.present(owner: "tool", proposal: "run", at: approvedAt)
    }
    _ = try arbiter.present(owner: "tool", proposal: "run", at: approvedAt.addingTimeInterval(0.4))
  }

  @Test func confirmationArbiterRejectsStaleAndSupportsExplicitCancel() throws {
    var arbiter = ConfirmationArbiter()
    let proposal = try arbiter.present(owner: "workflow", proposal: "run", at: .now)
    #expect(throws: ConfirmationArbiterError.staleProposal) {
      try arbiter.cancel(proposalID: UUID())
    }
    try arbiter.cancel(proposalID: proposal.id)
    #expect(arbiter.state == .idle)
  }
}
