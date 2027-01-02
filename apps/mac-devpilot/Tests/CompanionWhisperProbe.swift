// Feed synthetic Kokoro PCM to the same detector, segmenter and local model used by the tap.
// No microphone, TCC request, speaker, network or user conversation is involved.
extension CompanionDuplexVoice {
  @MainActor fileprivate func feed(_ pcm: Data) async {
    let source = CompanionVoiceCapture(includeAudio: true)
    var events = source.events.makeAsyncIterator()
    let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    var audio = Data(count: 12_000 * 4)
    audio.append(pcm)
    audio.append(Data(count: 24_000 * 4))
    for offset in stride(from: 0, to: audio.count - 1920, by: 1920) {
      let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
      block.frameLength = 480
      audio.copyBytes(
        to: UnsafeMutableRawBufferPointer(start: block.floatChannelData![0], count: 1920),
        from: offset..<(offset + 1920))
      source.receive(block)
      let event = await events.next()!
      receive(event, token: generation)
    }
    source.invalidate()
  }

  @MainActor fileprivate func run(_ files: [String]) async throws {
    precondition(CompanionWhisper.available("zh-CN") && !CompanionWhisper.available("en-US"))
    let local = CompanionWhisper()
    whisper = local
    listening = true
    defer { stop() }
    var ready = false
    var turns = [String]()
    var interrupts = 0
    onStatus = { print($0) }
    onTranscript = { turns.append($0.filter { !$0.isPunctuation && !$0.isWhitespace }) }
    onInterrupt = { interrupts += 1 }
    var meters = 0
    onInputLevel = { _ in meters += 1 }
    trigger = "小智小智"
    let loading = Self.now
    try local.launch(prime: true, standby: true) { ready = $0 }
    receive(.init(time: loading, voiced: true, sustained: true, invalid: false), token: generation)
    precondition(meters == 0 && !processingInput)
    while !ready && !local.expired { try await Task.sleep(for: .milliseconds(50)) }
    guard ready else { throw CompanionVoiceFailure.unavailable }
    print("PASS first inference before listening", Self.now - loading)
    await feed(Data())
    precondition(turns.isEmpty && interrupts == 0)
    let pool = CompanionVoiceWarmup()
    warmup = pool
    precondition(meters > 0)
    let waiting = Self.now
    try await feed(Data(contentsOf: URL(fileURLWithPath: files[0])))
    while local.decoding && Self.now - waiting < 20 {
      try await Task.sleep(for: .milliseconds(50))
    }
    guard ready, turns.isEmpty, interrupts == 0 else { throw CompanionVoiceFailure.unavailable }
    let called = Self.now
    try await feed(Data(contentsOf: URL(fileURLWithPath: files[2])))
    while local.decoding && Self.now - called < 15 {
      try await Task.sleep(for: .milliseconds(50))
    }
    guard turns == ["小智小智"], interrupts == 0 else { throw CompanionVoiceFailure.unavailable }
    print("lightweight standby", local.usingWakeModel)
    handOffStandbyRecognizer()
    guard whisper == nil else { throw CompanionVoiceFailure.unavailable }
    stop()
    guard pool.takeRecognizer() === local, !local.expired, !local.decoding else {
      throw CompanionVoiceFailure.unavailable
    }
    print(
      "PASS standby drops unrelated speech, matches wake, transfers only idle decoder",
      Self.now - called)
    local.beginConversation()
    precondition(!local.usingWakeModel)
    trigger = nil
    whisper = local
    listening = true
    turns.removeAll()
    for (index, expected) in ["你好", "现在几点"].enumerated() {
      let start = Self.now
      try await feed(Data(contentsOf: URL(fileURLWithPath: files[index])))
      while turns.count <= index && listening && !local.expired && Self.now - start < 20 {
        try await Task.sleep(for: .milliseconds(50))
      }
      print(
        "turn", index + 1, turns, "ready", ready, "interrupts", interrupts, "seconds",
        Self.now - start)
      guard ready, turns.count == index + 1, turns[index].contains(expected),
        interrupts == index + 1
      else { throw CompanionVoiceFailure.unavailable }
    }
    // Segment B begins before A's result is consumed. Both are valid turns.
    for path in files.prefix(2) { try await feed(Data(contentsOf: URL(fileURLWithPath: path))) }
    let deadline = Self.now + 15
    while turns.count < 4 && listening && !local.expired && Self.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    guard turns.count == 4, turns[2].contains("你好"), turns[3].contains("现在几点"),
      interrupts == 4, listening
    else { throw CompanionVoiceFailure.unavailable }
    print("PASS back-to-back utterances delivered in order")
    try await feed(Data(contentsOf: URL(fileURLWithPath: files[0])))
    stop()
    try await Task.sleep(for: .milliseconds(600))
    precondition(turns.count == 4 && whisper == nil && !listening)
    print("PASS offline Whisper, silence, four turns, cancellation")
  }
}

@main
private struct CompanionWhisperProbe {
  @MainActor static func main() async throws {
    do { try await CompanionDuplexVoice().run(Array(CommandLine.arguments.dropFirst())) } catch {
      print(error)
      exit(1)
    }
  }
}
