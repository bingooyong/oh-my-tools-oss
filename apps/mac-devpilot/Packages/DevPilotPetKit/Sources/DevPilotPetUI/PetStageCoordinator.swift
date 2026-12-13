import AppKit
import Combine
import DevPilotPetCore
import SwiftUI

@MainActor public final class PetStageCoordinator: ObservableObject {
  @Published public private(set) var state: PetState; @Published public private(set) var preferences: PetPreferences; @Published public private(set) var availablePacks:[PetPack]; @Published public private(set) var preferencesStorageStatus:PetPreferencesStorageStatus
  public private(set) var isPanelCreated=false; public private(set) var isAnimationTaskRunning=false; public private(set) var panelFrame:NSRect?
  private let store:PetPreferencesStore; private var panel:PetPanelController?; private var watcher:PetRadarFileWatcher?; private var animationTask:Task<Void,Never>?
  public init(store:PetPreferencesStore = PetPreferencesStore(), repository:PetPackRepository = PetPackRepository()) { self.store=store; preferences=store.preferences; preferencesStorageStatus=store.storageStatus; availablePacks=repository.all; state=PetState(phase:store.preferences.enabled ? .idle : .disabled); if preferences.enabled { start() } }
  public func update(_ signal:PetSignal, at now:Date=Date()) { state=PetReducer.reduce(state:state,signal:signal,at:now,preferences:preferences); syncRuntime() }
  public func setPreferences(_ next:PetPreferences) { preferences=next; try? store.save(next); preferencesStorageStatus=store.storageStatus; syncRuntime() }
  public func shutdown() { animationTask?.cancel(); animationTask=nil; isAnimationTaskRunning=false; watcher?.stop(); watcher=nil; panel?.close(); panel=nil; isPanelCreated=false; panelFrame=nil }
  private func start() { guard !isPanelCreated, preferences.enabled else{return}; panel=PetPanelController(); panel?.orderFrontRegardless(); isPanelCreated=true; if preferences.radarBridgeEnabled { watcher=PetRadarFileWatcher(directory:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".devpilot/AgentStatus")){[weak self] snapshot in guard let self else{return}; Task { @MainActor in self.update(.radarUpdated(snapshot)) } }; watcher?.start() }; syncRuntime() }
  private func syncRuntime() { if preferences.enabled && !isPanelCreated { start() }; guard let panel else { return }; panel.setClickThrough(preferences.clickThroughWhenIdle && (state.phase == .idle || state.phase == .sleeping) && !state.shouldHidePanel); if state.shouldHidePanel { panel.orderOut(nil); stopAnimation() } else { panel.orderFrontRegardless(); if state.targetFPS > 0 { startAnimation() } else { stopAnimation() } }; panelFrame=panel.frame }
  private func startAnimation() { guard animationTask == nil else{return}; isAnimationTaskRunning=true; animationTask=Task { [weak self] in guard let self else{return}; while !Task.isCancelled { try? await Task.sleep(for:.milliseconds(125)); if self.state.targetFPS <= 0 { break } }; await MainActor.run { self.isAnimationTaskRunning=false; self.animationTask=nil } } }
  private func stopAnimation() { animationTask?.cancel(); animationTask=nil; isAnimationTaskRunning=false }
}
public struct PetPackPreviewView: View { public let pack:PetPack; public init(pack:PetPack){self.pack=pack}; public var body: some View { Text(pack.displayName).font(.caption) } }
