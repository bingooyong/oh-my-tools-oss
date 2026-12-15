import AppKit
import SwiftUI

@MainActor
struct VisualV21Snapshot {
  struct Size: Decodable {
    let width: Int
    let height: Int
  }

  let destination: URL
  let sizes: [String: Size]
  let defaults: UserDefaults

  func capture<Content: View>(
    _ id: String, theme: DevPilotTheme = .midnight, menu: DevPilotMenuSize = .standard,
    @ViewBuilder content: () -> Content
  ) async throws {
    guard let size = sizes[id] else { throw Error.missingSize(id) }
    let frame = CGRect(x: 0, y: 0, width: Double(size.width) / 2, height: Double(size.height) / 2)
    let light = theme == .daylight
    defaults.set(theme.rawValue, forKey: DevPilotAppearanceKey.theme)
    defaults.set(
      light ? DevPilotAppearanceMode.light.rawValue : DevPilotAppearanceMode.dark.rawValue,
      forKey: DevPilotAppearanceKey.mode)
    defaults.set(menu.rawValue, forKey: DevPilotAppearanceKey.menu)
    let window = NSWindow(
      contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    let host = NSHostingView(
      rootView: content()
        .frame(width: frame.width, height: frame.height).clipped()
        .defaultAppStorage(defaults))
    window.contentView = host
    window.setContentSize(frame.size)
    host.frame = frame
    host.layoutSubtreeIfNeeded()
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(90))
    host.layoutSubtreeIfNeeded()
    try writePNG(id, from: host)
  }

  func writePNG(_ id: String, from view: NSView) throws {
    guard let size = sizes[id] else { throw Error.missingSize(id) }
    guard Int(view.bounds.width.rounded() * 2) == size.width,
      Int(view.bounds.height.rounded() * 2) == size.height
    else { throw Error.wrongBounds(id, view.bounds.size) }
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size.width, pixelsHigh: size.height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0)
    else { throw Error.noBitmap(id) }
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
      throw Error.noBitmap(id)
    }
    try png.write(to: destination.appendingPathComponent(id).appendingPathExtension("png"))
  }

  enum Error: Swift.Error {
    case missingSize(String)
    case wrongBounds(String, CGSize)
    case noBitmap(String)
  }
}
