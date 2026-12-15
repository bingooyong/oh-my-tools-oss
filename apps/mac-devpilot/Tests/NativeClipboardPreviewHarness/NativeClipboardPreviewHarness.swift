import AppKit
import DevPilotCore
import Foundation
import ImageIO

private struct PreviewFailure: Error {
  let message: String
}

private func elapsedMilliseconds(since start: UInt64) -> Double {
  Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}

private func lazyImage(_ data: Data) -> CGImage? {
  let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
  guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
  return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
}

private func fixturePNG(width: Int, height: Int, colorSpace: CGColorSpace) -> Data? {
  guard
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
    let buffer = context.data
  else { return nil }
  let bytes = buffer.assumingMemoryBound(to: UInt8.self)
  for y in 0..<height {
    for x in 0..<width {
      let offset = (y * width + x) * 4
      let alpha = UInt8(x % 4 == 0 ? 128 : 255)
      let scale = Int(alpha)
      bytes[offset] = UInt8((x % 251) * scale / 255)
      bytes[offset + 1] = UInt8((y % 241) * scale / 255)
      bytes[offset + 2] = UInt8(((x + y) % 239) * scale / 255)
      bytes[offset + 3] = alpha
    }
  }
  guard let image = context.makeImage() else { return nil }
  return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

private func precisionPNG() -> Data? {
  guard
    let context = CGContext(
      data: nil, width: 257, height: 2, bitsPerComponent: 16, bytesPerRow: 257 * 8,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        | CGBitmapInfo.byteOrder16Little.rawValue),
    let buffer = context.data
  else { return nil }
  let samples = buffer.assumingMemoryBound(to: UInt16.self)
  for pixel in 0..<(257 * 2) {
    samples[pixel * 4] = UInt16(10_000 + pixel * 13)
    samples[pixel * 4 + 1] = UInt16(20_000 + pixel * 17)
    samples[pixel * 4 + 2] = UInt16(40_000 - pixel * 19)
    samples[pixel * 4 + 3] = 65_535
  }
  guard let image = context.makeImage() else { return nil }
  return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

private func precisionSamples(_ image: CGImage) -> [UInt16]? {
  guard
    let context = CGContext(
      data: nil, width: image.width, height: image.height, bitsPerComponent: 16,
      bytesPerRow: image.width * 8, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        | CGBitmapInfo.byteOrder16Little.rawValue),
    let buffer = context.data
  else { return nil }
  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  return Array(
    UnsafeBufferPointer(
      start: buffer.assumingMemoryBound(to: UInt16.self), count: image.width * image.height * 4))
}

private func nonRGBFixturePNGs() -> [(String, Data)]? {
  let palette: [UInt8] = [0, 0, 0, 255, 64, 128]
  let gray16: [UInt16] = [12_345, 23_456, 34_567, 45_678]
  let gray16Data = gray16.withUnsafeBytes { Data($0) }
  guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
    let indexed = CGColorSpace(indexedBaseSpace: rgb, last: 1, colorTable: palette),
    let grayProvider = CGDataProvider(data: Data([0, 85, 170, 255]) as CFData),
    let gray16Provider = CGDataProvider(data: gray16Data as CFData),
    let indexedProvider = CGDataProvider(data: Data([0, 1, 1, 0]) as CFData)
  else { return nil }
  let fixtures = [
    ("grayscale", CGColorSpaceCreateDeviceGray(), grayProvider, 8),
    ("16-bit grayscale", CGColorSpaceCreateDeviceGray(), gray16Provider, 16),
    ("indexed", indexed, indexedProvider, 8),
  ]
  var encoded: [(String, Data)] = []
  for (name, space, provider, bits) in fixtures {
    guard
      let image = CGImage(
        width: 4, height: 1, bitsPerComponent: bits, bitsPerPixel: bits, bytesPerRow: 4 * bits / 8,
        space: space, bitmapInfo: bits == 16 ? .byteOrder16Little : [], provider: provider,
        decode: nil,
        shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    encoded.append((name, data as Data))
  }
  return encoded
}

@MainActor
private func draw(_ image: CGImage, width: Int, height: Int) throws -> (Double, Data) {
  guard
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: width * 4, bitsPerPixel: 32),
    let context = NSGraphicsContext(bitmapImageRep: bitmap),
    let bytes = bitmap.bitmapData
  else { throw PreviewFailure(message: "Could not allocate draw destination") }
  let wrapper = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
  let start = DispatchTime.now().uptimeNanoseconds
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  wrapper.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
  context.flushGraphics()
  NSGraphicsContext.restoreGraphicsState()
  return (elapsedMilliseconds(since: start), Data(bytes: bytes, count: width * height * 4))
}

private func median(_ values: [Double]) -> Double {
  let sorted = values.sorted()
  return sorted[sorted.count / 2]
}

/// Pauses ImageIO completion so cancellation is tested without timing assumptions.
private actor PreviewDecodeGate {
  let starts: AsyncStream<Data>
  private let announce: AsyncStream<Data>.Continuation
  private var completions: [CheckedContinuation<CGImage?, Never>] = []

  init() {
    (starts, announce) = AsyncStream.makeStream(of: Data.self)
  }

  func decode(_ bytes: Data) async -> CGImage? {
    await withCheckedContinuation {
      completions.append($0)
      announce.yield(bytes)
    }
  }

  func complete(with image: CGImage?) throws {
    guard !completions.isEmpty else {
      throw PreviewFailure(message: "No image decode was waiting to complete")
    }
    completions.removeFirst().resume(returning: image)
  }

  var activeCount: Int { completions.count }
}

/// The main-actor caller gets a turn only after the new waiter reaches its cache await.
@MainActor
private func startPreview(
  from cache: ClipboardImageCache, for entry: ClipboardEntry
) async -> Task<NSImage?, Never> {
  let (entered, signal) = AsyncStream.makeStream(of: Void.self)
  let task = Task { @MainActor in
    signal.yield(())
    return await cache.image(for: entry)
  }
  var iterator = entered.makeAsyncIterator()
  _ = await iterator.next()
  return task
}

@main
private struct NativeClipboardPreviewHarness {
  @MainActor static func main() async {
    do {
      let report = try await run()
      let data = try JSONSerialization.data(
        withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      print(String(decoding: data, as: UTF8.self))
    } catch {
      print("FAIL: \(error)")
      exit(EXIT_FAILURE)
    }
  }

  @MainActor private static func run() async throws -> [String: Any] {
    _ = NSApplication.shared
    var assertions: [String] = []
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
      guard condition() else { throw PreviewFailure(message: message) }
      assertions.append(message)
    }
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "org.example.devpilot.scale.\(UUID().uuidString)"
    let board = NSPasteboard.withUniqueName()
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw PreviewFailure(message: "could not open the isolated preferences")
    }
    defer {
      board.releaseGlobally()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: sandbox)
    }
    guard
      let png = fixturePNG(
        width: 96, height: 64, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
      let bytes = ClipboardImageSanitizer.strippingTextChunks(png),
      ClipboardPreferences(defaults: defaults).save(
        ClipboardSettings(storageMode: .disk, shortcut: nil))
    else { throw PreviewFailure(message: "could not prepare image and preferences") }
    do {
      let writer = ClipboardHistoryRepository(directory: sandbox)
      try await writer.setMode(.disk)
      try await writer.record(
        image: ClipboardImage(pngData: bytes, pixelWidth: 96, pixelHeight: 64))
      for index in 0..<120 { try await writer.record(text: "row-\(index)") }
    }
    let model = ClipboardController(
      directory: sandbox, defaults: defaults,
      pasteboard: SystemClipboardPasteboard(pasteboard: { board }), automaticMonitoring: false)
    model.start()
    defer { model.shutdown() }
    func settle(_ condition: () -> Bool) async throws {
      let deadline = ContinuousClock.now.advanced(by: .seconds(5))
      while !condition() {
        guard ContinuousClock.now < deadline else {
          throw PreviewFailure(message: "page load timed out")
        }
        try await Task.sleep(for: .milliseconds(5))
      }
    }
    try await settle { !model.isHistoryBusy }
    let selection = ClipboardPanelSelection()
    selection.start(model: model)
    defer { selection.stop() }
    try await settle { !selection.isLoading }
    try check(
      selection.entries.count == 50 && selection.total == 121,
      "panel only loads the first page of a large library")
    selection.move(by: 50)
    try await settle { !selection.isLoading }
    try check(
      selection.entries.count == 100 && selection.selectedIDForCopy == model.entries[50].id,
      "keyboard navigation crosses a page boundary by UUID")
    selection.requestMore(after: 100)
    try await settle { !selection.isLoading }
    try check(
      selection.entries.map(\.id) == model.entries.map(\.id),
      "scroll pagination returns each stored UUID once")
    selection.filters.query = "row-1"
    selection.filters.query = ""
    selection.filters.category = .image
    try await settle { !selection.isLoading }
    guard let deferred = selection.entries.first, deferred.image == nil, selection.total == 1 else {
      throw PreviewFailure(message: "expected a deferred image from the last page")
    }
    let diskCache = ClipboardImageCache()
    let small = await diskCache.image(for: deferred, rendition: .thumbnail) {
      await model.image(for: deferred)
    }
    let again = await diskCache.image(for: deferred, rendition: .thumbnail)
    try check(small != nil && again === small, "disk thumbnail is decoded on demand and reused")
    let resolved = await model.image(for: deferred)
    try check(
      model.copyResolved(deferred, image: resolved) && board.data(forType: .png) == bytes,
      "lazy PNG copy restores exact bytes to a named board")
    await model.delete(id: deferred.id)
    let version = board.changeCount
    try check(
      !model.copyResolved(deferred, image: resolved) && board.changeCount == version,
      "late copy result cannot restore a deleted image")

    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    for (name, space) in [("sRGB", rgb), ("Display P3", p3)] {
      guard let png = fixturePNG(width: 96, height: 64, colorSpace: space),
        let source = lazyImage(png),
        let decoded = await Task.detached(operation: {
          ClipboardImageDecoder.decode(pngData: png)
        }).value
      else { throw PreviewFailure(message: "Could not decode \(name) fixture") }
      try check(decoded.width == 96 && decoded.height == 64, "\(name) preview preserves dimensions")
      try check(decoded.colorSpace?.name == source.colorSpace?.name, "\(name) profile is preserved")
      let (_, original) = try draw(source, width: 96, height: 64)
      let (_, actual) = try draw(decoded, width: 96, height: 64)
      let difference = zip(original, actual).map { abs(Int($0) - Int($1)) }.max() ?? 0
      try check(
        difference <= 2, "\(name) preview preserves rendered color and alpha within two levels")
    }
    guard let precision = precisionPNG(), let precisionSource = lazyImage(precision),
      let preparedPrecision = await Task.detached(operation: {
        ClipboardImageDecoder.decode(pngData: precision)
      }).value,
      let originalSamples = precisionSamples(precisionSource),
      let preparedSamples = precisionSamples(preparedPrecision)
    else { throw PreviewFailure(message: "Could not decode 16-bit fixture") }
    try check(
      precisionSource.bitsPerComponent == 16 && preparedPrecision.bitsPerComponent == 16,
      "16-bit PNG preview preserves component precision")
    let precisionDifference =
      zip(originalSamples, preparedSamples).map {
        abs(Int($0) - Int($1))
      }.max() ?? 0
    try check(
      precisionDifference <= 2, "16-bit gradient values preserve precision within two levels")
    guard let nonRGB = nonRGBFixturePNGs() else {
      throw PreviewFailure(message: "Could not encode non-RGB fixtures")
    }
    for (name, png) in nonRGB {
      guard let source = lazyImage(png),
        let decoded = await Task.detached(operation: {
          ClipboardImageDecoder.decode(pngData: png)
        }).value
      else { throw PreviewFailure(message: "Could not decode \(name) fixture") }
      try check(source.colorSpace?.model != .rgb, "\(name) fixture exercises a non-RGB provider")
      let (_, original) = try draw(source, width: 4, height: 1)
      let (_, actual) = try draw(decoded, width: 4, height: 1)
      let difference = zip(original, actual).map { abs(Int($0) - Int($1)) }.max() ?? 0
      try check(difference <= 2, "\(name) preview preserves rendered color and alpha")
      if source.bitsPerComponent == 16 {
        guard let originalSamples = precisionSamples(source),
          let preparedSamples = precisionSamples(decoded)
        else { throw PreviewFailure(message: "Could not inspect grayscale precision") }
        let difference =
          zip(originalSamples, preparedSamples).map {
            abs(Int($0) - Int($1))
          }.max() ?? 0
        try check(
          decoded.bitsPerComponent == 16 && difference <= 2,
          "16-bit grayscale preserves component precision after RGB conversion")
      }
    }
    try check(
      ClipboardImageDecoder.decode(pngData: Data()) == nil, "empty preview bytes are rejected")
    try check(
      ClipboardImageDecoder.decode(pngData: Data("synthetic invalid image".utf8)) == nil,
      "invalid preview bytes are rejected")
    guard let cancelledPNG = fixturePNG(width: 96, height: 64, colorSpace: rgb) else {
      throw PreviewFailure(message: "Could not encode cancellation fixture")
    }
    let cancelled = Task { ClipboardImageDecoder.decode(pngData: cancelledPNG) }
    cancelled.cancel()
    let cancelledImage = await cancelled.value
    try check(cancelledImage == nil, "cancelled preview decode returns no image")

    guard
      let largePNG = await Task.detached(operation: {
        fixturePNG(width: 3200, height: 1800, colorSpace: rgb)
      }).value
    else { throw PreviewFailure(message: "Could not encode large fixture") }
    let bounded = await Task.detached { () -> Bool in
      guard
        let context = CGContext(
          data: nil, width: 4200, height: 4100, bitsPerComponent: 8, bytesPerRow: 0,
          space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
        let original = context.makeImage(),
        let bytes = NSBitmapImageRep(cgImage: original).representation(
          using: .png, properties: [:]),
        let preview = ClipboardImageDecoder.decode(pngData: bytes)
      else { return false }
      return max(preview.width, preview.height) <= 2048
    }.value
    try check(bounded, "over-budget PNG previews are downsampled before display")
    var lazyDrawMS: [Double] = []
    var preparedDrawMS: [Double] = []
    var decodeMS: [Double] = []
    for _ in 0..<7 {
      guard
        let prepared = await Task.detached(operation: { () -> (CGImage, Double)? in
          let start = DispatchTime.now().uptimeNanoseconds
          guard let image = ClipboardImageDecoder.decode(pngData: largePNG) else { return nil }
          return (image, elapsedMilliseconds(since: start))
        }).value,
        let control = await Task.detached(operation: { lazyImage(largePNG) }).value
      else { throw PreviewFailure(message: "Could not prepare large preview") }
      let (preparedTime, _) = try draw(prepared.0, width: 800, height: 450)
      let (lazyTime, _) = try draw(control, width: 800, height: 450)
      preparedDrawMS.append(preparedTime)
      lazyDrawMS.append(lazyTime)
      decodeMS.append(prepared.1)
    }
    let lazyMedian = median(lazyDrawMS)
    let preparedMedian = median(preparedDrawMS)
    try check(
      preparedMedian < lazyMedian * 0.6,
      "prepared preview first draw takes less than 60 percent of the same-run lazy control")

    let image = ClipboardImage(pngData: largePNG, pixelWidth: 3200, pixelHeight: 1800)
    let entry = ClipboardEntry(id: UUID(), kind: .image, image: image, copiedAt: Date())
    let cache = ClipboardImageCache()
    let first = await cache.image(for: entry)
    let cached = await cache.image(for: entry)
    try check(first != nil && cached === first, "preview cache hits reuse the prepared NSImage")
    let thumbnail = await cache.image(for: entry, rendition: .thumbnail)
    try check(
      thumbnail != nil && max(thumbnail?.size.width ?? 0, thumbnail?.size.height ?? 0) <= 64,
      "row rendition is bounded to 64 pixels")
    cache.clearPreviews()
    let retainedThumbnail = await cache.image(for: entry, rendition: .thumbnail)
    try check(thumbnail === retainedThumbnail, "unloading previews retains the thumbnails")
    guard
      let prepared = ClipboardImageDecoder.decodeThumbnail(
        pngData: cancelledPNG, maxPixelSize: 64)
    else { throw PreviewFailure(message: "Could not prepare gate result") }
    let gate = PreviewDecodeGate()
    var starts = gate.starts.makeAsyncIterator()
    let controlled = ClipboardImageCache { bytes, _ in await gate.decode(bytes) }
    let request = ClipboardImageCache.Request(entry: entry, rendition: .preview)
    let dismissed = Task { await controlled.image(for: entry) }
    let started = await starts.next()
    try check(started == largePNG, "the preview begins decoding on a cache miss")
    let shared = await startPreview(from: controlled, for: entry)
    let cancelledWaiter = await startPreview(from: controlled, for: entry)
    cancelledWaiter.cancel()
    let cancelledResult = await cancelledWaiter.value
    try check(cancelledResult == nil, "one cancelled caller unblocks with the decode still paused")
    try await gate.complete(with: prepared)
    let sharedResult = await shared.value
    let originalResult = await dismissed.value
    try check(
      sharedResult != nil && sharedResult === originalResult, "active callers share one result")
    try check(
      controlled.cachedImage(for: request) === sharedResult,
      "warm previews are available synchronously")
    controlled.clearPreviews()
    let closing = Task { await controlled.image(for: entry) }
    _ = await starts.next()
    controlled.clearPreviews()
    let closed = await closing.value
    try check(closed == nil, "closing the panel immediately unblocks its preview")
    let reopened = await startPreview(from: controlled, for: entry)
    let queuedEntry = ClipboardEntry(
      id: UUID(), kind: .image,
      image: ClipboardImage(pngData: cancelledPNG, pixelWidth: 96, pixelHeight: 64),
      copiedAt: Date())
    let queued = await startPreview(from: controlled, for: queuedEntry)
    queued.cancel()
    let queuedResult = await queued.value
    let activeCount = await gate.activeCount
    try check(
      queuedResult == nil && activeCount == 1,
      "new preview requests wait behind one running decode and cancelled requests leave the queue")
    try await gate.complete(with: prepared)
    let restarted = await starts.next()
    try check(
      restarted == largePNG && controlled.cachedImage(for: request) == nil,
      "old completion cannot populate the cache or finish the new request for the same entry")
    try await gate.complete(with: prepared)
    let reopenedResult = await reopened.value
    try check(reopenedResult != nil, "reopening the panel produces a fresh preview")
    let revisedEntry = ClipboardEntry(
      id: entry.id, kind: .image,
      image: ClipboardImage(pngData: cancelledPNG, pixelWidth: 96, pixelHeight: 64),
      copiedAt: entry.copiedAt)
    try check(
      controlled.cachedImage(for: .init(entry: revisedEntry, rendition: .preview)) == nil,
      "a reused ID with different image bytes never reads the old preview")
    let invalid = ClipboardEntry(
      id: UUID(), kind: .image,
      image: ClipboardImage(pngData: Data(), pixelWidth: 1, pixelHeight: 1), copiedAt: Date())
    let failed = await cache.image(for: invalid)
    try check(failed == nil, "a failed decode completes with no image")

    return [
      "result": "PASS", "assertions": assertions,
      "evidenceClass": "offscreen AppKit draw and isolated cache lifecycle",
      "limitations": ["Does not establish physical input or production-window responsiveness"],
      "fixture": ["width": 3200, "height": 1800, "pngBytes": largePNG.count],
      "metrics": [
        "lazyDrawMS": lazyDrawMS, "preparedDrawMS": preparedDrawMS,
        "backgroundDecodeMS": decodeMS, "lazyMedianMS": lazyMedian,
        "preparedMedianMS": preparedMedian, "drawRatio": preparedMedian / lazyMedian,
      ],
    ]
  }
}
