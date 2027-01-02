@MainActor
private enum VoiceChecks {
  static var count = 0
  static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError("FAIL: \(label)") }
    count += 1
  }
}

extension CompanionWhisper {
  @MainActor fileprivate static func backlogChecks() {
    let recognizer = CompanionWhisper()
    var callbacks = 0
    for i in 1...4 {
      let segment = CompanionUtterance(rate: 24_000, audio: Data([UInt8(i)]))
      let acceptedWithoutLoss = recognizer.submit(segment) { _ in callbacks += 1 }
      VoiceChecks.check(acceptedWithoutLoss == (i <= 2), "bounded backlog reports eviction")
    }
    VoiceChecks.check(
      recognizer.waiting.map { $0.segment.audio } == [Data([3]), Data([4])],
      "newest audio survives overload")
    VoiceChecks.check(
      recognizer.deadline == nil && callbacks == 0,
      "queued audio does not start decode timers or report pipe failure")
    recognizer.stop()
    VoiceChecks.check(recognizer.waiting.isEmpty && callbacks == 0, "stop discards queued PCM")
  }
}

extension CompanionDuplexVoice {
  @MainActor fileprivate static func permissionChecks() async {
    let voice = CompanionDuplexVoice()
    let stale = voice.speechPermissionHandler(localeID: "zh-CN", token: voice.generation)
    voice.stop()
    voice.starting = true
    let current = voice.speechPermissionHandler(localeID: "zh-CN", token: voice.generation)
    var messages: [String] = []
    voice.onStatus = { messages.append($0) }
    await withCheckedContinuation { done in
      voice.onStopped = {
        MainActor.preconditionIsolated()
        done.resume()
      }
      DispatchQueue.global().async {
        dispatchPrecondition(condition: .notOnQueue(.main))
        stale(.authorized)
        current(.denied)
      }
    }
    VoiceChecks.check(
      messages == [speechDenied], "background permission callback returns to main actor")
    VoiceChecks.check(
      !voice.starting && !voice.listening && voice.engine == nil,
      "stale permission grant cannot start capture")
  }

  @MainActor fileprivate static func lipChecks() async {
    let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    func tone(_ frequency: Double, _ length: Int = 2400, at start: Int = 0) -> AVAudioPCMBuffer {
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length))!
      buffer.frameLength = AVAudioFrameCount(length)
      for i in 0..<length {
        let phase = Double(i + start) * frequency / 24_000
        buffer.floatChannelData![0][i] = Float(0.2 * sin(2 * Double.pi * phase))
      }
      return buffer
    }
    var track = CompanionLipTimeline()
    track.append(tone(0))
    track.append(tone(250))
    track.append(tone(1_000))
    track.append(tone(2_000))
    track.append(tone(0))
    let low = track.pose(rendered: 4_799)
    let mid = track.pose(rendered: 7_199)
    let high = track.pose(rendered: 9_599)
    VoiceChecks.check(track.pose(rendered: 1_000) == .neutral, "silent lead-in")
    VoiceChecks.check(low.round > 0.9 && low.spread < 0.01, "low tone rounds lips")
    VoiceChecks.check(mid.open > low.open && mid.open > high.open, "mid tone opens jaw")
    VoiceChecks.check(high.spread > 0.9 && high.round < 0.01, "bright tone spreads lips")
    VoiceChecks.check(track.pose(rendered: 10_300) == .neutral, "silence closes mouth")
    VoiceChecks.check(track.pose(rendered: 12_000) == .neutral, "end of timeline closes mouth")
    VoiceChecks.check(track.pose(rendered: 7_199, latency: 0.1) == low, "device latency correction")
    VoiceChecks.check(track.pose(rendered: 100, latency: 0.1) == .neutral, "before presentation")
    VoiceChecks.check(track.pose(rendered: 7_199, latency: .nan) == .neutral, "invalid clock")
    var split = CompanionLipTimeline()
    split.append(tone(0))
    split.append(tone(250, 257))
    split.append(tone(250, 2143, at: 257))
    VoiceChecks.check(
      (2400..<4800).allSatisfy { split.pose(rendered: $0) == track.pose(rendered: $0) },
      "arbitrary PCM packet boundaries preserve lip poses")
    split.append(tone(250), rendered: 8_000)
    VoiceChecks.check(
      split.pose(rendered: 7_999) == .neutral && split.pose(rendered: 10_399) == low,
      "new audio after underrun starts at the new playhead")

    let voice = CompanionDuplexVoice()
    var poses: [CompanionLipSync] = []
    voice.onLipSync = { poses.append($0) }
    voice.speaking = true
    voice.lipTimeline = track
    voice.beginLipSync(speechToken: voice.speechGeneration)
    let old = voice.speechGeneration
    voice.silence()
    VoiceChecks.check(
      poses == [.neutral] && voice.lipTask == nil
        && voice.lipTimeline.pose(rendered: 4799) == .neutral,
      "silence clears lip timeline synchronously")
    voice.speaking = true
    voice.synthesisEnded = true
    voice.finishPlaybackIfReady(token: voice.generation, speechToken: old)
    VoiceChecks.check(voice.speaking && poses.count == 1, "stale completion cannot close new turn")
    voice.finishPlaybackIfReady(token: voice.generation, speechToken: voice.speechGeneration)
    VoiceChecks.check(!voice.speaking && poses == [.neutral, .neutral], "natural end closes lips")
    voice.speaking = true
    voice.stop()
    await Task.yield()
    VoiceChecks.check(poses == [.neutral, .neutral, .neutral], "stop cancels stale lip callbacks")
  }

  @MainActor fileprivate static func syntheticStateChecks() {
    let voice = CompanionDuplexVoice()
    VoiceChecks.check(
      voice.engine == nil && voice.synthesizer == nil && !voice.listening, "init is inert")
    var transcripts: [String] = []
    var stopped = 0
    var interrupts = 0
    var speakingEvents: [Bool] = []
    voice.onTranscript = { transcripts.append($0) }
    voice.onStopped = { stopped += 1 }
    voice.onInterrupt = { interrupts += 1 }
    voice.onSpeaking = { speakingEvents.append($0) }
    voice.listening = true
    let token = voice.generation
    let round = CompanionVoiceRound(request: SFSpeechAudioBufferRecognitionRequest(), startedAt: 1)
    round.text = "synthetic first turn"
    round.heardSpeech = true
    voice.rounds[1] = round
    voice.finishRound(1, token: token)
    voice.finishRound(1, token: token)
    VoiceChecks.check(transcripts == ["synthetic first turn"], "final delivered once")
    VoiceChecks.check(interrupts == 1, "only a confirmed turn interrupts")
    let noise = CompanionVoiceRound(request: SFSpeechAudioBufferRecognitionRequest(), startedAt: 1)
    noise.text = "synthetic phantom"
    voice.rounds[2] = noise
    voice.finishRound(2, token: token)
    VoiceChecks.check(transcripts.count == 1, "no audio activity cannot emit text")
    let next = CompanionVoiceRound(request: SFSpeechAudioBufferRecognitionRequest(), startedAt: 1)
    next.text = "synthetic second turn"
    next.heardSpeech = true
    voice.rounds[3] = next
    voice.currentRound = 3
    voice.recognized(
      "late old result", final: true, failed: false, noSpeech: false, roundID: 1, token: token)
    VoiceChecks.check(
      voice.currentRound == 3 && next.text == "synthetic second turn", "late prior round ignored")
    voice.receive(
      .init(time: 2, voiced: true, sustained: true, invalid: false, roundID: 3), token: token)
    voice.receive(
      .init(time: 2.1, voiced: true, sustained: true, invalid: false, roundID: 3), token: token)
    VoiceChecks.check(
      interrupts == 1 && voice.listening, "two unconfirmed onsets do not interrupt a pending answer"
    )
    voice.finishRound(3, token: token)
    VoiceChecks.check(
      transcripts.count == 2 && interrupts == 2, "consecutive confirmed turns interrupt once each")
    voice.echo.begin("Synthetic assistant sentence.")
    let echo = CompanionVoiceRound(request: SFSpeechAudioBufferRecognitionRequest(), startedAt: 1)
    echo.text = "assistant sentence"
    echo.heardSpeech = true
    voice.rounds[4] = echo
    voice.finishRound(4, token: token)
    VoiceChecks.check(
      transcripts.count == 2 && interrupts == 2, "speaker echo cannot cancel a turn")
    voice.accept("delayed old answer", id: 2, token: token)
    VoiceChecks.check(transcripts.count == 2 && interrupts == 2, "late decode cannot interrupt")
    voice.stop()
    voice.stop()
    VoiceChecks.check(
      stopped == 1 && voice.rounds.isEmpty && voice.capture == nil, "stop cancels and is idempotent"
    )
    voice.recognized(
      "late final", final: true, failed: false, noSpeech: false, roundID: 3, token: token)
    voice.receive(.init(time: 3, voiced: false, sustained: false, invalid: true), token: token)
    VoiceChecks.check(
      transcripts.count == 2 && stopped == 1, "old generation cannot publish or stop again")
    voice.fail("Synthetic unavailable resource", token: voice.generation)
    VoiceChecks.check(stopped == 2, "startup failure reports stopped")
    voice.listening = true
    voice.speaking = true
    voice.silence()
    VoiceChecks.check(
      voice.listening && !voice.speaking && speakingEvents == [false], "silence preserves session")
    voice.stop()
    voice.speaking = true
    voice.onSpeaking = { _ in voice.stop() }
    voice.speak("synthetic preview", voiceID: "synthetic-unavailable")
    VoiceChecks.check(
      voice.engine == nil && voice.synthesizer == nil,
      "reentrant stop prevents preview from starting")
    voice.speaking = true
    voice.start(localeID: "en-US")
    VoiceChecks.check(
      !voice.starting && !voice.listening && voice.engine == nil,
      "reentrant stop prevents permission request")
    let endpoint = CompanionVoiceRound(
      request: SFSpeechAudioBufferRecognitionRequest(), startedAt: 10)
    endpoint.matchesTrigger = true
    VoiceChecks.check(!endpoint.canWake(at: 11, final: true), "silent final cannot wake")
    endpoint.heardSpeech = true
    endpoint.lastVoiceAt = 10.1
    endpoint.lastTextAt = 10.2
    VoiceChecks.check(!endpoint.canWake(at: 10.4, final: false), "partial prefix waits")
    VoiceChecks.check(endpoint.canWake(at: 10.4, final: true), "final wakes immediately")
    VoiceChecks.check(endpoint.canWake(at: 10.6, final: false), "stable match wakes")
    endpoint.matchesTrigger = false
    VoiceChecks.check(!endpoint.canWake(at: 10.8, final: true), "revised match cancels wake")
    endpoint.text = "synthetic endpoint"
    endpoint.lastTextAt = 11
    endpoint.lastVoiceAt = 11.1
    VoiceChecks.check(
      !endpoint.shouldEnd(at: 11.8) && endpoint.shouldEnd(at: 12), "endpoint waits for quiet")
    endpoint.lastVoiceAt = 12
    VoiceChecks.check(!endpoint.shouldEnd(at: 12.5), "continued speech defers endpoint")
    endpoint.text = ""
    VoiceChecks.check(
      !endpoint.shouldEnd(at: 54) && endpoint.shouldEnd(at: 55), "bounded idle recognition rotation"
    )
    voice.onSpeaking = nil
    voice.stop()
    let stalled = CompanionDuplexVoice()
    stalled.speaking = true
    stalled.speechMailbox = CompanionVoiceMailbox()
    stalled.speechBudget = CompanionSpeechBudget(start: Self.now - 200)
    var ended = 0
    var failures = 0
    stalled.onSpeaking = { if !$0 { ended += 1 } }
    stalled.onStatus = { _ in failures += 1 }
    stalled.tick()
    stalled.tick()
    VoiceChecks.check(
      ended == 1 && failures == 1 && stalled.speechMailbox == nil,
      "stalled playback ends once without replay")
    stalled.stop()
  }
}

@main
private struct VoiceSyntheticHarness {
  @MainActor static func main() async {
    guard let cue = CompanionDuplexVoice.readyCue(), let pcm = CompanionVoicePCM(cue) else {
      fatalError("invalid readiness cue")
    }
    VoiceChecks.check(pcm.samples.count == 1920 && pcm.rate == 24_000, "80 ms readiness cue")
    let peak = pcm.samples.map { abs($0) }.max() ?? 0
    VoiceChecks.check(peak > 0.05 && peak <= 0.091, "quiet nonzero cue")
    VoiceChecks.check(
      pcm.samples.first == 0 && abs(pcm.samples.last ?? 1) < 0.001, "cue fades at both edges")
    for (text, match) in [
      ("小智，小智！", true), ("小志小志", true), ("我在说小智小智", false),
      ("小知小知", true), ("小知", false), ("小智", false), ("小智小智，你叫什么", false), ("", false),
    ] {
      VoiceChecks.check(
        CompanionDuplexVoice.heardWakeWord(text, phrase: "小智小智") == match, "wake phrase " + text)
    }
    CompanionWhisper.backlogChecks()
    var budget = CompanionSpeechBudget(start: 0, first: 60, stall: 30)
    VoiceChecks.check(budget.deadline == 60, "first packet has independent cold-start budget")
    budget.progress(at: 15)
    VoiceChecks.check(budget.deadline > 24, "a 9s pause after the first packet is safe")
    budget.progress(at: 24)
    VoiceChecks.check(budget.deadline == 54, "a stalled continuation has a finite timeout")
    budget.drain(at: 25, remaining: 0.48)
    VoiceChecks.check(abs(budget.deadline - 33.48) < 0.001, "only unplayed PCM extends drain")
    budget.progress(at: 166)
    VoiceChecks.check(budget.deadline == 180, "hard generation deadline")
    budget.drain(at: 170, remaining: 100)
    VoiceChecks.check(budget.deadline == 180, "hard drain deadline")
    let legacy = CompanionKokoro.catalog(extended: false)
    let extended = CompanionKokoro.catalog(extended: true)
    VoiceChecks.check(legacy.map(\.speaker) == [3, 4, 5], "existing pack has three voices")
    VoiceChecks.check(extended.map(\.speaker) == [6, 8, 21, 3, 4, 5], "explicit speaker mapping")
    VoiceChecks.check(
      extended.suffix(3).map(\.id) == legacy.map(\.id), "manual choices survive upgrade")
    VoiceChecks.check(Set(extended.map(\.id)).count == 6, "voice IDs are unique")
    var endpoint = CompanionEndpoint()
    let silent = CompanionUtterance(rate: 24_000, audio: Data(count: 9600))
    for _ in 0..<12 {
      VoiceChecks.check(
        endpoint.append(silent, voiced: false, sustained: true) == nil && !endpoint.active,
        "held onset without current speech cannot start a second turn")
    }
    VoiceChecks.check(
      endpoint.append(silent, voiced: true, sustained: true) == nil && endpoint.active,
      "speech opens a turn")
    for _ in 0..<4 {
      VoiceChecks.check(
        endpoint.append(silent, voiced: false, sustained: false) == nil,
        "brief breath does not split a short request")
    }
    let complete = endpoint.append(silent, voiced: false, sustained: false)
    VoiceChecks.check(
      complete?.audio.count == 11 * 9600 && !endpoint.active,
      "bounded lead-in and quiet endpoint")
    for _ in 0..<52 { _ = endpoint.append(silent, voiced: true, sustained: true) }
    for _ in 0..<6 {
      VoiceChecks.check(
        endpoint.append(silent, voiced: false, sustained: false) == nil,
        "long speech keeps the longer pause")
    }
    VoiceChecks.check(
      endpoint.append(silent, voiced: false, sustained: false) != nil,
      "long speech still ends after 680 ms")
    await CompanionDuplexVoice.permissionChecks()
    CompanionDuplexVoice.syntheticStateChecks()
    await CompanionDuplexVoice.lipChecks()
    var detector = CompanionVoiceDetector()
    for i in 0..<20 {
      let e = detector.measure(rms: 0.0004, duration: 0.02, time: Double(i) * 0.02, playing: true)
      VoiceChecks.check(!e.voiced && !e.sustained, "quiet playback residual stays quiet")
    }
    var hardware = CompanionVoiceDetector()
    _ = hardware.measure(rms: 0.03, duration: 0.11, time: 1, playing: false)
    VoiceChecks.check(
      hardware.measure(rms: 0.03, duration: 0.11, time: 1.111, playing: false).sustained,
      "continuous 110 ms hardware buffers sustain onset")
    VoiceChecks.check(
      !hardware.measure(rms: 0.03, duration: 0.11, time: 1.4, playing: false).sustained,
      "actual silence between large buffers resets onset")
    var final = detector.measure(rms: 0.03, duration: 0.02, time: 1, playing: true)
    VoiceChecks.check(final.voiced && !final.sustained, "single sound cannot interrupt")
    for i in 1...10 {
      final = detector.measure(rms: 0.03, duration: 0.02, time: 1 + Double(i) * 0.02, playing: true)
    }
    VoiceChecks.check(final.sustained, "sustained near speech interrupts during playback")
    final = detector.measure(rms: 0, duration: 0.02, time: 1.5, playing: true)
    VoiceChecks.check(!final.sustained, "silence resets onset")
    final = detector.measure(rms: 0.5, duration: 0.02, time: 1.52, playing: true, speechLike: false)
    VoiceChecks.check(!final.voiced, "out of speech band noise cannot interrupt")
    VoiceChecks.check(
      detector.measure(rms: .nan, duration: 0.02, time: 2, playing: false).invalid,
      "invalid level fails closed")
    VoiceChecks.check(
      detector.measure(rms: 0.1, duration: 0, time: 2, playing: false).invalid,
      "invalid duration fails closed")
    var echo = CompanionVoiceEcho()
    echo.begin("Hello, synthetic WORLD! 你好世界。")
    VoiceChecks.check(echo.matches("synthetic world", at: 1), "echo ignores case and punctuation")
    VoiceChecks.check(echo.matches("你好世界", at: 1), "echo supports CJK")
    VoiceChecks.check(!echo.matches("please stop now", at: 1), "new user words pass")
    echo.end(at: 10)
    VoiceChecks.check(echo.matches("hello", at: 10.4), "short acoustic tail suppressed")
    VoiceChecks.check(!echo.matches("hello", at: 10.7), "real user repetition works after tail")
    echo.expire(at: 11)
    VoiceChecks.check(!echo.matches("hello", at: 10), "expired reference cleared")
    for kind in [
      AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatFloat64, .pcmFormatInt16, .pcmFormatInt32,
    ] {
      for interleaved in [false, true] {
        guard
          let format = AVAudioFormat(
            commonFormat: kind, sampleRate: 48_000, channels: 2, interleaved: interleaved),
          let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)
        else { fatalError("synthetic allocation") }
        input.frameLength = 480
        let buffers = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
        for b in buffers { memset(b.mData!, 0, Int(b.mDataByteSize)) }
        switch kind {
        case .pcmFormatFloat32:
          input.floatChannelData![0][0] = 0.5
        case .pcmFormatFloat64:
          buffers[0].mData!.assumingMemoryBound(to: Double.self)[0] = 0.5
        case .pcmFormatInt16:
          input.int16ChannelData![0][0] = 16_384
        case .pcmFormatInt32:
          input.int32ChannelData![0][0] = 1_073_741_824
        default: fatalError("test format")
        }
        guard let packet = CompanionVoicePCM(input), let output = packet.resampled() else {
          fatalError("conversion")
        }
        VoiceChecks.check(
          packet.samples.count == 480 && abs(packet.samples[0] - 0.25) < 0.0001,
          "safe mono conversion")
        VoiceChecks.check(
          output.frameLength == 240 && output.format.sampleRate == 24_000, "fixed player format")
      }
    }
    let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    let invalid = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64)!
    invalid.frameLength = 64
    for i in 0..<64 { invalid.floatChannelData![0][i] = 0 }
    invalid.floatChannelData![0][2] = .nan
    VoiceChecks.check(CompanionVoicePCM(invalid) == nil, "NaN samples rejected")
    invalid.floatChannelData![0][2] = .infinity
    VoiceChecks.check(CompanionVoicePCM(invalid) == nil, "infinite samples rejected")
    invalid.floatChannelData![0][2] = 10
    VoiceChecks.check(CompanionVoicePCM(invalid) == nil, "out of bounds samples rejected")
    invalid.floatChannelData![0][2] = 0
    let mailbox = CompanionVoiceMailbox()
    mailbox.receive(invalid)
    invalid.frameLength = 0
    mailbox.receive(invalid)
    VoiceChecks.check(mailbox.drain().count == 2, "PCM and synthesis end retained in order")
    invalid.frameLength = 64
    mailbox.receive(invalid)
    VoiceChecks.check(mailbox.drain().isEmpty, "late synthesis packet dropped")
    func totalSamples(_ packets: [CompanionVoicePacket]) -> Int {
      packets.reduce(0) { count, packet in
        guard case .pcm(let pcm) = packet else { return count }
        return count + pcm.samples.count
      }
    }
    let burst = CompanionVoiceMailbox()
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 24_000)!
    buffer.frameLength = 24_000
    memset(buffer.floatChannelData![0], 0, 24_000 * MemoryLayout<Float>.size)
    buffer.frameLength = 256
    for _ in 0..<383 { burst.receive(buffer) }
    buffer.frameLength = 1
    burst.receive(buffer)
    let chunks = burst.drain()
    VoiceChecks.check(totalSamples(chunks) == 383 * 256, "short utterance burst retained")
    if case .end? = chunks.last {
      VoiceChecks.check(true, "single frame terminates synthesis")
    } else {
      fatalError("missing single frame terminator")
    }

    let overflow = CompanionVoiceMailbox()
    buffer.frameLength = 24_000
    for _ in 0..<121 { overflow.receive(buffer) }
    let packets = overflow.drain()
    VoiceChecks.check(packets.count == 1, "synthesis mailbox bounded")
    if case .invalid = packets[0] {
      VoiceChecks.check(true, "overflow explicit failure")
    } else {
      fatalError("overflow was not rejected")
    }
    let closed = CompanionVoiceMailbox()
    closed.receive(invalid)
    closed.close()
    closed.receive(invalid)
    VoiceChecks.check(closed.drain().isEmpty, "close clears buffers and rejects late delivery")
    let capture = CompanionVoiceCapture()
    invalid.frameLength = 0
    capture.receive(invalid)
    var iterator = capture.events.makeAsyncIterator()
    let invalidEvent = await iterator.next()
    VoiceChecks.check(
      invalidEvent?.invalid == true, "invalid capture buffer becomes controlled failure")
    capture.invalidate()
    invalid.frameLength = 64
    capture.receive(invalid)
    let lateEvent = await iterator.next()
    VoiceChecks.check(lateEvent == nil, "invalidated capture cannot emit")

    for (frequency, expectSpeech) in [(200.0, true), (10_000.0, false)] {
      let waveCapture = CompanionVoiceCapture()
      let waveFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
      let wave = AVAudioPCMBuffer(pcmFormat: waveFormat, frameCapacity: 960)!
      wave.frameLength = 960
      for frame in 0..<12 {
        for i in 0..<960 {
          wave.floatChannelData![0][i] = Float(
            0.06 * sin(2 * Double.pi * frequency * Double(frame * 960 + i) / 48_000))
        }
        waveCapture.receive(wave)
      }
      waveCapture.invalidate()
      var sustained = false
      var voiced = false
      for await event in waveCapture.events {
        sustained = sustained || event.sustained
        voiced = voiced || event.voiced
      }
      VoiceChecks.check(
        sustained == expectSpeech && voiced == expectSpeech,
        "AEC tap speech band waveform classification")
    }
    let concurrentMailbox = CompanionVoiceMailbox()
    DispatchQueue.concurrentPerform(iterations: 128) { _ in
      let localFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
      let localPCM = AVAudioPCMBuffer(pcmFormat: localFormat, frameCapacity: 64)!
      localPCM.frameLength = 64
      memset(localPCM.floatChannelData![0], 0, 64 * MemoryLayout<Float>.size)
      concurrentMailbox.receive(localPCM)
    }
    VoiceChecks.check(
      totalSamples(concurrentMailbox.drain()) == 8192, "concurrent PCM producers safely serialized")
    concurrentMailbox.close()
    DispatchQueue.concurrentPerform(iterations: 64) { _ in
      let localFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
      let localPCM = AVAudioPCMBuffer(pcmFormat: localFormat, frameCapacity: 1)!
      localPCM.frameLength = 1
      localPCM.floatChannelData![0][0] = 0
      concurrentMailbox.receive(localPCM)
    }
    VoiceChecks.check(
      concurrentMailbox.drain().isEmpty, "concurrent producers cannot revive closed playback")

    print(
      "PASS \(VoiceChecks.count) synthetic assertions; no engine, recognizer, permission request, or synthesizer was started."
    )
  }
}
