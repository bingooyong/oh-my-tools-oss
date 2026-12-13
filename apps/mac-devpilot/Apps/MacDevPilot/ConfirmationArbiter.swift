import Combine
import DevPilotCore
import Foundation

enum ConfirmationOwner: String, Equatable, Sendable {
  case service
  case port
  case workflow
  case gateway
  case fileSearch
  case settings
}

enum ConfirmationRisk: String, Equatable, Sendable {
  case readOnly
  case reversible
  case destructive
  case trustChange
}

struct ConfirmationProposal: Equatable, Sendable, Identifiable {
  let id: UUID
  let owner: ConfirmationOwner
  let risk: ConfirmationRisk
  let summary: String
  let createdAt: Date

  init(
    id: UUID = UUID(), owner: ConfirmationOwner, risk: ConfirmationRisk, summary: String,
    createdAt: Date = Date()
  ) {
    self.id = id
    self.owner = owner
    self.risk = risk
    self.summary = summary
    self.createdAt = createdAt
  }

  var allowsReturn: Bool { risk != .destructive && risk != .trustChange }
}

struct ConfirmationSlot: Equatable, Sendable {
  let owner: ConfirmationOwner
  let proposal: ConfirmationProposal
  let acquiredAt: Date
}

enum ConfirmationAcquireResult: Equatable, Sendable {
  case acquired(ConfirmationSlot)
  case busy(ConfirmationSlot)
  case coolingDown
}

/// App-facing adapter over the single Core-backed confirmation slot.
/// It stores no independent arbitration state.
@MainActor
final class ConfirmationArbiter: ObservableObject {
  static let cooldown: TimeInterval = 0.4

  let store: ConfirmationArbiterStore
  @Published private(set) var slot: ConfirmationSlot?
  private let now: () -> Date

  init(
    store: ConfirmationArbiterStore = ConfirmationArbiterStore(),
    now: @escaping () -> Date = Date.init
  ) {
    self.store = store
    self.now = now
    sync()
  }

  var hasActiveConfirmation: Bool { store.activeProposal != nil }

  func acquire(_ proposal: ConfirmationProposal) -> ConfirmationAcquireResult {
    if let active = store.activeProposal {
      return .busy(Self.slot(from: active, now: now))
    }
    do {
      let value = try store.present(
        owner: proposal.owner.rawValue, proposal: proposal.summary, at: proposal.createdAt,
        id: proposal.id)
      sync()
      return .acquired(Self.slot(from: value, now: now))
    } catch ConfirmationArbiterError.coolingDown {
      return .coolingDown
    } catch {
      return .coolingDown
    }
  }

  func release(owner: ConfirmationOwner, proposalID: UUID) -> Bool {
    guard let active = store.activeProposal,
      active.id == proposalID, active.owner == owner.rawValue
    else { return false }
    do {
      try store.cancel(proposalID: proposalID)
      sync()
      return true
    } catch { return false }
  }

  func cancel(owner: ConfirmationOwner, proposalID: UUID) -> Bool {
    release(owner: owner, proposalID: proposalID)
  }

  func approve(owner: ConfirmationOwner, proposalID: UUID) -> Bool {
    approve(owner: owner, proposalID: proposalID, input: .returnKey)
  }

  func approveByButton(owner: ConfirmationOwner, proposalID: UUID) -> Bool {
    approve(owner: owner, proposalID: proposalID, input: .button)
  }

  func revokeAll() {
    store.reset()
    sync()
  }

  private func approve(
    owner: ConfirmationOwner, proposalID: UUID, input: ConfirmationInput
  ) -> Bool {
    guard let active = store.activeProposal,
      active.id == proposalID, active.owner == owner.rawValue
    else { return false }
    do {
      _ = try store.approve(proposalID: proposalID, input: input, at: now())
      sync()
      return true
    } catch { return false }
  }

  private func sync() {
    guard let active = store.activeProposal else {
      slot = nil
      return
    }
    let owner = ConfirmationOwner(rawValue: active.owner) ?? .workflow
    slot = ConfirmationSlot(
      owner: owner,
      proposal: ConfirmationProposal(
        id: active.id, owner: owner, risk: .destructive, summary: active.proposal,
        createdAt: active.presentedAt),
      acquiredAt: active.presentedAt)
  }

  private static func slot(from proposal: DevPilotCore.ConfirmationProposal, now: () -> Date)
    -> ConfirmationSlot
  {
    let owner = ConfirmationOwner(rawValue: proposal.owner) ?? .workflow
    return ConfirmationSlot(
      owner: owner,
      proposal: ConfirmationProposal(
        id: proposal.id, owner: owner, risk: .destructive, summary: proposal.proposal,
        createdAt: proposal.presentedAt),
      acquiredAt: now())
  }
}
