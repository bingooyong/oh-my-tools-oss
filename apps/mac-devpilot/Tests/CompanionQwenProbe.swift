// Exercise the installed offline pack and the production Swift streaming path.
// Manual rendering never opens the microphone or emits sound to a device.
@main @MainActor
private struct CompanionQwenProbe {
  static func main() async throws {
    guard CompanionQwen.installed else { throw CompanionVoiceFailure.unavailable }
    try await renderTwoTurns()
    try await checkWarmup()
  }

  private static func checkWarmup() async throws {
    let warmup = CompanionVoiceWarmup()
    defer { warmup.reset() }
    let started = ProcessInfo.processInfo.systemUptime
    let id = "qwen.vivian"
    warmup.prime(locale: "zh-CN", voice: id, style: .warm, standby: true)
    while warmup.acknowledgment(id: id, style: .warm).isEmpty {
      guard ProcessInfo.processInfo.systemUptime - started < 65 else {
        throw CompanionVoiceFailure.unavailable
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    let ready = ProcessInfo.processInfo.systemUptime
    let chunks = warmup.acknowledgment(id: id, style: .warm)
    let buffers = chunks.compactMap { $0.resampled() }
    let elapsed = ProcessInfo.processInfo.systemUptime - ready
    let peak = chunks.flatMap(\.samples).map { abs($0) }.max() ?? 0
    guard !buffers.isEmpty, buffers.count == chunks.count, peak > 0.01,
      warmup.acknowledgment(id: id, style: .calm).isEmpty,
      warmup.acknowledgment(id: "another", style: .warm).isEmpty,
      warmup.takeGenerator()?.running == true, warmup.takeGenerator() == nil
    else { throw CompanionVoiceFailure.unavailable }
    if CompanionWhisper.available("zh-CN") {
      guard let local = warmup.takeRecognizer() else { throw CompanionVoiceFailure.unavailable }
      defer { local.stop() }
      guard !local.expired, warmup.takeRecognizer() == nil else {
        throw CompanionVoiceFailure.unavailable
      }
      print("PASS single Whisper handoff, ready at acknowledgment", local.readyForAudio)
    }
    warmup.reset()
    guard warmup.acknowledgment(id: id, style: .warm).isEmpty else {
      throw CompanionVoiceFailure.unavailable
    }
    print(
      "PASS warmup seconds", ready - started, "cached PCM resample ms", elapsed * 1000, "peak", peak
    )
  }

  private static func renderTwoTurns() async throws {
    let started = ProcessInfo.processInfo.systemUptime
    let session = try CompanionQwenSession()
    for (index, text) in ["你好，我是小智。这是我的声音。", "我在听，你说吧。"].enumerated() {
      let engine = AVAudioEngine()
      let player = AVAudioPlayerNode()
      let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
      let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
      engine.attach(player)
      engine.connect(player, to: engine.mainMixerNode, format: format)
      try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 480)
      try engine.start()
      defer {
        player.stop()
        engine.stop()
      }
      func enqueue(_ buffer: AVAudioPCMBuffer) {
        player.scheduleBuffer(buffer, completionHandler: nil)
      }
      let start = index == 0 ? started : ProcessInfo.processInfo.systemUptime
      let box = CompanionVoiceMailbox()
      var budget = CompanionSpeechBudget(start: start, first: 60, stall: 30)
      try session.submit(text, id: "qwen.vivian", style: .warm, mailbox: box)
      var received = 0
      var ended = 0
      var frames = 0
      var timeline = CompanionLipTimeline()
      for await _ in box.signals {
        let now = ProcessInfo.processInfo.systemUptime
        guard now < budget.deadline else { throw CompanionVoiceFailure.unavailable }
        for packet in box.drain() {
          switch packet {
          case .pcm(let pcm):
            guard let buffer = pcm.resampled(), ended == 0 else {
              throw CompanionVoiceFailure.unavailable
            }
            if received == 0 { print("turn", index + 1, "seconds to first PCM", now - start) }
            received += 1
            frames += Int(buffer.frameLength)
            timeline.append(buffer)
            enqueue(buffer)
            budget.progress(at: now)
          case .end: ended += 1
          case .invalid: throw CompanionVoiceFailure.unavailable
          }
        }
      }
      guard received > 0, ended == 1, frames > 4800 else { throw CompanionVoiceFailure.unavailable }
      player.play()
      var peak: Float = 0
      var mouthMoved = false
      for _ in 0..<(frames / 480 + 3) {
        guard try engine.renderOffline(480, to: output) == .success,
          let samples = output.floatChannelData?[0]
        else { throw CompanionVoiceFailure.unavailable }
        for i in 0..<Int(output.frameLength) { peak = max(peak, abs(samples[i])) }
        if timeline.pose(for: player).open > 0.1 { mouthMoved = true }
      }
      guard peak > 0.01, mouthMoved, timeline.pose(for: player) == .neutral else {
        throw CompanionVoiceFailure.unavailable
      }
      print("PASS offline Qwen", index + 1, "packets", received, "frames", frames, "peak", peak)
    }
  }
}
