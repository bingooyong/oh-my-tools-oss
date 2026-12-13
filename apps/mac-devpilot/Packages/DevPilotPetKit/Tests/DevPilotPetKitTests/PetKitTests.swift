import Foundation
import Testing
@testable import DevPilotPetCore

@Test func phasePrioritiesAndAtlasCoordinates() {
  #expect(PetPhase.needsApproval.priority > PetPhase.errorUnhealthy.priority)
  let frame = PetSpriteAtlasFrame(column: 0, row: 0, columns: 4, rows: 8)
  #expect(frame.contentsRect.origin.y == 0.875)
}

@Test func bubbleCatalogStripsControlsAndApprovalLanguage() {
  let content = PetBubbleCatalog.needsApproval(count: 2)
  #expect(!content.text.contains("点击批准"))
  #expect(!content.text.contains("点击执行"))
  #expect(PetBubbleCatalog.sanitizeDisplayLabel("a\u{202E}b\u{0001}c") == "abc")
}

@Test func preferencesDefaultDisabled() async {
  await MainActor.run {
    let defaults = UserDefaults(suiteName: "DevPilotPetKitTests")!
    defaults.removePersistentDomain(forName: "DevPilotPetKitTests")
    let store = PetPreferencesStore(defaults: defaults)
    #expect(store.preferences.enabled == false)
    #expect(store.storageStatus == .absent)
  }
}
