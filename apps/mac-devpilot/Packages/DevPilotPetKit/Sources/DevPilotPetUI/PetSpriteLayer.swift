import AppKit
import QuartzCore
import CoreGraphics
import DevPilotPetCore
import ImageIO

public final class PetSpriteLayer: CALayer {
  private var image: CGImage?; public private(set) var frameIndex=0
  public override init() { super.init(); configure() }
  public override init(layer: Any) { super.init(layer: layer); configure() }
  public required init?(coder: NSCoder) { super.init(coder: coder); configure() }
  private func configure() { magnificationFilter = .nearest; minificationFilter = .nearest; contentsGravity = .resizeAspect; drawsAsynchronously = false; actions = ["contentsRect": NSNull(), "contents": NSNull()] }
  public func load(data: Data) { guard let source=CGImageSourceCreateWithData(data as CFData,nil), let image=CGImageSourceCreateImageAtIndex(source,0,nil) else { return }; self.image=image; contents=image }
  public func setFrame(_ frame: PetSpriteAtlasFrame) { contentsRect=frame.contentsRect; frameIndex=frame.row * frame.columns + frame.column }
  public func releaseImage() { image=nil; contents=nil }
}
