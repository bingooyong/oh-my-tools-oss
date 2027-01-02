import AppKit
import SceneKit

/// A small, front-facing bust rig for the Xingli atlas. One model unit is one texel at rest.
/// Rings run around the skull, neck and shoulders. The face is split at the lip seam, with
/// a recessed oral cavity. The single camera texture limits the useful range of head turns.
@MainActor
final class CompanionStudio {
  let root = SCNNode()
  private let head = SCNNode()
  private let skin = SCNMaterial()
  private var muscles: [SCNMorpher] = []

  init?() {
    guard let image = NSImage(named: "Xingli")?.cgImage(
      forProposedRect: nil, context: nil, hints: nil)
    else { return nil }
    skin.lightingModel = .lambert
    skin.diffuse.contents = image
    skin.diffuse.minificationFilter = .linear
    skin.diffuse.magnificationFilter = .linear
    skin.diffuse.mipFilter = .linear
    skin.isDoubleSided = true
    skin.blendMode = .alpha
    root.addChildNode(head)
    buildBody()
    buildChignon()
    buildHead()
    buildMouth()
  }

  func pose(phase p: CGFloat, active: Bool, lips: CompanionLipSync, turn: CGFloat) {
    // Limit rotation to those views covered by the portrait. The shoulders lag the head.
    let look = 0.21 * sin(p - 0.24 * sin(2 * p)) - 0.037 * (1 - cos(p))
    let yaw = look * (1 - abs(turn)) + (turn > 0 ? 0.245 : 0.335) * turn
    root.position.y = 2.2 * sin(p)
    root.eulerAngles.y = 0.32 * yaw - 0.034 * sin(2 * p)
    head.eulerAngles = SCNVector3(
      0.051 * sin(2 * p) - 0.022 * sin(3 * p), yaw - root.eulerAngles.y,
      0.045 * sin(p) + 0.028 * sin(2 * p))
    let blink: CGFloat = active ? pow(max(0, cos(p - 3.55)), 155) : 0
    for muscle in muscles {
      muscle.setWeight(CGFloat(lips.open), forTargetAt: 0)
      muscle.setWeight(CGFloat(lips.round), forTargetAt: 1)
      muscle.setWeight(CGFloat(lips.spread), forTargetAt: 2)
      muscle.setWeight(blink, forTargetAt: 3)
    }
  }

  private struct Vertex {
    let point: SCNVector3
    var uv: CGPoint
    var jaw = SCNVector3Zero
    var purse = SCNVector3Zero
    var smile = SCNVector3Zero
    var lid = SCNVector3Zero

    init(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat, textureY: CGFloat? = nil) {
      point = SCNVector3(x - 265, 225 - y, z)
      uv = CGPoint(x: (180 + x) / 885, y: (textureY ?? y) / 1778)
    }
  }

  private func surface(
    _ parent: SCNNode, _ material: SCNMaterial, columns: Int, rows: Int, split: Int? = nil,
    vertex: (Int, Int) -> Vertex
  ) {
    var vertices: [Vertex] = []
    var indices: [Int32] = []
    for row in 0..<rows {
      for col in 0..<columns {
        let n = Int32(vertices.count)
        vertices.append(vertex(col, row))
        if col > 0 && row > 0 && row != split {
          let above = n - Int32(columns)
          indices += [above - 1, n - 1, n, above - 1, n, above]
        }
      }
    }
    let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
    // Area weighted normals from the actual curved surface. Keep the two lip margins separate.
    var sums = Array(repeating: SIMD3<Float>.zero, count: vertices.count)
    let positions = vertices.map { SIMD3<Float>($0.point) }
    for i in stride(from: 0, to: indices.count, by: 3) {
      let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
      let normal = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
      sums[a] += normal
      sums[b] += normal
      sums[c] += normal
    }
    // Soften the transitions between fitted cross-sections, including the jaw hinge.
    if material === skin {
      for _ in 0..<4 {
        let previous = sums
        for row in 1..<(rows - 1) {
          for col in 1..<(columns - 1) {
            let i = row * columns + col
            sums[i] = (previous[i - columns] + previous[i + columns] + previous[i - 1]
              + previous[i + 1] + 2 * previous[i]) / 6
          }
        }
      }
    }
    let normals = sums.map { v in
      SCNVector3(simd_length_squared(v) > 1e-10 ? simd_normalize(v) : SIMD3<Float>(0, 0, 1))
    }
    let mesh = SCNGeometry(sources: [
      SCNGeometrySource(normals: normals),
      SCNGeometrySource(vertices: vertices.map(\.point)),
      SCNGeometrySource(textureCoordinates: vertices.map(\.uv)),
    ], elements: [element])
    mesh.firstMaterial = material
    let node = SCNNode(geometry: mesh)
    if parent === head {
      let muscle = SCNMorpher()
      muscle.calculationMode = .additive
      let targets: [KeyPath<Vertex, SCNVector3>] = [\.jaw, \.purse, \.smile, \.lid]
      muscle.targets = targets.map { key in
        let points = vertices.map { $0[keyPath: key] }
        return SCNGeometry(sources: [
          SCNGeometrySource(vertices: points),
          SCNGeometrySource(normals: Array(repeating: SCNVector3Zero, count: points.count)),
        ], elements: [element])
      }
      node.morpher = muscle
      muscles.append(muscle)
    }
    parent.addChildNode(node)
  }

  /// Cross-sections in atlas coordinates, with independently fitted sagittal radii.
  private typealias Ring = (y: CGFloat, left: CGFloat, right: CGFloat, depth: CGFloat)

  private func section(_ rings: [Ring], at y: CGFloat) -> Ring {
    for (a, b) in zip(rings, rings.dropFirst()) where y <= b.y {
      let t = (y - a.y) / (b.y - a.y)
      return (y, a.left + t * (b.left - a.left), a.right + t * (b.right - a.right),
        a.depth + t * (b.depth - a.depth))
    }
    return rings[rings.count - 1]
  }

  private func buildBody() {
    let neck: [Ring] = [
      (218, 241, 312, 36), (258, 231, 322, 45), (276, 231, 323, 48),
      (284, 222, 338, 53), (311, 214, 342, 58), (324, 196, 350, 68),
      (330, 165, 365, 72), (334, 115, 377, 75), (342, 100, 397, 79),
      (348, 94, 440, 82), (369, 86, 464, 88), (420, 62, 489, 100),
      (490, 38, 510, 125),
    ]
    surface(root, skin, columns: 97, rows: 137) { col, row in
      let y = 218 + CGFloat(row) * 2
      let ring = section(neck, at: y)
      let theta = CGFloat(col) * .pi / 48 - .pi
      let x = ring.left + (ring.right - ring.left) * (1 + sin(theta)) / 2
      // Continue shaded skin behind the mandible to prevent a duplicate chin when nodding.
      let underChin = max(0, 281 - 0.006 * pow(x - 284, 2) - y)
      return Vertex(x, y, ring.depth * cos(theta) - 13, textureY: y + underChin)
    }
  }

  // A separate volume behind the ear. Its silhouette slides behind the neck when turning.
  private func buildChignon() {
    let knot = SCNNode()
    head.addChildNode(knot)
    surface(knot, skin, columns: 65, rows: 41) { col, row in
      let latitude = CGFloat(row - 20) * .pi / 40
      let angle = CGFloat(col - 32) * .pi / 32
      let u = cos(latitude) * sin(angle)
      let v = sin(latitude)
      var point = Vertex(196 + 49 * u + 10 * v, 207 + 53 * v, -50 + 48 * cos(latitude) * cos(angle))
      point.uv = CGPoint(x: (368 + u * 12 + 6 * v) / 885, y: (233 + 15 * v) / 1778)
      return point
    }
  }

  private func buildHead() {
    let skull: [Ring] = [
      (4, 257, 258, 3), (10, 251, 267, 24), (20, 213, 297, 49), (26, 202, 307, 61),
      (52, 169, 344, 83), (91, 147, 358, 101), (118, 149, 357, 108),
      (145, 161, 356, 111), (173, 165, 353, 107), (192, 176, 347, 104),
      (203, 184, 345, 101), (216, 198, 342, 96), (224, 207, 339, 93),
      (230, 215, 337, 90), (238, 219, 334, 85), (248, 224, 329, 76),
      (255, 231, 325, 68), (260, 235, 320, 62), (266, 242, 314, 54),
      (275, 262, 303, 36), (280, 280, 288, 9), (281, 284, 284, 0),
    ]
    // Give each eye and the jaws enough loops to close without moving the hairline.
    let rows = Array(stride(from: 4, to: 150, by: 3)) + Array(150...239) + Array(239...281)
    let seam = rows.firstIndex(of: 239)!
    surface(head, skin, columns: 241, rows: rows.count, split: seam + 1) { col, row in
      let y = CGFloat(rows[row])
      let ring = section(skull, at: y)
      let theta = CGFloat(col - 120) * .pi / 120
      let x = ring.left + (ring.right - ring.left) * (1 + sin(theta)) / 2
      let front = max(0, cos(theta))
      // Ease the transition to the jaw so there is no horizontal crease across both cheeks.
      let center = 0.5 * (y - 221 + sqrt(pow(y - 221, 2) + 225))
      var z = center + ring.depth * cos(theta)
      guard front > 0 else { return Vertex(x, y, z) }
      let m = (x - 288) / 28
      let lipLine = max(-10, min(3, 1.5 - 4.2 * m - 4.6 * m * m))
      let lipZone = max(0, min(1, (1.5 - abs(m)) * 2))
      let v = y + lipLine * exp(-pow((y - 239) / 13, 2)) * lipZone
      func bulge(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGFloat {
        let u = (x - cx) / w
        let t = (v - cy) / h
        return exp(-u * u - t * t)
      }
      let bridge = 12 * bulge(281, 192, 13, 29) + 17 * bulge(287, 214, 16, 11)
      let cheeks = 8 * bulge(242, 207, 27, 21) + 9 * bulge(322, 198, 23, 24)
      let sockets = 8 * bulge(249, 178, 22, 12) + 8 * bulge(311, 169, 21, 12)
      let chin = 8 * bulge(286, 263, 29, 19)
      let lips = 8 * bulge(288, 240, 33, 13)
      z += min(1, front * 3) * (bridge + cheeks + chin + lips - sockets)
      var point = Vertex(x, v, z)
      let influence = bulge(288, 239, 34, 17)
      let jaw = bulge(286, 260, 47, 33)
      let rim = pow(max(0, 1 - m * m), 1.3) * max(0, 1 - abs(y - 239) / 21)
      let lower = row > seam
      let drop = 5 * jaw * min(1, max(0, (y - 239) / 18)) + (lower ? 9 : -2) * rim
      point.jaw = SCNVector3(drop * 0.09, -drop, -0.34 * drop)
      point.purse = SCNVector3(-12 * m * influence, -5 * m * m * influence, 5 * influence)
      point.smile = SCNVector3(6 * m * influence, 2 * abs(m) * influence, -influence)
      let left = x < 280
      let dx = x - (left ? 249 : 311)
      let dy = v - (left ? 178 : 169) + dx * (left ? -0.035 : 0.26)
      let eyelid = max(0, min(1, (22 - abs(dx)) / 5))
      // Keep the dark upper lash margin visible at full closure while the cornea disappears.
      let upper = -5 + 0.015 * dx * dx
      let lash = min(1, max(0, (upper - dy + 0.6) / 2.4))
      let closure = max(0, 4 - 0.011 * dx * dx) - 3.2 * lash
      let weight = max(0, min(1, (18 - abs(dy)) / 10))
      point.lid = SCNVector3(0, (dy - closure) * eyelid * weight, eyelid * weight * 1.5)
      return point
    }
  }

  private func buildMouth() {
    func material(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> SCNMaterial {
      let paint = SCNMaterial()
      paint.lightingModel = .lambert
      paint.diffuse.contents = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
      paint.isDoubleSided = true
      return paint
    }
    // A curved dental arch and a tongue behind the opening, occluded by both lips at rest.
    for (index, paint) in [
      material(0.19, 0.06, 0.08), material(0.73, 0.59, 0.54), material(0.43, 0.16, 0.19),
    ].enumerated() {
      surface(head, paint, columns: 45, rows: 3) { col, row in
        let t = CGFloat(col - 22) / 22
        let x = 288 + [31, 17, 17][index] * t
        let m = (x - 288) / 28
        let y = 240.5 - 4.2 * m - 4.6 * m * m
        let offset: CGFloat = [-9, -5, 5][index] + [16, 3.25, 7][index] * CGFloat(row)
        let arch: CGFloat = index == 1 ? -2.7 * t * t - 0.52 * pow(cos(t * 6), 8) : 0
        let z = 90 - 7 * m - 16 * m * m + CGFloat(index) * 2
        var point = Vertex(x, y + offset + arch, z)
        point.jaw.y = index == 2 ? -4 : 0
        return point
      }
    }
  }
}
