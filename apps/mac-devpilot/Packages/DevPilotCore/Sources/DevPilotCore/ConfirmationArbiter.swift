import Combine
import Foundation

public enum ConfirmationInput: String, Codable, Sendable {
  case button
  case returnKey
}

public struct ConfirmationProposal: Codable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let owner: String
  public let proposal: String
  public let requiresExplicitButton: Bool
  public let presentedAt: Date

  public init(
    id: UUID = UUID(), owner: String, proposal: String,
    requiresExplicitButton: Bool = true, presentedAt: Date
  ) {
    self.id = id
    self.owner = owner
    self.proposal = proposal
    self.requiresExplicitButton = requiresExplicitButton
    self.presentedAt = presentedAt
  }
}

public enum ConfirmationArbiterState: Equatable, Sendable {
  case idle
  case awaiting(ConfirmationProposal)
  case coolingDown(until: Date)
}

public enum ConfirmationArbiterError: Error, Equatable, Sendable {
  case invalidOwner
  case invalidProposal
  case occupied
  case coolingDown
  case missingProposal
  case staleProposal
  case returnKeyNotAllowed
}

/// Value-state arbiter for the single global confirmation slot.
/// The App layer owns presentation. This type owns exclusivity and approval rules.
public struct ConfirmationArbiter: Sendable {
  public private(set) var state: ConfirmationArbiterState = .idle
  public let cooldown: TimeInterval

  public init(cooldown: TimeInterval = 0.4) {
    precondition(cooldown >= 0)
    self.cooldown = cooldown
  }

  @discardableResult
  public mutating func present(
    owner: String, proposal: String, at: Date = Date(), id: UUID = UUID()
  ) throws -> ConfirmationProposal {
    guard !owner.isEmpty else { throw ConfirmationArbiterError.invalidOwner }
    guard !proposal.isEmpty else { throw ConfirmationArbiterError.invalidProposal }
    switch state {
    case .idle:
      break
    case .awaiting:
      throw ConfirmationArbiterError.occupied
    case .coolingDown(let until):
      guard at >= until else { throw ConfirmationArbiterError.coolingDown }
      state = .idle
    }
    let value = ConfirmationProposal(id: id, owner: owner, proposal: proposal, presentedAt: at)
    state = .awaiting(value)
    return value
  }

  @discardableResult
  public mutating func approve(
    proposalID: UUID, input: ConfirmationInput, at: Date = Date()
  ) throws -> ConfirmationProposal {
    guard case .awaiting(let proposal) = state else {
      throw ConfirmationArbiterError.missingProposal
    }
    guard proposal.id == proposalID else {
      throw ConfirmationArbiterError.staleProposal
    }
    guard input != .returnKey || !proposal.requiresExplicitButton else {
      throw ConfirmationArbiterError.returnKeyNotAllowed
    }
    state = .coolingDown(until: at.addingTimeInterval(cooldown))
    return proposal
  }

  public mutating func cancel(proposalID: UUID? = nil) throws {
    guard case .awaiting(let proposal) = state else {
      throw ConfirmationArbiterError.missingProposal
    }
    if let proposalID, proposal.id != proposalID {
      throw ConfirmationArbiterError.staleProposal
    }
    state = .idle
  }

  public mutating func reset() {
    state = .idle
  }
}

/// Main-actor reference storage for the process-wide confirmation slot.
/// The value arbiter remains the authority for exclusivity, cooldown and input rules.
@MainActor
public final class ConfirmationArbiterStore: ObservableObject {
  @Published public private(set) var state: ConfirmationArbiterState = .idle
  private var arbiter: ConfirmationArbiter

  public init(cooldown: TimeInterval = 0.4) {
    arbiter = ConfirmationArbiter(cooldown: cooldown)
  }

  public var activeProposal: ConfirmationProposal? {
    guard case .awaiting(let proposal) = state else { return nil }
    return proposal
  }

  @discardableResult
  public func present(
    owner: String, proposal: String, at: Date = Date(), id: UUID = UUID()
  ) throws -> ConfirmationProposal {
    let value = try arbiter.present(owner: owner, proposal: proposal, at: at, id: id)
    publish()
    return value
  }

  @discardableResult
  public func approve(proposalID: UUID, input: ConfirmationInput, at: Date = Date()) throws
    -> ConfirmationProposal
  {
    let value = try arbiter.approve(proposalID: proposalID, input: input, at: at)
    publish()
    return value
  }

  public func cancel(proposalID: UUID? = nil) throws {
    try arbiter.cancel(proposalID: proposalID)
    publish()
  }

  public func reset() {
    arbiter.reset()
    publish()
  }

  private func publish() { state = arbiter.state }
}
