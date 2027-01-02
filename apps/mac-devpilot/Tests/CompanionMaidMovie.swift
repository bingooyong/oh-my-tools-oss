import AppKit
import AVFoundation

/// Compiled beside CompanionDuplexVoice.swift to exercise its file-private playback pipeline.
/// All timing is in 24 kHz samples. No AVAudioEngine, microphone, speakers or network.
@main @MainActor private struct CompanionMaidMovie {
  private struct Failure: Error { let message: String }
  private static let rate = 24_000
  nonisolated private static let step = 800 // 30 fps
  private static let side = 440
  private static let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

  static func main() async {
    do {
      NSApplication.shared.setActivationPolicy(.prohibited)
      guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
        throw Failure(message: "Reduce Motion is active. Animation checks unavailable.")
      }
      guard let portrait = NSImage(contentsOfFile: CommandLine.arguments[2]),
        portrait.setName("Xingli"), CompanionStudio() != nil
      else { throw Failure(message: "Studio portrait is unavailable") }
      let authorization = AVCaptureDevice.authorizationStatus(for: .audio)
      let clip = try await synthesize()
      let movie = output.appendingPathComponent("Xingli.mov")
      try await encode(clip, movie: movie)
      try await verify(movie, clip: clip)
      guard authorization == AVCaptureDevice.authorizationStatus(for: .audio) else {
        throw Failure(message: "Microphone authorization changed")
      }
      print("PASS 30 fps, matching audio and video time ranges, unchanged microphone authorization.")
    } catch {
      print("FAIL", error)
      exit(1)
    }
  }

  private struct Clip {
    var timeline = CompanionLipTimeline()
    var samples = [Float]()
    var frameCount: Int { samples.count / step }
  }

  private static func synthesize() async throws -> Clip {
    let synth = AVSpeechSynthesizer()
    let text = "嗨，我是星璃。今天过得怎么样？慢慢说，我在听。"
    let box = CompanionVoiceMailbox()
    let child: Process?
    var session: CompanionQwenSession?
    let name: String
    if CompanionQwen.installed {
      child = nil
      name = CompanionQwen.options[0].id
      session = try CompanionQwenSession()
      try session?.submit(text, id: name, style: .warm, mailbox: box)
    } else if CompanionKokoro.installed {
      name = CompanionKokoro.voices[0]
      child = try CompanionKokoro.start(text, voiceID: name, style: .warm, mailbox: box)
    } else {
      guard let voice = CompanionSpeech.recommended(localeID: "zh-CN")
      else { throw Failure(message: "Install a local Mandarin voice") }
      child = nil
      name = voice.identifier
      synth.write(CompanionSpeech.utterance(text, voice: voice)) { box.receive($0) }
    }
    defer {
      withExtendedLifetime(session) {}
      if let child, child.isRunning { child.terminate() }
    }
    var clip = Clip()
    for _ in 0..<3500 {
      try await Task.sleep(for: .milliseconds(20))
      for packet in box.drain() {
        switch packet {
        case .pcm(let pcm):
          guard let buffer = pcm.resampled(), let values = buffer.floatChannelData?[0] else {
            throw Failure(message: "Could not resample speech")
          }
          clip.timeline.append(buffer)
          clip.samples.append(contentsOf: UnsafeBufferPointer(start: values, count: Int(buffer.frameLength)))
        case .end:
          let count = clip.samples.count
          guard count > rate / 2, clip.timeline.pose(rendered: count) == .neutral else {
            throw Failure(message: "Incomplete TTS or non-neutral end pose")
          }
          // End on a whole frame and hold a closed mouth for the last quarter second.
          clip.samples += Array(repeating: 0, count: 8 * step + (step - count % step) % step)
          print(name, count, "speech samples +", clip.samples.count - count, "tail samples")
          return clip
        default: throw Failure(message: "Synthesis failed")
        }
      }
    }
    throw Failure(message: "TTS timeout")
  }

  private static func timestamp(_ index: Int) -> CMTime {
    CMTime(value: Int64(index), timescale: CMTimeScale(rate))
  }

  private static func encode(_ clip: Clip, movie: URL) async throws {
    let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 3_000_000, AVVideoAllowFrameReorderingKey: false,
      ],
    ])
    let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: side,
      ])
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate),
      channels: 1, interleaved: true)
    else { throw Failure(message: "PCM format") }
    let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: nil,
      sourceFormatHint: format.formatDescription)
    writer.add(video)
    writer.add(audio)
    guard writer.startWriting() else { throw writer.error ?? Failure(message: "Starting writer") }
    writer.startSession(atSourceTime: .zero)
    // Append the short offline fixture as one packet to avoid interleaving backpressure.
    let block = try CMBlockBuffer(length: clip.samples.count * MemoryLayout<Float>.size)
    try clip.samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
    let timing = CMSampleTimingInfo(duration: timestamp(1), presentationTimeStamp: .zero,
      decodeTimeStamp: .invalid)
    let pcm = try CMSampleBuffer(dataBuffer: block, formatDescription: format.formatDescription,
      numSamples: clip.samples.count, sampleTimings: [timing], sampleSizes: [MemoryLayout<Float>.size])
    guard audio.append(pcm) else { throw writer.error ?? Failure(message: "Appending PCM") }
    audio.markAsFinished()
    let view = CompanionMaidView(frame: NSRect(x: 0, y: 0, width: 220, height: 220),
      realistic: true, studio: true)
    var trace = "frame,sample,rms,open,round,spread\n"
    var voiced = 0
    var closed = 0
    var loud = 0
    var matched = 0
    var previousRMS: Float = 0
    var peak = CompanionLipSync.neutral
    for frame in 0..<clip.frameCount {
      let index = frame * step
      let time = timestamp(index)
      let pose = clip.timeline.pose(rendered: index)
      let samples = clip.samples[index..<(index + step)]
      let rms = sqrt(samples.reduce(Float.zero) { $0 + $1 * $1 } / Float(step))
      trace += "\(frame),\(index),\(rms),\(pose.open),\(pose.round),\(pose.spread)\n"
      if pose.open > 0.1 { voiced += 1 }
      if pose == .neutral { closed += 1 }
      // The causal 20 ms analysis uses samples just before the displayed frame.
      if previousRMS > 0.025 {
        loud += 1
        if pose.open > 0.05 { matched += 1 }
      }
      previousRMS = rms
      if pose.open > peak.open { peak = pose }
      guard frame < clip.frameCount - 8 || pose == .neutral else {
        throw Failure(message: "Mouth remained active after speech")
      }
      while !video.isReadyForMoreMediaData {
        guard writer.status == .writing else { throw writer.error ?? Failure(message: "Writer") }
        try await Task.sleep(for: .milliseconds(2))
      }
      try autoreleasepool {
        view.pose(working: true, phase: time.seconds * 1.2, speaking: true, lips: pose)
        guard let pool = pixels.pixelBufferPool,
          pixels.append(try composite(snapshot(view), pool: pool), withPresentationTime: time)
        else { throw writer.error ?? Failure(message: "Appending frame \(frame)") }
      }
    }
    video.markAsFinished()
    writer.endSession(atSourceTime: timestamp(clip.samples.count))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? Failure(message: "Movie output") }
    try trace.write(to: output.appendingPathComponent("timeline.csv"), atomically: true, encoding: .utf8)
    print(clip.frameCount, "frames,", voiced, "open > 0.1,", closed, "neutral, peak", peak.open)
    print("Mouth active after voiced intervals", matched, "of", loud)
    guard voiced > 10, closed > 8, peak.open > 0.2, loud > 10, matched * 10 >= loud * 9 else {
      throw Failure(message: "Insufficient lip movement or no pauses")
    }
    // Hold phase and speaking state fixed so idle animation cannot pass as lip motion.
    view.pose(working: true, phase: 0, speaking: true, lips: .neutral)
    let rest = try capture(view, "closed")
    let shapes: [(String, CompanionLipSync)] = [
      ("open", peak), ("round", .init(open: 0, round: 1, spread: 0)),
      ("spread", .init(open: 0, round: 0, spread: 1)),
    ]
    for (name, shape) in shapes {
      view.pose(working: true, phase: 0, speaking: true, lips: shape)
      let active = try capture(view, name)
      try verifyLocalChange(rest, active, name: name)
    }
    view.pose(working: true, phase: 0, speaking: false, lips: peak)
    try verifyLocalChange(rest, capture(view, "stopped"), name: "stopped", stopped: true)
    for (name, turn) in [("left", -1.0), ("right", 1.0)] {
      view.pose(working: false, phase: 0, speaking: false, turn: turn)
      let turned = try capture(view, name)
      let changed = zip(rest, turned).filter { abs(Int($0) - Int($1)) > 24 }.count
      guard changed > 5000 else { throw Failure(message: "Missing turn " + name) }
      print(name, "turn changed components", changed)
    }
    view.pose(working: false, phase: 0, speaking: false, turn: 0)
    try verifyLocalChange(rest, capture(view, "reset"), name: "reset", stopped: true)
  }

  private static func snapshot(_ view: NSView) throws -> CGImage {
    guard let contents = view.layer?.contents, CFGetTypeID(contents as AnyObject) == CGImage.typeID
    else { throw Failure(message: "Missing capture") }
    let image = contents as! CGImage
    guard image.width == side, image.height == side else { throw Failure(message: "Capture size") }
    return image
  }

  private static func capture(_ view: NSView, _ name: String) throws -> [UInt8] {
    let image = try snapshot(view)
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
      let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let pixels = context.data
    else { throw Failure(message: "Image conversion") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    try png.write(to: output.appendingPathComponent(name + ".png"))
    return Array(UnsafeRawBufferPointer(start: pixels, count: side * side * 4))
  }

  // A nonempty image diff alone misses a broken additive target that inflates the entire head.
  // At phase zero the mouth and jaw of this particular 440 px bust lie inside this rectangle.
  private static func verifyLocalChange(
    _ rest: [UInt8], _ active: [UInt8], name: String, stopped: Bool = false
  ) throws {
    var changed = 0
    var outside = 0
    for offset in stride(from: 0, to: rest.count, by: 4) {
      for i in offset..<(offset + 4) where abs(Int(rest[i]) - Int(active[i])) > 24 {
        let pixel = offset / 4
        if (135...305).contains(pixel % side), (190...298).contains(pixel / side) {
          changed += 1
        } else {
          outside += 1
        }
        break
      }
    }
    print(name, "changed mouth/jaw pixels", changed, "elsewhere", outside)
    guard outside < 30, stopped ? changed < 10 : changed > 60 else {
      throw Failure(message: "Unexpected deformation for \(name)")
    }
  }

  private static func composite(_ image: CGImage, pool: CVPixelBufferPool) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
      CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
    else { throw Failure(message: "Pixel buffer") }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side,
      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: info),
      let gradient = CGGradient(colorSpace: space,
        colorComponents: [0.83, 0.87, 0.90, 1, 0.49, 0.57, 0.68, 1], locations: nil, count: 2)
    else { throw Failure(message: "Movie background") }
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    return buffer
  }

  private static func verify(_ movie: URL, clip: Clip) async throws {
    let asset = AVURLAsset(url: movie)
    for type in [AVMediaType.video, .audio] {
      let tracks = try await asset.loadTracks(withMediaType: type)
      guard tracks.count == 1 else { throw Failure(message: "Missing movie track") }
      let range = try await tracks[0].load(.timeRange)
      guard range.start == .zero, range.duration == timestamp(clip.samples.count) else {
        throw Failure(message: "Movie time range \(range)")
      }
      let reader = try AVAssetReader(asset: asset)
      let track = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: nil)
      reader.add(track)
      guard reader.startReading() else { throw reader.error ?? Failure(message: "Movie read") }
      var index = 0
      var bytes = Data()
      while let sample = track.copyNextSampleBuffer() {
        // AVAssetReader can emit a zero-sample end marker with an invalid timestamp.
        if sample.numSamples == 0, index == clip.samples.count { continue }
        guard sample.presentationTimeStamp == timestamp(index) else {
          throw Failure(message: "Timestamp drift at \(index) \(type) \(sample.presentationTimeStamp) \(sample.numSamples)")
        }
        if type == .audio, let block = sample.dataBuffer {
          bytes.append(try block.dataBytes())
        }
        index += sample.numSamples * (type == .video ? step : 1)
      }
      guard reader.status == .completed, index == clip.samples.count,
        type == .video || bytes == clip.samples.withUnsafeBytes({ Data($0) })
      else { throw Failure(message: "Incomplete track or altered PCM") }
    }
  }
}
