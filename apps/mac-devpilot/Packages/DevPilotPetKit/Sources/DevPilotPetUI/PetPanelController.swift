import AppKit
import DevPilotPetCore
import SwiftUI

@MainActor public final class PetStageView: NSView {
  public weak var navigationDelegate: PetNavigationDelegate?; public var target: PetNavigationTarget = .settings; private var tracking: NSTrackingArea?
  public override func updateTrackingAreas() { if let tracking { removeTrackingArea(tracking) }; let area=NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil); addTrackingArea(area); tracking=area; super.updateTrackingAreas() }
  public override func mouseUp(with event: NSEvent) { navigationDelegate?.petDidRequestNavigation(to:target,externalBundleID:nil) }
  public override func rightMouseDown(with event: NSEvent) { let menu=NSMenu(); ["Mute","Mini Edge-Peek","Hide 30m Presentation Mode","Open Settings","Turn Off Pet"].forEach{ menu.addItem(withTitle:$0,action:nil,keyEquivalent:"") }; NSMenu.popUpContextMenu(menu,with:event,for:self) }
}
@MainActor public final class PetPanelController: NSPanel {
  public let stageView=PetStageView()
  public init(contentRect:NSRect=NSRect(x:0,y:0,width:96,height:96)) { super.init(contentRect:contentRect,styleMask:[.borderless,.nonactivatingPanel],backing: .buffered, defer: false); level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; isOpaque = false; backgroundColor = .clear; hasShadow = false; hidesOnDeactivate = false; animationBehavior = .none; isMovableByWindowBackground = false; becomesKeyOnlyIfNeeded = true; contentView = stageView }
  public func setClickThrough(_ enabled:Bool) { ignoresMouseEvents=enabled }
}
public struct PetBubbleView: View { public let content:PetBubbleContent; public init(content:PetBubbleContent){self.content=content}; public var body: some View { Text(verbatim: content.text).font(.caption).padding(8).background(.regularMaterial).clipShape(RoundedRectangle(cornerRadius:8)) } }
