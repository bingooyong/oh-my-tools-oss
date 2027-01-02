import AppKit
import SceneKit

/// An original, adult, sculpted companion. This is a native model, not a VRM renderer.
/// The host owns time: there is no SCNView, display link, animation, physics, or timer.
/// SceneKit is deliberately confined here for the macOS 14 compatibility baseline;
/// only its Metal-backed, on-demand snapshot API is used (no deprecated OpenGL API).
@MainActor
final class CompanionMaidView: NSView {
  private let realistic: Bool
  private let studio: CompanionStudio?
  private let scene = SCNScene()
  private let renderer = SCNRenderer(device: nil, options: nil)
  private let figure = SCNNode()
  private let torso = SCNNode()
  private let head = SCNNode()
  private let skirt = SCNNode()
  private let leftArm = SCNNode()
  private let rightArm = SCNNode()
  private let leftForearm = SCNNode()
  private let rightForearm = SCNNode()
  private let mouth = SCNNode()
  private let lowerLip = SCNNode()
  private var eyelids: [SCNNode] = []
  private var hairTips: [SCNNode] = []
  private var lastPose: Pose?
  private var lastPixelSide = 0

  private struct Pose: Equatable {
    let working: Bool
    let phase: Double
    let speaking: Bool
    let lips: CompanionLipSync
    let turn: CGFloat
  }

  @MainActor private enum Paint {
    static let hair = material(0x202338, roughness: 0.40)
    static let hairLight = material(0x383E58, roughness: 0.48)
    static let dress = material(0x293048, roughness: 0.78)
    static let dressLight = material(0x414B68, roughness: 0.74)
    static let white = material(0xF3EEE6, roughness: 0.72)
    static let lace = material(0xFFFCF5, roughness: 0.64)
    static let skin = material(0xF4CDBB, roughness: 0.82)
    static let blush = material(0xD98F8F, roughness: 0.88)
    static let eyeWhite = material(0xFFFAF2, roughness: 0.30)
    static let iris = material(0x527F94, roughness: 0.25)
    static let irisLight = material(0x8BC4CB, roughness: 0.24)
    static let ink = material(0x171D2C, roughness: 0.62)
    static let mouth = material(0x633E4B, roughness: 0.86)
    static let lip = material(0xC17F82, roughness: 0.80)
    static let gold = material(0xD9BB7E, roughness: 0.30, metalness: 0.65)
    static let ribbon = material(0x788FA8, roughness: 0.65)
    static let stocking = material(0xD7DCE3, roughness: 0.94)
    static let shoe = material(0x242A3D, roughness: 0.34)

    private static func material(_ hex: Int, roughness: CGFloat, metalness: CGFloat = 0) -> SCNMaterial {
      let result = SCNMaterial()
      result.lightingModel = .physicallyBased
      result.diffuse.contents = NSColor(
        srgbRed: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: 1)
      result.roughness.contents = roughness
      result.metalness.contents = metalness
      return result
    }
  }

  override convenience init(frame frameRect: NSRect) {
    self.init(frame: frameRect, realistic: true)
  }

  /// Natural-proportion waist-up portrait by default; `false` retains the original full-body model.
  init(frame frameRect: NSRect, realistic: Bool, studio: Bool = false) {
    self.studio = studio ? CompanionStudio() : nil
    self.realistic = realistic
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor
    layer?.isOpaque = false
    layer?.contentsGravity = .resizeAspect
    setAccessibilityElement(false)
    buildScene()
    pose(working: false, phase: 0, speaking: false)
  }

  required init?(coder: NSCoder) { nil }

  override var isOpaque: Bool { false }
  override var acceptsFirstResponder: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    renderIfNeeded()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    renderIfNeeded()
  }

  /// `phase` is supplied by the host in radians. Idle and Reduce Motion ignore it.
  /// Repeating the same pose does not submit another frame, including idle host ticks.
  func pose(working: Bool, phase: Double, speaking: Bool, lips: CompanionLipSync = .neutral,
    turn: CGFloat? = nil
  ) {
    let moves = (working || speaking) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let finitePhase = phase.isFinite ? phase.truncatingRemainder(dividingBy: .pi * 2) : 0
    // Keep the last orientation between phrases, but always release mouth and eyelids.
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let hold = studio != nil && !reduced ? lastPose?.phase ?? 0 : 0
    let angle = turn ?? lastPose?.turn ?? 0
    let next = Pose(working: working, phase: moves ? finitePhase : hold, speaking: speaking,
      lips: speaking && moves ? lips : .neutral,
      turn: reduced || !angle.isFinite ? 0 : min(1, max(-1, angle)))
    guard next != lastPose else { return }
    lastPose = next
    let p = CGFloat(next.phase)
    let active: CGFloat = moves ? 1 : 0
    SCNTransaction.begin()
    SCNTransaction.disableActions = true
    if let studio {
      studio.pose(phase: p, active: moves, lips: next.lips, turn: next.turn)
      SCNTransaction.commit()
      renderIfNeeded(force: true)
      return
    }
    figure.position.y = active * (realistic ? 0.007 : 0.018) * sin(p * 2)
    figure.eulerAngles.y = (realistic ? -0.12 : -0.23) + active * 0.045 * sin(p)
    torso.eulerAngles.z = active * 0.014 * sin(p)
    head.eulerAngles = SCNVector3(
      (working ? -0.035 : 0.015) + active * 0.022 * sin(p * 2),
      0.075 + active * 0.045 * sin(p),
      -0.045 + active * 0.025 * cos(p))
    skirt.eulerAngles.z = active * -0.014 * sin(p)
    leftArm.eulerAngles.z = working ? -0.46 + active * 0.035 * sin(p * 2) : -0.15
    rightArm.eulerAngles.z = speaking ? 0.52 + active * 0.09 * sin(p * 2) : 0.15
    leftArm.eulerAngles.x = working ? -0.23 : -0.06
    rightArm.eulerAngles.x = speaking ? -0.32 : -0.06
    leftForearm.eulerAngles.x = working ? -0.68 + active * 0.06 * cos(p * 2) : -0.28
    rightForearm.eulerAngles.x = speaking ? -0.92 : -0.35
    let openness = max(0.035, CGFloat(next.lips.open))
    mouth.scale = SCNVector3(1 + 0.15 * CGFloat(next.lips.spread) - 0.25 * CGFloat(next.lips.round), openness, 1)
    if realistic {
      head.eulerAngles.z *= 0.35
      head.eulerAngles.y *= 0.65
      leftArm.eulerAngles.z *= 0.48
      rightArm.eulerAngles.z *= 0.48
      lowerLip.position.y = -0.014 * CGFloat(next.lips.open)
    }
    let blink = moves ? pow(max(0, cos(p + 1.5)), 32) * 0.94 : 0
    for eye in eyelids { eye.scale.y = 1 - blink }
    for (index, lock) in hairTips.enumerated() {
      lock.eulerAngles.z = active * 0.035 * sin(p + CGFloat(index) * 0.9)
    }
    SCNTransaction.commit()
    renderIfNeeded(force: true)
  }

  private func renderIfNeeded(force: Bool = false) {
    let side = min(bounds.width, bounds.height)
    guard side > 0 else { return }
    let scale = window?.backingScaleFactor ?? 2
    // The supported 96...220pt surface is sampled at the backing scale; bound oversize hosts.
    let pixels = Int((min(side, 220) * min(max(scale, 1), 3)).rounded(.up))
    guard force || pixels != lastPixelSide else { return }
    let image = renderer.snapshot(
      atTime: 0, with: NSSize(width: pixels, height: pixels), antialiasingMode: .multisampling4X)
    guard let rendered = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
    lastPixelSide = pixels
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.contents = rendered
    layer?.contentsScale = scale
    CATransaction.commit()
  }

  private func buildScene() {
    scene.background.contents = NSColor.clear
    renderer.scene = scene
    renderer.autoenablesDefaultLighting = false
    renderer.isJitteringEnabled = false
    renderer.isPlaying = false
    let camera = SCNNode()
    let lens = SCNCamera()
    lens.usesOrthographicProjection = true
    if let studio {
      lens.usesOrthographicProjection = false
      lens.fieldOfView = 21.8
      lens.zNear = 1
      lens.zFar = 1500
      lens.wantsHDR = false
      camera.camera = lens
      camera.position = SCNVector3(0, 0, 1280)
      // Preserve the diffuse information baked into the portrait while the key and rim
      // reveal the changing orientation of the cheekbones, jaw and collar.
      light(.ambient, color: 0xFAFBFF, intensity: 620, at: SCNVector3Zero)
      let key = light(.directional, color: 0xFFF4E8, intensity: 520, at: SCNVector3(6, 5, 9))
      key.look(at: SCNVector3Zero)
      let rim = light(.directional, color: 0xC5DDFF, intensity: 440, at: SCNVector3(-8, 3, -4))
      rim.look(at: SCNVector3Zero)
      scene.rootNode.addChildNode(camera)
      renderer.pointOfView = camera
      scene.rootNode.addChildNode(studio.root)
      return
    }
    lens.orthographicScale = realistic ? 1.48 : 2.85
    lens.zNear = 0.1
    lens.zFar = 30
    lens.wantsHDR = true
    lens.wantsExposureAdaptation = false
    lens.exposureOffset = -0.30
    if realistic {
      lens.screenSpaceAmbientOcclusionIntensity = 0.30
      lens.screenSpaceAmbientOcclusionRadius = 0.10
      lens.screenSpaceAmbientOcclusionBias = 0.008
    }
    camera.camera = lens
    camera.position = SCNVector3(0, realistic ? 4.02 : 2.72, 10)
    camera.eulerAngles.x = realistic ? -0.008 : -0.035
    scene.rootNode.addChildNode(camera)
    renderer.pointOfView = camera
    if realistic {
      light(.ambient, color: 0xCBD3DE, intensity: 68, at: SCNVector3(0, 0, 0))
      let key = light(.spot, color: 0xFFF0E1, intensity: 210, at: SCNVector3(-3.2, 6.8, 5))
      key.look(at: SCNVector3(0, 4.1, 0))
      key.light?.spotInnerAngle = 35
      key.light?.spotOuterAngle = 65
      key.light?.castsShadow = true
      key.light?.shadowRadius = 4
      key.light?.shadowSampleCount = 8
      key.light?.shadowMapSize = NSSize(width: 1024, height: 1024)
      key.light?.shadowColor = NSColor(white: 0, alpha: 0.24)
      light(.omni, color: 0xDCE8FF, intensity: 155, at: SCNVector3(3.2, 5.2, -2.5))
      light(.omni, color: 0xEFF3FF, intensity: 48, at: SCNVector3(2.4, 3.4, 5))
      scene.rootNode.addChildNode(figure)
      buildRealisticFigure()
      return
    }
    light(.ambient, color: 0xB4BED8, intensity: 90, at: SCNVector3(0, 0, 0))
    light(.omni, color: 0xFFF0DD, intensity: 230, at: SCNVector3(-3.6, 7, 5))
    light(.omni, color: 0xD0E3FF, intensity: 180, at: SCNVector3(3.8, 4.5, -2.5))
    light(.omni, color: 0xD9E7FF, intensity: 40, at: SCNVector3(0, 2.8, 5))
    scene.rootNode.addChildNode(figure)
    buildLegs()
    torso.position.y = 2.71
    figure.addChildNode(torso)
    buildDress()
    buildArms()
    head.position = SCNVector3(0, 1.40, 0)
    torso.addChildNode(head)
    buildHead()
  }

  @discardableResult
  private func light(_ type: SCNLight.LightType, color: Int, intensity: CGFloat, at position: SCNVector3) -> SCNNode {
    let node = SCNNode()
    let source = SCNLight()
    source.type = type
    source.color = NSColor(
      srgbRed: CGFloat((color >> 16) & 255) / 255,
      green: CGFloat((color >> 8) & 255) / 255,
      blue: CGFloat(color & 255) / 255, alpha: 1)
    source.intensity = intensity
    node.light = source
    node.position = position
    scene.rootNode.addChildNode(node)
    return node
  }

  // MARK: - Original natural-proportion portrait

  @MainActor private enum NaturalPaint {
    static let skin = make(0xD6B29D, roughness: 0.66)
    static let ear = make(0xB67F72, roughness: 0.76)
    static let lip = make(0xA46F68, roughness: 0.57)
    static let cavity = make(0x49332E, roughness: 0.92)
    static let sclera = make(0xDAD6CB, roughness: 0.36)
    static let iris = make(0x5C6254, roughness: 0.35)
    static let irisRim = make(0x3D443D, roughness: 0.42)
    static let pupil = make(0x161C1B, roughness: 0.27)
    static let teeth = make(0xDAD1BD, roughness: 0.45)
    static let hair = make(0x282320, roughness: 0.44)
    static let hairWarm = make(0x3E322A, roughness: 0.47)
    static let hairFine = make(0x514336, roughness: 0.45)
    static let dress = make(0x24282B, roughness: 0.86)
    static let linen = make(0xD9D5C9, roughness: 0.94)
    static let thread = make(0xEEE9DC, roughness: 0.98)

    private static func make(_ hex: Int, roughness: CGFloat) -> SCNMaterial {
      let result = SCNMaterial()
      result.lightingModel = .physicallyBased
      result.diffuse.contents = NSColor(
        srgbRed: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: 1)
      result.roughness.contents = roughness
      result.specular.contents = NSColor(white: 0.18, alpha: 1)
      return result
    }
  }

  private struct HumanSection {
    let y: CGFloat
    let width: CGFloat
    let depth: CGFloat
    let center: CGFloat
  }

  private static let headSections: [HumanSection] = [
    HumanSection(y: -0.54, width: 0.024, depth: 0.040, center: 0.032),
    HumanSection(y: -0.50, width: 0.112, depth: 0.112, center: 0.045),
    HumanSection(y: -0.43, width: 0.205, depth: 0.177, center: 0.023),
    HumanSection(y: -0.32, width: 0.275, depth: 0.230, center: 0.000),
    HumanSection(y: -0.17, width: 0.316, depth: 0.262, center: -0.012),
    HumanSection(y: 0.00, width: 0.335, depth: 0.275, center: -0.027),
    HumanSection(y: 0.18, width: 0.339, depth: 0.283, center: -0.037),
    HumanSection(y: 0.34, width: 0.310, depth: 0.264, center: -0.046),
    HumanSection(y: 0.48, width: 0.231, depth: 0.198, center: -0.052),
    HumanSection(y: 0.55, width: 0.105, depth: 0.088, center: -0.054),
    HumanSection(y: 0.575, width: 0.006, depth: 0.006, center: -0.054),
  ]

  private func headSection(_ y: CGFloat) -> HumanSection {
    let sections = Self.headSections
    for index in 0..<(sections.count - 1) where y <= sections[index + 1].y {
      let a = sections[index], b = sections[index + 1]
      let before = sections[max(0, index - 1)], after = sections[min(sections.count - 1, index + 2)]
      let t = max(0, (y - a.y) / (b.y - a.y))
      func interpolate(_ av: CGFloat, _ bv: CGFloat, _ pv: CGFloat, _ nv: CGFloat) -> CGFloat {
        let m0 = (bv - pv) / (b.y - before.y) * (b.y - a.y)
        let m1 = (nv - av) / (after.y - a.y) * (b.y - a.y)
        return (2 * t * t * t - 3 * t * t + 1) * av + (t * t * t - 2 * t * t + t) * m0
          + (-2 * t * t * t + 3 * t * t) * bv + (t * t * t - t * t) * m1
      }
      return HumanSection(y: y,
        width: interpolate(a.width, b.width, before.width, after.width),
        depth: interpolate(a.depth, b.depth, before.depth, after.depth),
        center: interpolate(a.center, b.center, before.center, after.center))
    }
    return sections[sections.count - 1]
  }

  private func facialRelief(x: CGFloat, y: CGFloat) -> CGFloat {
    func bell(_ x: CGFloat, _ y: CGFloat) -> CGFloat { exp(-(x * x + y * y) * 2) }
    let bridge = 0.037 * bell(x / 0.038, (y + 0.035) / 0.15)
    let nose = 0.078 * bell(x / 0.050, (y + 0.165) / 0.046)
    let ala = 0.024 * bell((abs(x) - 0.043) / 0.030, (y + 0.185) / 0.029)
    let socket = -0.028 * bell((abs(x) - 0.142) / 0.094, (y - 0.022) / 0.062)
    let brow = 0.014 * bell((abs(x) - 0.143) / 0.102, (y - 0.106) / 0.042)
    let cheek = 0.018 * bell((abs(x) - 0.205) / 0.11, (y + 0.11) / 0.105)
    let muzzle = 0.010 * bell(x / 0.13, (y + 0.29) / 0.085)
    let chin = 0.018 * bell(x / 0.12, (y + 0.43) / 0.070)
    return bridge + nose + ala + socket + brow + cheek + muzzle + chin
  }

  private func faceDepth(x: CGFloat, y: CGFloat) -> CGFloat {
    let section = headSection(y)
    let fraction = min(0.999, abs(x) / max(0.001, section.width))
    return sqrt(1 - fraction * fraction) * section.depth + section.center + facialRelief(x: x, y: y)
  }

  private func buildRealisticFigure() {
    torso.position.y = 2.70
    figure.addChildNode(torso)
    buildNaturalDress()
    buildNaturalArms()
    head.position = SCNVector3(0, 1.91, 0)
    torso.addChildNode(head)
    // A continuous skull/face surface carries the orbit, nasal bridge, cheekbones and jaw.
    let rows = 100, columns = 144
    var vertices: [SCNVector3] = []
    var colors: [SIMD4<Float>] = []
    var indices: [Int32] = []
    for row in 0...rows {
      let y = -0.54 + CGFloat(row) / CGFloat(rows) * 1.115
      let section = headSection(y)
      for column in 0...columns {
        let angle = CGFloat(column) / CGFloat(columns) * .pi * 2
        let x = sin(angle) * section.width
        let forward = max(0, cos(angle))
        let z = cos(angle) * section.depth + section.center + facialRelief(x: x, y: y) * pow(forward, 4)
        vertices.append(SCNVector3(x, y, z))
        let cheek = exp(-pow((abs(x) - 0.21) / 0.09, 2) - pow((y + 0.12) / 0.11, 2)) * forward
        colors.append(SIMD4<Float>(1, Float(0.985 - cheek * 0.045), Float(0.97 - cheek * 0.045), 1))
      }
    }
    appendGridIndices(rows: rows, columns: columns, to: &indices)
    mesh(in: head, vertices: vertices, indices: indices, paint: NaturalPaint.skin, vertexColors: colors)
    for side: CGFloat in [-1, 1] {
      ellipsoid(in: head, at: SCNVector3(side * 0.326, -0.105, -0.012),
                size: SCNVector3(0.046, 0.088, 0.035), paint: NaturalPaint.skin)
      ellipsoid(in: head, at: SCNVector3(side * 0.338, -0.105, 0.012),
                size: SCNVector3(0.019, 0.050, 0.012), paint: NaturalPaint.ear)
      ellipsoid(in: head, at: SCNVector3(side * 0.327, -0.185, 0.022),
                size: SCNVector3(0.011, 0.013, 0.010), paint: Paint.gold)
      let nostrilX = side * 0.032
      ellipsoid(in: head, at: SCNVector3(nostrilX, -0.197, faceDepth(x: nostrilX, y: -0.197) + 0.001),
                size: SCNVector3(0.012, 0.0045, 0.003), paint: NaturalPaint.cavity)
      buildNaturalEye(side: side)
    }
    mouth.position = SCNVector3(0, -0.319, faceDepth(x: 0, y: -0.319) + 0.012)
    head.addChildNode(mouth)
    ellipsoid(in: mouth, at: SCNVector3(0, 0, 0),
              size: SCNVector3(0.095, 0.027, 0.005), paint: NaturalPaint.cavity)
    ellipsoid(in: mouth, at: SCNVector3(0, 0.009, 0.004),
              size: SCNVector3(0.066, 0.008, 0.002), paint: NaturalPaint.teeth)
    head.addChildNode(lowerLip)
    naturalLip(upper: true, parent: head)
    naturalLip(upper: false, parent: lowerLip)
    buildNaturalHair()
  }

  private func buildNaturalEye(side: CGFloat) {
    let center = side * 0.141
    let eye = SCNNode()
    head.addChildNode(eye)
    eyelids.append(eye)
    // Almond aperture follows the actual orbital surface; eye width is one fifth of the face.
    let rows = 12, columns = 32
    var vertices: [SCNVector3] = [], indices: [Int32] = []
    for row in 0...rows {
      let v = CGFloat(row) / CGFloat(rows)
      for col in 0...columns {
        let u = CGFloat(col) / CGFloat(columns) * 2 - 1
        let x = center + u * 0.073
        let arch = pow(max(0, 1 - u * u), 0.65)
        let low = 0.020 - arch * 0.021 + side * u * 0.004
        let high = 0.020 + arch * 0.030 + side * u * 0.004
        let y = low + (high - low) * v
        let z = faceDepth(x: x, y: y) + 0.004 + sin(v * .pi) * arch * 0.012
        vertices.append(SCNVector3(x, y, z))
      }
    }
    appendGridIndices(rows: rows, columns: columns, to: &indices)
    mesh(in: eye, vertices: vertices, indices: indices, paint: NaturalPaint.sclera, doubleSided: true)
    let z = faceDepth(x: center, y: 0.024) + 0.023
    ellipsoid(in: eye, at: SCNVector3(center, 0.025, z),
              size: SCNVector3(0.027, 0.027, 0.007), paint: NaturalPaint.irisRim)
    ellipsoid(in: eye, at: SCNVector3(center, 0.025, z + 0.004),
              size: SCNVector3(0.023, 0.023, 0.005), paint: NaturalPaint.iris)
    ellipsoid(in: eye, at: SCNVector3(center, 0.025, z + 0.008),
              size: SCNVector3(0.010, 0.011, 0.003), paint: NaturalPaint.pupil)
    ellipsoid(in: eye, at: SCNVector3(center - 0.007, 0.034, z + 0.012),
              size: SCNVector3(0.0035, 0.0035, 0.002), paint: Paint.eyeWhite)
    var upper: [SCNVector3] = [], lower: [SCNVector3] = [], crease: [SCNVector3] = []
    var lashes: [[SCNVector3]] = [], brows: [[SCNVector3]] = []
    for index in 0...28 {
      let u = CGFloat(index) / 28 * 2 - 1, x = center + u * 0.073
      let arch = pow(max(0, 1 - u * u), 0.65)
      let y = 0.020 + arch * 0.030 + side * u * 0.004
      upper.append(SCNVector3(x, y, faceDepth(x: x, y: y) + 0.012))
      let lowY = 0.020 - arch * 0.021 + side * u * 0.004
      lower.append(SCNVector3(x, lowY, faceDepth(x: x, y: lowY) + 0.006))
      crease.append(SCNVector3(x, y + arch * 0.014, faceDepth(x: x, y: y + arch * 0.014) + 0.004))
      if index > 2 && index < 27 {
        lashes.append([SCNVector3(x, y, faceDepth(x: x, y: y) + 0.012),
                       SCNVector3(x + side * 0.003, y + 0.006, faceDepth(x: x, y: y) + 0.016),
                       SCNVector3(x + side * 0.005, y + 0.009, faceDepth(x: x, y: y) + 0.014)])
      }
      let bx = center + u * 0.085
      let by = 0.108 + arch * 0.023 - side * u * 0.010
      brows.append([SCNVector3(bx, by - 0.003, faceDepth(x: bx, y: by) + 0.003),
                    SCNVector3(bx + side * 0.006, by + 0.007, faceDepth(x: bx, y: by) + 0.005),
                    SCNVector3(bx + side * 0.010, by + 0.008, faceDepth(x: bx, y: by) + 0.003)])
    }
    tube(in: head, points: upper, radius: 0.0035, paint: NaturalPaint.hairWarm)
    tube(in: head, points: lower, radius: 0.0025, paint: NaturalPaint.ear)
    tube(in: head, points: crease, radius: 0.0014, paint: NaturalPaint.ear)
    let browLine = (-8...8).map { step -> SCNVector3 in
      let u = CGFloat(step) / 8, x = center + u * 0.080
      let y = 0.111 + (1 - u * u) * 0.024 - side * u * 0.010
      return SCNVector3(x, y, faceDepth(x: x, y: y) + 0.003)
    }
    tube(in: head, points: browLine, radius: 0.0028, paint: NaturalPaint.hairWarm)
    strandBundle(in: head, curves: lashes, radius: 0.0010, paint: NaturalPaint.hair)
    strandBundle(in: head, curves: brows, radius: 0.0018, paint: NaturalPaint.hairWarm)
  }

  private func naturalLip(upper: Bool, parent: SCNNode) {
    var vertices: [SCNVector3] = [], indices: [Int32] = []
    for row in 0...6 {
      let v = CGFloat(row) / 6
      for col in 0...40 {
        let u = CGFloat(col) / 40 * 2 - 1, x = u * 0.103
        let inner = -0.319 + 0.002 * abs(u)
        let outside = upper
          ? -0.316 + 0.017 * exp(-pow((abs(u) - 0.27) / 0.38, 2)) - 0.002 * abs(u)
          : -0.340 + 0.023 * pow(abs(u), 1.6)
        let y = inner + (outside - inner) * v
        vertices.append(SCNVector3(x, y, faceDepth(x: x, y: y)
          + 0.007 + sin(v * .pi) * (1 - u * u) * 0.009))
      }
    }
    appendGridIndices(rows: 6, columns: 40, to: &indices)
    mesh(in: parent, vertices: vertices, indices: indices, paint: NaturalPaint.lip, doubleSided: true)
  }

  private func buildNaturalDress() {
    lathe(in: torso, rings: [Ring(y: -0.08, radius: 0.40), Ring(y: 0.17, radius: 0.41),
      Ring(y: 0.44, radius: 0.48), Ring(y: 0.72, radius: 0.56), Ring(y: 0.98, radius: 0.64),
      Ring(y: 1.09, radius: 0.63), Ring(y: 1.19, radius: 0.24)], depth: 0.58, paint: NaturalPaint.dress)
    lathe(in: torso, rings: [Ring(y: 1.12, radius: 0.17), Ring(y: 1.40, radius: 0.128),
                             Ring(y: 1.51, radius: 0.14)], depth: 0.92, paint: NaturalPaint.skin)
    lathe(in: torso, rings: [Ring(y: 1.13, radius: 0.185), Ring(y: 1.27, radius: 0.153)],
          depth: 0.94, paint: NaturalPaint.linen)
    torso.addChildNode(skirt)
    lathe(in: skirt, rings: [Ring(y: -2.72, radius: 0.94), Ring(y: -2.60, radius: 0.95),
      Ring(y: -2.10, radius: 0.84), Ring(y: -1.50, radius: 0.70), Ring(y: -0.80, radius: 0.53),
      Ring(y: -0.25, radius: 0.43), Ring(y: 0, radius: 0.40)],
      depth: 0.70, pleats: 24, paint: NaturalPaint.dress)
    for lower in [false, true] {
      let rows = 36, columns = 40
      var vertices: [SCNVector3] = [], indices: [Int32] = []
      for row in 0...rows {
        let t = CGFloat(row) / CGFloat(rows)
        let y = lower ? -t * 2.42 : 0.02 + t * 1.02
        let radius: CGFloat = lower ? 0.40 + t * 0.49 : 0.40 + t * 0.22
        let width: CGFloat = lower ? 0.29 + t * 0.32 : 0.27 + sin(t * .pi) * 0.025 - t * 0.06
        for column in 0...columns {
          let u = CGFloat(column) / CGFloat(columns) * 2 - 1
          let x = u * width
          let drape = sin(u * .pi * (lower ? 6 : 3) + t * 0.8) * (lower ? 0.010 : 0.001)
          let z = sqrt(max(0.05, 1 - pow(x / radius, 2))) * radius * (lower ? 0.70 : 0.58)
          vertices.append(SCNVector3(x, y + (lower ? 0.10 * pow(abs(u), 4) * t : 0), z + 0.025 + drape))
        }
      }
      appendGridIndices(rows: rows, columns: columns, to: &indices)
      mesh(in: lower ? skirt : torso, vertices: vertices, indices: indices,
           paint: NaturalPaint.linen, doubleSided: true)
    }
    // Fine seams, apron straps, a restrained neck ribbon and small covered buttons.
    for side: CGFloat in [-1, 1] {
      var seam: [SCNVector3] = []
      for step in 0...28 {
        let t = CGFloat(step) / 28, radius = 0.40 + t * 0.22
        let x = side * (0.27 + sin(t * .pi) * 0.025 - t * 0.06)
        let z = sqrt(1 - pow(x / radius, 2)) * radius * 0.58 + 0.032
        seam.append(SCNVector3(x, 0.02 + t * 1.02, z))
      }
      tube(in: torso, points: seam, radius: 0.004, paint: NaturalPaint.thread)
      for index in 0..<27 {
        let t = CGFloat(index) / 26, radius = 0.40 + t * 0.22
        let x = side * (0.28 + sin(t * .pi) * 0.025 - t * 0.06)
        let z = sqrt(1 - pow(x / radius, 2)) * radius * 0.58 + 0.025
        let loop = SCNTorus(ringRadius: 0.008, pipeRadius: 0.002)
        loop.ringSegmentCount = 8
        loop.pipeSegmentCount = 4
        loop.materials = [NaturalPaint.thread]
        let node = SCNNode(geometry: loop)
        node.position = SCNVector3(x, 0.02 + t * 1.02, z)
        node.eulerAngles.x = .pi / 2
        torso.addChildNode(node)
      }
      let collar = SCNNode()
      torso.addChildNode(collar)
      let corners = [SCNVector3(side * 0.04, 1.25, 0.175), SCNVector3(side * 0.28, 1.10, 0.34),
                     SCNVector3(side * 0.16, 0.88, 0.36), SCNVector3(side * 0.035, 1.05, 0.365)]
      mesh(in: collar, vertices: corners, indices: [0, 1, 2, 0, 2, 3],
           paint: NaturalPaint.thread, doubleSided: true)
    }
    ellipsoid(in: torso, at: SCNVector3(0, 0.005, 0),
              size: SCNVector3(0.415, 0.034, 0.258), paint: NaturalPaint.linen)
    bow(in: torso, at: SCNVector3(0, 1.13, 0.385), size: 0.065, paint: NaturalPaint.dress)
    for y: CGFloat in [0.76, 0.54, 0.32] {
      ellipsoid(in: torso, at: SCNVector3(0, y, (0.40 + y * 0.22) * 0.58 + 0.035),
                size: SCNVector3(0.008, 0.009, 0.004), paint: NaturalPaint.thread)
    }
  }

  private func buildNaturalArms() {
    for (side, arm, forearm) in [(CGFloat(-1), leftArm, leftForearm), (CGFloat(1), rightArm, rightForearm)] {
      arm.position = SCNVector3(side * 0.61, 1.04, 0)
      torso.addChildNode(arm)
      lathe(in: arm, rings: [Ring(y: -0.70, radius: 0.105), Ring(y: -0.55, radius: 0.114),
        Ring(y: -0.35, radius: 0.13), Ring(y: -0.16, radius: 0.162), Ring(y: -0.02, radius: 0.17),
        Ring(y: 0.09, radius: 0.135), Ring(y: 0.14, radius: 0.035)], depth: 1.04, paint: NaturalPaint.dress)
      forearm.position = SCNVector3(0, -0.66, 0)
      arm.addChildNode(forearm)
      lathe(in: forearm, rings: [Ring(y: -0.52, radius: 0.075), Ring(y: -0.39, radius: 0.085),
        Ring(y: -0.23, radius: 0.10), Ring(y: -0.07, radius: 0.106), Ring(y: 0.025, radius: 0.104)],
        depth: 1.05, paint: NaturalPaint.dress)
      lathe(in: forearm, rings: [Ring(y: -0.535, radius: 0.092), Ring(y: -0.46, radius: 0.097)],
            depth: 1.06, paint: NaturalPaint.linen)
      ellipsoid(in: forearm, at: SCNVector3(0, -0.62, 0),
                size: SCNVector3(0.074, 0.105, 0.041), paint: NaturalPaint.skin)
      for finger in 0..<4 {
        let x = CGFloat(finger) * 0.032 - 0.048
        ellipsoid(in: forearm, at: SCNVector3(x, -0.71 - (finger == 0 || finger == 3 ? 0 : 0.015), 0.008),
                  size: SCNVector3(0.017, 0.063, 0.022), paint: NaturalPaint.skin)
      }
      let thumb = ellipsoid(in: forearm, at: SCNVector3(side * -0.067, -0.625, 0.026),
                           size: SCNVector3(0.023, 0.060, 0.024), paint: NaturalPaint.skin)
      thumb.eulerAngles.z = -side * 0.50
    }
  }

  private func buildNaturalHair() {
    var vertices: [SCNVector3] = [], indices: [Int32] = []
    for row in 0...40 {
      for col in 0...100 {
        let angle = CGFloat(col) / 100 * .pi * 2
        let front = (cos(angle) + 1) / 2
        let end = 2.55 - pow(front, 2) * 1.43
        let phi = 0.015 + CGFloat(row) / 40 * end
        vertices.append(SCNVector3(sin(angle) * sin(phi) * 0.363,
                                  cos(phi) * 0.602 + 0.035,
                                  cos(angle) * sin(phi) * 0.313 - 0.045))
      }
    }
    appendGridIndices(rows: 40, columns: 100, to: &indices)
    mesh(in: head, vertices: vertices, indices: indices, paint: NaturalPaint.hair, doubleSided: true)
    ellipsoid(in: head, at: SCNVector3(0.05, -0.19, -0.32),
              size: SCNVector3(0.215, 0.225, 0.145), paint: NaturalPaint.hair)
    var dark: [[SCNVector3]] = [], highlights: [[SCNVector3]] = []
    for side: CGFloat in [-1, 1] {
      for index in 0..<120 {
        let t = CGFloat(index) / 119
        var curve: [SCNVector3] = []
        for sample in 0...34 {
          let q = CGFloat(sample) / 34
          let theta = side * pow(q, 0.80) * (1.25 + 0.55 * t)
          let phi = 0.07 + 0.92 * t + q * (1.65 - t * 0.30)
          curve.append(SCNVector3(sin(theta) * sin(phi) * 0.367,
                                 cos(phi) * 0.607 + 0.035,
                                 cos(theta) * sin(phi) * 0.317 - 0.045))
        }
        if index.isMultiple(of: 4) { highlights.append(curve) } else { dark.append(curve) }
      }
      // Narrow loose tresses retain volume; their fine tube strands carry the highlight.
      for index in 0..<10 {
        let t = CGFloat(index) / 9
        lock(in: head, points: [SCNVector3(side * (0.32 + t * 0.018), 0.19, 0.015 + t * 0.11),
                               SCNVector3(side * (0.355 + t * 0.025), -0.14, 0.08 + t * 0.04),
                               SCNVector3(side * (0.35 + t * 0.02), -0.48, 0.04 + t * 0.035),
                               SCNVector3(side * (0.28 + t * 0.04), -0.76, 0.02)],
             width: 0.023, paint: index.isMultiple(of: 3) ? NaturalPaint.hairWarm : NaturalPaint.hair)
      }
    }
    strandBundle(in: head, curves: dark, radius: 0.0015, paint: NaturalPaint.hairWarm)
    strandBundle(in: head, curves: highlights, radius: 0.0012, paint: NaturalPaint.hairFine)
    // A narrow pleated linen headband replaces the large cartoon headdress and bows.
    vertices = []; indices = []
    for row in 0...4 {
      let v = CGFloat(row) / 4
      for col in 0...80 {
        let angle = (0.18 + CGFloat(col) / 80 * 0.64) * .pi
        let ruffle = 0.008 * cos(angle * 32) * v
        let radius = 0.347 + v * 0.041 + ruffle
        vertices.append(SCNVector3(-cos(angle) * radius, 0.055 + sin(angle) * (0.59 + v * 0.05 + ruffle),
                                  -0.052 - v * 0.012))
      }
    }
    appendGridIndices(rows: 4, columns: 80, to: &indices)
    mesh(in: head, vertices: vertices, indices: indices, paint: NaturalPaint.thread, doubleSided: true)
  }

  private func strandBundle(in parent: SCNNode, curves: [[SCNVector3]], radius: CGFloat, paint: SCNMaterial) {
    var vertices: [SCNVector3] = [], indices: [Int32] = []
    let sides = 5
    for curve in curves where curve.count > 1 {
      let base = Int32(vertices.count)
      for (index, point) in curve.enumerated() {
        let taper = max(0.16, 1 - CGFloat(index) / CGFloat(curve.count) * 0.75)
        for side in 0...sides {
          let angle = CGFloat(side) / CGFloat(sides) * .pi * 2
          vertices.append(SCNVector3(point.x + cos(angle) * radius * taper, point.y,
                                    point.z + sin(angle) * radius * taper))
        }
      }
      var local: [Int32] = []
      appendGridIndices(rows: curve.count - 1, columns: sides, to: &local)
      indices.append(contentsOf: local.map { $0 + base })
    }
    mesh(in: parent, vertices: vertices, indices: indices, paint: paint, doubleSided: true)
  }

  private func buildLegs() {
    for side: CGFloat in [-1, 1] {
      let leg = SCNNode()
      leg.position = SCNVector3(side * 0.23, 0, 0)
      figure.addChildNode(leg)
      ellipsoid(in: leg, at: SCNVector3(0, 0.82, 0), size: SCNVector3(0.135, 0.69, 0.14), paint: Paint.stocking)
      ellipsoid(in: leg, at: SCNVector3(0, 0.20, 0.11), size: SCNVector3(0.18, 0.14, 0.32), paint: Paint.shoe)
      ellipsoid(in: leg, at: SCNVector3(0, 0.10, 0.10), size: SCNVector3(0.185, 0.04, 0.31), paint: Paint.ink)
      tube(in: leg, points: [SCNVector3(-0.14, 0.29, 0.17), SCNVector3(0, 0.33, 0.23),
                            SCNVector3(0.14, 0.29, 0.17)], radius: 0.027, paint: Paint.dressLight)
      ellipsoid(in: leg, at: SCNVector3(side * 0.125, 0.29, 0.19),
                size: SCNVector3(0.035, 0.028, 0.02), paint: Paint.gold)
    }
  }

  private func buildDress() {
    // Sculpted fitted bodice, modest high collar, and fluted bell skirt.
    lathe(in: torso, rings: [
      Ring(y: -0.12, radius: 0.38), Ring(y: 0.10, radius: 0.36),
      Ring(y: 0.44, radius: 0.48), Ring(y: 0.69, radius: 0.52),
      Ring(y: 0.79, radius: 0.40), Ring(y: 0.86, radius: 0.20)
    ], depth: 0.64, paint: Paint.dress)
    ellipsoid(in: torso, at: SCNVector3(0, 0.98, 0), size: SCNVector3(0.16, 0.22, 0.15), paint: Paint.skin)
    ellipsoid(in: torso, at: SCNVector3(0, 0.84, 0.02), size: SCNVector3(0.23, 0.07, 0.21), paint: Paint.white)
    for side: CGFloat in [-1, 1] {
      let collar = ellipsoid(in: torso, at: SCNVector3(side * 0.16, 0.73, 0.295),
                            size: SCNVector3(0.17, 0.16, 0.045), paint: Paint.lace)
      collar.eulerAngles.z = side * 0.48
    }
    skirt.position.y = -0.03
    torso.addChildNode(skirt)
    lathe(in: skirt, rings: [
      Ring(y: -1.21, radius: 0.92), Ring(y: -1.12, radius: 0.98),
      Ring(y: -0.88, radius: 0.88), Ring(y: -0.51, radius: 0.68),
      Ring(y: -0.16, radius: 0.44), Ring(y: 0, radius: 0.37)
    ], depth: 0.78, pleats: 14, paint: Paint.dress)
    lathe(in: skirt, rings: [Ring(y: -1.25, radius: 0.92), Ring(y: -1.18, radius: 0.96)],
          depth: 0.78, pleats: 14, paint: Paint.white)
    for index in 0..<42 {
      let angle = CGFloat(index) * .pi * 2 / 42
      ellipsoid(in: skirt, at: SCNVector3(sin(angle) * 0.94, -1.24, cos(angle) * 0.735),
                size: SCNVector3(0.050, 0.055, 0.038), paint: Paint.lace)
    }
    // Apron is a curved, thick, pleated surface following the front of the dress.
    apron()
    ellipsoid(in: torso, at: SCNVector3(0, 0.36, 0.315),
              size: SCNVector3(0.29, 0.36, 0.065), paint: Paint.white)
    for side: CGFloat in [-1, 1] {
      let strap = ellipsoid(in: torso, at: SCNVector3(side * 0.30, 0.49, 0.29),
                           size: SCNVector3(0.065, 0.40, 0.048), paint: Paint.lace)
      strap.eulerAngles.z = side * -0.16
      for index in 0..<8 {
        ellipsoid(in: torso, at: SCNVector3(side * (0.35 + CGFloat(index) * 0.007),
                                          0.20 + CGFloat(index) * 0.077, 0.29),
                  size: SCNVector3(0.041, 0.052, 0.039), paint: Paint.lace)
      }
    }
    ellipsoid(in: torso, at: SCNVector3(0, -0.01, 0.03),
              size: SCNVector3(0.41, 0.075, 0.34), paint: Paint.white)
    bow(in: torso, at: SCNVector3(0, 0.66, 0.39), size: 0.17, paint: Paint.ribbon)
    ellipsoid(in: torso, at: SCNVector3(0, 0.65, 0.445),
              size: SCNVector3(0.042, 0.053, 0.024), paint: Paint.gold)
    bow(in: torso, at: SCNVector3(0.43, -0.02, -0.20), size: 0.20, paint: Paint.white)
    for y: CGFloat in [0.18, 0.34, 0.49] {
      ellipsoid(in: torso, at: SCNVector3(0, y, 0.385),
                size: SCNVector3(0.021, 0.021, 0.012), paint: Paint.gold)
    }
  }

  private func apron() {
    let rows = 12
    let columns = 28
    var vertices: [SCNVector3] = []
    var indices: [Int32] = []
    for row in 0...rows {
      let t = CGFloat(row) / CGFloat(rows)
      for col in 0...columns {
        let u = CGFloat(col) / CGFloat(columns) * 2 - 1
        let angle = u * (0.75 + t * 0.08)
        let bottomCurve = 0.15 * pow(abs(u), 3) * pow(t, 5)
        let pleat = 0.013 * cos(u * .pi * 7) * t
        let y = -0.03 - t * 1.13 + bottomCurve
        let radius = skirtRadius(at: y) * (1 + 0.026 * cos(angle * 14))
        vertices.append(SCNVector3(sin(angle) * (radius + 0.03), y,
                                  cos(angle) * (radius * 0.78 + 0.07) + pleat))
      }
    }
    appendGridIndices(rows: rows, columns: columns, to: &indices)
    mesh(in: skirt, vertices: vertices, indices: indices, paint: Paint.white, doubleSided: true)
    for index in 0...22 {
      let u = CGFloat(index) / 22 * 2 - 1
      let angle = u * 0.83
      let y = -1.16 + 0.15 * pow(abs(u), 3)
      let radius = skirtRadius(at: y) * (1 + 0.026 * cos(angle * 14))
      ellipsoid(in: skirt, at: SCNVector3(sin(angle) * (radius + 0.03), y,
                                        cos(angle) * (radius * 0.78 + 0.08)),
                size: SCNVector3(0.044, 0.052, 0.036), paint: Paint.lace)
    }
    for side: CGFloat in [-1, 1] {
      var points: [SCNVector3] = []
      for row in 0...12 {
        let t = CGFloat(row) / 12
        let angle = side * (0.75 + t * 0.08)
        let y = -0.03 - t * 0.98
        let radius = skirtRadius(at: y) * (1 + 0.026 * cos(angle * 14))
        points.append(SCNVector3(sin(angle) * (radius + 0.03), y,
                                 cos(angle) * (radius * 0.78 + 0.085)))
      }
      tube(in: skirt, points: points, radius: 0.018, paint: Paint.lace)
    }
  }

  private func skirtRadius(at y: CGFloat) -> CGFloat {
    let profile: [(CGFloat, CGFloat)] = [(-1.21, 0.92), (-1.12, 0.98), (-0.88, 0.88),
                                        (-0.51, 0.68), (-0.16, 0.44), (0, 0.37)]
    for index in 0..<(profile.count - 1) {
      let (lowY, lowRadius) = profile[index]
      let (highY, highRadius) = profile[index + 1]
      if y <= highY {
        let fraction = max(0, (y - lowY) / (highY - lowY))
        return lowRadius + (highRadius - lowRadius) * fraction
      }
    }
    return 0.37
  }

  private func buildArms() {
    for (side, arm, forearm) in [(CGFloat(-1), leftArm, leftForearm), (CGFloat(1), rightArm, rightForearm)] {
      arm.position = SCNVector3(side * 0.48, 0.65, 0)
      torso.addChildNode(arm)
      let sleeve = ellipsoid(in: arm, at: SCNVector3(side * 0.05, -0.12, 0),
                            size: SCNVector3(0.25, 0.29, 0.25), paint: Paint.dress)
      sleeve.eulerAngles.z = side * 0.20
      ellipsoid(in: arm, at: SCNVector3(side * 0.075, -0.34, 0),
                size: SCNVector3(0.17, 0.07, 0.17), paint: Paint.white)
      ellipsoid(in: arm, at: SCNVector3(side * 0.09, -0.48, 0),
                size: SCNVector3(0.105, 0.26, 0.11), paint: Paint.skin)
      forearm.position = SCNVector3(side * 0.09, -0.67, 0)
      arm.addChildNode(forearm)
      ellipsoid(in: forearm, at: SCNVector3(0, -0.23, 0),
                size: SCNVector3(0.087, 0.27, 0.092), paint: Paint.skin)
      ellipsoid(in: forearm, at: SCNVector3(0, -0.43, 0),
                size: SCNVector3(0.115, 0.064, 0.11), paint: Paint.lace)
      let hand = SCNNode()
      hand.position = SCNVector3(0, -0.55, 0.015)
      forearm.addChildNode(hand)
      ellipsoid(in: hand, at: SCNVector3(0, -0.045, 0),
                size: SCNVector3(0.095, 0.13, 0.055), paint: Paint.skin)
      for finger in 0..<4 {
        ellipsoid(in: hand, at: SCNVector3(CGFloat(finger) * 0.040 - 0.060,
                                         -0.14 - (finger == 0 || finger == 3 ? 0 : 0.025), 0.006),
                  size: SCNVector3(0.023, 0.078, 0.028), paint: Paint.skin)
      }
      let thumb = ellipsoid(in: hand, at: SCNVector3(side * -0.095, -0.045, 0.03),
                           size: SCNVector3(0.036, 0.080, 0.034), paint: Paint.skin)
      thumb.eulerAngles.z = side * -0.5
    }
  }

  private func buildHead() {
    // Slightly elongated face and body proportions establish an adult character.
    ellipsoid(in: head, at: SCNVector3(0, 0.03, -0.07),
              size: SCNVector3(0.48, 0.57, 0.40), paint: Paint.hair)
    ellipsoid(in: head, at: SCNVector3(0, -0.045, 0.09),
              size: SCNVector3(0.40, 0.49, 0.345), paint: Paint.skin)
    ellipsoid(in: head, at: SCNVector3(0, -0.30, 0.11),
              size: SCNVector3(0.275, 0.23, 0.27), paint: Paint.skin)
    for side: CGFloat in [-1, 1] {
      ellipsoid(in: head, at: SCNVector3(side * 0.395, -0.13, 0.045),
                size: SCNVector3(0.074, 0.12, 0.065), paint: Paint.skin)
      ellipsoid(in: head, at: SCNVector3(side * 0.39, -0.24, 0.105),
                size: SCNVector3(0.025, 0.037, 0.022), paint: Paint.gold)
      // Each eye is a convex assembly: sclera, iris, pupil, limbal ring and catchlight.
      let eye = SCNNode()
      eye.position = SCNVector3(side * 0.178, -0.065, 0.383)
      eye.eulerAngles.y = side * 0.13
      head.addChildNode(eye)
      eyelids.append(eye)
      ellipsoid(in: eye, at: SCNVector3(0, 0, 0),
                size: SCNVector3(0.131, 0.086, 0.047), paint: Paint.eyeWhite)
      ellipsoid(in: eye, at: SCNVector3(-side * 0.008, -0.003, 0.039),
                size: SCNVector3(0.065, 0.079, 0.025), paint: Paint.ink)
      ellipsoid(in: eye, at: SCNVector3(-side * 0.008, -0.006, 0.053),
                size: SCNVector3(0.052, 0.065, 0.016), paint: Paint.iris)
      ellipsoid(in: eye, at: SCNVector3(-side * 0.008, -0.032, 0.065),
                size: SCNVector3(0.040, 0.027, 0.009), paint: Paint.irisLight)
      ellipsoid(in: eye, at: SCNVector3(-side * 0.008, 0.002, 0.068),
                size: SCNVector3(0.024, 0.049, 0.011), paint: Paint.ink)
      ellipsoid(in: eye, at: SCNVector3(-0.023, 0.030, 0.080),
                size: SCNVector3(0.022, 0.024, 0.009), paint: Paint.eyeWhite)
      ellipsoid(in: eye, at: SCNVector3(0.022, -0.026, 0.078),
                size: SCNVector3(0.010, 0.012, 0.006), paint: Paint.eyeWhite)
      tube(in: eye, points: [SCNVector3(-0.13, 0.012, 0.018), SCNVector3(-0.075, 0.074, 0.035),
                            SCNVector3(0.015, 0.085, 0.039), SCNVector3(0.105, 0.047, 0.028),
                            SCNVector3(0.145, 0.065, 0.016)], radius: 0.016, paint: Paint.ink)
      tube(in: head, points: [SCNVector3(side * 0.078, 0.10, 0.378),
                             SCNVector3(side * 0.175, 0.132, 0.367),
                             SCNVector3(side * 0.270, 0.102, 0.337)], radius: 0.017, paint: Paint.hairLight)
      ellipsoid(in: head, at: SCNVector3(side * 0.265, -0.20, 0.351),
                size: SCNVector3(0.077, 0.025, 0.012), paint: Paint.blush)
    }
    ellipsoid(in: head, at: SCNVector3(0, -0.17, 0.425),
              size: SCNVector3(0.040, 0.068, 0.052), paint: Paint.skin)
    mouth.position = SCNVector3(0, -0.309, 0.389)
    head.addChildNode(mouth)
    ellipsoid(in: mouth, at: SCNVector3(0, 0, 0),
              size: SCNVector3(0.074, 0.062, 0.013), paint: Paint.mouth)
    ellipsoid(in: mouth, at: SCNVector3(0, -0.030, 0.012),
              size: SCNVector3(0.041, 0.017, 0.008), paint: Paint.blush)
    tube(in: head, points: [SCNVector3(-0.075, -0.304, 0.391), SCNVector3(0, -0.320, 0.405),
                           SCNVector3(0.075, -0.304, 0.391)], radius: 0.011, paint: Paint.lip)
    buildHair()
    buildHeaddress()
  }

  private func buildHair() {
    // Swept sculptural locks have a lenticular cross-section, tapered tips and real volume.
    for index in 0..<9 {
      let t = CGFloat(index) / 8
      let x = -0.40 + t * 0.80
      lock(in: head, points: [SCNVector3(x * 0.65, 0.51, -0.005),
                             SCNVector3(x * 0.92 - 0.015, 0.38, 0.30),
                             SCNVector3(x + 0.06, 0.20 + 0.06 * cos(t * .pi), 0.397),
                             SCNVector3(x + 0.075, 0.065 + abs(x) * 0.18, 0.37)],
           width: 0.10, paint: index.isMultiple(of: 3) ? Paint.hairLight : Paint.hair)
    }
    for side: CGFloat in [-1, 1] {
      let tip = SCNNode()
      head.addChildNode(tip)
      hairTips.append(tip)
      lock(in: tip, points: [SCNVector3(side * 0.35, 0.35, 0.08),
                            SCNVector3(side * 0.46, 0.02, 0.18),
                            SCNVector3(side * 0.45, -0.35, 0.19),
                            SCNVector3(side * 0.37, -0.63, 0.20)], width: 0.12, paint: Paint.hair)
      for index in 0..<3 {
        let x = side * (0.27 + CGFloat(index) * 0.11)
        lock(in: head, points: [SCNVector3(x, 0.10, -0.22), SCNVector3(x * 1.20, -0.30, -0.26),
                               SCNVector3(x * 1.22, -0.75, -0.17), SCNVector3(x * 0.90, -1.02, -0.05)],
             width: 0.14, paint: index == 1 ? Paint.hairLight : Paint.hair)
      }
    }
    // Low, neatly gathered bun remains visible in the three-quarter silhouette.
    ellipsoid(in: head, at: SCNVector3(0.31, -0.16, -0.31),
              size: SCNVector3(0.27, 0.30, 0.21), paint: Paint.hair)
    bow(in: head, at: SCNVector3(0.46, -0.31, -0.13), size: 0.14, paint: Paint.ribbon)
  }

  private func buildHeaddress() {
    var band: [SCNVector3] = []
    for index in 0...24 {
      let angle = CGFloat(index) / 24 * .pi
      band.append(SCNVector3(-cos(angle) * 0.47, sin(angle) * 0.53 + 0.045, 0.035))
    }
    tube(in: head, points: band, radius: 0.051, paint: Paint.white)
    for index in 0...14 {
      let angle = CGFloat(index) / 14 * .pi
      let petal = ellipsoid(in: head, at: SCNVector3(-cos(angle) * 0.49, sin(angle) * 0.56 + 0.065, 0.025),
                           size: SCNVector3(0.071, 0.100, 0.047), paint: Paint.lace)
      petal.eulerAngles.z = .pi / 2 - angle
    }
    for side: CGFloat in [-1, 1] {
      bow(in: head, at: SCNVector3(side * 0.45, 0.065, 0.12), size: 0.105, paint: Paint.ribbon)
    }
  }

  @discardableResult
  private func ellipsoid(in parent: SCNNode, at position: SCNVector3,
                         size: SCNVector3, paint: SCNMaterial) -> SCNNode {
    let shape = SCNSphere(radius: 1)
    shape.segmentCount = 24
    shape.materials = [paint]
    let node = SCNNode(geometry: shape)
    node.position = position
    node.scale = size
    parent.addChildNode(node)
    return node
  }

  private func bow(in parent: SCNNode, at position: SCNVector3, size: CGFloat, paint: SCNMaterial) {
    let bow = SCNNode()
    bow.position = position
    parent.addChildNode(bow)
    for side: CGFloat in [-1, 1] {
      let loop = ellipsoid(in: bow, at: SCNVector3(side * size * 0.66, 0, 0),
                           size: SCNVector3(size * 0.76, size * 0.48, size * 0.25), paint: paint)
      loop.eulerAngles.z = side * 0.30
      let tail = ellipsoid(in: bow, at: SCNVector3(side * size * 0.40, -size * 0.67, -0.01),
                           size: SCNVector3(size * 0.24, size * 0.62, size * 0.13), paint: paint)
      tail.eulerAngles.z = side * -0.30
    }
    ellipsoid(in: bow, at: SCNVector3(0, 0, 0.028),
              size: SCNVector3(size * 0.28, size * 0.30, size * 0.32), paint: paint)
  }

  private struct Ring {
    let y: CGFloat
    let radius: CGFloat
  }

  private func lathe(in parent: SCNNode, rings: [Ring], depth: CGFloat,
                     pleats: Int = 0, paint: SCNMaterial) {
    let columns = 84
    var vertices: [SCNVector3] = []
    var indices: [Int32] = []
    for ring in rings {
      for index in 0...columns {
        let angle = CGFloat(index) / CGFloat(columns) * .pi * 2
        let fold: CGFloat = pleats > 0 ? 1 + 0.026 * cos(angle * CGFloat(pleats)) : 1
        vertices.append(SCNVector3(sin(angle) * ring.radius * fold, ring.y,
                                  cos(angle) * ring.radius * depth * fold))
      }
    }
    appendGridIndices(rows: rings.count - 1, columns: columns, to: &indices)
    mesh(in: parent, vertices: vertices, indices: indices, paint: paint, doubleSided: true)
  }

  private func appendGridIndices(rows: Int, columns: Int, to indices: inout [Int32]) {
    for row in 0..<rows {
      for column in 0..<columns {
        let a = Int32(row * (columns + 1) + column)
        let b = a + Int32(columns + 1)
        indices.append(contentsOf: [a, a + 1, b, a + 1, b + 1, b])
      }
    }
  }

  private func mesh(in parent: SCNNode, vertices: [SCNVector3], indices: [Int32],
                    paint: SCNMaterial, doubleSided: Bool = false, vertexColors: [SIMD4<Float>]? = nil) {
    // Area-weighted normals keep pleats soft while retaining a clearly sculpted silhouette.
    var normals = [SCNVector3](repeating: SCNVector3Zero, count: vertices.count)
    for triangle in stride(from: 0, to: indices.count, by: 3) {
      let a = Int(indices[triangle]), b = Int(indices[triangle + 1]), c = Int(indices[triangle + 2])
      let u = SCNVector3(vertices[b].x - vertices[a].x, vertices[b].y - vertices[a].y, vertices[b].z - vertices[a].z)
      let v = SCNVector3(vertices[c].x - vertices[a].x, vertices[c].y - vertices[a].y, vertices[c].z - vertices[a].z)
      let normal = SCNVector3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
      for index in [a, b, c] {
        normals[index] = SCNVector3(normals[index].x + normal.x, normals[index].y + normal.y, normals[index].z + normal.z)
      }
    }
    for index in normals.indices {
      let n = normals[index]
      let length = max(0.00001, sqrt(n.x * n.x + n.y * n.y + n.z * n.z))
      normals[index] = SCNVector3(n.x / length, n.y / length, n.z / length)
    }
    let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
    var sources = [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)]
    if let vertexColors {
      let data = vertexColors.withUnsafeBytes { Data($0) }
      sources.append(SCNGeometrySource(data: data, semantic: .color, vectorCount: vertexColors.count,
        usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
        dataOffset: 0, dataStride: MemoryLayout<SIMD4<Float>>.stride))
    }
    let geometry = SCNGeometry(sources: sources, elements: [element])
    let surface = paint.copy() as? SCNMaterial ?? paint
    surface.isDoubleSided = doubleSided
    geometry.materials = [surface]
    parent.addChildNode(SCNNode(geometry: geometry))
  }

  private func tube(in parent: SCNNode, points: [SCNVector3], radius: CGFloat, paint: SCNMaterial) {
    guard points.count > 1 else { return }
    for index in 0..<(points.count - 1) {
      let a = points[index], b = points[index + 1]
      let delta = SCNVector3(b.x - a.x, b.y - a.y, b.z - a.z)
      let length = sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z)
      guard length > 0.0001 else { continue }
      let cylinder = SCNCylinder(radius: radius, height: CGFloat(length))
      cylinder.radialSegmentCount = 10
      cylinder.materials = [paint]
      let node = SCNNode(geometry: cylinder)
      node.position = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
      node.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0),
                                       to: SIMD3<Float>(Float(delta.x / length), Float(delta.y / length), Float(delta.z / length)))
      parent.addChildNode(node)
    }
  }

  private func lock(in parent: SCNNode, points: [SCNVector3], width: CGFloat, paint: SCNMaterial) {
    guard points.count == 4 else { return }
    let rows = 16, columns = 10
    var vertices: [SCNVector3] = []
    var indices: [Int32] = []
    for row in 0...rows {
      let t = CGFloat(row) / CGFloat(rows), s = 1 - t
      let center = SCNVector3(
        s * s * s * points[0].x + 3 * s * s * t * points[1].x + 3 * s * t * t * points[2].x + t * t * t * points[3].x,
        s * s * s * points[0].y + 3 * s * s * t * points[1].y + 3 * s * t * t * points[2].y + t * t * t * points[3].y,
        s * s * s * points[0].z + 3 * s * s * t * points[1].z + 3 * s * t * t * points[2].z + t * t * t * points[3].z)
      let taper = max(0.025, pow(1 - t, 0.45))
      for column in 0...columns {
        let angle = CGFloat(column) / CGFloat(columns) * .pi * 2
        vertices.append(SCNVector3(center.x + cos(angle) * width * taper, center.y,
                                  center.z + sin(angle) * width * 0.48 * taper))
      }
    }
    appendGridIndices(rows: rows, columns: columns, to: &indices)
    mesh(in: parent, vertices: vertices, indices: indices, paint: paint, doubleSided: true)
  }
}
