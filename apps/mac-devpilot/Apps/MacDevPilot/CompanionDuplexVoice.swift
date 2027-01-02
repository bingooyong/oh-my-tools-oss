import AVFoundation
import CoreAudio
import Foundation
import Speech

/// One policy for the real player, the settings sample and the offline renderer.
@MainActor
enum CompanionSpeech {
  enum Style: String, Codable, CaseIterable, Sendable {
    case warm = "温柔"
    case bright = "明快"
    case calm = "沉静"
  }

  static func recommended(localeID: String) -> AVSpeechSynthesisVoice? {
    // Enumerate in this process. Some Apple voices are unavailable to third-party apps.
    let voices = AVSpeechSynthesisVoice.speechVoices().filter {
      $0.language == localeID && $0.identifier.hasPrefix("com.apple.")
    }
    let standard = AVSpeechSynthesisVoice(language: localeID)
    func priority(_ voice: AVSpeechSynthesisVoice) -> (Int, Int, Int) {
      (
        Int(voice.quality.rawValue), voice.gender == .female ? 1 : 0,
        voice.identifier == standard?.identifier ? 1 : 0
      )
    }
    return voices.max { priority($0) < priority($1) }
  }

  static func utterance(
    _ text: String, voice: AVSpeechSynthesisVoice, style: Style = .warm
  ) -> AVSpeechUtterance {
    let line = AVSpeechUtterance(string: text)
    line.voice = voice
    let question = text.last == "?" || text.last == "？"
    let rate: Float
    let pitch: Float
    switch style {
    case .warm: (rate, pitch) = (0.95, 1.025)
    case .bright: (rate, pitch) = (1.04, 1.085)
    case .calm: (rate, pitch) = (0.90, 0.965)
    }
    line.rate = AVSpeechUtteranceDefaultSpeechRate * rate
    line.pitchMultiplier = pitch + (question ? 0.018 : 0)
    return line
  }
}

/// Optional, explicitly installed offline pack. Only fixed voice indices enter the command line.
enum CompanionKokoro {
  struct Voice: Sendable {
    let id: String
    let name: String
    let speaker: Int
  }

  static func catalog(extended: Bool) -> [Voice] {
    var options = [
      Voice(id: "kokoro.zf_001", name: "星璃", speaker: 3),
      Voice(id: "kokoro.zf_002", name: "清禾", speaker: 4),
      Voice(id: "kokoro.zf_003", name: "晚晴", speaker: 5),
    ]
    if extended {
      options.insert(
        contentsOf: [
          Voice(id: "kokoro.zf_004", name: "知夏", speaker: 6),
          Voice(id: "kokoro.zf_006", name: "若澜", speaker: 8),
          Voice(id: "kokoro.zf_032", name: "舒宁", speaker: 21),
        ], at: 0)
    }
    return options
  }

  static var options: [Voice] {
    catalog(
      extended: FileManager.default.isReadableFile(
        atPath: folder.appending(path: "prosody-v2").path))
  }
  static var voices: [String] { options.map(\.id) }
  private static let folder = URL.applicationSupportDirectory
    .appending(path: "MacDevPilot/Voice/Kokoro-v1", directoryHint: .isDirectory)

  static var installed: Bool {
    let files = FileManager.default
    return files.isExecutableFile(atPath: folder.appending(path: "bin/python").path)
      && ["ready", "speak.py", "kokoro-int8-multi-lang-v1_1/model.int8.onnx"].allSatisfy {
        files.isReadableFile(atPath: folder.appending(path: $0).path)
      }
  }

  fileprivate static func start(
    _ text: String, voiceID: String, style: CompanionSpeech.Style, mailbox: CompanionVoiceMailbox
  ) throws -> Process {
    guard installed, let voice = options.first(where: { $0.id == voiceID }), text.utf8.count <= 8192
    else { throw CocoaError(.fileReadNoSuchFile) }
    let speed =
      switch style {
      case .warm: "0.97"
      case .bright: "1.06"
      case .calm: "0.90"
      }
    let input = Pipe()
    let output = Pipe()
    let child = Process()
    child.executableURL = folder.appending(path: "bin/python")
    child.arguments = [
      "-I", "-B", folder.appending(path: "speak.py").path, String(voice.speaker), speed,
    ]
    child.environment = ["PATH": "/usr/bin:/bin", "LC_CTYPE": "UTF-8"]
    child.currentDirectoryURL = folder
    child.standardInput = input
    child.standardOutput = output
    child.standardError = FileHandle.nullDevice
    try child.run()
    DispatchQueue.global(qos: .userInitiated).async {
      let writer = input.fileHandleForWriting
      let reader = output.fileHandleForReading
      defer { try? reader.close() }
      do {
        try writer.write(contentsOf: Data(text.utf8))
        try writer.close()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)
        else { throw CocoaError(.fileReadCorruptFile) }
        var pending = Data()
        while let block = try reader.read(upToCount: 32768), !block.isEmpty {
          pending.append(block)
          // Pipes can split a sample. Avoid sending a one-frame Apple end sentinel.
          let frames = pending.count / 4
          guard frames > 1 else { continue }
          guard
            let buffer = AVAudioPCMBuffer(
              pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
            let samples = buffer.floatChannelData?[0]
          else { throw CocoaError(.fileReadCorruptFile) }
          buffer.frameLength = AVAudioFrameCount(frames)
          pending.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples, count: frames * 4))
          pending.removeFirst(frames * 4)
          mailbox.receive(buffer)
        }
        child.waitUntilExit()
        guard child.terminationStatus == 0, pending.count == 0,
          let end = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1)
        else { throw CocoaError(.fileReadCorruptFile) }
        mailbox.receive(end)
      } catch {
        try? writer.close()
        if child.isRunning { child.terminate() }
        mailbox.fail()
      }
    }
    return child
  }
}

private enum CompanionVoicePipe {
  static func read(_ count: Int, from handle: FileHandle) throws -> Data {
    var data = Data()
    while data.count < count {
      guard let chunk = try handle.read(upToCount: count - data.count), !chunk.isEmpty else {
        throw CompanionVoiceFailure.unavailable
      }
      data.append(chunk)
    }
    return data
  }
}

/// One streaming process per voice session. Keep it warm between lines, close on interruption.
private final class CompanionQwenSession {
  private let child = Process()
  private let input = Pipe()
  private let output = Pipe()
  private let queue = DispatchQueue(label: "devpilot.voice.qwen", qos: .userInitiated)
  var running: Bool { child.isRunning }

  init() throws {
    let folder = CompanionQwen.folder
    child.executableURL = folder.appending(path: "python3")
    child.arguments = ["-I", "-B", folder.appending(path: "speak.py").path]
    child.currentDirectoryURL = folder
    child.environment = [
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "LC_CTYPE": "UTF-8",
      "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
    ]
    child.standardInput = input
    child.standardOutput = output
    child.standardError = FileHandle.nullDevice
    guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
      throw CompanionVoiceFailure.unavailable
    }
    try child.run()
  }

  func submit(
    _ text: String, id: String, style: CompanionSpeech.Style, mailbox: CompanionVoiceMailbox
  ) throws {
    guard let voice = CompanionQwen.options.first(where: { $0.id == id }) else {
      throw CompanionVoiceFailure.unavailable
    }
    let direction: String =
      switch style {
      case .warm: "warm"
      case .bright: "bright"
      case .calm: "calm"
      }
    let line =
      try JSONEncoder().encode(["speaker": voice.speaker, "style": direction, "text": text])
      + Data([10])
    guard line.count <= 16_384 else { throw CompanionVoiceFailure.unavailable }
    let writer = input.fileHandleForWriting
    let reader = output.fileHandleForReading
    queue.async {
      do {
        try writer.write(contentsOf: line)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1) else {
          throw CompanionVoiceFailure.unavailable
        }
        var total = 0
        while true {
          let header = try CompanionVoicePipe.read(4, from: reader)
          let frames = header.withUnsafeBytes {
            Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)))
          }
          if frames == 0 { break }
          total += frames
          guard (2...12_000).contains(frames), total <= 120 * 24_000,
            let buffer = AVAudioPCMBuffer(
              pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
            let samples = buffer.floatChannelData?[0]
          else { throw CocoaError(.fileReadCorruptFile) }
          let pcm = try CompanionVoicePipe.read(frames * 4, from: reader)
          buffer.frameLength = AVAudioFrameCount(frames)
          pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples, count: pcm.count))
          mailbox.receive(buffer)
        }
        guard total > 0, let end = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1) else {
          throw CocoaError(.fileReadCorruptFile)
        }
        mailbox.receive(end)
      } catch {
        mailbox.fail()
      }
    }
  }

  deinit {
    if child.isRunning { child.terminate() }
  }
}

enum CompanionQwen {
  struct Voice: Sendable {
    let id: String
    let name: String
    let speaker: String
  }

  static let options = [
    Voice(id: "qwen.vivian", name: "Vivian", speaker: "vivian"),
    Voice(id: "qwen.serena", name: "Serena", speaker: "serena"),
  ]
  fileprivate static let folder = URL.applicationSupportDirectory
    .appending(path: "MacDevPilot/Voice/Qwen-v1", directoryHint: .isDirectory)

  static var installed: Bool {
    let files = FileManager.default
    let model = "Qwen3-TTS-12Hz-1.7B-CustomVoice-4bit"
    return files.isExecutableFile(atPath: folder.appending(path: "python3").path)
      && [
        "ready", "speak.py", "\(model)/model.safetensors",
        "\(model)/speech_tokenizer/model.safetensors",
      ].allSatisfy {
        files.isReadableFile(atPath: folder.appending(path: $0).path)
      }
  }
}

/// Optional Mandarin recognizer. The audio tap never waits for Python or writes to a pipe.
@MainActor
final class CompanionWhisper {
  private static let folder = URL.applicationSupportDirectory
    .appending(path: "MacDevPilot/Voice/Whisper-v1", directoryHint: .isDirectory)

  static func available(_ localeID: String) -> Bool {
    guard localeID == "zh-CN" else { return false }
    let files = FileManager.default
    return files.isExecutableFile(atPath: folder.appending(path: "python3").path)
      && ["ready", "recognize.py", "model/config.json", "model/weights.safetensors"].allSatisfy {
        files.isReadableFile(atPath: folder.appending(path: $0).path)
      }
  }

  private let child = Process()
  private let input = Pipe()
  private let output = Pipe()
  private let queue = DispatchQueue(label: "devpilot.voice.whisper", qos: .userInitiated)
  private struct Request {
    let segment: CompanionUtterance
    let completion: @MainActor (String?) -> Void
  }
  private var waiting: [Request] = []
  private var stopped = false
  var decoding: Bool { !waiting.isEmpty || (readyForAudio && deadline != nil) }
  private(set) var readyForAudio = false
  private(set) var usingWakeModel = false
  private var conversationRequested = false

  // Only W-capable helpers accept a switch frame. Serialize it before
  // the first question, even for a manual open during warm-up.
  func beginConversation() {
    conversationRequested = true
    guard usingWakeModel else { return }
    usingWakeModel = false
    let writer = input.fileHandleForWriting
    queue.async {
      do { try writer.write(contentsOf: Data(count: 8)) } catch { try? writer.close() }
    }
  }
  var onReady: (@MainActor (Bool) -> Void)?
  private var deadline: TimeInterval?
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
  var expired: Bool {
    !child.isRunning || deadline.map { now >= $0 } == true
  }

  // The Python ready byte only indicates model loading. Run the first inference
  // on a nonverbal impulse, never on a room recording or a user's wake word.
  private nonisolated static func decode(
    _ segment: CompanionUtterance, writer: FileHandle, reader: FileHandle
  ) throws -> String? {
    let header = [segment.rate.littleEndian, UInt32(segment.audio.count / 4).littleEndian]
    try writer.write(contentsOf: header.withUnsafeBytes { Data($0) })
    try writer.write(contentsOf: segment.audio)
    let size = try CompanionVoicePipe.read(4, from: reader)
    let length = size.withUnsafeBytes {
      Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)))
    }
    guard length <= 8192 else { throw CompanionVoiceFailure.unavailable }
    return String(data: try CompanionVoicePipe.read(length, from: reader), encoding: .utf8)
  }

  func launch(
    prime: Bool = false, standby: Bool = false, ready: @escaping @MainActor (Bool) -> Void
  ) throws {
    child.executableURL = Self.folder.appending(path: "python3")
    child.arguments = ["-I", "-B", Self.folder.appending(path: "recognize.py").path]
    child.currentDirectoryURL = Self.folder
    child.environment = [
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "LC_CTYPE": "UTF-8",
      "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
    ]
    if standby { child.environment?["DEVPILOT_WHISPER_STANDBY"] = "1" }
    child.standardInput = input
    child.standardOutput = output
    child.standardError = FileHandle.nullDevice
    guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
      throw CompanionVoiceFailure.unavailable
    }
    try child.run()
    onReady = ready
    let reader = output.fileHandleForReading
    let writer = input.fileHandleForWriting
    deadline = now + (prime ? 90 : 60)
    queue.async { [weak self] in
      let response = try? CompanionVoicePipe.read(1, from: reader)
      let lightweight = standby && response == Data("W".utf8)
      var loaded = lightweight || response == Data("R".utf8)
      if loaded && prime {
        var samples = [Float](repeating: 0, count: 4800)
        samples[2400] = 0.02
        let probe = CompanionUtterance(rate: 16000, audio: samples.withUnsafeBytes { Data($0) })
        loaded = (try? Self.decode(probe, writer: writer, reader: reader)) != nil
      }
      let ok = loaded
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.stopped else { return }
        self.deadline = nil
        self.readyForAudio = ok
        self.usingWakeModel = ok && lightweight
        if self.conversationRequested { self.beginConversation() }
        let callback = self.onReady
        self.onReady = nil
        callback?(ok)
        self.decodeNext()
      }
    }
  }

  // Only the active decode owns a timer. While loading or busy keep the two
  // newest waiting segments in memory. An eviction is not a broken pipe.
  @discardableResult
  func submit(_ segment: CompanionUtterance, completion: @escaping @MainActor (String?) -> Void)
    -> Bool
  {
    guard !stopped else { return false }
    let replaced = waiting.count == 2
    if replaced { waiting.removeFirst() }
    waiting.append(Request(segment: segment, completion: completion))
    decodeNext()
    return !replaced
  }

  private func decodeNext() {
    guard !stopped, readyForAudio, deadline == nil, !waiting.isEmpty else { return }
    let request = waiting.removeFirst()
    let segment = request.segment
    let completion = request.completion
    let writer = input.fileHandleForWriting
    let reader = output.fileHandleForReading
    deadline = now + 30
    queue.async { [weak self] in
      let result = try? Self.decode(segment, writer: writer, reader: reader)
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.stopped else { return }
        self.deadline = nil
        completion(result)
        if result != nil { self.decodeNext() }
      }
    }
  }

  func stop() {
    guard !stopped else { return }
    stopped = true
    onReady = nil
    waiting.removeAll()
    if child.isRunning { child.terminate() }
    let writer = input.fileHandleForWriting
    let reader = output.fileHandleForReading
    queue.async {
      try? writer.close()
      try? reader.close()
    }
  }
}

struct CompanionUtterance: Sendable {
  let rate: UInt32
  let audio: Data
}

/// Keep a short lead-in to preserve initial consonants. Silence never starts a decode.
private struct CompanionEndpoint {
  private var bytes = Data()
  private var rate: UInt32 = 0
  private var quiet = 0.0
  private(set) var active = false

  mutating func append(
    _ packet: CompanionUtterance, voiced: Bool, sustained: Bool, standby: Bool = false
  )
    -> CompanionUtterance?
  {
    if rate != packet.rate {
      self = Self()
      rate = packet.rate
    }
    bytes.append(packet.audio)
    if !active && !(voiced && sustained) {
      let limit = Int(rate) * 4 / 2
      if bytes.count > limit { bytes.removeFirst(bytes.count - limit) }
      return nil
    }
    active = true
    quiet = voiced ? 0 : quiet + Double(packet.audio.count / 4) / Double(rate)
    // Keep a breathing pause inside a turn, but release short questions sooner.
    let endPause = standby ? 0.30 : (bytes.count < Int(rate) * 4 * 5 ? 0.50 : 0.68)
    guard quiet >= endPause || bytes.count >= Int(rate) * 4 * 22 else { return nil }
    defer { self = Self() }
    return CompanionUtterance(rate: rate, audio: bytes)
  }
}

// Streaming synthesis may go quiet between sentences even after a short first packet.
private struct CompanionSpeechBudget {
  private let limit: TimeInterval
  private let stall: TimeInterval
  private(set) var deadline: TimeInterval

  init(start: TimeInterval, first: TimeInterval = 8, stall: TimeInterval = 8) {
    limit = start + 180
    self.stall = stall
    deadline = start + first
  }

  mutating func progress(at time: TimeInterval) {
    deadline = min(limit, time + stall)
  }

  mutating func drain(at time: TimeInterval, remaining: TimeInterval) {
    deadline = min(limit, time + 8 + remaining)
  }
}

/// Only model processes and a fixed acknowledgment. Never contains a capture graph,
/// personal text, or recorded samples. Single-use process handoff to an active session.
@MainActor
final class CompanionVoiceWarmup {
  private var recognizer: CompanionWhisper?
  private var generator: CompanionQwenSession?
  private var job: Task<Void, Never>?
  private var identity: String?
  private var response: [CompanionVoicePCM] = []
  private var recognizerHandedOff = false
  private var epoch = UUID()

  func prime(locale: String, voice: String?, style: CompanionSpeech.Style, standby: Bool) {
    guard locale == "zh-CN" else { return }
    // A previous conversation consumed the recognizer. Standby should be ready again
    // without synthesizing the same acknowledgment a second time.
    if job != nil {
      if standby && recognizerHandedOff && recognizer == nil && CompanionWhisper.available(locale) {
        startRecognizer(standby: true)
      }
      return
    }
    let id = voice ?? CompanionQwen.options[0].id
    let token = epoch
    // Standby can start synchronously before the warm-up task gets scheduled.
    if CompanionWhisper.available(locale) { startRecognizer(standby: standby) }
    // The listener may take ownership immediately. Wait for that same decoder,
    // without retaining it or racing its cold start with a second large model.
    job = Task { [weak self, weak decoder = recognizer] in
      guard let self, !Task.isCancelled, epoch == token else { return }
      while let decoder, !decoder.readyForAudio && !decoder.expired {
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
      }
      guard !Task.isCancelled, epoch == token else { return }
      if CompanionQwen.installed && CompanionQwen.options.contains(where: { $0.id == id }) {
        let box = CompanionVoiceMailbox()
        do {
          let session = try CompanionQwenSession()
          generator = session
          try session.submit("在呢。", id: id, style: style, mailbox: box)
          var chunks: [CompanionVoicePCM] = []
          let until = ProcessInfo.processInfo.systemUptime + 60
          warm: while !Task.isCancelled, epoch == token,
            ProcessInfo.processInfo.systemUptime < until
          {
            for packet in box.drain() {
              switch packet {
              case .pcm(let pcm):
                guard chunks.count < 24 else { break warm }
                chunks.append(pcm)
              case .end:
                response = chunks
                identity = id + style.rawValue
                break warm
              case .invalid: break warm
              }
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
          }
          box.close()
        } catch { generator = nil }
      }
      guard !Task.isCancelled, epoch == token else { return }
      do { try await Task.sleep(for: .seconds(60)) } catch { return }
      guard epoch == token else { return }
      generator = nil
      if !standby || recognizer?.readyForAudio != true {
        recognizer?.stop()
        recognizer = nil
      }
    }
  }

  private func startRecognizer(standby: Bool) {
    recognizerHandedOff = false
    let token = epoch
    let local = CompanionWhisper()
    do {
      try local.launch(prime: true, standby: standby) { [weak self, weak local] ok in
        guard let self, self.epoch == token, let local, self.recognizer === local else {
          return
        }
        if !ok {
          local.stop()
          self.recognizer = nil
        }
      }
      recognizer = local
    } catch { local.stop() }
  }

  fileprivate func takeRecognizer() -> CompanionWhisper? {
    defer { recognizer = nil }
    guard let recognizer, !recognizer.expired else {
      recognizer?.stop()
      return nil
    }
    recognizerHandedOff = true
    return recognizer
  }

  fileprivate func returnIdleRecognizer(_ local: CompanionWhisper) -> Bool {
    guard recognizer == nil, !local.expired, local.readyForAudio, !local.decoding else {
      return false
    }
    recognizer = local
    recognizerHandedOff = false
    return true
  }

  fileprivate func takeGenerator() -> CompanionQwenSession? {
    guard generator?.running == true else { return nil }
    defer { generator = nil }
    return generator
  }

  fileprivate func acknowledgment(id: String, style: CompanionSpeech.Style) -> [CompanionVoicePCM] {
    identity == id + style.rawValue ? response : []
  }

  func reset() {
    epoch = UUID()
    job?.cancel()
    job = nil
    generator = nil
    recognizer?.stop()
    recognizer = nil
    response.removeAll()
    recognizerHandedOff = false
    identity = nil
  }
}

/// Owns only an explicitly started, memory-only local voice session. Call `stop()` on host shutdown.
/// Synthesis is rendered through the capture engine's output so Voice Processing has an AEC reference.
@MainActor
final class CompanionDuplexVoice {
  var onStatus: ((String) -> Void)?
  var onTranscript: ((String) -> Void)?
  var onInputLevel: ((Double) -> Void)?
  private var lastMeterAt = 0.0
  var onInterrupt: (() -> Void)?
  var onSpeaking: ((Bool) -> Void)?
  var onLipSync: ((CompanionLipSync) -> Void)?
  var onStopped: (() -> Void)?

  weak var warmup: CompanionVoiceWarmup?
  private var trigger: String?
  private var generation: UInt64 = 0
  private var speechGeneration: UInt64 = 0
  private var graphGeneration: UInt64 = 0
  private var nextRound: UInt64 = 0
  private var starting = false
  private var listening = false
  private var speaking = false
  private var engine: AVAudioEngine?
  private var input: AVAudioInputNode?
  private var player: AVAudioPlayerNode?
  private var whisper: CompanionWhisper?
  var processingInput: Bool {
    endpoint.active || whisper?.decoding == true || rounds.values.contains { $0.heardSpeech }
  }
  private var endpoint = CompanionEndpoint()
  private var onsetEcho = CompanionVoiceEcho()
  private var onsetTime = 0.0
  private var recognitionRetry = false
  private var recognizer: SFSpeechRecognizer?
  private var neuralProcess: Process?
  private var qwen: CompanionQwenSession?
  private var qwenPending = false
  private var warmExpressiveVoice = false
  private var synthesizer: AVSpeechSynthesizer?
  private var capture: CompanionVoiceCapture?
  private var speechMailbox: CompanionVoiceMailbox?
  private var captureTask: Task<Void, Never>?
  private var speechTask: Task<Void, Never>?
  private var lipTask: Task<Void, Never>?
  private var lipTimeline = CompanionLipTimeline()
  private var maintenanceTask: Task<Void, Never>?
  private var configurationObserver: (any NSObjectProtocol)?
  private var rounds: [UInt64: CompanionVoiceRound] = [:]
  private var currentRound: UInt64?
  private var echo = CompanionVoiceEcho()
  private var synthesisEnded = false
  private var scheduledBuffers = 0
  private var synthesizedDuration = 0.0
  private var pendingEcho: String?
  private var speechBudget = CompanionSpeechBudget(start: 0)
  private var queuedDuration = 0.0
  private var duckUntil = 0.0
  private var lastAcceptedRound: UInt64 = 0
  private var retry: (text: String, voiceID: String, style: CompanionSpeech.Style)?
  private var permissionCheckAt = 0.0

  init() {}

  // Short, nonverbal acknowledgment on the same echo-cancelled output path.
  // Never waits for a model, touches another device or starts the graph.
  static func readyCue() -> AVAudioPCMBuffer? {
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1920),
      let samples = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<Int(buffer.frameLength) {
      let t = Double(i) / format.sampleRate
      let envelope = sin(.pi * Double(i) / Double(buffer.frameLength - 1))
      samples[i] = Float(0.09 * envelope * envelope * sin(2 * .pi * (580 + 1800 * t) * t))
    }
    return buffer
  }

  func playReadyCue() {
    guard listening, engine?.isRunning == true, speechMailbox == nil, !speaking,
      let player, let cue = Self.readyCue()
    else { return }
    player.scheduleBuffer(cue, completionHandler: nil)
    player.play()
  }

  func prepareExpressiveVoice() {
    warmExpressiveVoice = true
  }

  // An early call can arrive before Qwen has produced the first warm-up buffer.
  // Use an installed Mandarin voice for that acknowledgment only.
  func acknowledge(voiceID: String, style: CompanionSpeech.Style) {
    if voiceID.hasPrefix("qwen.") || CompanionKokoro.voices.contains(voiceID),
      warmup?.acknowledgment(id: voiceID, style: style).isEmpty != false,
      let quick = AVSpeechSynthesisVoice(language: "zh-CN")
    {
      speak("在呢。", voiceID: quick.identifier, style: style)
    } else {
      speak("在呢。", voiceID: voiceID, style: style)
    }
  }

  // Only an idle decoder crosses the boundary. Audio buffers, pending requests,
  // detector state and callback tokens belong to the old graph and are discarded.
  func handOffStandbyRecognizer() {
    guard trigger != nil, let local = whisper, warmup?.returnIdleRecognizer(local) == true else {
      return
    }
    whisper = nil
  }

  func startStandby(phrase: String) {
    trigger = phrase
    start(localeID: "zh-CN")
  }

  static func heardWakeWord(_ text: String, phrase: String) -> Bool {
    let candidate = text.filter { !$0.isPunctuation && !$0.isWhitespace }
    guard !phrase.isEmpty, candidate.count == phrase.count else { return false }
    if candidate == phrase { return true }
    if phrase == "小智小智" && candidate == "小知小知" { return true }
    // Mandarin recognizers can choose a different written name for the same pronunciation.
    guard candidate.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }),
      let sounds = candidate.applyingTransform(.mandarinToLatin, reverse: false)
    else { return false }
    return sounds == phrase.applyingTransform(.mandarinToLatin, reverse: false)
  }

  func start(localeID: String) {
    let wasSpeaking = speaking
    tearDown()
    starting = true
    let token = generation
    if wasSpeaking { publishSpeechEnd() }
    guard generation == token else { return }
    guard !localeID.isEmpty,
      CompanionWhisper.available(localeID)
        || SFSpeechRecognizer(locale: Locale(identifier: localeID)) != nil
    else {
      fail("此语言不支持系统语音识别，请在语音设置中更换识别语言。", token: token)
      return
    }
    guard Self.hasUsageDescription("NSMicrophoneUsageDescription"),
      Self.hasUsageDescription("NSSpeechRecognitionUsageDescription")
    else {
      fail("应用缺少麦克风或语音识别权限说明，请更新应用后重试。", token: token)
      return
    }
    onStatus?("正在检查麦克风与本机语音识别权限…")
    guard generation == token else { return }
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      authorizeSpeech(localeID: localeID, token: token)
    case .notDetermined:
      onStatus?("等待麦克风授权…")
      guard generation == token else { return }
      AVCaptureDevice.requestAccess(for: .audio) { @Sendable [weak self] allowed in
        Task { @MainActor [weak self] in
          guard let self, self.generation == token else { return }
          if allowed {
            self.authorizeSpeech(localeID: localeID, token: token)
          } else {
            self.fail(Self.microphoneDenied, token: token)
          }
        }
      }
    case .denied, .restricted:
      fail(Self.microphoneDenied, token: token)
    @unknown default:
      fail("无法确认麦克风权限，请在系统设置中检查麦克风授权后重试。", token: token)
    }
  }

  /// Also works before `start`: the output-only graph never accesses the microphone node or TCC APIs.
  func speak(_ text: String, voiceID: String) {
    speak(text, voiceID: voiceID, style: .warm)
  }

  func speak(_ text: String, voiceID: String, style: CompanionSpeech.Style) {
    let previousToken = generation
    let previousSpeechToken = speechGeneration
    silence()
    guard generation == previousToken, speechGeneration == previousSpeechToken &+ 1 else { return }
    let token = generation
    guard !starting else {
      onStatus?("请等待语音会话启动后再试听。")
      return
    }
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard text.utf8.count <= 8_192 else {
      onStatus?("播报内容过长，请分成较短的段落后重试。")
      return
    }
    let expressive = CompanionQwen.options.contains { $0.id == voiceID }
    let neural = expressive || CompanionKokoro.voices.contains(voiceID)
    guard
      let voice = neural
        ? AVSpeechSynthesisVoice(language: "zh-CN") : AVSpeechSynthesisVoice(identifier: voiceID),
      voice.identifier.hasPrefix("com.apple.")
    else {
      onStatus?("所选本机音色不可用，请在系统设置→辅助功能→朗读内容中安装 Apple 音色并重新选择。")
      return
    }
    do {
      if engine == nil { try configureOutputOnly() }
    } catch {
      fail("无法开启扬声器，请在系统设置→声音中选择可用输出设备后重试。", token: token)
      return
    }
    guard generation == token else { return }
    speechGeneration &+= 1
    let speechToken = speechGeneration
    let mailbox = CompanionVoiceMailbox()
    speechMailbox = mailbox
    synthesisEnded = false
    scheduledBuffers = 0
    synthesizedDuration = 0
    queuedDuration = 0
    speechBudget = CompanionSpeechBudget(start: Self.now)
    pendingEcho = text
    if neural {
      retry = (text, voice.identifier, style)
      speechBudget = CompanionSpeechBudget(start: Self.now, first: expressive ? 60 : 30, stall: 30)
    } else if let standard = AVSpeechSynthesisVoice(language: voice.language),
      standard.language == voice.language, standard.identifier.hasPrefix("com.apple."),
      standard.identifier != voice.identifier
    {
      retry = (text, standard.identifier, style)
    }
    speechTask = Task { @MainActor [weak self] in
      for await _ in mailbox.signals {
        guard !Task.isCancelled, let self, self.generation == token,
          self.speechGeneration == speechToken
        else { return }
        for packet in mailbox.drain() {
          guard self.generation == token, self.speechGeneration == speechToken else { return }
          self.consume(packet, token: token, speechToken: speechToken)
        }
      }
    }
    ensureMaintenance()
    if expressive, text == "在呢。", let cached = warmup?.acknowledgment(id: voiceID, style: style),
      !cached.isEmpty
    {
      for pcm in cached {
        guard generation == token, speechGeneration == speechToken else { return }
        consume(.pcm(pcm), token: token, speechToken: speechToken)
      }
      if generation == token && speechGeneration == speechToken {
        consume(.end, token: token, speechToken: speechToken)
      }
      return
    }
    if neural {
      do {
        if expressive {
          guard CompanionQwen.installed else { throw CompanionVoiceFailure.unavailable }
          if qwen?.running != true { qwen = try warmup?.takeGenerator() ?? CompanionQwenSession() }
          qwenPending = true
          try qwen?.submit(text, id: voiceID, style: style, mailbox: mailbox)
        } else {
          qwen = nil
          neuralProcess = try CompanionKokoro.start(
            text, voiceID: voiceID, style: style, mailbox: mailbox)
        }
        // The Stop action must also work during model warm-up. Lip movement awaits playback.
        speaking = true
        onSpeaking?(true)
      } catch {
        playbackFailed("本机语音包未就绪。", token: token, speechToken: speechToken)
      }
      return
    }
    let synth = AVSpeechSynthesizer()
    synthesizer = synth
    let utterance = CompanionSpeech.utterance(text, voice: voice, style: style)
    // `write` produces PCM instead of playing on an unrelated output path outside the AEC graph.
    synth.write(utterance) { buffer in mailbox.receive(buffer) }
  }

  /// Cancels playback immediately while keeping capture and the current recognition round alive.
  func silence() {
    if qwenPending { qwen = nil }
    qwenPending = false
    speechGeneration &+= 1
    retry = nil
    if let child = neuralProcess, child.isRunning { child.terminate() }
    neuralProcess = nil
    speechMailbox?.close()
    speechMailbox = nil
    speechTask?.cancel()
    speechTask = nil
    synthesizer?.stopSpeaking(at: .immediate)
    synthesizer = nil
    player?.stop()
    player?.volume = 1
    duckUntil = 0
    clearLipSync()
    synthesisEnded = false
    scheduledBuffers = 0
    pendingEcho = nil
    capture?.setSpeaking(false)
    echo.end(at: Self.now)
    let changed = speaking
    speaking = false
    if !listening && !starting {
      releaseGraph()
      echo = CompanionVoiceEcho()
    }
    if changed { publishSpeechEnd() }
  }

  func stop() {
    let wasActive = starting || listening || engine != nil || synthesizer != nil
    let wasSpeaking = speaking
    tearDown()
    let token = generation
    if wasSpeaking { publishSpeechEnd() }
    guard generation == token else { return }
    if wasActive { onStopped?() }
  }

  private static let microphoneDenied = "麦克风权限未获允许，请到系统设置→隐私与安全性→麦克风开启此应用后重试。"
  private static let speechDenied = "语音识别权限未获允许，请到系统设置→隐私与安全性→语音识别开启此应用后重试。"
  private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  private static func hasUsageDescription(_ key: String) -> Bool {
    guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return false }
    return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func authorizeSpeech(localeID: String, token: UInt64) {
    guard generation == token else { return }
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized:
      beginCapture(localeID: localeID, token: token)
    case .notDetermined:
      onStatus?("等待语音识别授权…")
      guard generation == token else { return }
      SFSpeechRecognizer.requestAuthorization(
        speechPermissionHandler(localeID: localeID, token: token))
    case .denied, .restricted:
      fail(Self.speechDenied, token: token)
    @unknown default:
      fail(Self.speechDenied, token: token)
    }
  }

  // Speech may call back on a TCC worker queue. Inheriting MainActor here traps
  // before the callback body can dispatch to the main actor on Swift 6.
  private func speechPermissionHandler(localeID: String, token: UInt64)
    -> @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void
  {
    { @Sendable [weak self] status in
      let allowed = status == .authorized
      Task { @MainActor [weak self] in
        guard let self, self.generation == token else { return }
        if allowed {
          self.beginCapture(localeID: localeID, token: token)
        } else {
          self.fail(Self.speechDenied, token: token)
        }
      }
    }
  }

  private func beginCapture(localeID: String, token: UInt64) {
    guard generation == token else { return }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      fail(Self.microphoneDenied, token: token)
      return
    }
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      fail(Self.speechDenied, token: token)
      return
    }
    if CompanionWhisper.available(localeID) {
      let loading = warmup?.takeRecognizer()
      let local = loading ?? CompanionWhisper()
      whisper = local
      do {
        let handleReady: @MainActor (Bool) -> Void = { [weak self, weak local] ready in
          guard let self, let local, self.generation == token, self.whisper === local else {
            return
          }
          if ready {
            if self.trigger == nil {
              self.prewarmVoice()
              self.onStatus?("普通话 · Whisper 本机识别已开启，可以随时打断。")
            }
          } else {
            self.fail("Whisper 未能加载，请检查本机识别包后重试。", token: token)
          }
        }
        if loading == nil {
          try local.launch(prime: trigger != nil, standby: trigger != nil, ready: handleReady)
        } else if !local.readyForAudio {
          local.onReady = handleReady
        }
        if trigger == nil { local.beginConversation() }
        startGraph(token: token)
        if local.readyForAudio && listening { handleReady(true) }
        return
      } catch {
        local.stop()
        whisper = nil
      }
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)),
      recognizer.supportsOnDeviceRecognition
    else {
      fail("此语言缺少本机识别资源，请在系统设置→键盘→听写中安装该语言或更换语言后重试；不会使用云端识别。", token: token)
      return
    }
    guard recognizer.isAvailable else {
      fail("本机语音识别暂不可用，请检查听写语言资源并稍后重试；不会使用云端识别。", token: token)
      return
    }
    self.recognizer = recognizer
    startGraph(token: token)
  }

  private func startGraph(token: UInt64) {
    do {
      try Self.requireDevice(input: true)
      try Self.requireDevice(input: false)
      let audioEngine = AVAudioEngine()
      engine = audioEngine
      let input = audioEngine.inputNode
      self.input = input
      // Enabling either I/O node enables both; it must happen before formats, tap, or engine start.
      try input.setVoiceProcessingEnabled(true)
      guard input.isVoiceProcessingEnabled, audioEngine.outputNode.isVoiceProcessingEnabled else {
        throw CompanionVoiceFailure.unavailable
      }
      input.isVoiceProcessingBypassed = false
      input.isVoiceProcessingAGCEnabled = true
      let format = input.outputFormat(forBus: 0)
      guard CompanionVoicePCM.valid(format),
        CompanionVoicePCM.valid(audioEngine.outputNode.inputFormat(forBus: 0)),
        format.sampleRate == audioEngine.outputNode.inputFormat(forBus: 0).sampleRate
      else { throw CompanionVoiceFailure.unavailable }
      try attachPlayer(to: audioEngine)
      let capture = CompanionVoiceCapture(includeAudio: whisper != nil)
      self.capture = capture
      lastMeterAt = 0
      listening = true
      starting = false
      if whisper == nil, !beginRound(token: token) { return }
      captureTask = Task { @MainActor [weak self] in
        for await event in capture.events {
          guard !Task.isCancelled, let self, self.generation == token else { return }
          self.receive(event, token: token)
        }
      }
      // A nil tap format preserves the hardware/Voice Processing negotiated format.
      input.installTap(onBus: 0, bufferSize: 1_024, format: nil) { @Sendable buffer, _ in
        capture.receive(buffer)
      }
      capture.tapInstalled = true
      audioEngine.prepare()
      try audioEngine.start()
      if whisper == nil { prewarmVoice() }
      permissionCheckAt = Self.now + 1
      observeConfiguration(audioEngine, token: token)
      ensureMaintenance()
      if whisper != nil && trigger != nil {
        onStatus?("麦克风已开启 · 正在预热 Whisper，显示「本机待唤醒」后再叫我。")
      } else {
        onStatus?(whisper == nil ? "Apple 本机语音已开启，可以随时开口打断。" : "正在加载 Whisper，已经可以说话。")
      }
    } catch {
      fail("无法启用麦克风回声消除，请选择可用的输入与输出设备、关闭空间音频后重试；不会关闭回声消除继续录音。", token: token)
    }
  }

  private func prewarmVoice() {
    if warmExpressiveVoice && qwen == nil && CompanionQwen.installed {
      qwen = warmup?.takeGenerator() ?? (try? CompanionQwenSession())
    }
  }

  private func configureOutputOnly() throws {
    try Self.requireDevice(input: false)
    let audioEngine = AVAudioEngine()
    engine = audioEngine
    guard CompanionVoicePCM.valid(audioEngine.outputNode.inputFormat(forBus: 0)) else {
      throw CompanionVoiceFailure.unavailable
    }
    try attachPlayer(to: audioEngine)
    audioEngine.prepare()
    try audioEngine.start()
    observeConfiguration(audioEngine, token: generation)
  }

  private func attachPlayer(to audioEngine: AVAudioEngine) throws {
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1) else {
      throw CompanionVoiceFailure.unavailable
    }
    let player = AVAudioPlayerNode()
    self.player = player
    audioEngine.attach(player)
    audioEngine.connect(player, to: audioEngine.mainMixerNode, format: format)
  }

  private static func requireDevice(input: Bool) throws {
    var address = AudioObjectPropertyAddress(
      mSelector: input
        ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        == noErr, device != kAudioObjectUnknown
    else { throw CompanionVoiceFailure.unavailable }
    address.mSelector = kAudioDevicePropertyDeviceIsAlive
    var alive: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &alive) == noErr, alive != 0
    else {
      throw CompanionVoiceFailure.unavailable
    }
  }

  private func observeConfiguration(_ audioEngine: AVAudioEngine, token: UInt64) {
    let graphToken = graphGeneration
    configurationObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: nil
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self, self.graphGeneration == graphToken else { return }
        self.fail("音频设备或格式已变化，语音已停止；请重新选择输入与输出设备后开启。", token: token)
      }
    }
  }

  @discardableResult
  private func beginRound(token: UInt64) -> Bool {
    guard generation == token, listening, let recognizer, recognizer.isAvailable,
      recognizer.supportsOnDeviceRecognition, let capture
    else {
      fail("本机识别资源不可用，语音已停止；请检查听写语言资源后重新开启。", token: token)
      return false
    }
    nextRound &+= 1
    let id = nextRound
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = true
    request.taskHint = trigger == nil ? .dictation : .confirmation
    if let trigger { request.contextualStrings = [trigger] }
    let round = CompanionVoiceRound(request: request, startedAt: Self.now)
    rounds[id] = round
    currentRound = id
    // Swap capture before ending the previous request, so endpoint draining does not lose new audio.
    capture.replaceRequest(request, roundID: id)
    round.task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
      let text = result.map { String($0.bestTranscription.formattedString.prefix(8_192)) }
      let final = result?.isFinal == true
      let code = (error as NSError?)?.code
      let failed = error != nil
      let noSpeech =
        (error as NSError?)?.domain == "kAFAssistantErrorDomain"
        && (error as NSError?)?.code == 1110
      Task { @MainActor [weak self] in
        self?.recognized(
          text, final: final, failed: failed, noSpeech: noSpeech, roundID: id, token: token,
          code: code)
      }
    }
    return true
  }

  private func receive(_ event: CompanionVoiceActivity, token: UInt64) {
    guard generation == token, listening else { return }
    guard !event.invalid else {
      fail("音频设备返回了异常数据，语音已停止；请重新连接音频设备后开启。", token: token)
      return
    }
    // A microphone frame alone does not mean the wake detector is ready.
    // Drop pre-ready frames before both the host's listening signal and segmentation.
    if trigger != nil && whisper?.readyForAudio == false { return }
    if event.time - lastMeterAt >= 0.05 || lastMeterAt == 0 {
      lastMeterAt = event.time
      onInputLevel?(event.level)
      guard generation == token, listening else { return }
    }
    // Lower the output briefly on suspected speech. Noise, echo and empty
    // decodes must not destroy playback or cancel a pending model response.
    if event.voiced && event.sustained && speaking && scheduledBuffers > 0 {
      player?.volume = 0.2
      duckUntil = Self.now + 0.55
    }
    if let whisper, let packet = event.packet {
      if !endpoint.active && event.voiced && event.sustained {
        onsetEcho = echo
        onsetTime = event.time
      }
      if let segment = endpoint.append(
        packet, voiced: event.voiced, sustained: event.sustained, standby: trigger != nil)
      {
        // Do not decode long ambient conversations or act on a stale backlog.
        if trigger != nil && (segment.audio.count > Int(segment.rate) * 4 * 5 || whisper.decoding) {
          return
        }
        nextRound &+= 1
        let id = nextRound
        let reference = onsetEcho
        let captured = onsetTime
        onsetEcho = CompanionVoiceEcho()
        let queued = whisper.submit(segment) { [weak self, weak whisper] result in
          guard let self, let whisper, self.whisper === whisper, self.generation == token,
            self.listening, id > self.lastAcceptedRound
          else { return }
          guard let result else {
            self.fail("Whisper 识别进程中断，请重新开启语音。", token: token)
            return
          }
          let text =
            (result.applyingTransform(
              StringTransform("Traditional-Simplified"), reverse: false) ?? result)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if let trigger = self.trigger {
            guard id == self.nextRound, Self.heardWakeWord(text, phrase: trigger) else { return }
            self.lastAcceptedRound = id
            self.onTranscript?(trigger)
            return
          }
          guard !text.isEmpty, !reference.matches(text, at: captured),
            !self.echo.matches(text, at: Self.now)
          else {
            self.onStatus?("没有听清，请再说一遍。")
            return
          }
          self.onStatus?("普通话 · Whisper 本机识别已开启，可以随时打断。")
          self.accept(text, id: id, token: token)
        }
        if trigger != nil { return }
        onStatus?(
          queued
            ? (whisper.readyForAudio ? "正在识别语音…" : "正在加载 Whisper，已收到语音。")
            : "语音较密，已保留最近两段等待识别。")
      }
      return
    }
    guard let id = currentRound, id == event.roundID, let round = rounds[id] else { return }
    if event.voiced {
      round.lastVoiceAt = event.time
      round.heardSpeech = true
    }
  }

  private func accept(_ text: String, id: UInt64, token: UInt64) {
    guard generation == token, listening, id > lastAcceptedRound else { return }
    lastAcceptedRound = id
    silence()
    guard generation == token, listening else { return }
    onInterrupt?()
    guard generation == token, listening else { return }
    onTranscript?(text)
  }

  private func recognized(
    _ text: String?, final: Bool, failed: Bool, noSpeech: Bool, roundID: UInt64, token: UInt64,
    code: Int? = nil
  ) {
    guard generation == token, listening, let round = rounds[roundID] else { return }
    if let trigger {
      // Keep only a match bit. A partial prefix can still become a longer sentence.
      if let text {
        round.matchesTrigger = Self.heardWakeWord(text, phrase: trigger)
        round.lastTextAt = Self.now
      }
      if final && !failed && round.canWake(at: Self.now, final: true) {
        onTranscript?(trigger)
        return
      }
    }
    if let text, trigger == nil {
      let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !clean.isEmpty, !echo.matches(clean, at: Self.now) {
        if clean != round.text { round.lastTextAt = Self.now }
        round.text = clean
      }
    }
    if final || failed {
      if failed && !noSpeech && !final && !round.closing {
        if !recognitionRetry, currentRound == roundID {
          recognitionRetry = true
          rounds.removeValue(forKey: roundID)
          round.task?.cancel()
          round.request.endAudio()
          if beginRound(token: token) { onStatus?("Apple 本机识别已重新连接，请再说一遍。") }
          return
        }
        let message =
          code == 201
          ? "系统听写未开启。请在系统设置的「键盘」中启用听写，或安装本机 Whisper 普通话识别包。"
          : "Apple 本机识别中断（\(code ?? 0)），请检查听写语言资源后重试。"
        fail(message, token: token)
        return
      }
      if currentRound == roundID {
        currentRound = nil
        guard beginRound(token: token) else { return }
      }
      finishRound(roundID, token: token)
    }
  }

  private func closeRound(_ id: UInt64, token: UInt64, at time: TimeInterval) {
    guard let round = rounds[id], !round.closing else { return }
    round.closing = true
    round.deadline = time + 0.45
    currentRound = nil
    guard beginRound(token: token) else { return }
    round.request.endAudio()
    round.task?.finish()
  }

  private func finishRound(_ id: UInt64, token: UInt64) {
    guard generation == token, let round = rounds.removeValue(forKey: id) else { return }
    round.task?.cancel()
    round.request.endAudio()
    guard !round.text.isEmpty, round.heardSpeech, !echo.matches(round.text, at: Self.now) else {
      return
    }
    // Remove the round before calling the host: synchronous stop/start cannot publish it a second time.
    accept(round.text, id: id, token: token)
  }

  private func ensureMaintenance() {
    guard maintenanceTask == nil else { return }
    maintenanceTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        guard let self else { return }
        self.tick()
        if !self.listening && self.speechMailbox == nil {
          self.maintenanceTask = nil
          return
        }
      }
    }
  }

  private func tick() {
    let token = generation
    let time = Self.now
    echo.expire(at: time)
    if duckUntil > 0 && time >= duckUntil {
      player?.volume = 1
      duckUntil = 0
    }
    if listening {
      if time >= permissionCheckAt {
        permissionCheckAt = time + 1
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
          fail(Self.microphoneDenied, token: token)
          return
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
          fail(Self.speechDenied, token: token)
          return
        }
      }
      if let whisper, whisper.expired {
        let phase = whisper.readyForAudio ? "识别" : "加载"
        fail("Whisper " + phase + "超时或已退出，请稍后重新开启语音。", token: token)
        return
      }
      guard engine?.isRunning == true else {
        fail("音频采集已中断，请检查音频设备后重新开启语音。", token: token)
        return
      }
      for (id, round) in Array(rounds) where round.closing && time >= round.deadline {
        finishRound(id, token: token)
        guard generation == token else { return }
      }
      if let id = currentRound, let round = rounds[id] {
        if let trigger, round.canWake(at: time, final: false) {
          onTranscript?(trigger)
          return
        }
        // The standby recognizer retains no transcript, so rotate it after each
        // spoken phrase too. Prior room speech must not prefix the next wake word.
        if round.shouldEnd(at: time)
          || (trigger != nil && round.heardSpeech && time - round.lastVoiceAt >= 0.6)
        {
          closeRound(id, token: token, at: time)
        }
      }
    }
    guard generation == token else { return }
    if speechMailbox != nil && time >= speechBudget.deadline {
      playbackFailed(
        "本机音色未及时返回音频，请更换已安装的 Apple 音色或缩短播报内容。", token: token,
        speechToken: speechGeneration)
    }
  }

  private func consume(_ packet: CompanionVoicePacket, token: UInt64, speechToken: UInt64) {
    switch packet {
    case .invalid:
      playbackFailed(
        "音色返回了异常或过量音频，请缩短内容或更换已安装的 Apple 音色。", token: token,
        speechToken: speechToken)
    case .end:
      qwenPending = false
      guard synthesizedDuration > 0 else {
        playbackFailed("音色未返回语音，请检查已安装的系统音色。", token: token, speechToken: speechToken)
        return
      }
      synthesisEnded = true
      speechBudget.drain(at: Self.now, remaining: queuedDuration)
      finishPlaybackIfReady(token: token, speechToken: speechToken)
    case .pcm(let pcm):
      retry = nil
      guard let player, let engine, engine.isRunning else {
        fail("扬声器已中断，请检查输出设备后重试。", token: token)
        return
      }
      synthesizedDuration += Double(pcm.samples.count) / pcm.rate
      guard synthesizedDuration <= 120, let buffer = pcm.resampled() else {
        consume(.invalid, token: token, speechToken: speechToken)
        return
      }
      if let pendingEcho {
        echo.begin(pendingEcho)
        self.pendingEcho = nil
        capture?.setSpeaking(true)
      }
      scheduledBuffers += 1
      let duration = Double(buffer.frameLength) / buffer.format.sampleRate
      queuedDuration += duration
      speechBudget.progress(at: Self.now)
      if onLipSync != nil {
        lipTimeline.append(buffer, rendered: CompanionLipTimeline.position(of: player))
      }
      player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self, self.generation == token, self.speechGeneration == speechToken else {
            return
          }
          self.scheduledBuffers -= 1
          self.queuedDuration = max(0, self.queuedDuration - duration)
          self.finishPlaybackIfReady(token: token, speechToken: speechToken)
        }
      }
      if !player.isPlaying { player.play() }
      if lipTask == nil { beginLipSync(speechToken: speechToken) }
      if !speaking {
        speaking = true
        onSpeaking?(true)
      }
    }
  }

  private func beginLipSync(speechToken: UInt64) {
    guard onLipSync != nil else { return }
    lipTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self, self.speechGeneration == speechToken, self.speaking,
          let player = self.player
        else { return }
        self.onLipSync?(self.lipTimeline.pose(for: player))
        // The player clock selects the frame. Throttle UI delivery to at most 24 Hz.
        do { try await Task.sleep(for: .milliseconds(42)) } catch { return }
      }
    }
  }

  private func clearLipSync() {
    lipTask?.cancel()
    lipTask = nil
    lipTimeline = CompanionLipTimeline()
  }

  private func publishSpeechEnd() {
    let speechToken = speechGeneration
    onLipSync?(.neutral)
    if speechGeneration == speechToken { onSpeaking?(false) }
  }

  private func finishPlaybackIfReady(token: UInt64, speechToken: UInt64) {
    guard generation == token, speechGeneration == speechToken, synthesisEnded,
      scheduledBuffers == 0
    else { return }
    silence()
  }

  private func playbackFailed(_ message: String, token: UInt64, speechToken: UInt64) {
    guard generation == token, speechGeneration == speechToken else { return }
    // Retry once, only before any audio. Never repeat a partially spoken answer.
    if let fallback = retry {
      onStatus?("所选音色无法播放，本次改用同语言的系统默认音色。")
      guard generation == token, speechGeneration == speechToken else { return }
      speak(fallback.text, voiceID: fallback.voiceID, style: fallback.style)
      return
    }
    silence()
    guard generation == token, speechGeneration == speechToken &+ 1 else { return }
    onStatus?(message)
  }

  private func fail(_ message: String, token: UInt64) {
    guard generation == token else { return }
    let wasSpeaking = speaking
    tearDown()
    let stoppedToken = generation
    if wasSpeaking { publishSpeechEnd() }
    guard generation == stoppedToken else { return }
    onStatus?(message)
    guard generation == stoppedToken else { return }
    onStopped?()
  }

  private func tearDown() {
    qwen = nil
    qwenPending = false
    generation &+= 1
    retry = nil
    speechGeneration &+= 1
    starting = false
    listening = false
    speaking = false
    pendingEcho = nil
    capture?.invalidate()
    captureTask?.cancel()
    captureTask = nil
    if let child = neuralProcess, child.isRunning { child.terminate() }
    neuralProcess = nil
    speechMailbox?.close()
    speechMailbox = nil
    speechTask?.cancel()
    speechTask = nil
    clearLipSync()
    maintenanceTask?.cancel()
    maintenanceTask = nil
    for round in rounds.values {
      round.task?.cancel()
      round.request.endAudio()
    }
    rounds.removeAll()
    currentRound = nil
    recognizer = nil
    recognitionRetry = false
    whisper?.stop()
    whisper = nil
    endpoint = CompanionEndpoint()
    onsetEcho = CompanionVoiceEcho()
    synthesizer?.stopSpeaking(at: .immediate)
    synthesizer = nil
    releaseGraph()
    capture = nil
    echo = CompanionVoiceEcho()
  }

  private func releaseGraph() {
    graphGeneration &+= 1
    if let configurationObserver {
      NotificationCenter.default.removeObserver(configurationObserver)
    }
    configurationObserver = nil
    player?.stop()
    engine?.stop()
    if capture?.tapInstalled == true {
      input?.removeTap(onBus: 0)
      capture?.tapInstalled = false
    }
    input = nil
    player = nil
    engine = nil
  }
}

/// Normalized blend weights for the avatar. No capture audio or utterance text leaves the engine.
struct CompanionLipSync: Equatable, Sendable {
  let open: Float
  let round: Float
  let spread: Float
  static let neutral = Self(open: 0, round: 0, spread: 0)

  fileprivate func blended(with other: Self, by weight: Float) -> Self {
    Self(
      open: open + (other.open - open) * weight,
      round: round + (other.round - round) * weight,
      spread: spread + (other.spread - spread) * weight)
  }
}

/// Analyze 20 ms windows of the exact 24 kHz mono samples enqueued for playback. Carry partial
/// windows across arbitrary synthesizer packet boundaries and retain only weights (50 per second).
private struct CompanionLipTimeline {
  private static let width = 480
  private var frames: [CompanionLipSync] = []
  private var count = 0
  private var energy: Float = 0
  private var differenceEnergy: Float = 0
  private var previous: Float = 0
  private var offset = 0

  static func position(of player: AVAudioPlayerNode) -> Int? {
    guard player.isPlaying, let rendered = player.lastRenderTime,
      let time = player.playerTime(forNodeTime: rendered), time.isSampleTimeValid,
      time.sampleRate == 24_000, time.sampleTime >= 0
    else { return nil }
    return Int(time.sampleTime)
  }

  mutating func append(_ buffer: AVAudioPCMBuffer, rendered: Int? = nil) {
    guard let samples = buffer.floatChannelData?[0] else { return }
    // An under-run advances the player through silence. Resume on its current clock.
    if let rendered, rendered > offset + frames.count * Self.width + count {
      self = Self()
      offset = rendered
    }
    for index in 0..<Int(buffer.frameLength) {
      let value = samples[index]
      let delta = value - previous
      energy += value * value
      differenceEnergy += delta * delta
      previous = value
      count += 1
      if count == Self.width {
        frames.append(windowPose)
        energy = 0
        differenceEnergy = 0
        count = 0
      }
    }
  }

  private var windowPose: CompanionLipSync {
    guard count > 0 else { return .neutral }
    let rms = sqrt(energy / Float(count))
    guard rms > 0.003 else { return .neutral }
    // Relative high-frequency energy approximates vowel brightness. Darker vowels round the
    // lips, brighter sounds spread them. This is an acoustic proxy, not phoneme recognition.
    let level = min(1, sqrt((rms - 0.003) * 8))
    let brightness = min(1, max(0, (sqrt(differenceEnergy / energy) - 0.10) * 3))
    let round = max(0, 1 - 2 * brightness)
    let spread = max(0, 2 * brightness - 1)
    let target = CompanionLipSync(
      open: level * (1 - 0.35 * round - 0.55 * spread), round: level * round,
      spread: level * spread)
    return (frames.last ?? .neutral).blended(with: target, by: 0.65)
  }

  func pose(for player: AVAudioPlayerNode) -> CompanionLipSync {
    guard let rendered = Self.position(of: player) else { return .neutral }
    return pose(rendered: rendered, latency: player.outputPresentationLatency)
  }

  func pose(rendered: Int, latency: TimeInterval = 0) -> CompanionLipSync {
    guard latency.isFinite, latency >= 0, latency <= Double(rendered) / 24_000 else {
      return .neutral
    }
    let sample = rendered - Int((latency * 24_000).rounded()) - offset
    guard sample >= 0, sample < frames.count * Self.width + count else { return .neutral }
    let index = sample / Self.width
    let current = index < frames.count ? frames[index] : windowPose
    let previous = index == 0 ? .neutral : frames[index - 1]
    return previous.blended(with: current, by: Float(sample % Self.width) / Float(Self.width))
  }
}

private enum CompanionVoiceFailure: Error { case unavailable }

@MainActor
private final class CompanionVoiceRound {
  let request: SFSpeechAudioBufferRecognitionRequest
  let startedAt: TimeInterval
  var task: SFSpeechRecognitionTask?
  var text = ""
  var heardSpeech = false
  var matchesTrigger = false
  var closing = false
  var deadline = 0.0
  var lastVoiceAt = 0.0
  var lastTextAt = 0.0

  init(request: SFSpeechAudioBufferRecognitionRequest, startedAt: TimeInterval) {
    self.request = request
    self.startedAt = startedAt
  }

  func canWake(at time: TimeInterval, final: Bool) -> Bool {
    matchesTrigger && heardSpeech && (final || time - max(lastVoiceAt, lastTextAt) >= 0.3)
  }

  func shouldEnd(at time: TimeInterval) -> Bool {
    (!text.isEmpty && time - max(lastVoiceAt, lastTextAt) >= 0.85) || time - startedAt >= 45
  }
}

private struct CompanionVoiceActivity: Sendable {
  let time: TimeInterval
  let voiced: Bool
  let sustained: Bool
  let invalid: Bool
  var roundID: UInt64 = 0
  var packet: CompanionUtterance?
  var level = 0.0
}

/// The request and detector are accessed only under `lock`. The audio tap never crosses actors with PCM.
/// `try()` drops a contended audio frame rather than blocking the realtime callback during shutdown.
private final class CompanionVoiceCapture: @unchecked Sendable {
  let events: AsyncStream<CompanionVoiceActivity>
  private let continuation: AsyncStream<CompanionVoiceActivity>.Continuation
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var roundID: UInt64 = 0
  private var active = true
  private var playing = false
  private var playbackTailUntil = 0.0
  private var detector = CompanionVoiceDetector()
  private var previousSample = 0.0
  private var highPass = 0.0
  private var lowPass = 0.0
  // Only the main actor reads/writes this flag, after installing/removing the tap.
  @MainActor var tapInstalled = false

  private let includeAudio: Bool

  init(includeAudio: Bool = false) {
    self.includeAudio = includeAudio
    (events, continuation) = AsyncStream.makeStream(
      bufferingPolicy: .bufferingNewest(includeAudio ? 64 : 8))
  }

  func replaceRequest(_ request: SFSpeechAudioBufferRecognitionRequest, roundID: UInt64) {
    lock.lock()
    defer { lock.unlock() }
    if active {
      self.request = request
      self.roundID = roundID
    }
  }

  func setSpeaking(_ value: Bool) {
    lock.lock()
    if playing && !value { playbackTailUntil = ProcessInfo.processInfo.systemUptime + 0.65 }
    playing = value
    lock.unlock()
  }

  func invalidate() {
    lock.lock()
    active = false
    request = nil
    lock.unlock()
    continuation.finish()
  }

  func receive(_ buffer: AVAudioPCMBuffer) {
    guard lock.try() else { return }
    defer { lock.unlock() }
    guard active else { return }
    let time = ProcessInfo.processInfo.systemUptime
    guard CompanionVoicePCM.valid(buffer.format), CompanionVoicePCM.validStorage(buffer),
      buffer.frameLength > 0, buffer.frameLength <= 16_384,
      let channels = buffer.floatChannelData
    else {
      continuation.yield(.init(time: time, voiced: false, sustained: false, invalid: true))
      return
    }
    var energy = 0.0
    var speechEnergy = 0.0
    let highPassAlpha = exp(-2 * Double.pi * 90 / buffer.format.sampleRate)
    let lowPassAlpha =
      1
      - exp(-2 * Double.pi * min(4_000, buffer.format.sampleRate * 0.4) / buffer.format.sampleRate)
    for i in 0..<Int(buffer.frameLength) {
      let value = Double(channels[0][i])
      guard value.isFinite, abs(value) <= 8 else {
        continuation.yield(.init(time: time, voiced: false, sustained: false, invalid: true))
        return
      }
      energy += value * value
      highPass = highPassAlpha * (highPass + value - previousSample)
      previousSample = value
      lowPass += lowPassAlpha * (highPass - lowPass)
      speechEnergy += lowPass * lowPass
    }
    var event = detector.measure(
      rms: sqrt(energy / Double(buffer.frameLength)),
      duration: Double(buffer.frameLength) / buffer.format.sampleRate, time: time,
      playing: playing || time < playbackTailUntil,
      speechLike: energy > 0 && speechEnergy / energy > 0.45)
    event.roundID = roundID
    if includeAudio {
      event.packet = CompanionUtterance(
        rate: UInt32(buffer.format.sampleRate.rounded()),
        audio: Data(bytes: channels[0], count: Int(buffer.frameLength) * MemoryLayout<Float>.size))
    }
    request?.append(buffer)
    continuation.yield(event)
  }
}

/// A conservative energy detector runs after Apple's AEC, with an adaptive noise floor and onset hold.
private struct CompanionVoiceDetector {
  private var noise = 0.001
  private var voicedDuration = 0.0
  private var lastVoice = -Double.infinity

  mutating func measure(
    rms: Double, duration: Double, time: Double, playing: Bool, speechLike: Bool = true
  ) -> CompanionVoiceActivity {
    guard rms.isFinite, duration.isFinite, duration > 0, duration <= 2 else {
      return .init(time: time, voiced: false, sustained: false, invalid: true)
    }
    let threshold = max(playing ? 0.009 : 0.0045, noise * (playing ? 4.5 : 3.5))
    let voiced = speechLike && rms > threshold
    if voiced {
      // Consecutive hardware buffers can each span more than 100 ms.
      // Count only the gap preceding this buffer as silence.
      if time - lastVoice - duration > 0.10 { voicedDuration = 0 }
      voicedDuration += duration
      lastVoice = time
    } else {
      if !playing { noise = min(0.02, max(0.0001, noise * 0.97 + rms * 0.03)) }
      if time - lastVoice > 0.10 { voicedDuration = 0 }
    }
    return .init(
      time: time, voiced: voiced, sustained: voicedDuration >= (playing ? 0.18 : 0.12),
      invalid: false, level: voiced ? min(1, sqrt(rms * 6)) : 0)
  }
}

private struct CompanionVoiceEcho {
  private var reference = ""
  private var until = -Double.infinity

  mutating func begin(_ text: String) {
    reference = Self.normalize(text)
    until = .infinity
  }

  mutating func end(at time: Double) {
    if !reference.isEmpty && until == .infinity { until = time + 0.65 }
  }

  mutating func expire(at time: Double) {
    if time > until { reference = "" }
  }

  func matches(_ text: String, at time: Double) -> Bool {
    guard time <= until else { return false }
    let candidate = Self.normalize(text)
    return candidate.count >= 2 && reference.contains(candidate)
  }

  private static func normalize(_ text: String) -> String {
    String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
  }
}

private enum CompanionVoicePacket: Sendable {
  case pcm(CompanionVoicePCM)
  case end
  case invalid
}

/// Copies framework-owned samples inside its callback. Only value data leaves that callback.
private struct CompanionVoicePCM: Sendable {
  private(set) var samples: [Float]
  let rate: Double

  static func valid(_ format: AVAudioFormat) -> Bool {
    format.sampleRate.isFinite && (8_000...192_000).contains(format.sampleRate)
      && (1...32).contains(format.channelCount) && format.commonFormat == .pcmFormatFloat32
      && !format.isInterleaved
  }

  static func validStorage(_ buffer: AVAudioPCMBuffer) -> Bool {
    guard buffer.frameLength <= buffer.frameCapacity else { return false }
    let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
    let expected = buffer.format.isInterleaved ? 1 : Int(buffer.format.channelCount)
    let bytes =
      Int(buffer.frameLength) * Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
    return buffers.count == expected
      && buffers.allSatisfy { $0.mData != nil && Int($0.mDataByteSize) >= bytes }
  }

  init?(_ buffer: AVAudioPCMBuffer) {
    let format = buffer.format
    guard format.sampleRate.isFinite, (8_000...192_000).contains(format.sampleRate),
      (1...32).contains(format.channelCount), Self.validStorage(buffer),
      buffer.frameLength > 0, buffer.frameLength <= 131_072
    else { return nil }
    let bytesPerSample: Int
    switch format.commonFormat {
    case .pcmFormatFloat32, .pcmFormatInt32: bytesPerSample = 4
    case .pcmFormatFloat64: bytesPerSample = 8
    case .pcmFormatInt16: bytesPerSample = 2
    default: return nil
    }
    let channelCount = Int(format.channelCount)
    let stride = format.isInterleaved ? channelCount : 1
    guard Int(format.streamDescription.pointee.mBytesPerFrame) == bytesPerSample * stride else {
      return nil
    }
    let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
    rate = format.sampleRate
    let count = Int(buffer.frameLength)
    var mono = [Float](repeating: 0, count: count)
    for channel in 0..<channelCount {
      guard let data = buffers[format.isInterleaved ? 0 : channel].mData else { return nil }
      for i in 0..<count {
        let index = i * stride + (format.isInterleaved ? channel : 0)
        let value: Float
        switch format.commonFormat {
        case .pcmFormatFloat32: value = data.assumingMemoryBound(to: Float.self)[index]
        case .pcmFormatFloat64: value = Float(data.assumingMemoryBound(to: Double.self)[index])
        case .pcmFormatInt16:
          value = Float(data.assumingMemoryBound(to: Int16.self)[index]) / 32_768
        case .pcmFormatInt32:
          value = Float(data.assumingMemoryBound(to: Int32.self)[index]) / 2_147_483_648
        default: return nil
        }
        guard value.isFinite, abs(value) <= 8 else { return nil }
        mono[i] += value / Float(channelCount)
      }
    }
    samples = mono
  }

  mutating func append(_ next: Self) -> Bool {
    guard rate == next.rate, samples.count + next.samples.count <= 8192 else { return false }
    samples.append(contentsOf: next.samples)
    return true
  }

  func resampled() -> AVAudioPCMBuffer? {
    guard !samples.isEmpty, rate.isFinite, (8_000...192_000).contains(rate) else { return nil }
    let count = Int((Double(samples.count) * 24_000 / rate).rounded(.up))
    guard (1...393_216).contains(count),
      let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
      let output = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(count)
    for i in 0..<count {
      let position = min(Double(samples.count - 1), Double(i) * rate / 24_000)
      let lower = Int(position)
      let upper = min(lower + 1, samples.count - 1)
      let fraction = Float(position - Double(lower))
      output[i] = samples[lower] + (samples[upper] - samples[lower]) * fraction
    }
    return buffer
  }
}

/// A bounded mailbox coalesces wakeups; it never schedules an unbounded task for each synthesis buffer.
private final class CompanionVoiceMailbox: @unchecked Sendable {
  let signals: AsyncStream<Bool>
  private let continuation: AsyncStream<Bool>.Continuation
  private let lock = NSLock()
  private var packets: [CompanionVoicePacket] = []
  private var pending: CompanionVoicePCM?
  private var duration = 0.0
  private var closed = false

  init() {
    (signals, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
  }

  func fail() {
    lock.lock()
    defer { lock.unlock() }
    guard !closed else { return }
    flushPending()
    packets.append(.invalid)
    closed = true
    continuation.yield(true)
    continuation.finish()
  }

  func receive(_ buffer: AVAudioBuffer) {
    lock.lock()
    defer { lock.unlock() }
    guard !closed else { return }
    // macOS voices terminate write() with either zero frames or a one-frame
    // sentinel. Waiting only for zero leaves playback latched until the watchdog.
    if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength <= 1 {
      flushPending()
      packets.append(.end)
      closed = true
    } else if let pcmBuffer = buffer as? AVAudioPCMBuffer, let pcm = CompanionVoicePCM(pcmBuffer) {
      duration += Double(pcm.samples.count) / pcm.rate
      // Apple voices can deliver hundreds of 256-frame buffers in one burst.
      // Bound the queue by audio duration and coalesced blocks, not callback count.
      if packets.count < 1024, duration <= 120 {
        if pending?.append(pcm) != true {
          flushPending()
          pending = pcm
        }
      } else {
        pending = nil
        packets = [.invalid]
        closed = true
      }
    } else {
      pending = nil
      packets = [.invalid]
      closed = true
    }
    continuation.yield(true)
    if closed { continuation.finish() }
  }

  private func flushPending() {
    if let pending { packets.append(.pcm(pending)) }
    pending = nil
  }

  func drain() -> [CompanionVoicePacket] {
    lock.lock()
    defer { lock.unlock() }
    flushPending()
    let result = packets
    packets.removeAll(keepingCapacity: true)
    return result
  }

  func close() {
    lock.lock()
    closed = true
    pending = nil
    packets.removeAll()
    lock.unlock()
    continuation.finish()
  }
}
