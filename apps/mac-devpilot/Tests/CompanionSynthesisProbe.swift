import AVFoundation
import Foundation

@main @MainActor struct VoiceCheck {
  static func main() async {
    do {
      for style in CompanionSpeech.Style.allCases { try await verify(style: style) }
    } catch {
      print(error)
      exit(1)
    }
  }
  static func verify(style: CompanionSpeech.Style) async throws {
    let before = AVCaptureDevice.authorizationStatus(for: .audio)
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
      let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000)
    else { throw Failure(line: #line) }
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1_000)
    try engine.start()
    defer {
      player.stop()
      engine.stop()
    }
    func enqueue(_ buffer: AVAudioPCMBuffer) {
      player.scheduleBuffer(buffer, completionHandler: nil)
    }
    var timeline = CompanionLipTimeline()
    let synth = AVSpeechSynthesizer()
    guard let voice = CompanionSpeech.recommended(localeID: "zh-CN"),
      voice.identifier.hasPrefix("com.apple."), voice.language == "zh-CN"
    else { throw Failure(line: #line) }
    let text = "嗨，我是星璃。今天过得怎么样？慢慢说，我在听。"
    let speech = CompanionSpeech.utterance(text, voice: voice, style: style)
    let warm = CompanionSpeech.utterance(text, voice: voice)
    let calm = CompanionSpeech.utterance(text, voice: voice, style: .calm)
    let bright = CompanionSpeech.utterance(text, voice: voice, style: .bright)
    guard speech.voice?.identifier == voice.identifier, speech.speechString == text,
      calm.rate < warm.rate, warm.rate < bright.rate,
      calm.pitchMultiplier < warm.pitchMultiplier, warm.pitchMultiplier < bright.pitchMultiplier
    else { throw Failure(line: #line) }
    let box = CompanionVoiceMailbox()
    synth.write(speech) { buffer in
      box.receive(buffer)
    }
    var samples = 0
    var peak: Float = 0
    for _ in 0..<600 {
      try await Task.sleep(for: .milliseconds(20))
      for packet in box.drain() {
        switch packet {
        case .pcm(let pcm):
          guard let out = pcm.resampled(), let floats = out.floatChannelData?[0] else {
            throw Failure(line: #line)
          }
          samples += Int(out.frameLength)
          for index in 0..<Int(out.frameLength) { peak = max(peak, abs(floats[index])) }
          timeline.append(out)
          enqueue(out)
        case .end:
          player.play()
          var poses: [CompanionLipSync] = []
          var previous = -1
          for _ in 0..<(samples / 1_000 + 4) {
            guard try engine.renderOffline(1_000, to: output) == .success,
              let position = CompanionLipTimeline.position(of: player),
              position > previous
            else { throw Failure(line: #line) }
            let pose = timeline.pose(for: player)
            guard pose == timeline.pose(rendered: position),
              [pose.open, pose.round, pose.spread].allSatisfy({ (0...1).contains($0) })
            else { throw Failure(line: #line) }
            poses.append(pose)
            previous = position
          }
          let open = poses.filter { $0.open > 0.1 }.count
          let round = poses.filter { $0.round > 0.1 }.count
          let spread = poses.filter { $0.spread > 0.1 }.count
          print(
            "Offline lip frames:", poses.count, "open:", open, "round:", round, "spread:", spread,
            "final neutral:", poses.last == .neutral)
          print(
            "Voice:", voice.identifier, style.rawValue, "24kHz samples:", samples, "peak:", peak, "micStatusUnchanged:",
            before == AVCaptureDevice.authorizationStatus(for: .audio))
          guard before == AVCaptureDevice.authorizationStatus(for: .audio),
            samples > 12000 && peak > 0.001, previous >= samples,
            open > 10, round > 0, spread > 0, poses.last == .neutral
          else { throw Failure(line: #line) }
          return
        default: throw Failure(line: #line)
        }
      }
    }
    throw Failure(line: #line)
  }
  struct Failure: Error { let line: Int }
}
