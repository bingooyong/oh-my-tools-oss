import DevPilotPetCore
import Foundation
import ImageIO
import QuartzCore

/// Nearest-neighbor Core Animation layer rendering a single pre-decoded spritesheet `CGImage`
/// via discrete `contentsRect` frame stepping (zero implicit animations, zero per-frame decoding).
public final class PetSpriteLayer: CALayer {
  public private(set) var hasLoadedImage: Bool = false
  public private(set) var currentFrameIndex: Int = 0
  public private(set) var isHorizontallyFlipped: Bool = false
  public private(set) var usesLinearFiltering: Bool = false

  public override init() {
    super.init()
    configurePixelRendering()
  }

  public override init(layer: Any) {
    super.init(layer: layer)
    configurePixelRendering()
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    configurePixelRendering()
  }

  private func configurePixelRendering() {
    magnificationFilter = .nearest
    minificationFilter = .nearest
    contentsGravity = .resizeAspect
    drawsAsynchronously = false
    isOpaque = false
    backgroundColor = nil
    actions = [
      "contentsRect": NSNull(),
      "contents": NSNull(),
      "bounds": NSNull(),
      "position": NSNull(),
      "frame": NSNull(),
      "transform": NSNull(),
    ]
  }

  /// Selects crisp nearest-neighbor filtering for classic pixel packs (`<= 32px` cells)
  /// and smooth linear filtering for higher-resolution transcoded packs (`> 32px`, e.g. `48x52` Codex pets).
  public func configureRendering(forCellSize cellSize: PetSize) {
    let linear = max(cellSize.width, cellSize.height) > 32
    usesLinearFiltering = linear
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    magnificationFilter = linear ? .linear : .nearest
    minificationFilter = linear ? .linear : .nearest
    CATransaction.commit()
  }

  /// Mirrors the sprite horizontally (used when `edgePeek` docks on the left screen edge so the
  /// character faces and waves rightward toward the desktop).
  public func setHorizontalFlip(_ flipped: Bool) {
    guard isHorizontallyFlipped != flipped else { return }
    isHorizontallyFlipped = flipped
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    transform = flipped ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
    CATransaction.commit()
  }

  @discardableResult
  public func loadSpritesheet(from fileURL: URL) -> Bool {
    guard let data = try? Data(contentsOf: fileURL) else { return false }
    return loadSpritesheet(data: data)
  }

  @discardableResult
  public func loadSpritesheet(data: Data) -> Bool {
    guard !data.isEmpty, data.count <= PetPackValidator.maxSpritesBytes else {
      releaseImage()
      return false
    }
    let preflightOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: false,
      kCGImageSourceShouldCacheImmediately: false,
    ]
    guard
      let source = CGImageSourceCreateWithData(data as CFData, preflightOptions as CFDictionary),
      CGImageSourceGetCount(source) == 1,
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = props[kCGImagePropertyPixelWidth] as? Int,
      let height = props[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0,
      width <= PetPackValidator.maxPNGDimension,
      height <= PetPackValidator.maxPNGDimension
    else {
      releaseImage()
      return false
    }
    let decodeOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: true,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary)
    else {
      releaseImage()
      return false
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    contents = image
    hasLoadedImage = true
    CATransaction.commit()
    return true
  }

  public func setFrame(_ atlasFrame: PetSpriteAtlasFrame) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    contentsRect = atlasFrame.contentsRect
    currentFrameIndex = atlasFrame.row * atlasFrame.columns + atlasFrame.column
    CATransaction.commit()
  }

  public func releaseImage() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    contents = nil
    hasLoadedImage = false
    CATransaction.commit()
  }
}
