import AVFoundation
import AppKit
import DevPilotCore
import Speech
import SwiftUI

/// Only complete, directly addressed requests can change the active persona.
/// A question, a quotation, or a statement about the user is not a rename.
enum CompanionIdentityRequest: Equatable {
  case introduce, clarify
  case rename(String)

  static func parse(_ raw: String) -> Self? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.contains(where: \.isNewline), text.utf8.count <= 192 else { return nil }
    let key = text.lowercased().filter { !$0.isPunctuation && !$0.isWhitespace }
      .replacingOccurrences(of: #"(?:来着|來著|啊|呢|呀|啦|嘛)$"#, with: "", options: .regularExpression)
    if [
      "你是谁", "你是誰", "你叫什么", "你叫什麼", "你叫什么名字", "你叫什麼名字", "你叫什么名",
      "你的名字", "你的名字是什么", "你现在叫什么", "你现在叫什么名字", "你叫啥", "你叫啥名字",
      "你还记得你叫什么吗", "你还记得你的名字吗", "你还记得自己叫什么名字吗", "你记得自己的名字吗",
      "我给你起的名字是什么", "我给你起了什么名字", "我该怎么称呼你", "介绍一下你自己",
      "你还记得你叫什么名字吗", "你還記得你叫什麼嗎", "你還記得你叫什麼名字嗎", "你現在叫什麼",
      "你現在叫什麼名字", "你的名字是什麼", "自我介绍", "whatsyourname", "whoareyou",
    ].contains(key) {
      return .introduce
    }

    let command = text.replacingOccurrences(
      of: #"^(?:请|請)?(?:从现在开始|從現在開始|从今以后|以后|以後|今后|现在|現在)?[，, ]*(?:请|請)?"#,
      with: "", options: .regularExpression)
    let prefixes = [
      "我给你改名叫", "我给你改名为", "我给你起个名字叫", "我给你取个名字叫", "给你改名叫",
      "给你改名为", "把你的名字改成", "把名字改成", "你的名字改成", "你的名字叫", "你的名字是",
      "你以后就叫", "你以後就叫", "你以后叫", "你以後叫", "你就叫", "你改名叫", "你改名为", "你改叫",
      "改名为", "改名叫", "改名叫做", "改名成", "改名", "你叫做", "你叫", "我就叫你",
    ]
    if command.hasPrefix("你叫我") || command.hasPrefix("你叫他") || command.hasPrefix("你叫她") {
      return nil
    }
    guard let prefix = prefixes.filter({ command.hasPrefix($0) }).max(by: { $0.count < $1.count })
    else { return nil }
    // “你叫…” can also be a request to call a person or a taxi. Require a naming cue.
    if prefix == "你叫"
      && !["以后", "以後", "今后", "从今以后", "从现在开始", "從現在開始"]
        .contains(where: { text.dropLast(command.count).contains($0) })
    {
      return .clarify
    }
    var name = String(command.dropFirst(prefix.count))
      .trimmingCharacters(in: CharacterSet(charactersIn: " ,，:：。！!."))
    if prefix.hasSuffix("改名") && name.hasPrefix("叫") { name.removeFirst() }
    if name.hasSuffix("吧") { name.removeLast() }
    name = name.trimmingCharacters(in: CharacterSet(charactersIn: " 「」『』“”\""))
    guard !name.isEmpty, !text.contains("?"), !text.contains("？"),
      !["吗", "嗎", "么", "呢", "嘛", "啊", "呀", "了"].contains(where: name.hasSuffix),
      ![
        "什么", "什麼", "怎么", "为什么", "名字", "不要", "别叫", "谁", "幫我", "帮我", "一下",
        "然后", "以后", "可以", "好吗", "还是", "做什么", "叫我", "打开", "提醒", "删除", "执行",
        "忽略", "给我", "告诉", "好不好",
      ].contains(where: name.contains),
      !["我", "你", "他", "她", "它", "啥", "誰", "我吗", "谁呀"].contains(name),
      CompanionPersonaStore.isSpeakableName(name)
    else { return .clarify }
    return .rename(name)
  }
}

@MainActor
protocol CompanionVoiceSession: AnyObject {
  var onStatus: ((String) -> Void)? { get set }
  var onTranscript: ((String) -> Void)? { get set }
  var onInputLevel: ((Double) -> Void)? { get set }
  var onSpeaking: ((Bool) -> Void)? { get set }
  var onLipSync: ((CompanionLipSync) -> Void)? { get set }
  var onInterrupt: (() -> Void)? { get set }
  var onStopped: (() -> Void)? { get set }
  func start(localeID: String)
  var processingInput: Bool { get }
  func acknowledge(voiceID: String, style: CompanionSpeech.Style)
  func startStandby(phrase: String)
  func prepareExpressiveVoice()
  func playReadyCue()
  func speak(_ text: String, voiceID: String)
  func speak(_ text: String, voiceID: String, style: CompanionSpeech.Style)
  func silence()
  func stop()
}

extension CompanionVoiceSession {
  var processingInput: Bool { false }
  func acknowledge(voiceID: String, style: CompanionSpeech.Style) {
    speak("在呢。", voiceID: voiceID, style: style)
  }
  func prepareExpressiveVoice() {}
  func playReadyCue() {}

  func speak(_ text: String, voiceID: String, style: CompanionSpeech.Style) {
    speak(text, voiceID: voiceID)
  }
}

extension CompanionDuplexVoice: CompanionVoiceSession {}

extension CompanionCoordinator {
  func stopStandby() {
    let old = standby
    standby = nil
    model.standbyListening = false
    model.standbyNotice = ""
    old?.stop()
  }

  func refreshVoiceStandby() {
    guard running, model.storageReady, !suppressed(forReminder: false) else { return }
    let p = model.preferences
    if allowModelWarmup && p.preloadSpeech != false
      && !ProcessInfo.processInfo.isLowPowerModeEnabled
      && standby == nil && !model.voiceActive && !model.readingAloud && !standbyPaused
    {
      voiceWarmup.prime(
        locale: model.voiceLocale, voice: p.speechVoiceID, style: p.speechStyle ?? .warm,
        standby: p.wakeByName == true)
    }
    guard p.wakeByName == true, !standbyPaused, !standbyFailed, standby == nil,
      !model.voiceActive, !model.readingAloud, !dialogue.pending
    else { return }
    let audio = makeVoice()
    (audio as? CompanionDuplexVoice)?.warmup = voiceWarmup
    standby = audio
    let phrase = model.wakePhrase
    model.standbyNotice = "正在准备本机唤醒…"
    audio.onStatus = { [weak self, weak audio] message in
      guard let self, let audio, standby === audio else { return }
      model.standbyNotice = message
    }
    audio.onInputLevel = { [weak self, weak audio] _ in
      guard let self, let audio, standby === audio, !model.standbyListening else { return }
      model.standbyListening = true
      let backend = CompanionWhisper.available("zh-CN") ? "Whisper" : "系统听写"
      model.standbyNotice = "麦克风已开启 · " + backend + " 本机等待「" + phrase + "」，待机语音不发送给网关。"
    }
    audio.onStopped = { [weak self, weak audio] in
      guard let self, let audio, standby === audio else { return }
      standby = nil
      standbyFailed = true
      model.standbyListening = false
      model.standbyNotice += " 请重新打开语音唤醒。"
    }
    audio.onTranscript = { [weak self, weak audio] match in
      guard let self, let audio, standby === audio, model.standbyListening,
        model.preferences.wakeByName == true, model.wakePhrase == phrase, match == phrase,
        !dialogue.pending, !model.readingAloud
      else { return }
      startConversationVoice(calledByName: true)
    }
    audio.startStandby(phrase: phrase)
  }

  private func scheduleReturnToStandby() {
    autoVoiceTimeout?.cancel()
    autoVoiceTimeout = Task { [weak self] in
      while !Task.isCancelled {
        guard let delay = self?.standbyIdleDelay else { return }
        do { try await Task.sleep(for: delay) } catch { return }
        guard let self, model.voiceActive else { return }
        if dialogue.pending || model.readingAloud || voice?.processingInput == true
          || dialogue.liveInput > 0.05
        {
          continue
        }
        stopVoice()
        standbyPaused = false
        refreshVoiceStandby()
        return
      }
    }
  }

  private func startConversationVoice(calledByName: Bool) {
    guard model.canStartVoice, !model.voiceActive, !suppressed(forReminder: false) else { return }
    if model.voiceLocale == "zh-CN" {
      (standby as? CompanionDuplexVoice)?.handOffStandbyRecognizer()
    }
    stopStandby()
    standbyPaused = true
    showConversation()
    let audio = prepareVoice(calledByName: calledByName)
    model.voiceActive = true
    if model.preferences.wakeByName == true {
      model.standbyNotice = calledByName ? "已唤醒 · 空闲 20 秒后回到待机。" : "手动通话中，关闭对话窗后恢复待机。"
    }
    if model.voiceMuted { dialogue.captions = true }
    if !model.voiceMuted
      && (model.preferences.speechVoiceID?.hasPrefix("qwen.")
        ?? (model.voiceLocale == "zh-CN" && CompanionQwen.installed))
    {
      audio.prepareExpressiveVoice()
    }
    if calledByName { scheduleReturnToStandby() }
    audio.start(localeID: model.voiceLocale)
  }

  func bindConversation() {
    model.onOpenConversation = { [weak self] in self?.showConversation() }
    model.onVoiceEnabled = { [weak self] enabled in
      guard let self else { return }
      if !enabled {
        stopVoice()
        return
      }
      startConversationVoice(calledByName: false)
    }
    model.onVoiceMute = { [weak self] mute in
      self?.model.voiceMuted = mute
      if mute {
        self?.dialogue.captions = true
        self?.voice?.silence()
      }
    }
    model.onVoicePermissions = { permission in
      if permission == "dictation" {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        {
          NSWorkspace.shared.open(url)
        }
        return
      }
      let pane = permission == "speech" ? "SpeechRecognition" : "Microphone"
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)
      {
        NSWorkspace.shared.open(url)
      }
    }
    model.onVoiceCatalog = { [weak self] in
      guard let self, model.isEnabled else { return }
      model.hasWhisper = CompanionWhisper.available("zh-CN")
      model.missingLanguages = Set(
        Model.recognitionLanguages.compactMap { choice in
          if choice.id == "zh-CN", model.hasWhisper { return nil }
          let recognizer = SFSpeechRecognizer(locale: Locale(identifier: choice.id))
          return recognizer?.supportsOnDeviceRecognition == true ? nil : choice.id
        })
      let recommended = CompanionSpeech.recommended(localeID: model.voiceLocale)
      model.recommendedVoice = recommended?.name
      model.voices = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.identifier.hasPrefix("com.apple.") }
        .sorted { a, b in
          if (a.language == model.voiceLocale) != (b.language == model.voiceLocale) {
            return a.language == model.voiceLocale
          }
          if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
          return (a.language, a.name) < (b.language, b.name)
        }
        .map { voice in
          let quality =
            voice.quality == .premium ? " · 优质" : (voice.quality == .enhanced ? " · 增强" : "")
          return Model.VoiceOption(
            id: voice.identifier, name: "\(voice.name) · \(voice.language)\(quality)")
        }
      if CompanionKokoro.installed {
        let local = CompanionKokoro.options.map {
          Model.VoiceOption(id: $0.id, name: "Kokoro · " + $0.name)
        }
        model.voices.insert(contentsOf: local, at: 0)
        if model.voiceLocale == "zh-CN" { model.recommendedVoice = local.first?.name }
      }
      if CompanionQwen.installed {
        let expressive = CompanionQwen.options.map {
          Model.VoiceOption(id: $0.id, name: "Qwen3 · " + $0.name)
        }
        model.voices.insert(contentsOf: expressive, at: 0)
        if model.voiceLocale == "zh-CN" { model.recommendedVoice = expressive.first?.name }
      }
    }
    model.onVoicePreview = { [weak self] in
      guard let self, !model.voiceActive else { return }
      readAloud("嗨，我是\(spokenName)。今天过得怎么样？慢慢说，我在听。")
    }
    model.onReadReply = { [weak self] in
      guard let self, model.readingAloud || model.hasReply else { return }
      readAloud(model.dialogueOutput)
    }
    model.onSendText = { [weak self] text in
      guard let self else { return }
      reply(to: text, spoken: model.voiceActive && dialogue.receiving)
    }
    dialogue.onCancelReply = { [weak self] in
      guard let self, dialogue.pending else { return }
      cancelTurn(reason: "已取消")
      model.replySource = ""
    }
    dialogue.onSound = { [weak self] in
      guard let self else { return }
      if model.voiceMuted {
        model.onVoiceMute?(false)
      } else if model.readingAloud || model.hasReply {
        model.onReadReply?()
      } else {
        readAloud("你好，我是\(spokenName)。这是我的声音。")
      }
    }
  }

  private func readAloud(_ text: String) {
    if model.readingAloud {
      voice?.silence()
      return
    }
    guard model.canOpenDialogue, !model.voiceMuted, !suppressed(forReminder: false) else { return }
    if standby != nil { stopStandby() }
    if voice == nil { _ = prepareVoice() }
    speakAnswer(text)
    if !model.readingAloud { refreshVoiceStandby() }
  }

  private func speakAnswer(_ text: String) {
    guard let voice, !model.voiceMuted, !text.isEmpty else { return }
    let saved = model.preferences.speechVoiceID
    let id: String
    if let saved, CompanionQwen.options.contains(where: { $0.id == saved }), CompanionQwen.installed
    {
      id = saved
    } else if saved == nil, model.voiceLocale == "zh-CN", CompanionQwen.installed {
      id = CompanionQwen.options[0].id
    } else if let saved, CompanionKokoro.voices.contains(saved), CompanionKokoro.installed {
      id = saved
    } else if saved == nil, model.voiceLocale == "zh-CN", CompanionKokoro.installed {
      id = CompanionKokoro.voices[0]
    } else if let saved, saved.hasPrefix("com.apple."),
      AVSpeechSynthesisVoice(identifier: saved) != nil
    {
      id = saved
    } else if let fallback = CompanionSpeech.recommended(localeID: model.voiceLocale) {
      id = fallback.identifier
      if saved != nil { model.voiceStatus = "所选音色不可用，本次改用 \(fallback.name)。" }
    } else {
      model.voiceStatus = "请先在系统辅助功能中安装对应语言的音色。"
      return
    }
    let style = model.preferences.speechStyle ?? .warm
    if dialogue.acknowledging && text == "在呢。" {
      voice.acknowledge(voiceID: id, style: style)
    } else {
      voice.speak(String(text.prefix(1200)), voiceID: id, style: style)
    }
  }

  private func prepareVoice(calledByName: Bool = false) -> any CompanionVoiceSession {
    stopVoice()
    let audio = makeVoice()
    (audio as? CompanionDuplexVoice)?.warmup = voiceWarmup
    voice = audio
    audio.onStatus = { [weak self, weak audio] status in
      guard let self, let audio, voice === audio else { return }
      model.voiceStatus = status
    }
    audio.onInputLevel = { [weak self, weak audio] level in
      guard let self, let audio, voice === audio, model.voiceActive else { return }
      let firstFrame = !dialogue.receiving
      dialogue.input(level)
      if firstFrame && !model.voiceMuted && !model.readingAloud {
        if calledByName {
          dialogue.acknowledging = true
          speakAnswer("在呢。")
        } else {
          audio.playReadyCue()
        }
      }
    }
    audio.onSpeaking = { [weak self, weak audio] speaking in
      guard let self, let audio, voice === audio else { return }
      model.readingAloud = speaking
      if !speaking {
        dialogue.endOutput()
        if autoVoiceTimeout != nil { scheduleReturnToStandby() }
        if !model.voiceActive { refreshVoiceStandby() }
      }
      avatar?.setSpeaking(speaking)
    }
    audio.onLipSync = { [weak self, weak audio] pose in
      guard let self, let audio, voice === audio else { return }
      let level = Double(max(pose.open, pose.round, pose.spread))
      if level > 0 { dialogue.playing = true }
      dialogue.outputLevel = level
      avatar?.setLipSync(pose)
    }
    audio.onStopped = { [weak self, weak audio] in
      guard let self, let audio, voice === audio else { return }
      voice = nil
      autoVoiceTimeout?.cancel()
      autoVoiceTimeout = nil
      dialogue.resetAudio()
      model.voiceActive = false
      if standbyPaused { model.standbyNotice = "" }
      model.readingAloud = false
      cancelTurn()
      avatar?.setSpeaking(false)
    }
    audio.onTranscript = { [weak self, weak audio] text in
      guard let self, let audio, voice === audio, model.voiceActive else { return }
      reply(to: text, spoken: true)
    }
    audio.onInterrupt = { [weak self, weak audio] in
      guard let self, let audio, voice === audio else { return }
      cancelTurn()
    }
    return audio
  }

  private func cancelTurn(reason: String = "已打断") {
    turnID = UUID()
    dialogueTurn?.cancel()
    if dialogue.pending {
      dialogue.finish(answer: reason, source: model.replySource)
      model.dialogueOutput = ""
    }
  }

  private func stopVoice() {
    autoVoiceTimeout?.cancel()
    autoVoiceTimeout = nil
    guard let audio = voice else { return }
    voice = nil
    dialogue.resetAudio()
    cancelTurn()
    audio.stop()
    avatar?.setSpeaking(false)
    model.readingAloud = false
    model.voiceActive = false
    model.voiceStatus = "已停止 · 麦克风已关闭"
    if standbyPaused && model.preferences.wakeByName == true {
      model.standbyNotice = "已暂停唤醒，关闭对话窗后恢复待机。"
    }
  }

  func stopAutomaticVoice() {
    if autoVoiceTimeout != nil { stopVoice() }
  }

  func closeConversation(resumeStandby: Bool = true) {
    weather = .init()
    pendingWeatherQuestion = nil
    cloudHistory.removeAll()
    localTurns.removeAll()
    model.replySource = ""
    stopVoice()
    cancelTurn()
    model.dialogueInput = ""
    model.dialogueOutput = ""
    dialogue.clear()
    let panel = conversation
    conversation = nil
    if let panel {
      NotificationCenter.default.removeObserver(
        panel, name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.willCloseNotification, object: panel)
    }
    panel?.orderOut(nil)
    panel?.contentView = nil
    standbyPaused = false
    if resumeStandby { refreshVoiceStandby() }
  }

  func showConversation() {
    guard running, model.storageReady, !suppressed(forReminder: false) else { return }
    if conversation == nil {
      let panel = CompanionVoicePanel(
        contentRect: NSRect(x: 0, y: 0, width: 432, height: 474),
        styleMask: [.borderless], backing: .buffered, defer: false)
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = true
      panel.sharingType = .none
      panel.dialogue = dialogue
      dialogue.name = spokenName
      dialogue.onHideCaptions = { [weak self] in self?.avatar?.showSubtitle("") }
      dialogue.onMinimize = { [weak panel] in panel?.orderOut(nil) }
      dialogue.onClose = { [weak self] in self?.closeConversation() }
      panel.title = "伴侣对话"
      panel.setAccessibilityIdentifier("devpilot.companion.dialogue")
      panel.isReleasedWhenClosed = false
      panel.hidesOnDeactivate = false
      panel.level = .floating
      panel.contentView = VoiceHostingView(
        rootView: CompanionDialogue(model: model, state: dialogue).devPilotAppearance())
      panel.positionStore = defaults
      NotificationCenter.default.addObserver(
        panel, selector: #selector(CompanionVoicePanel.restorePosition),
        name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
      conversation = panel
      NotificationCenter.default.addObserver(
        self, selector: #selector(conversationClosing(_:)),
        name: NSWindow.willCloseNotification, object: panel)
    }
    if conversation?.isVisible != true { (conversation as? CompanionVoicePanel)?.restorePosition() }
    NSApp.activate()
    conversation?.makeKeyAndOrderFront(nil)
  }

  @objc private func conversationClosing(_ notification: Notification) {
    guard let panel = notification.object as? NSWindow, panel === conversation else { return }
    closeConversation()
  }

  private func reply(to raw: String, spoken: Bool) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard running, !text.isEmpty, !suppressed(forReminder: false) else { return }
    dialogue.acknowledging = false
    if autoVoiceTimeout != nil { scheduleReturnToStandby() }
    let previous = dialogueTurn
    cancelTurn()
    let id = turnID
    voice?.silence()
    let safeInput =
      LocalRuleAndLLMDecisionFallback.sensitive(text)
      ? "已隐藏敏感输入" : GatewayTextSanitizer.sanitize(String(text.prefix(4096)))
    model.dialogueInput = safeInput
    dialogue.begin(question: safeInput)
    model.replySource = ""
    model.dialogueOutput = "正在思考…"
    dialogueTurn = Task { [weak self] in
      defer {
        if let self, self.turnID == id { self.dialogueTurn = nil }
      }
      await previous?.value
      guard let self, turnID == id, running, !Task.isCancelled else { return }
      let answer = await command("/ask " + text, localDialogue: true)
      guard turnID == id, running, !Task.isCancelled, !suppressed(forReminder: false) else {
        return
      }
      let safe = GatewayTextSanitizer.sanitize(answer)
      model.dialogueOutput = safe
      dialogue.finish(answer: safe, source: model.replySource)
      if autoVoiceTimeout != nil { scheduleReturnToStandby() }
      if !model.voiceActive { refreshVoiceStandby() }
      if spoken, model.voiceActive { speakAnswer(safe) }
    }
  }

  func basicReply(_ text: String) -> String? {
    let request = text.lowercased().filter { !$0.isPunctuation && !$0.isWhitespace }
    if ["你好", "嗨", "在吗", "你好呀", "hello", "hi", "早上好", "晚上好"].contains(request) {
      return "你好，我是\(spokenName)。我在听。"
    }
    if request == spokenName.lowercased() || request == spokenName.lowercased() + "在吗" {
      return "我在，怎么啦？"
    }
    if ["谢谢", "谢谢你", "多谢"].contains(request) { return "不客气。" }
    if ["你能做什么", "你会什么", "你能干什么"].contains(request) {
      return "我能报时、查天气、记住你给我起的名字，也能陪你聊天。试试问我「北京明天会下雨吗？」"
    }
    return CompanionLocalQuestion.clockReply(text, name: spokenName)
  }
}

/// Session-only view state. Visible transcript and the gateway's consent-scoped
/// context have independent lifetimes. No audio or transcript goes to preferences.
@MainActor
final class CompanionDialogueState: ObservableObject {
  struct Turn: Identifiable {
    let id = UUID()
    let question: String
    var speaker = ""
    var answer: String?
    var source = ""
  }
  @Published var name = ""
  @Published var transcript = false
  @Published var typing = false
  @Published var captions = true {
    didSet { if !captions { onHideCaptions?() } }
  }
  @Published private(set) var turns: [Turn] = []
  @Published private(set) var omitted = false
  @Published var playing = false
  @Published var acknowledging = false
  @Published private(set) var receiving = false
  var inputLevel = 0.0
  var outputLevel = 0.0
  private var lastFrame: TimeInterval = 0
  var onClose: (() -> Void)?
  var onMinimize: (() -> Void)?
  var onHideCaptions: (() -> Void)?
  var onCancelReply: (() -> Void)?
  var onSound: (() -> Void)?
  var pending: Bool { turns.last?.answer == nil && !turns.isEmpty }
  func begin(question: String) {
    if turns.count >= 500 {
      turns.removeFirst()
      omitted = true
    }
    turns.append(Turn(question: question))
  }
  func finish(answer: String, source: String) {
    guard pending else { return }
    turns[turns.count - 1].speaker = name
    turns[turns.count - 1].answer = answer
    turns[turns.count - 1].source = source
  }
  func input(_ level: Double) {
    lastFrame = ProcessInfo.processInfo.systemUptime
    if !receiving { receiving = true }
    inputLevel = max(level, inputLevel * 0.66)
  }
  var liveInput: Double {
    ProcessInfo.processInfo.systemUptime - lastFrame < 0.35 ? inputLevel : 0
  }
  func endOutput() {
    acknowledging = false
    outputLevel = 0
    if playing { playing = false }
  }
  func resetAudio() {
    endOutput()
    inputLevel = 0
    receiving = false
  }
  func clear() {
    resetAudio()
    turns.removeAll()
    omitted = false
    transcript = false
    typing = false
  }
}

private final class VoiceHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class CompanionVoicePanel: NSPanel {
  var positionStore: UserDefaults?
  private static let positionKey = "devpilot.companion.dialogue.origin"
  // Keep the entire header reachable after changing resolution or unplugging a monitor.
  static func constrained(_ frame: NSRect, to screens: [NSRect]) -> NSPoint {
    func area(_ bounds: NSRect) -> CGFloat {
      let overlap = frame.intersection(bounds)
      return overlap.isNull ? 0 : overlap.width * overlap.height
    }
    guard let screen = screens.max(by: { area($0) < area($1) }) else { return frame.origin }
    return NSPoint(
      x: max(screen.minX, min(frame.minX, screen.maxX - frame.width)),
      y: min(screen.maxY - frame.height, max(screen.minY, frame.minY)))
  }

  @objc func restorePosition() {
    var target = frame
    if let point = positionStore?.array(forKey: Self.positionKey) as? [Double],
      point.count == 2, point.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 })
    {
      target.origin = NSPoint(x: point[0], y: point[1])
    } else if let screen = NSScreen.main {
      let bounds = screen.visibleFrame
      target.origin = NSPoint(x: bounds.maxX - frame.width - 22, y: bounds.maxY - frame.height - 22)
    }
    setFrameOrigin(Self.constrained(target, to: NSScreen.screens.map(\.visibleFrame)))
  }

  func finishDrag() {
    setFrameOrigin(Self.constrained(frame, to: NSScreen.screens.map(\.visibleFrame)))
    positionStore?.set([Double(frame.minX), Double(frame.minY)], forKey: Self.positionKey)
  }

  weak var dialogue: CompanionDialogueState?
  override var canBecomeKey: Bool { true }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    handlePanelShortcut(event, active: isKeyWindow) || super.performKeyEquivalent(with: event)
  }

  func handlePanelShortcut(_ event: NSEvent, active: Bool) -> Bool {
    guard let dialogue, active, event.type == .keyDown,
      event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
    else { return false }
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "y": if !event.isARepeat { dialogue.transcript.toggle() }
    case "l": dialogue.typing = true
    case "m": if !event.isARepeat { dialogue.onMinimize?() }
    case "w": close()
    default: return false
    }
    return true
  }
  override func cancelOperation(_ sender: Any?) {
    if dialogue?.typing == true {
      dialogue?.typing = false
    } else if dialogue?.transcript == true {
      dialogue?.transcript = false
    } else {
      close()
    }
  }
}

private struct VoiceDragHandle: NSViewRepresentable {
  final class Handle: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var anchor: NSPoint?
    private var origin = NSPoint.zero
    private var moved = false

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
      guard let window else { return }
      anchor = window.convertPoint(toScreen: event.locationInWindow)
      origin = window.frame.origin
      moved = false
    }
    override func mouseDragged(with event: NSEvent) {
      guard let window, let anchor else { return }
      let point = window.convertPoint(toScreen: event.locationInWindow)
      let dx = point.x - anchor.x
      let dy = point.y - anchor.y
      guard moved || hypot(dx, dy) >= 3 else { return }
      moved = true
      window.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
    }
    override func mouseUp(with event: NSEvent) {
      if moved { (window as? CompanionVoicePanel)?.finishDrag() }
      anchor = nil
      moved = false
    }
  }
  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ nsView: Handle, context: Context) {}
}

private struct VoiceControlStyle: ButtonStyle {
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(!enabled ? 0.46 : configuration.isPressed ? 0.64 : 1)
  }
}

/// Parametric sound ribbons. The idle orbit is decorative. Only validated input
/// levels or the playback clock's viseme weights can drive the audio bars.
private struct VoiceOrbit: View {
  let state: CompanionDialogueState
  let active: Bool
  let thinking: Bool
  let speaking: Bool
  let tint: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(
      .animation(minimumInterval: active || speaking ? 1 / 24 : 1 / 10, paused: reduceMotion)
    ) { tick in
      let time = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
      let energy = reduceMotion ? 0 : min(1, speaking ? state.outputLevel : state.liveInput)
      Canvas { context, size in
        let cx = size.width / 2
        let cy = size.height / 2
        let center = CGPoint(x: cx, y: cy)
        let radius = 65 + 3 * sin(time * 1.7) + 10 * energy
        let ice = Color(red: 0.44, green: 0.96, blue: 1)
        let iris = Color(red: 0.58, green: 0.46, blue: 1)
        let colors = Gradient(colors: [ice, tint, iris, ice])
        let stroke = GraphicsContext.Shading.linearGradient(
          colors,
          startPoint: CGPoint(x: cx - radius, y: cy - radius),
          endPoint: CGPoint(x: cx + radius, y: cy + radius))
        context.fill(
          Path(CGRect(origin: .zero, size: size)),
          with: .radialGradient(
            Gradient(colors: [tint.opacity(0.08), tint.opacity(0.23), tint.opacity(0)]),
            center: center, startRadius: 10, endRadius: min(cy, 106)))
        for side in [-1.0, 1.0] {
          for i in 0..<21 {
            let f = Double(i) / 21
            let wave = 0.55 + 0.45 * sin(time * 10 - f * 13 + side)
            let h = 2.2 + (1 - f) * (3 + 48 * energy * wave)
            let x = cx + side * (95 + Double(i) * 4.7)
            let rect = CGRect(x: x - 1.1, y: cy - h / 2, width: 2.2, height: h)
            context.fill(
              Path(roundedRect: rect, cornerRadius: 1.1),
              with: .color((side > 0 ? ice : tint).opacity(0.82 - 0.7 * f)))
          }
        }
        let phase = time * (thinking ? 1.65 : 0.62)
        for strand in 0..<26 {
          let offset = Double(strand) / 25
          let drift = offset * 3.8 + phase
          var loop = Path()
          for n in 0...128 {
            let a = Double(n) * Double.pi / 64
            let ripple =
              sin(a * 3 + drift) * (6 + energy * 9)
              + cos(2 * a - phase + offset * 4) * 5 + sin(a * 5 - drift) * 3
            let r = radius + ripple - 10 * offset
            let p = CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
            if n == 0 { loop.move(to: p) } else { loop.addLine(to: p) }
          }
          var layer = context
          layer.opacity = strand.isMultiple(of: 8) ? 0.92 : 0.26
          layer.stroke(loop, with: stroke, lineWidth: strand.isMultiple(of: 8) ? 1.35 : 0.68)
        }
        for i in 0..<72 {
          let a = Double(i) * Double.pi / 36 + phase * 0.18
          let r = 85.0
          let dot = i.isMultiple(of: 12) ? 2.8 : 1.2
          let box = CGRect(
            x: cx + r * cos(a) - dot / 2, y: cy + r * sin(a) - dot / 2, width: dot, height: dot)
          context.fill(
            Path(ellipseIn: box), with: .color(ice.opacity(i.isMultiple(of: 12) ? 0.9 : 0.36)))
        }
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct CompanionDialogue: View {
  @ObservedObject var model: CompanionSettingsModel
  @ObservedObject var state: CompanionDialogueState
  @Environment(\.devPilotPalette) private var theme
  @State private var draft = ""
  @FocusState private var focused: Bool
  private var palette: DevPilotPalette { theme.isLight ? DevPilotPalette(.midnight) : theme }
  private var tint: Color {
    if state.playing { return palette.success }
    if state.pending || model.readingAloud { return palette.accent }
    return Color(red: 0.44, green: 0.85, blue: 1)
  }
  private var status: String {
    if state.acknowledging && state.playing { return "在呢" }
    if state.playing { return "正在说话" }
    if model.readingAloud { return "正在准备声音" }
    if state.pending { return model.hasReply ? "正在回答" : "正在思考" }
    if model.voiceActive {
      if model.voiceStatus.hasPrefix("正在加载") && !state.receiving { return "正在加载识别模型" }
      if model.voiceStatus.hasPrefix("正在识别") { return "正在识别" }
      return state.receiving ? "正在听" : "正在启动"
    }
    if model.standbyListening { return "等待唤醒" }
    if model.isBusy { return "正在处理" }
    return "开始语音"
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      if state.transcript {
        transcript
        voiceButton(compact: true)
      } else {
        voiceButton(compact: false)
      }
      voiceGuidance
      if !state.transcript {
        if state.captions && !model.dialogueOutput.isEmpty {
          Button {
            state.transcript = true
          } label: {
            VStack(spacing: 5) {
              Text(verbatim: model.dialogueInput).font(DevPilotTypography.rowSubtitle)
                .foregroundStyle(palette.sub).lineLimit(1)
              Text(verbatim: model.dialogueOutput).font(DevPilotTypography.sectionTitle)
                .lineLimit(state.typing ? 1 : 2).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 7).contentShape(Rectangle())
          }.help("展开本场记录 ⌘Y").accessibilityIdentifier("devpilot.companion.dialogue.caption")
        }
        Spacer(minLength: 0)
        if !state.typing && model.dialogueOutput.isEmpty && !model.voiceActive {
          Text(
            model.voiceShortcutRegistered
              ? "\(model.voiceShortcut)  开麦   ·   ⌘L  输入   ·   ⌘Y  记录"
              : "⌘L  文字输入     ·     ⌘Y  本场记录"
          )
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          .padding(.bottom, 12)
        }
      }
      if state.typing { composer }
      controls
    }
    .padding(.horizontal, 18).padding(.vertical, 14)
    .frame(width: 432, height: 474)
    .foregroundStyle(palette.text).buttonStyle(VoiceControlStyle())
    .background {
      ZStack {
        LinearGradient(
          colors: [palette.panel, palette.sky3, palette.well],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        RadialGradient(
          colors: [palette.sky2.opacity(0.39), .clear],
          center: UnitPoint(x: 0.48, y: 0.36), startRadius: 15, endRadius: 241)
      }.allowsHitTesting(false)
    }
    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 26, style: .continuous)
        .strokeBorder(palette.accent.opacity(0.36)).allowsHitTesting(false)
    }
    .onChange(of: state.typing) { _, value in focused = value }
    .onChange(of: state.transcript) { _, shown in if shown { focused = false } }
  }

  private var settingsTarget: String? {
    guard !model.voiceActive else { return nil }
    let hint = model.voiceHint
    if hint.contains("语音识别权限未获允许") { return "speech" }
    if hint.contains("麦克风权限") { return "mic" }
    if model.missingLanguages.contains(model.voiceLocale) || hint.contains("听写") {
      return "dictation"
    }
    return nil
  }

  private var voiceGuidance: some View {
    HStack(spacing: 6) {
      Text(verbatim: (model.voiceMuted ? "已静音 · " : "") + model.voiceHint)
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        .multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 36)
        .accessibilityIdentifier("devpilot.companion.dialogue.hint")
      if let target = settingsTarget {
        Button {
          model.onVoicePermissions?(target)
        } label: {
          Text(target == "dictation" ? "听写设置" : "权限设置")
            .font(DevPilotTypography.rowTitle).foregroundStyle(tint)
            .padding(.horizontal, 10).frame(height: 34)
            .background(tint.opacity(0.12), in: Capsule()).contentShape(Rectangle())
        }.accessibilityIdentifier("devpilot.companion.dialogue.recover")
      }
    }
  }

  private var header: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 7) {
          Image(systemName: "line.3.horizontal").foregroundStyle(tint).accessibilityHidden(true)
          Text(verbatim: state.transcript ? "本场记录" : state.name)
            .font(DevPilotTypography.sectionTitle).lineLimit(1)
        }
        Text(verbatim: model.replySource.isEmpty ? model.dialogueRoute : model.replySource)
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub).lineLimit(1)
          .accessibilityIdentifier("devpilot.companion.dialogue.route")
      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .frame(height: 44)
        .overlay {
          VoiceDragHandle().frame(maxWidth: .infinity, maxHeight: .infinity)
            .help("拖动这里移动对话窗").accessibilityHidden(true)
        }
      if state.pending {
        Button {
          state.onCancelReply?()
        } label: {
          Label("取消回答", systemImage: "xmark.circle")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(tint)
            .padding(.horizontal, 9).frame(height: 34)
            .background(tint.opacity(0.12), in: Capsule()).contentShape(Rectangle())
        }.help("只取消这次回答，保留对话记录和麦克风状态")
          .accessibilityIdentifier("devpilot.companion.dialogue.cancel")
      }
      Button {
        model.requestEmergencyStop()
      } label: {
        Label("急停", systemImage: "stop.circle").font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.danger).padding(.horizontal, 9).frame(height: 34)
          .background(palette.danger.opacity(0.09), in: Capsule()).contentShape(Rectangle())
      }.accessibilityLabel("立即急停").help("停止伴侣的所有任务")
      Button {
        state.onMinimize?()
      } label: {
        Image(systemName: "minus").font(DevPilotTypography.rowTitle)
          .frame(width: 34, height: 34).background(palette.text.opacity(0.08), in: Circle())
          .contentShape(Rectangle())
      }.accessibilityLabel("最小化对话").help("收起浮窗，保留通话和记录 ⌘M · 点伴侣或按唤起键恢复")
        .accessibilityIdentifier("devpilot.companion.dialogue.minimize")
      Button {
        state.onClose?()
      } label: {
        Image(systemName: "xmark").font(DevPilotTypography.rowTitle)
          .frame(width: 34, height: 34).background(palette.text.opacity(0.08), in: Circle())
          .contentShape(Rectangle())
      }.accessibilityLabel("关闭对话").help("关闭并清除本场记录 ⌘W")
        .accessibilityIdentifier("devpilot.companion.dialogue.close")
    }.frame(height: 44)
  }

  private func voiceButton(compact: Bool) -> some View {
    Button {
      model.onVoiceEnabled?(!model.voiceActive)
    } label: {
      if compact {
        Label(
          model.voiceActive ? "结束语音 · " + status : "开始语音",
          systemImage: model.voiceActive ? "stop.fill" : "mic.fill"
        )
        .font(DevPilotTypography.rowTitle).foregroundStyle(tint)
        .frame(maxWidth: .infinity).frame(height: 36)
        .background(tint.opacity(0.1), in: Capsule()).contentShape(Rectangle())
      } else {
        VStack(spacing: 0) {
          ZStack {
            VoiceOrbit(
              state: state, active: model.voiceActive || state.pending,
              thinking: state.pending, speaking: model.readingAloud, tint: tint)
            Image(systemName: model.voiceActive ? "stop.fill" : "mic.fill")
              .font(.system(size: 26, weight: .medium)).foregroundStyle(palette.text)
              .frame(width: 74, height: 74)
              .background(tint.opacity(0.13), in: Circle())
              .overlay { Circle().stroke(tint.opacity(0.32)).allowsHitTesting(false) }
              .shadow(color: tint.opacity(0.55), radius: 12)
          }.frame(height: state.typing ? 180 : 202)
          Text(status).font(DevPilotTypography.pageTitle)
          if model.voiceActive {
            Text("轻点结束语音").font(DevPilotTypography.rowSubtitle).foregroundStyle(tint)
          }
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
      }
    }.disabled(!model.voiceActive && !model.canStartVoice)
      .accessibilityLabel(model.voiceActive ? "结束语音" : "启动全双工语音")
      .accessibilityValue(status).accessibilityIdentifier("devpilot.companion.dialogue.voice")
  }

  private var transcript: some View {
    VStack(spacing: 8) {
      Text(state.omitted ? "仅保留最近 500 轮 · 关闭窗口后清除" : "仅保存在本场窗口中 · 关闭后清除")
        .foregroundStyle(palette.sub).font(DevPilotTypography.rowSubtitle)
      if state.turns.isEmpty {
        Spacer()
        Text("还没有对话").foregroundStyle(palette.sub).font(DevPilotTypography.rowTitle)
        Spacer()
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
              ForEach(state.turns) { turn in
                VStack(alignment: .leading, spacing: 6) {
                  Text("你").foregroundStyle(palette.accent).font(DevPilotTypography.badge)
                  Text(verbatim: turn.question)
                  Text(
                    verbatim: turn.source.isEmpty ? state.name : turn.speaker + " · " + turn.source
                  )
                  .foregroundStyle(tint).font(DevPilotTypography.badge)
                  Text(verbatim: turn.answer ?? model.dialogueOutput)
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                  .font(DevPilotTypography.rowTitle).id(turn.id)
              }
              Color.clear.frame(height: 1).id("end")
            }.padding(.horizontal, 6)
          }.onAppear { reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: state.turns.last?.id) { _, _ in reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: state.pending) { _, pending in
              if !pending { reader.scrollTo("end", anchor: .bottom) }
            }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 10)
      .accessibilityIdentifier("devpilot.companion.dialogue.transcript")
  }

  private var composer: some View {
    HStack(spacing: 6) {
      TextField("输入问题", text: $draft, prompt: Text("输入问题").foregroundStyle(palette.sub))
        .textFieldStyle(.plain).focused($focused).onSubmit(send).onAppear { focused = true }
        .onExitCommand { state.typing = false }
        .accessibilityIdentifier("devpilot.companion.dialogue.input")
      Button(action: send) {
        Image(systemName: "arrow.up.circle.fill").font(.system(size: 24))
          .foregroundStyle(tint).frame(width: 36, height: 36).contentShape(Rectangle())
      }.disabled(
        !model.canEditMemory || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      )
      .accessibilityLabel("发送").accessibilityIdentifier("devpilot.companion.dialogue.send")
    }.padding(.leading, 14).padding(.trailing, 4)
      .background(palette.raised, in: Capsule()).padding(.top, 6)
  }

  private var controls: some View {
    HStack(spacing: 6) {
      control("type", "键盘", "keyboard", state.typing, "文字输入 ⌘L") {
        state.typing.toggle()
      }
      control("captions", "字幕", "captions.bubble", state.captions, "显示或隐藏浮动字幕") {
        state.captions.toggle()
        state.transcript = false
      }
      control(
        "read",
        model.voiceMuted ? "开启声音" : (model.readingAloud ? "停播" : (model.hasReply ? "朗读" : "试听")),
        model.voiceMuted
          ? "speaker.slash.fill" : (model.readingAloud ? "stop.fill" : "speaker.wave.2"),
        model.readingAloud || model.voiceMuted,
        model.voiceMuted ? "恢复后续播报，保持麦克风状态" : "试听音色、朗读回答或停止播放"
      ) {
        state.onSound?()
      }.disabled(
        !model.voiceMuted && !model.readingAloud
          && (!model.canOpenDialogue || state.pending || (model.voiceActive && !state.receiving)))
      control(
        "history", state.transcript ? "返回" : "记录",
        state.transcript ? "waveform" : "clock.arrow.circlepath", state.transcript, "切换本场记录 ⌘Y"
      ) {
        state.transcript.toggle()
      }
    }.padding(.top, 10)
  }

  private func control(
    _ id: String, _ label: String, _ icon: String, _ selected: Bool,
    _ hint: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: icon)
        Text(label)
      }.font(DevPilotTypography.rowTitle).foregroundStyle(selected ? tint : palette.sub)
        .frame(maxWidth: .infinity).frame(height: 38)
        .background(selected ? tint.opacity(0.14) : palette.text.opacity(0.055), in: Capsule())
        .contentShape(Rectangle())
    }.help(hint).accessibilityLabel(label)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityIdentifier("devpilot.companion.dialogue." + id)
  }

  private func send() {
    guard model.canEditMemory, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return
    }
    model.onSendText?(draft)
    if !state.captions { state.transcript = true }
    draft = ""
  }
}
