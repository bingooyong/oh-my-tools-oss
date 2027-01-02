import AppKit
import SwiftUI

/// A presentation model only. The composition root supplies snapshots and handles user intents.
/// Setting published properties never invokes callbacks, opens storage, registers hotkeys, or does I/O.
/// Callbacks run synchronously on MainActor; asynchronous work and errors belong to the host.
@MainActor
final class CompanionSettingsModel: ObservableObject {
  enum Tab: String, CaseIterable, Codable, Identifiable, Sendable {
    case avatar, soul, voice, safety
    var id: Self { self }
    var title: String {
      switch self {
      case .avatar: "形象工坊"
      case .soul: "灵魂与记忆"
      case .voice: "语音与决策"
      case .safety: "数据与安全"
      }
    }
    var symbol: String {
      switch self {
      case .avatar: "sparkles.rectangle.stack"
      case .soul: "book.closed"
      case .voice: "waveform"
      case .safety: "shield.checkered"
      }
    }
  }

  enum AvatarForm: String, CaseIterable, Codable, Identifiable, Sendable {
    case sciFiBreathingOrb, pixelPet, nativeMaid3D, vrm3DCompanion, minimalMenuBar
    var id: Self { self }
    var title: String {
      switch self {
      case .sciFiBreathingOrb: "呼吸光团"
      case .pixelPet: "像素桌宠"
      case .nativeMaid3D: "女仆管家 · 星璃"
      case .vrm3DCompanion: "外部 VRM 模型"
      case .minimalMenuBar: "极简模式"
      }
    }
    var symbol: String {
      switch self {
      case .sciFiBreathingOrb: "circle.dotted.circle.fill"
      case .pixelPet: "pawprint.fill"
      case .nativeMaid3D, .vrm3DCompanion: "figure.stand.dress"
      case .minimalMenuBar: "menubar.rectangle"
      }
    }
    var isSupported: Bool { self != .vrm3DCompanion }
  }

  enum MaidStyle: String, Codable, CaseIterable, Sendable {
    case studio, portrait, fullLength, natural, cartoon

    @MainActor private static let photograph = NSImage(named: "Xingli")
    @MainActor private static let headshot: NSImage? = {
      guard let image = photograph?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return nil
      }
      let side = min(image.width, image.height * 34 / 100)
      let rect = CGRect(x: (image.width - side) / 2, y: 0, width: side, height: side)
      guard let crop = image.cropping(to: rect) else { return nil }
      return NSImage(cgImage: crop, size: NSSize(width: side, height: side))
    }()

    @MainActor var still: NSImage? {
      switch self {
      case .portrait: Self.headshot
      case .fullLength: Self.photograph
      case .studio, .natural, .cartoon: nil
      }
    }

    var title: String {
      switch self {
      case .studio: "写实 3D · 语音同步"
      case .portrait: "AI 写真 · 半身"
      case .fullLength: "AI 写真 · 全身"
      case .natural: "自然比例 3D"
      case .cartoon: "卡通 3D"
      }
    }
  }

  enum Persona: String, CaseIterable, Codable, Identifiable, Sendable {
    case cyberGirlfriend = "cyber_girlfriend"
    case maidButler = "maid_butler_3d"
    case geekAssistant = "jarvis_orb"
    var id: Self { self }
    var title: String {
      switch self {
      case .cyberGirlfriend: "赛博女友"
      case .maidButler: "女仆管家"
      case .geekAssistant: "极客助手"
      }
    }
    var detail: String {
      switch self {
      case .cyberGirlfriend: "林夕 · 温暖自然，有分寸地陪伴。"
      case .maidButler: "星璃 · 细致周到，先确认再行动。"
      case .geekAssistant: "曜光 · 简洁直接，用事实与证据回答。"
      }
    }
  }

  enum InteractionMode: String, CaseIterable, Codable, Sendable {
    case automatic, companion, assistant
    var title: String {
      switch self {
      case .automatic: "自动切换"
      case .companion: "锁定陪伴"
      case .assistant: "锁定助理"
      }
    }
  }

  enum JevRegion: String, CaseIterable, Codable, Sendable {
    case globalDefault, usOnly
    var title: String { self == .globalDefault ? "全球自动" : "美国节点 (1.1×)" }
    var endpoint: String {
      self == .globalDefault
        ? "https://api.typesafe.ai/v1/systemone" : "https://api.us.typesafe.ai/v1/systemone"
    }
  }

  enum Status: String, Codable, Sendable {
    case stopped, running, muted, permissionRequired, emergencyStopped
    var title: String {
      switch self {
      case .stopped: "已关闭"
      case .running: "运行中"
      case .muted: "已静音"
      case .permissionRequired: "需权限"
      case .emergencyStopped: "已急停"
      }
    }
    var symbol: String {
      switch self {
      case .stopped: "moon.zzz"
      case .running: "checkmark.circle"
      case .muted: "speaker.slash"
      case .permissionRequired: "exclamationmark.shield"
      case .emergencyStopped: "octagon.fill"
      }
    }
  }

  enum JevStatus: String, Codable, Sendable {
    case localFallback, cloudAvailable, timedOut
    var title: String {
      switch self {
      case .localFallback: "仅本机回退中"
      case .cloudAvailable: "云端可用"
      case .timedOut: "超时降级"
      }
    }
    var symbol: String {
      switch self {
      case .localFallback: "lock.shield"
      case .cloudAvailable: "cloud"
      case .timedOut: "exclamationmark.triangle"
      }
    }
  }

  struct Preferences: Codable, Equatable, Sendable {
    var avatarForm: AvatarForm = .sciFiBreathingOrb
    var maidStyle: MaidStyle?
    var recognitionLocale: String?
    var preloadSpeech: Bool?
    var wakeByName: Bool?
    var wakePhrase: String?
    var speechVoiceID: String?
    var speechStyle: CompanionSpeech.Style?
    var avatarSize = 136
    var alwaysOnTop = true
    var clickThrough = false
    var autoHideAtEdge = true
    var hideInFullscreen = true
    /// A runtime invariant, not a persisted option. Legacy false values cannot disable it.
    var idleZeroFPS: Bool { true }
    var subtitleOverlay = false
    var persona: Persona = .geekAssistant
    var syncPersonaWithAvatar = true
    var interactionMode: InteractionMode = .automatic
    var useFireAI: Bool?
    var shareCompanionContext: Bool?
    var usesGateway: Bool { useFireAI == true }
    var sharesContext: Bool { usesGateway && shareCompanionContext == true }
    var jevRegion: JevRegion = .globalDefault
    var jevTimeoutMilliseconds = 450
    var monthlyBudgetDollars = 3
    var proactiveCare = false
    /// Minutes after midnight; deliberately avoids reading calendars or preferences at initialization.
    var quietStartMinutes = 23 * 60 + 30
    var quietEndMinutes = 8 * 60 + 30
    var dailyCareLimit = 2
  }

  struct PetOption: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var detail: String = "已安装 · 仅本机"
  }

  struct MemoryItem: Identifiable, Equatable, Sendable {
    enum Source: String, Sendable {
      case user, wechat, wecom, email, clipboard, webSearch, external
      var forbidsAutomaticPromotion: Bool { self != .user }
      var title: String {
        switch self {
        case .user: "本人记录"
        case .wechat: "微信导入"
        case .wecom: "企业微信"
        case .email: "电子邮箱"
        case .clipboard: "剪贴板"
        case .webSearch: "联网搜索"
        case .external: "外部来源"
        }
      }
    }
    var id: String
    var text: String
    var source: Source = .user
  }

  struct MemoryProposal: Identifiable, Equatable, Sendable {
    var id: String
    var text: String
    var source: MemoryItem.Source = .user
  }

  struct Job: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var schedule: String
    var timeZone: String
    var enabled = true
    var lastRun = "尚未执行"
    var source = "用户预设"
  }

  /// The host validates the full Cron expression and persists the approved reminder atomically.
  /// This UI never schedules tasks or executes commands. MVP only creates local text reminders.
  struct JobDraft: Equatable, Sendable {
    var title = ""
    var message = ""
    var cronExpression = "0 9 * * 1-5"
    var timeZone = "Asia/Shanghai"
    var respectQuietHours = true
  }

  struct Usage: Equatable, Sendable {
    var estimatedInputTokens = 0
    var estimatedCostUSD = 0.0
    var privateSessionFallbacks = 0
    var secretFallbacks = 0
    var timeoutFallbacks = 0
    var offlineFallbacks = 0
  }

  struct VoiceOption: Identifiable, Sendable {
    let id: String
    let name: String
  }

  nonisolated static let recognitionLanguages = [
    VoiceOption(id: "zh-CN", name: "普通话"), VoiceOption(id: "zh-HK", name: "粤语"),
    VoiceOption(id: "en-US", name: "英语（美国）"), VoiceOption(id: "ja-JP", name: "日语"),
  ]
  @Published var hasWhisper = false
  @Published var missingLanguages: Set<String> = []
  @Published var voices: [VoiceOption] = []
  @Published var recommendedVoice: String?
  @Published var readingAloud = false
  var hasReply: Bool { !dialogueOutput.isEmpty && dialogueOutput != "正在思考…" }
  nonisolated static let wakePhrases = ["小智小智", "你好小智", "小度小度", "小杜小杜", "小爱同学", "嗨小智"]
  var wakePhrase: String { preferences.wakePhrase ?? Self.wakePhrases[0] }
  @Published var standbyListening = false
  @Published var standbyNotice = ""
  @Published var voiceActive = false
  @Published var voiceMuted = false
  @Published var voiceStatus = "未启动 · 麦克风已关闭"
  @Published var dialogueInput = ""
  @Published var dialogueOutput = ""
  var onVoiceEnabled: ((Bool) -> Void)?
  var onVoiceMute: ((Bool) -> Void)?
  var onVoicePreview: (() -> Void)?
  var onReadReply: (() -> Void)?
  var onVoiceCatalog: (() -> Void)?
  var onVoicePermissions: ((String) -> Void)?
  var onOpenConversation: (() -> Void)?
  var onSendText: ((String) -> Void)?
  var canOpenDialogue: Bool { canEditMemory && status == .running && !meetingMode }
  var canStartVoice: Bool {
    canOpenDialogue && !missingLanguages.contains(voiceLocale) && onVoiceEnabled != nil
  }
  var voiceHint: String {
    if !isEnabled { return "先打开右上角的伴侣开关。" }
    if status == .muted { return "会议、录制或屏幕共享期间暂停语音。" }
    if missingLanguages.contains(voiceLocale) { return "缺少本机语言资源。请切换语言或在系统设置的「键盘」中添加听写语言。" }
    if !voiceActive && preferences.wakeByName == true && !standbyNotice.isEmpty && !standbyListening
      && !standbyNotice.hasPrefix("已暂停")
    {
      return standbyNotice
    }
    if standbyListening && !voiceActive { return "本机待唤醒 · 麦克风已开启，说「\(wakePhrase)」" }
    return voiceStatus
  }
  var voiceLocale: String { preferences.recognitionLocale ?? "zh-CN" }
  var usesExpressiveVoice: Bool {
    if let id = preferences.speechVoiceID { return id.hasPrefix("qwen.") }
    return voiceLocale == "zh-CN" && voices.first?.id.hasPrefix("qwen.") == true
  }

  @Published var meetingMode = false
  var onToggleMeeting: (@MainActor () -> Void)?
  @Published var isEnabled = false
  @Published var status: Status = .stopped
  @Published var preferences = Preferences()
  @Published var isBusy = false
  @Published var isEmergencyStopLatched = false
  @Published var canResumeAfterStop = false
  @Published var allTasksStopped = true
  @Published var feedback: String?
  @Published var storageReady = false
  @Published var gatewayModel: String?
  @Published var replySource = ""
  var dialogueRoute: String {
    guard preferences.usesGateway else { return "本机问答" }
    guard let gatewayModel else { return "网关未就绪 · 本机问答" }
    return "FireAI · " + gatewayModel
  }
  @Published var storageNotice = "启用后由本机加载；关闭时不创建目录或记忆库。"
  @Published var memoryItems: [MemoryItem] = []
  @Published var memoryProposals: [MemoryProposal] = []
  @Published var memoryDiskUsage = "尚未加载"
  @Published var lastReflection = "尚未整理"
  @Published var pets: [PetOption] = []
  @Published var selectedPetID = ""
  @Published var jobs: [Job] = []
  @Published var scheduleNotice: String?
  @Published var jevEnabled = false
  @Published var jevStatus: JevStatus = .localFallback
  @Published var jevKeyConfigured = false
  /// A volatile entry buffer. Never include it in Preferences, logs, exported state, or persistence.
  @Published var jevAPIKeyDraft = ""
  @Published var jevConsentRegion: JevRegion?
  @Published var usage = Usage()
  @Published var sessionIsLocalOnly = true
  @Published var sessionSummary = "尚未校验会话；默认仅本机。"
  @Published var physicalMemoryGB = 0
  @Published var killSwitchShortcut = "⌃⌥⌘."
  @Published var wakeShortcut = "⌃⌥Space"
  @Published var wakeShortcutRegistered = false
  @Published var voiceShortcut = "⌃⌥⇧Space"
  @Published var voiceShortcutRegistered = false
  @Published var voiceShortcutNotice: String?
  @Published var wakeShortcutNotice: String? = "伴侣关闭时不注册唤起键。"
  @Published var isRecordingShortcut = false

  // Host snapshots are authoritative. Only the explicit request methods below dispatch intents.
  var onEnabledChanged: (@MainActor (Bool) -> Void)?
  var onPreferencesChanged: (@MainActor (Preferences) -> Void)?
  var onPetSelected: (@MainActor (String) -> Void)?
  var onOpenPetSettings: (@MainActor () -> Void)?
  var onEditDocument: (@MainActor (String) -> Void)?
  var onOpenDocumentsFolder: (@MainActor () -> Void)?
  /// Restore persona/rule templates with a backup; preserve USER.md, MEMORY.md, and stored memories.
  var onResetDocuments: (@MainActor () -> Void)?
  var onCreateMemory: (@MainActor (String) -> Void)?
  var onForgetMemories: (@MainActor (Set<String>) -> Void)?
  /// Export only after an explicit destination choice; exclude credentials and session key buffers.
  var onExportBackup: (@MainActor () -> Void)?
  var onReviewProposal: (@MainActor (String, Bool) -> Void)?
  var onNewSession: (@MainActor () -> Void)?
  var onAddJob: (@MainActor (JobDraft) -> Void)?
  var onDeleteJob: (@MainActor (String) -> Void)?
  var onJobEnabledChanged: (@MainActor (String, Bool) -> Void)?
  var onJevEnabledChanged: (@MainActor (Bool) -> Void)?
  /// Must synchronously revoke old credentials and in-flight cloud work before returning.
  var onJevRegionChanged: (@MainActor (JevRegion) -> Void)?
  /// Return true only after the host's session-memory store accepts the key; never persist it.
  var onUseJevKey: (@MainActor (String, JevRegion) -> Bool)?
  var onClearJevKey: (@MainActor () -> Void)?
  var onEmergencyStop: (@MainActor () -> Void)?
  var onResumeAfterStop: (@MainActor () -> Void)?
  var onRecordKillSwitch: (@MainActor () -> Void)?
  var onRecordWakeShortcut: (@MainActor () -> Void)?
  var onRecordVoiceShortcut: (@MainActor () -> Void)?

  init() {}

  var canEdit: Bool { isEnabled && !isBusy && !isEmergencyStopLatched }
  var canEditMemory: Bool { canEdit && storageReady }
  var effectiveStatus: Status {
    if isEmergencyStopLatched { return .emergencyStopped }
    return isEnabled ? status : .stopped
  }
  var effectiveJevStatus: JevStatus {
    guard isEnabled, jevEnabled, jevKeyConfigured, !sessionIsLocalOnly,
      !isEmergencyStopLatched
    else { return .localFallback }
    return jevStatus
  }

  func requestEnabled(_ value: Bool) {
    guard let onEnabledChanged, value != isEnabled else { return }
    // Disabling remains possible while busy or stopped; it is an explicit host lifecycle request.
    onEnabledChanged(value)
  }

  func change<Value>(_ keyPath: WritableKeyPath<Preferences, Value>, to value: Value) {
    guard canEdit, let onPreferencesChanged else { return }
    var next = preferences
    next[keyPath: keyPath] = value
    onPreferencesChanged(next)
  }

  func selectAvatar(_ form: AvatarForm) {
    guard form.isSupported, canEdit, let onPreferencesChanged else { return }
    var next = preferences
    next.avatarForm = form
    if next.syncPersonaWithAvatar {
      switch form {
      case .sciFiBreathingOrb: next.persona = .geekAssistant
      case .pixelPet: next.persona = .cyberGirlfriend
      case .nativeMaid3D, .vrm3DCompanion: next.persona = .maidButler
      case .minimalMenuBar: break
      }
    }
    onPreferencesChanged(next)
  }

  func requestJevEnabled(_ enabled: Bool) {
    guard let onJevEnabledChanged else { return }
    if enabled {
      guard canEdit, jevConsentRegion == preferences.jevRegion else { return }
    }
    onJevEnabledChanged(enabled)
  }

  func changeJevRegion(_ region: JevRegion) {
    guard canEdit, region != preferences.jevRegion, let onJevRegionChanged else { return }
    jevAPIKeyDraft = ""
    jevConsentRegion = nil
    jevKeyConfigured = false
    jevEnabled = false
    jevStatus = .localFallback
    onJevRegionChanged(region)
  }

  func useJevKey() {
    guard canEdit, let onUseJevKey, !jevAPIKeyDraft.isEmpty,
      jevAPIKeyDraft.utf8.count <= 4096,
      !jevAPIKeyDraft.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }
      )
    else { return }
    if onUseJevKey(jevAPIKeyDraft, preferences.jevRegion) {
      jevAPIKeyDraft = ""
    }
  }

  func clearJevKey() {
    jevAPIKeyDraft = ""
    onClearJevKey?()
  }

  func requestEmergencyStop() {
    guard let onEmergencyStop else { return }
    isEmergencyStopLatched = true
    canResumeAfterStop = false
    onEmergencyStop()
  }
}

/// A generic Settings child pane. The existing Settings host owns scrolling and outer gutters.
/// A harness can select a tab deterministically and wrap the view in its own ScrollView.
@MainActor
struct CompanionSettingsView: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var model: CompanionSettingsModel
  @State private var selectedTab: CompanionSettingsModel.Tab
  @State private var confirmation: Confirmation?
  @State private var showMemorySheet = false
  @State private var showJobSheet = false
  @State private var showMemoryList = false
  @State private var showProposals = false
  @State private var selectedMemoryIDs: Set<String> = []
  @State private var memoryDraft = ""
  @State private var jobDraft = CompanionSettingsModel.JobDraft()
  @State private var disclosureRegion: CompanionSettingsModel.JevRegion?

  private enum Confirmation: String, Identifiable {
    case jevDisclosure, resetDocuments, forgetMemories, newSession, deleteJob, resume
    var id: Self { self }
  }
  @State private var pendingJob: CompanionSettingsModel.Job?

  init(model: CompanionSettingsModel, selectedTab: CompanionSettingsModel.Tab = .avatar) {
    self.model = model
    _selectedTab = State(initialValue: selectedTab)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      header
      tabBar
      wakeShortcutSection
      if let feedback = model.feedback {
        notice(feedback, symbol: "info.circle", color: palette.warning)
          .accessibilityIdentifier(identifier("feedback"))
      }
      if !model.isEnabled {
        notice("伴侣已关闭。你仍可浏览设置；启用后才加载本机记忆与预设提醒。", symbol: "moon.zzz")
      } else if model.isEmergencyStopLatched {
        notice("已急停并锁存暂停。任务不会自行恢复，请在“数据与安全”中确认恢复。", symbol: "octagon.fill", color: palette.danger)
      }
      switch selectedTab {
      case .avatar: avatarTab
      case .soul: soulTab
      case .voice: voiceTab
      case .safety: safetyTab
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .font(DevPilotTypography.body)
    .foregroundStyle(palette.text)
    .tint(palette.primary)
    .accessibilityIdentifier(identifier("settings"))
    .sheet(isPresented: $showMemorySheet) { memorySheet }
    .sheet(isPresented: $showJobSheet) { jobSheet }
    .alert(item: $confirmation, content: makeAlert)
    .onDisappear { model.jevAPIKeyDraft = "" }
    .onChange(of: model.memoryItems.map(\.id)) { _, ids in
      selectedMemoryIDs.formIntersection(ids)
    }
    .onChange(of: model.isEnabled) { _, enabled in
      if !enabled {
        model.jevAPIKeyDraft = ""
        memoryDraft = ""
        jobDraft = .init()
        showMemorySheet = false
        showJobSheet = false
        confirmation = nil
      }
    }
  }

  private var header: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 16) {
        pageTitle
        Spacer(minLength: 12)
        headerControls
      }
      VStack(alignment: .leading, spacing: 14) {
        pageTitle
        headerControls
      }
    }
  }

  private var pageTitle: some View {
    DevPilotSettingsTitle(
      title: "伴侣", subtitle: "管理形象外观、记忆人格、语音决策与安全边界。", symbol: "waveform.and.mic")
  }

  private var wakeShortcutSection: some View {
    DevPilotSettingsCardBox {
      VStack(alignment: .leading, spacing: 0) {
        DevPilotSettingsRow(
          title: "全局唤起伴侣", subtitle: "只打开对话，不会开启麦克风。点击组合键可更换，Esc 取消。",
          symbol: "keyboard"
        ) {
          Button(model.wakeShortcut) { model.onRecordWakeShortcut?() }
            .font(DevPilotTypography.mono)
            .buttonStyle(DevPilotButtonStyle())
            .disabled(
              !model.canEdit || !model.allTasksStopped || model.isRecordingShortcut
                || model.onRecordWakeShortcut == nil
            )
            .accessibilityLabel("录制全局唤起快捷键，当前 \(model.wakeShortcut)")
            .accessibilityIdentifier(identifier("wake.recorder"))
        }
        DevPilotSettingsDivider()
        DevPilotSettingsRow(
          title: "一键开始语音",
          subtitle: model.voiceShortcutNotice
            ?? (model.voiceShortcutRegistered
              ? "已注册。按下直接开麦，看到「正在听」就能说话。语音唤醒可在「语音与决策」中开启。"
              : "按下后直接开启麦克风。点击组合键可更换。"),
          symbol: "mic.fill"
        ) {
          Button(model.voiceShortcut) { model.onRecordVoiceShortcut?() }
            .font(DevPilotTypography.mono)
            .buttonStyle(DevPilotButtonStyle())
            .disabled(
              !model.canEdit || !model.allTasksStopped || model.isRecordingShortcut
                || model.onRecordVoiceShortcut == nil
            )
            .accessibilityLabel("录制直接开麦快捷键，当前 \(model.voiceShortcut)")
            .accessibilityIdentifier(identifier("wake.voiceRecorder"))
        }
        DevPilotSettingsDivider()
        VStack(alignment: .leading, spacing: 8) {
          DevPilotStatusBadge(
            text: wakeShortcutStatus,
            systemImage: model.wakeShortcutRegistered ? "keyboard.badge.ellipsis" : "pause.circle",
            color: model.wakeShortcutNotice == nil ? palette.sub : palette.warning
          )
          .accessibilityIdentifier(identifier("wake.statusBadge"))
          Text(model.wakeShortcutNotice ?? "会议、录制或屏幕共享期间暂停唤起；急停始终优先。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier("wake.notice"))
        }
        .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
      }
    }
    .accessibilityIdentifier(identifier("wake.shortcuts"))
  }

  private var wakeShortcutStatus: String {
    if !model.isEnabled { return "伴侣已关闭" }
    if model.isEmergencyStopLatched { return "已急停" }
    if model.isRecordingShortcut { return "录制中 · 暂停唤起" }
    if model.wakeShortcutNotice != nil { return "快捷键需处理" }
    return model.wakeShortcutRegistered ? "唤起键已注册" : "唤起键未注册"
  }

  private var headerControls: some View {
    HStack(spacing: 10) {
      DevPilotStatusBadge(
        text: model.effectiveStatus.title, systemImage: model.effectiveStatus.symbol,
        color: model.isEmergencyStopLatched
          ? palette.danger : (model.isEnabled ? palette.accent : palette.muted)
      )
      .accessibilityIdentifier(identifier("statusBadge"))
      Toggle("启用赛博伴侣", isOn: Binding(get: { model.isEnabled }, set: model.requestEnabled))
        .toggleStyle(.switch).labelsHidden().tint(palette.primary)
        .disabled(model.onEnabledChanged == nil)
        .accessibilityLabel("启用赛博伴侣")
        .accessibilityIdentifier(identifier("enabledToggle"))
    }
  }

  private var tabBar: some View {
    HStack(spacing: 4) {
      ForEach(CompanionSettingsModel.Tab.allCases) { tab in
        Button {
          selectedTab = tab
        } label: {
          Label(tab.title, systemImage: tab.symbol)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(selectedTab == tab ? palette.accent : palette.sub)
            .frame(maxWidth: .infinity, minHeight: 34)
            .padding(.horizontal, 4)
            .background(
              selectedTab == tab ? palette.raised : .clear, in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 9)
                .strokeBorder(selectedTab == tab ? palette.accent : .clear, lineWidth: 1)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
        .accessibilityIdentifier(identifier("tab.\(tab.rawValue)"))
      }
    }
    .padding(5)
    .background(palette.well, in: RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius))
  }

  private var avatarTab: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsSection(title: "伴侣形态") {
        ViewThatFits(in: .horizontal) {
          avatarGrid(columns: 4).frame(minWidth: 660)
          avatarGrid(columns: 2)
        }
        Text("桌宠与伴侣共用一个桌面形象。单击打开对话，右键可用桌宠功能，拖动可调整位置。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
      if model.preferences.avatarForm == .nativeMaid3D {
        DevPilotSettingsCardBox {
          DevPilotSettingsRow(
            title: "星璃外观", subtitle: "写实 3D 支持口型同步。按住 Option 左右拖动桌面形象可转头。",
            symbol: "person.crop.rectangle"
          ) {
            Picker(
              "星璃外观",
              selection: Binding(
                get: { model.preferences.maidStyle ?? .studio },
                set: { model.change(\.maidStyle, to: $0) }
              )
            ) {
              ForEach(CompanionSettingsModel.MaidStyle.allCases, id: \.self) { style in
                Text(style.title).tag(style)
              }
            }
            .pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
            .disabled(!canChangePreferences)
            .accessibilityIdentifier(identifier("avatar.maidStyle"))
          }
        }
      }
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 12) {
          DevPilotSettingsRow(
            title: "导入本地 .vrm 模型", subtitle: "内置的 3D 女仆无需导入文件。",
            symbol: "cube.transparent"
          ) {
            Button("选择 .vrm…") {}.buttonStyle(DevPilotButtonStyle()).disabled(true)
              .accessibilityIdentifier(identifier("avatar.importVRM"))
          }
          notice("V1 规划中 · 目前不可导入。后续将拒绝符号链接、超限模型和外部远程脚本；请核实模型授权。", symbol: "lock")
        }
      }
      if model.preferences.avatarForm == .pixelPet { petSection }
      DevPilotSettingsSection(title: "显示与省电") {
        DevPilotSettingsCardBox {
          VStack(spacing: 0) {
            DevPilotSettingsRow(title: "化身大小", symbol: "arrow.up.left.and.arrow.down.right") {
              Picker("化身大小", selection: preference(\.avatarSize)) {
                Text("小 96pt").tag(96)
                Text("标准 136pt").tag(136)
                Text("大 180pt").tag(180)
                Text("超大 220pt").tag(220)
              }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
                .disabled(!canChangePreferences)
                .accessibilityIdentifier(identifier("avatar.scalePicker"))
            }
            DevPilotSettingsDivider()
            settingToggle(
              "窗口置顶", symbol: "pin", value: preference(\.alwaysOnTop), id: "avatar.alwaysOnTop")
            DevPilotSettingsDivider()
            settingToggle(
              "点击穿透", subtitle: "开启后无法单击或拖动桌面形象，仍可从菜单栏打开对话。", symbol: "cursorarrow",
              value: preference(\.clickThrough), id: "avatar.clickThrough")
            DevPilotSettingsDivider()
            settingToggle(
              "边缘自动隐藏", symbol: "rectangle.trailinghalf.inset.filled",
              value: preference(\.autoHideAtEdge), id: "avatar.autoHideEdge")
            DevPilotSettingsDivider()
            settingToggle(
              "全屏应用或会议中自动隐藏", subtitle: "会议模式由菜单栏手动控制；不推断系统专注状态。", symbol: "rectangle.inset.filled",
              value: preference(\.hideInFullscreen), id: "avatar.hideInFullscreen")
            DevPilotSettingsDivider()
            settingToggle(
              "空闲自动静止省电", subtitle: "光团静默 10 秒、桌宠 15 秒后定格。3D 形象空闲即停，写真始终静止。",
              symbol: "leaf",
              value: .constant(true), id: "avatar.idleZeroFPS", available: false)
            DevPilotSettingsDivider()
            settingToggle(
              "显示独立字幕浮层", subtitle: "默认关闭；仅在有可显示内容时展示。", symbol: "captions.bubble",
              value: preference(\.subtitleOverlay), id: "avatar.subtitleOverlay")
          }
        }
      }
    }
  }

  private func avatarGrid(columns: Int) -> some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12
    ) {
      ForEach(CompanionSettingsModel.AvatarForm.allCases.filter(\.isSupported)) { form in
        avatarCard(form)
      }
    }
  }

  private func avatarCard(_ form: CompanionSettingsModel.AvatarForm) -> some View {
    let selected = model.preferences.avatarForm == form
    return Button {
      model.selectAvatar(form)
    } label: {
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(spacing: 12) {
          ZStack(alignment: .topTrailing) {
            staticAvatar(form).frame(maxWidth: .infinity).frame(height: 78)
            if selected {
              Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            }
          }
          Text(form.title).font(DevPilotTypography.rowTitle).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
          DevPilotStatusBadge(
            text: avatarBadge(form), systemImage: form.isSupported ? "checkmark.seal" : "lock",
            color: form.isSupported ? palette.sub : palette.muted)
        }.frame(maxWidth: .infinity, minHeight: 150)
      }
      .overlay {
        RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
          .strokeBorder(selected ? palette.accent : .clear, lineWidth: 2)
          .allowsHitTesting(false)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!canChangePreferences || !form.isSupported)
    .accessibilityLabel(form.title)
    .accessibilityValue(selected ? "已选中" : (form.isSupported ? "可选" : "V1 规划中，不可选"))
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier(
      identifier("avatar.card." + (form == .nativeMaid3D ? "vrm3DCompanion" : form.rawValue)))
  }

  @ViewBuilder private func staticAvatar(_ form: CompanionSettingsModel.AvatarForm) -> some View {
    if form == .nativeMaid3D {
      let style = model.preferences.maidStyle ?? .studio
      Group {
        if let image = style.still {
          Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
          MaidPreview(style: style).id(style)
        }
      }.frame(width: 78, height: 78).allowsHitTesting(false).accessibilityHidden(true)
    } else if form == .sciFiBreathingOrb {
      ZStack {
        Circle().fill(
          RadialGradient(
            colors: [palette.accent.opacity(0.35), .clear], center: .center, startRadius: 12,
            endRadius: 40)
        ).frame(width: 80, height: 80)
        Circle().stroke(palette.accent.opacity(0.7), lineWidth: 1).frame(width: 56, height: 56)
        Circle().fill(
          RadialGradient(
            colors: [palette.text, palette.accent, palette.primary], center: .topLeading,
            startRadius: 0, endRadius: 34)
        ).frame(width: 38, height: 38)
        Ellipse().stroke(palette.accent, lineWidth: 1).frame(width: 72, height: 22).rotationEffect(
          .degrees(-25))
      }.accessibilityHidden(true)
    } else {
      Image(systemName: form.symbol).font(DevPilotTypography.pageTitle)
        .foregroundStyle(form.isSupported ? palette.accent : palette.muted)
        .frame(width: 72, height: 72).background(
          palette.well, in: RoundedRectangle(cornerRadius: 18)
        )
        .accessibilityHidden(true)
    }
  }

  private struct MaidPreview: NSViewRepresentable {
    let style: CompanionSettingsModel.MaidStyle
    func makeNSView(context: Context) -> CompanionMaidView {
      let view = CompanionMaidView(
        frame: NSRect(x: 0, y: 0, width: 78, height: 78), realistic: style != .cartoon,
        studio: style == .studio)
      view.pose(working: false, phase: 0, speaking: false)
      return view
    }
    func updateNSView(_ nsView: CompanionMaidView, context: Context) {}
  }

  private func avatarBadge(_ form: CompanionSettingsModel.AvatarForm) -> String {
    switch form {
    case .sciFiBreathingOrb: "零素材"
    case .pixelPet: "低耗"
    case .nativeMaid3D: (model.preferences.maidStyle ?? .studio).title
    case .vrm3DCompanion: "V1 规划中"
    case .minimalMenuBar: "隐身"
    }
  }

  private var petSection: some View {
    DevPilotSettingsSection(title: "桌宠角色") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          DevPilotSettingsRow(
            title: "使用已安装的桌宠", subtitle: "形象与伴侣状态在内存中联动，不传递对话或密钥。", symbol: "pawprint"
          ) {
            Button("管理桌宠") { model.onOpenPetSettings?() }
              .buttonStyle(DevPilotButtonStyle()).disabled(model.onOpenPetSettings == nil)
              .accessibilityIdentifier(identifier("avatar.openPetSettings"))
          }
          if model.pets.isEmpty {
            DevPilotSettingsDivider()
            DevPilotSettingsRow(title: "尚无可用角色", subtitle: "可在桌宠设置中安装角色；此处不自动联网下载。")
          }
          ForEach(model.pets) { pet in
            DevPilotSettingsDivider()
            DevPilotSettingsRow(title: pet.name, subtitle: pet.detail, symbol: "pawprint") {
              Button {
                guard model.canEdit else { return }
                model.onPetSelected?(pet.id)
              } label: {
                Label(
                  model.selectedPetID == pet.id ? "当前角色" : "设为当前",
                  systemImage: model.selectedPetID == pet.id ? "checkmark.circle.fill" : "circle")
              }.buttonStyle(DevPilotButtonStyle())
                .disabled(
                  !model.canEdit || model.onPetSelected == nil || model.selectedPetID == pet.id
                )
                .accessibilityIdentifier(identifier("avatar.pet.\(pet.id)"))
            }
          }
        }
      }
    }
  }

  private var soulTab: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsSection(title: "性格预设") {
        DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
          VStack(alignment: .leading, spacing: 12) {
            Picker("性格预设", selection: preference(\.persona)) {
              ForEach(CompanionSettingsModel.Persona.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().disabled(!canChangePreferences)
              .accessibilityIdentifier(identifier("persona.presetPicker"))
            Text(model.preferences.persona.detail).font(DevPilotTypography.body).foregroundStyle(
              palette.sub)
            DevPilotSettingsDivider()
            settingToggle(
              "切换形态时同步切换性格预设", subtitle: "关闭后可自由混搭外观与性格。切换预设不会清空记忆或放宽安全规则。", symbol: "link",
              value: preference(\.syncPersonaWithAvatar), id: "persona.syncWithAvatar")
            DevPilotSettingsDivider()
            DevPilotSettingsRow(title: "双模式偏好", symbol: "arrow.triangle.2.circlepath") {
              Picker("双模式偏好", selection: preference(\.interactionMode)) {
                ForEach(CompanionSettingsModel.InteractionMode.allCases, id: \.self) {
                  Text($0.title).tag($0)
                }
              }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
                .disabled(!canChangePreferences).accessibilityIdentifier(
                  identifier("persona.modePicker"))
            }
          }
        }
      }
      documentsSection
      memorySection
      sessionSection
    }
  }

  private var documents: [(file: String, title: String, badge: String)] {
    [
      ("SOUL.md", "性格与价值观", "不含隐私"), ("IDENTITY.md", "角色名片", "不含隐私"),
      ("USER.md", "关于你的画像", "本机默认"), ("AGENTS.md", "安全与确认规则", "最高优先"),
      ("MEMORY.md", "长期精选记忆", "仅本机"), ("HEARTBEAT.md", "关怀节奏偏好", "仅本机"),
    ]
  }

  private var documentsSection: some View {
    DevPilotSettingsSection(title: "灵魂与规则文档") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          ForEach(documents, id: \.file) { document in
            if document.file != "SOUL.md" { DevPilotSettingsDivider() }
            DevPilotSettingsRow(title: document.title, symbol: "doc.text") {
              HStack(spacing: 10) {
                DevPilotStatusBadge(
                  text: document.badge, systemImage: "lock.shield", color: palette.sub)
                Button("编辑") {
                  guard model.canEditMemory else { return }
                  model.onEditDocument?(document.file)
                }.buttonStyle(DevPilotButtonStyle())
                  .disabled(!model.canEditMemory || model.onEditDocument == nil)
                  .accessibilityIdentifier(identifier("docs.edit.\(document.file)"))
              }
            }
            .overlay(alignment: .bottomLeading) {
              Text(document.file).font(DevPilotTypography.monoSmall).foregroundStyle(palette.sub)
                .padding(.leading, 32).padding(.bottom, 3).accessibilityHidden(true)
            }
            .accessibilityIdentifier(identifier("docs.row.\(document.file)"))
          }
        }
      }
      Text("文档原件只保存在本机。开启共享后，FireAI 可收到当前名字与性格摘要。精确提醒独立保存。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) { documentActions }
        VStack(alignment: .leading, spacing: 10) { documentActions }
      }
    }
  }

  @ViewBuilder private var documentActions: some View {
    Button {
      model.onOpenDocumentsFolder?()
    } label: {
      Label("在访达中打开目录", systemImage: "folder")
    }
    .buttonStyle(DevPilotButtonStyle()).disabled(
      !model.canEditMemory || model.onOpenDocumentsFolder == nil
    )
    .accessibilityIdentifier(identifier("docs.openFolder"))
    Button("恢复默认模板") { confirmation = .resetDocuments }
      .buttonStyle(DevPilotButtonStyle()).disabled(
        !model.canEditMemory || model.onResetDocuments == nil
      )
      .accessibilityIdentifier(identifier("docs.resetDefaults"))
  }

  private var memorySection: some View {
    DevPilotSettingsSection(title: "记忆维护") {
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 14) {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) { memorySummary }
            VStack(alignment: .leading, spacing: 12) { memorySummary }
          }
          notice(model.storageNotice, symbol: model.storageReady ? "internaldrive" : "lock.shield")
          DevPilotSettingsDivider()
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { memoryActions }
            VStack(alignment: .leading, spacing: 10) { memoryActions }
          }
          HStack(spacing: 10) {
            Button("立即整理记忆") {}.buttonStyle(DevPilotButtonStyle()).disabled(true)
              .accessibilityIdentifier(identifier("memory.reflectNow"))
            Text("V2 规划中 · 夜间整理尚未接入")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          }
          if showProposals { proposalList }
          DevPilotSettingsDivider()
          Button {
            showMemoryList.toggle()
          } label: {
            Label(
              showMemoryList ? "收起记忆列表" : "管理与彻底遗忘",
              systemImage: showMemoryList ? "chevron.up" : "list.bullet")
          }.buttonStyle(DevPilotButtonStyle()).accessibilityIdentifier(identifier("memory.manage"))
          if showMemoryList { memoryList }
          Text("记忆保存在本机。开启共享后，FireAI 可收到相关偏好摘要。遗忘无法撤回已发出的内容或清除外部备份。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  @ViewBuilder private var memorySummary: some View {
    statistic("本机记忆", value: "\(model.memoryItems.count) 条")
    statistic("索引占用", value: model.memoryDiskUsage)
    statistic("上次整理", value: model.lastReflection)
    DevPilotStatusBadge(
      text: model.isBusy ? "处理中" : "空闲", systemImage: model.isBusy ? "hourglass" : "moon",
      color: palette.sub)
  }

  @ViewBuilder private var memoryActions: some View {
    Button {
      memoryDraft = ""
      showMemorySheet = true
    } label: {
      Label("新建记忆", systemImage: "plus")
    }
    .buttonStyle(DevPilotButtonStyle(prominent: true))
    .disabled(!model.canEditMemory || model.onCreateMemory == nil)
    .accessibilityIdentifier(identifier("memory.create"))
    Button("查看待审提案（\(model.memoryProposals.count)）") { showProposals.toggle() }
      .buttonStyle(DevPilotButtonStyle()).accessibilityIdentifier(
        identifier("memory.reviewProposals"))
    Button("导出备份") { model.onExportBackup?() }
      .buttonStyle(DevPilotButtonStyle()).disabled(
        !model.canEditMemory || model.onExportBackup == nil
      )
      .accessibilityIdentifier(identifier("memory.exportBackup"))
  }

  private var memoryList: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.memoryItems.isEmpty {
        emptyState("还没有记忆", detail: "你可手动记录偏好。此页面不会自动读取剪贴板、文件或聊天记录。", symbol: "book.closed")
      }
      ForEach(model.memoryItems) { item in
        VStack(alignment: .leading, spacing: 8) {
          Toggle(
            isOn: Binding(
              get: { selectedMemoryIDs.contains(item.id) },
              set: { selected in
                if selected {
                  selectedMemoryIDs.insert(item.id)
                } else {
                  selectedMemoryIDs.remove(item.id)
                }
              })
          ) {
            Text(item.text).font(DevPilotTypography.body).textSelection(.enabled)
          }.toggleStyle(.checkbox).disabled(!model.canEditMemory)
            .accessibilityIdentifier(identifier("memory.item.\(item.id).checkbox"))
          HStack(spacing: 8) {
            Text(item.source.title).font(DevPilotTypography.rowSubtitle).foregroundStyle(
              palette.sub)
            DevPilotStatusBadge(
              text: model.preferences.sharesContext ? "可共享摘要" : "仅本机", systemImage: "lock.shield",
              color: palette.sub)
            if item.source.forbidsAutomaticPromotion {
              DevPilotStatusBadge(text: "禁止自动写入", systemImage: "lock.fill", color: palette.sub)
            }
          }
          DevPilotSettingsDivider()
        }
      }
      Button {
        confirmation = .forgetMemories
      } label: {
        Label("彻底遗忘所选（\(selectedMemoryIDs.count)）", systemImage: "trash")
          .foregroundStyle(palette.danger)
      }.buttonStyle(DevPilotButtonStyle())
        .disabled(
          selectedMemoryIDs.isEmpty || !model.canEditMemory || model.onForgetMemories == nil
        )
        .accessibilityIdentifier(identifier("memory.forgetSelected"))
    }
  }

  private var proposalList: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.memoryProposals.isEmpty {
        emptyState("暂无待审提案", detail: "后续本机整理可生成提案，接受前由你审阅。", symbol: "tray")
      }
      ForEach(model.memoryProposals) { proposal in
        DevPilotSettingsDivider()
        Text(proposal.text).font(DevPilotTypography.body)
        if proposal.source.forbidsAutomaticPromotion {
          DevPilotStatusBadge(text: "第三方来源 · 禁止自动写入", systemImage: "lock.fill", color: palette.sub)
        }
        HStack(spacing: 10) {
          Button("保留在本机记忆") { model.onReviewProposal?(proposal.id, true) }
            .buttonStyle(DevPilotButtonStyle())
            .disabled(
              !model.canEditMemory || model.onReviewProposal == nil
                || proposal.source.forbidsAutomaticPromotion
            )
            .accessibilityIdentifier(identifier("memory.proposal.\(proposal.id).accept"))
          Button("拒绝") { model.onReviewProposal?(proposal.id, false) }
            .buttonStyle(DevPilotButtonStyle()).disabled(
              !model.canEditMemory || model.onReviewProposal == nil
            )
            .accessibilityIdentifier(identifier("memory.proposal.\(proposal.id).reject"))
        }
      }
    }
  }

  private var sessionSection: some View {
    DevPilotSettingsSection(title: "当前会话") {
      DevPilotSettingsCardBox {
        DevPilotSettingsRow(
          title: model.sessionIsLocalOnly ? "Jev 仅本机" : "Jev 干净会话",
          subtitle: "\(model.sessionSummary) 伴侣问答另由「语音与决策」管理。",
          symbol: "bubble.left.and.bubble.right"
        ) {
          Button("新建干净会话") { confirmation = .newSession }
            .buttonStyle(DevPilotButtonStyle()).disabled(
              !model.canEdit || model.onNewSession == nil
            )
            .accessibilityIdentifier(identifier("memory.newSession"))
        }
      }
    }
  }

  private var voiceTab: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      DevPilotSettingsSection(title: "对话模型") {
        DevPilotSettingsCardBox {
          VStack(spacing: 0) {
            settingToggle(
              "使用 AI 网关", subtitle: "FireAI 接收对话窗口的普通问题或语音转写。改名、敏感请求及 /ask 在本机处理。",
              symbol: "network",
              value: Binding(
                get: { model.preferences.usesGateway }, set: { model.change(\.useFireAI, to: $0) }),
              id: "voice.useGateway")
            DevPilotSettingsDivider()
            settingToggle(
              "共享人设与相关记忆", subtitle: "附上名字、性格摘要、最近三轮云端对话及最多三条相关记忆摘要。关闭后仅发当前问题。",
              symbol: "person.text.rectangle",
              value: Binding(
                get: { model.preferences.sharesContext },
                set: { model.change(\.shareCompanionContext, to: $0) }),
              id: "voice.shareContext"
            )
            .disabled(!model.preferences.usesGateway)
          }
        }
        notice(
          model.dialogueRoute + " · 在「AI 网关」管理连接与模型。网关不可用时自动回到本机。",
          symbol: "bubble.left.and.bubble.right")
      }
      DevPilotSettingsSection(title: "唤醒与响应") {
        DevPilotSettingsCardBox {
          VStack(spacing: 0) {
            settingToggle(
              "提前加载语音模型",
              subtitle: "伴侣启动时预热普通话模型，不开麦。低电量模式跳过。可在「通用」开启登录时启动。",
              symbol: "bolt",
              value: Binding(
                get: { model.preferences.preloadSpeech != false },
                set: { model.change(\.preloadSpeech, to: $0) }), id: "voice.preload")
            DevPilotSettingsDivider()
            settingToggle(
              "语音唤醒",
              subtitle: "待机时持续使用麦克风和本机听写，重启后也生效。叫她时回应「在呢」，手动开麦直接听。",
              symbol: "ear",
              value: Binding(
                get: { model.preferences.wakeByName == true },
                set: { model.change(\.wakeByName, to: $0) }), id: "voice.wakeByName")
            DevPilotSettingsDivider()
            DevPilotSettingsRow(title: "唤醒词", subtitle: "单独说出口令，等她回应后再提问。", symbol: "quote.bubble")
            {
              Picker(
                "唤醒词",
                selection: Binding(
                  get: { model.wakePhrase }, set: { model.change(\.wakePhrase, to: $0) })
              ) {
                ForEach(CompanionSettingsModel.wakePhrases, id: \.self) { Text($0).tag($0) }
              }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
                .disabled(!canChangePreferences).accessibilityIdentifier(identifier("voice.phrase"))
            }
          }
        }
        if model.preferences.wakeByName == true {
          notice(
            model.standbyNotice.isEmpty ? "待机声音只在本机匹配口令。关闭此开关可停止后台监听。" : model.standbyNotice,
            symbol: model.standbyListening ? "mic.fill" : "mic.slash")
        }
      }
      DevPilotSettingsSection(title: "本机全双工语音") {
        DevPilotSettingsCardBox {
          VStack(spacing: 0) {
            DevPilotSettingsRow(title: "启用全双工语音", subtitle: model.voiceHint, symbol: "mic") {
              Toggle(
                "启用全双工语音",
                isOn: Binding(
                  get: { model.voiceActive }, set: { model.onVoiceEnabled?($0) }
                )
              ).toggleStyle(.switch).labelsHidden().tint(palette.primary)
                .disabled(!model.voiceActive && !model.canStartVoice)
                .accessibilityIdentifier(identifier("voice.enabledToggle"))
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: "识别模型",
              subtitle: model.hasWhisper && model.voiceLocale == "zh-CN"
                ? "Whisper Turbo · 本机普通话识别，切换前请停止通话。"
                : "Apple 本机语音识别 · 需安装对应听写语言，切换前请停止通话。",
              symbol: "waveform"
            ) {
              Picker(
                "本机识别语言",
                selection: Binding(
                  get: { model.voiceLocale }, set: { model.change(\.recognitionLocale, to: $0) }
                )
              ) {
                ForEach(CompanionSettingsModel.recognitionLanguages) { language in
                  Text(
                    language.name + (model.missingLanguages.contains(language.id) ? " · 未安装" : "")
                  )
                  .tag(language.id)
                }
              }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
                .disabled(!canChangePreferences || model.voiceActive)
                .accessibilityIdentifier(identifier("voice.asrPicker"))
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: "语音合成模型与音色",
              subtitle: model.usesExpressiveVoice
                ? "Qwen3 本机生成，首次加载可能需要几十秒。"
                : "选择本机音色，自动模式跟随识别语言。",
              symbol: "speaker.wave.2"
            ) {
              Picker(
                "本机音色",
                selection: Binding(
                  get: { model.preferences.speechVoiceID ?? "" },
                  set: { model.change(\.speechVoiceID, to: $0.isEmpty ? nil : $0) }
                )
              ) {
                Text(model.recommendedVoice.map { "自动 · " + $0 } ?? "跟随识别语言").tag("")
                ForEach(model.voices) { Text($0.name).tag($0.id) }
                if let saved = model.preferences.speechVoiceID,
                  !model.voices.contains(where: { $0.id == saved })
                {
                  Text("音色不可用 · 请重选").tag(saved)
                }
              }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
                .disabled(!canChangePreferences)
                .accessibilityIdentifier(identifier("voice.ttsPicker"))
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: "说话风格",
              subtitle: model.usesExpressiveVoice ? "控制语气、重音和情绪起伏。" : "调整语速与停顿，系统音色还会调整音调。",
              symbol: "music.note"
            ) {
              Picker(
                "说话风格",
                selection: Binding(
                  get: { model.preferences.speechStyle ?? .warm },
                  set: { model.change(\.speechStyle, to: $0) }
                )
              ) {
                ForEach(CompanionSpeech.Style.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }.pickerStyle(.segmented).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
                .disabled(!canChangePreferences)
                .accessibilityIdentifier(identifier("voice.style"))
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: "试听音色", subtitle: model.voiceMuted ? "关闭静音播报后可试听。" : "只播放示例，不启动麦克风。",
              symbol: "play.circle"
            ) {
              Button(model.readingAloud && !model.voiceActive ? "停止朗读" : "试听") {
                model.onVoicePreview?()
              }
              .buttonStyle(DevPilotButtonStyle())
              .disabled(
                !model.canOpenDialogue || model.voiceActive || model.voiceMuted
                  || model.onVoicePreview == nil
              )
              .accessibilityIdentifier(identifier("voice.preview"))
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(title: "静音播报", subtitle: "保留麦克风输入，对话窗口仅显示文字。") {
              Toggle(
                "静音播报",
                isOn: Binding(
                  get: { model.voiceMuted }, set: { model.onVoiceMute?($0) }
                )
              ).toggleStyle(.switch).labelsHidden().tint(palette.primary)
                .disabled(!model.isEnabled || model.isEmergencyStopLatched)
                .accessibilityIdentifier(identifier("voice.mute"))
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(title: "边听边说", subtitle: "启用系统回声消除。说话即可打断回答，停止后释放麦克风。") {
              Button("打开对话") { model.onOpenConversation?() }.buttonStyle(DevPilotButtonStyle())
                .disabled(!model.voiceActive && !model.canOpenDialogue)
                .accessibilityIdentifier(identifier("voice.open"))
            }
          }
        }
        notice("待机口令不外发。开启网关后，进入对话的普通问题会发送转写文字，音频留在本机。", symbol: "lock")
      }.onAppear { model.onVoiceCatalog?() }
        .onChange(of: model.voiceLocale) { _, _ in model.onVoiceCatalog?() }
        .onChange(of: model.isEnabled) { _, enabled in if enabled { model.onVoiceCatalog?() } }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
          model.onVoiceCatalog?()
        }
      jevSection
      hardwareSection
    }
  }

  private var jevSection: some View {
    DevPilotSettingsSection(title: "快速决策引擎") {
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 14) {
          DevPilotSettingsRow(
            title: "启用云端快速决策（Jev）", subtitle: "默认关闭 · 仅由你明确开启。", symbol: "bolt.shield"
          ) {
            Toggle(
              "启用云端快速决策（Jev）",
              isOn: Binding(
                get: { model.jevEnabled },
                set: { enabled in
                  if !enabled {
                    model.requestJevEnabled(false)
                  } else if model.jevConsentRegion == model.preferences.jevRegion {
                    model.requestJevEnabled(true)
                  } else {
                    disclosureRegion = model.preferences.jevRegion
                    confirmation = .jevDisclosure
                  }
                })
            ).toggleStyle(.switch).labelsHidden().tint(palette.primary)
              .disabled(model.onJevEnabledChanged == nil || (!model.canEdit && !model.jevEnabled))
              .accessibilityIdentifier(identifier("jev.enabledToggle"))
          }
          Text(
            "开启并设置密钥后，符合条件的下一次提问可能将输入原文和必要选项发送到所选区域。后台心跳和记忆排序在本机处理。会话涉及私密数据时暂停 Jev 分类。对话窗口的 FireAI 问答由上方开关单独控制。"
          )
          .font(DevPilotTypography.body).fixedSize(horizontal: false, vertical: true)
          DevPilotStatusBadge(
            text: model.effectiveJevStatus.title, systemImage: model.effectiveJevStatus.symbol,
            color: model.effectiveJevStatus == .timedOut ? palette.warning : palette.sub
          )
          .accessibilityIdentifier(identifier("jev.statusBadge"))
          DevPilotSettingsDivider()
          VStack(alignment: .leading, spacing: 10) {
            Text("服务区域").font(DevPilotTypography.rowTitle)
            Picker(
              "服务区域",
              selection: Binding(get: { model.preferences.jevRegion }, set: model.changeJevRegion)
            ) {
              ForEach(CompanionSettingsModel.JevRegion.allCases, id: \.self) {
                Text($0.title).tag($0)
              }
            }.pickerStyle(.segmented).labelsHidden().disabled(
              !model.canEdit || model.onJevRegionChanged == nil
            )
            .accessibilityIdentifier(identifier("jev.regionPicker"))
            Text(model.preferences.jevRegion.endpoint).font(DevPilotTypography.mono)
              .foregroundStyle(palette.sub).textSelection(.enabled)
            Text("切换区域将关闭 Jev 并清除旧区域密钥；需要重新输入和确认。")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          }
          DevPilotSettingsDivider()
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text("API 密钥").font(DevPilotTypography.rowTitle)
              Spacer(minLength: 8)
              DevPilotStatusBadge(
                text: model.jevKeyConfigured ? "本次会话已设置" : "未设置",
                systemImage: model.jevKeyConfigured ? "key.fill" : "key", color: palette.sub)
            }
            SecureField("输入 Jev API 密钥", text: $model.jevAPIKeyDraft)
              .textFieldStyle(.roundedBorder).font(DevPilotTypography.mono)
              .disabled(!model.canEdit || model.onUseJevKey == nil)
              .accessibilityIdentifier(identifier("jev.apiKeyField"))
            HStack(spacing: 10) {
              Button("本次会话使用", action: model.useJevKey).buttonStyle(DevPilotButtonStyle())
                .disabled(
                  !model.canEdit || model.jevAPIKeyDraft.isEmpty
                    || model.jevAPIKeyDraft.utf8.count > 4096 || model.onUseJevKey == nil
                )
                .accessibilityIdentifier(identifier("jev.saveKeyButton"))
              Button("清除", action: model.clearJevKey).buttonStyle(DevPilotButtonStyle())
                .disabled(model.onClearJevKey == nil)
                .accessibilityIdentifier(identifier("jev.clearKeyButton"))
            }
            Text("当前测试签名版本仅在本次会话内存中保管，退出后清除。不会写入设置、文档或备份。")
              .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(title: "决策超时上限") {
            Picker("决策超时上限", selection: preference(\.jevTimeoutMilliseconds)) {
              Text("300 毫秒").tag(300)
              Text("450 毫秒（默认）").tag(450)
              Text("600 毫秒").tag(600)
            }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
              .disabled(!canChangePreferences).accessibilityIdentifier(
                identifier("jev.timeoutPicker"))
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(title: "月度预算提醒", subtitle: "估算提醒，不是服务商硬性扣费上限。") {
            Picker("月度预算提醒", selection: preference(\.monthlyBudgetDollars)) {
              ForEach([1, 3, 5, 15], id: \.self) { Text("$\($0)").tag($0) }
              Text("自定义 · 规划中").tag(-1).disabled(true)
            }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
              .disabled(!canChangePreferences).accessibilityIdentifier(
                identifier("jev.budgetPicker"))
          }
          DevPilotSettingsDivider()
          usageSummary
        }
      }
    }
  }

  private var usageSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("本月决策统计").font(DevPilotTypography.rowTitle)
      Text(
        "估算输入 \(model.usage.estimatedInputTokens) tokens · 估算费用 $\(model.usage.estimatedCostUSD, specifier: "%.4f")"
      )
      .font(DevPilotTypography.mono).foregroundStyle(palette.sub)
      Text(
        "回退次数：私密会话 \(model.usage.privateSessionFallbacks) · 密钥拦截 \(model.usage.secretFallbacks) · 超时 \(model.usage.timeoutFallbacks) · 离线 \(model.usage.offlineFallbacks)"
      )
      .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      Text("仅含脱敏计数；超时立即回退，已发送请求不自动重试。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }.accessibilityElement(children: .combine).accessibilityIdentifier(
      identifier("jev.usageStatsRow"))
  }

  private var hardwareSection: some View {
    DevPilotSettingsSection(title: "硬件与内存档位") {
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 14) {
          Text(
            model.physicalMemoryGB > 0
              ? "物理内存 \(model.physicalMemoryGB) GB · 以下为后续语音方案参考" : "尚未读取硬件信息 · 以下为后续语音方案参考"
          )
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach([16, 24, 32, 64], id: \.self) { gb in
              VStack(alignment: .leading, spacing: 8) {
                Label(hardwareTitle(gb), systemImage: "memorychip").font(
                  DevPilotTypography.rowTitle)
                Text(hardwareDetail(gb)).font(DevPilotTypography.rowSubtitle).foregroundStyle(
                  palette.sub)
                if recommendedTier == gb {
                  DevPilotStatusBadge(
                    text: "硬件参考档位", systemImage: "checkmark.seal", color: palette.sub)
                }
              }.frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading).padding(12)
                .background(palette.well, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityIdentifier(identifier("hardware.tierCard.\(gb)"))
            }
          }
          Text("以上是可选模型的内存估算，实际用量取决于当前启用的语音模型。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        }
      }
    }
  }

  private var recommendedTier: Int {
    guard model.physicalMemoryGB > 0 else { return 0 }
    return [64, 32, 24, 16].first(where: { model.physicalMemoryGB >= $0 }) ?? 16
  }

  private func hardwareTitle(_ gb: Int) -> String {
    switch gb {
    case 16: "16 GB 轻装混合"
    case 24: "24 GB 甜点全本机"
    case 32: "32 GB 旗舰全本机"
    default: "64 GB 工作室全量"
    }
  }

  private func hardwareDetail(_ gb: Int) -> String {
    switch gb {
    case 16: "按需加载 · 预计约 3–6 GB"
    case 24: "本机语音优先 · 预计约 6–10 GB"
    case 32: "更大本机模型 · 预计约 10–16 GB"
    default: "多模型资源规划 · 预计约 16–28 GB"
    }
  }

  private var safetyTab: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      connectorsSection
      cronSection
      permissionsSection
      emergencySection
    }
  }

  private var connectors:
    [(kind: String, title: String, detail: String, badge: String, symbol: String)]
  {
    [
      ("localDirectory", "本地授权目录", "V2 规划中 · 仅限你选择的目录，无需完全磁盘访问。", "仅本机", "folder"),
      ("obsidian", "Obsidian 笔记库", "V2 规划中 · 默认只读；写入另需授权。", "仅本机", "book"),
      ("email", "电子邮箱", "V2 前不可选 · 独立只读同步，不读取 Mail 私有库。", "仅本机", "envelope"),
      ("wechat", "微信聊天导入", "V2 规划中 · 仅主动导出的文件，无注入或重签名。", "仅导入文件", "bubble.left"),
      ("wecom", "企业微信片段", "V2 规划中 · 仅手动复制或管理员授权接口。", "仅本机", "bubble.left.and.bubble.right"),
      ("webSearch", "联网搜索", "V2 规划中 · 搜索结果仅在本机综合。", "可出站", "globe"),
    ]
  }

  private var connectorsSection: some View {
    DevPilotSettingsSection(title: "个人数据源") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          ForEach(connectors, id: \.kind) { connector in
            if connector.kind != "localDirectory" { DevPilotSettingsDivider() }
            DevPilotSettingsRow(
              title: connector.title, subtitle: connector.detail, symbol: connector.symbol
            ) {
              HStack(spacing: 10) {
                Toggle(connector.title, isOn: .constant(false)).toggleStyle(.switch).labelsHidden()
                  .tint(palette.primary).disabled(true)
                  .accessibilityIdentifier(identifier("connector.\(connector.kind).toggle"))
                Button("配置") {}.buttonStyle(DevPilotButtonStyle()).disabled(true)
                  .accessibilityIdentifier(identifier("connector.\(connector.kind).configure"))
              }
            }
            HStack {
              DevPilotStatusBadge(
                text: connector.badge, systemImage: "lock.shield", color: palette.sub)
              Text("规划中 · 不可选").font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
              Spacer(minLength: 0)
            }.padding(.bottom, 12).padding(.leading, 32)
          }
          DevPilotSettingsDivider()
          unavailableMenu(
            "搜索后端", current: "关闭", choices: ["Exa", "Brave", "本地 SearXNG", "Tavily"],
            id: "search.providerPicker")
        }
      }
    }
  }

  private var cronSection: some View {
    DevPilotSettingsSection(title: "定时任务与主动关怀") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          settingToggle(
            "启用主动关怀", subtitle: "默认关闭 · 后台心跳仅本机；只执行已预设的本机提醒。", symbol: "heart",
            value: preference(\.proactiveCare), id: "cron.proactiveToggle")
          DevPilotSettingsDivider()
          DevPilotSettingsRow(title: "静默时段", subtitle: "默认 23:30–08:30，支持跨午夜。", symbol: "moon") {
            HStack(spacing: 8) {
              DatePicker(
                "静默开始", selection: quietTime(\.quietStartMinutes),
                displayedComponents: .hourAndMinute
              )
              .labelsHidden().accessibilityIdentifier(identifier("cron.quietStart"))
              Text("—").foregroundStyle(palette.sub)
              DatePicker(
                "静默结束", selection: quietTime(\.quietEndMinutes), displayedComponents: .hourAndMinute
              )
              .labelsHidden().accessibilityIdentifier(identifier("cron.quietEnd"))
            }.frame(width: DevPilotMetrics.pickerWidth).disabled(!canChangePreferences)
          }
          DevPilotSettingsDivider()
          DevPilotSettingsRow(title: "每日非预设关怀上限") {
            Picker("每日非预设关怀上限", selection: preference(\.dailyCareLimit)) {
              Text("1 次").tag(1)
              Text("2 次（默认）").tag(2)
              Text("3 次").tag(3)
            }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth)
              .disabled(!canChangePreferences).accessibilityIdentifier(
                identifier("cron.dailyLimitPicker"))
          }
        }
      }
      notice(
        "全屏应用、摄像头占用、镜像投屏、低电量及睡眠/长空闲用于本机抑制。系统原生专注模式、全局屏幕共享与精确锁屏暂无法通过公开接口可靠感知；演示或开会时请使用菜单栏“会议模式”。",
        symbol: "speaker.slash")
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 12) {
            Text("预设提醒").font(DevPilotTypography.rowTitle)
            Spacer(minLength: 8)
            Button {
              jobDraft = .init()
              showJobSheet = true
            } label: {
              Label("新增任务", systemImage: "plus")
            }
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .disabled(!model.canEditMemory || model.onAddJob == nil || model.scheduleNotice != nil)
            .accessibilityIdentifier(identifier("cron.addJobButton"))
          }
          if let note = model.scheduleNotice {
            notice(note, symbol: "exclamationmark.shield", color: palette.warning)
          }
          if model.jobs.isEmpty {
            emptyState(
              "暂无定时任务", detail: "添加本机文本提醒。应用退出期间不执行；不会运行脚本、发送消息或修改文件。",
              symbol: "calendar.badge.clock")
          }
          ForEach(model.jobs) { job in jobRow(job) }
          Text("精确日程独立保存，遵循时区、静默时段和错失策略。条件触发及自动化执行器尚未开放。")
            .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        }
      }
    }
  }

  private func jobRow(_ job: CompanionSettingsModel.Job) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      DevPilotSettingsDivider()
      DevPilotSettingsRow(
        title: job.title, subtitle: "\(job.schedule) · \(job.timeZone)", symbol: "calendar"
      ) {
        HStack(spacing: 10) {
          Toggle(
            "启用\(job.title)",
            isOn: Binding(
              get: { job.enabled },
              set: { enabled in
                guard model.canEditMemory, model.scheduleNotice == nil else { return }
                model.onJobEnabledChanged?(job.id, enabled)
              })
          ).toggleStyle(.switch).labelsHidden().tint(palette.primary)
            .disabled(
              !model.canEditMemory || model.onJobEnabledChanged == nil
                || model.scheduleNotice != nil
            )
            .accessibilityIdentifier(identifier("cron.job.\(job.id).enabled"))
          Button {
            pendingJob = job
            confirmation = .deleteJob
          } label: {
            Label("删除", systemImage: "trash")
          }
          .buttonStyle(DevPilotButtonStyle()).disabled(
            !model.canEditMemory || model.onDeleteJob == nil || model.scheduleNotice != nil
          )
          .accessibilityIdentifier(identifier("cron.job.\(job.id).delete"))
        }
      }
      HStack(spacing: 10) {
        DevPilotStatusBadge(text: job.lastRun, systemImage: "clock", color: palette.sub)
        Text(job.source).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }
    }.accessibilityIdentifier(identifier("cron.jobRow.\(job.id)"))
  }

  private var permissionsSection: some View {
    DevPilotSettingsSection(title: "系统权限") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          permissionRow(
            "麦克风", permission: "microphone", detail: "通话或开启语音唤醒时申请。待机会持续听唤醒词，锁屏和会议时暂停。",
            symbol: "mic")
          DevPilotSettingsDivider()
          permissionRow(
            "语音识别", permission: "speech", detail: "仅在本机识别。普通话支持已安装的 Whisper。", symbol: "waveform")
          DevPilotSettingsDivider()
          permissionRow(
            "辅助功能", permission: "accessibility", detail: "原生应用操作尚未开放；本版不读取。",
            symbol: "accessibility")
          DevPilotSettingsDivider()
          permissionRow(
            "屏幕录制", permission: "screenRecording", detail: "视觉功能尚未开放；macOS 15+ 授权后约每月复核。",
            symbol: "rectangle.dashed.badge.record")
          DevPilotSettingsDivider()
          permissionRow(
            "自动化（按应用）", permission: "automation", detail: "连接器尚未开放；不会隐式向其他应用申请。",
            symbol: "app.connected.to.app.below.fill")
          DevPilotSettingsDivider()
          permissionRow(
            "完全磁盘访问（可选引导）", permission: "fullDiskAccess", detail: "默认无需开启；本版不检查或申请。",
            symbol: "internaldrive")
        }
      }
    }
  }

  private func permissionRow(_ title: String, permission: String, detail: String, symbol: String)
    -> some View
  {
    DevPilotSettingsRow(title: title, subtitle: detail, symbol: symbol) {
      HStack(spacing: 10) {
        let audio = permission == "microphone" || permission == "speech"
        DevPilotStatusBadge(
          text: audio ? "按需申请" : "未读取", systemImage: audio ? "mic" : "minus.circle",
          color: palette.sub
        )
        .accessibilityIdentifier(identifier("tcc.\(permission).badge"))
        Button("前往设置") { model.onVoicePermissions?(permission) }
          .buttonStyle(DevPilotButtonStyle()).disabled(!audio)
          .accessibilityIdentifier(identifier("tcc.\(permission).actionButton"))
      }
    }
  }

  private var emergencySection: some View {
    DevPilotSettingsSection(title: "安全与急停") {
      DevPilotSettingsCardBox(verticalPadding: DevPilotMetrics.cardFreeformPadding) {
        VStack(alignment: .leading, spacing: 14) {
          DevPilotSettingsRow(title: "全局急停快捷键", subtitle: "仅任务全部停止后可录制；Esc 取消。", symbol: "keyboard")
          {
            Button(model.killSwitchShortcut) { model.onRecordKillSwitch?() }
              .font(DevPilotTypography.mono).buttonStyle(DevPilotButtonStyle())
              .disabled(
                !model.canEdit || !model.allTasksStopped || model.isRecordingShortcut
                  || model.onRecordKillSwitch == nil
              )
              .accessibilityLabel("录制全局急停快捷键，当前 \(model.killSwitchShortcut)")
              .accessibilityIdentifier(identifier("safety.killSwitchRecorder"))
          }
          DevPilotSettingsDivider()
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { emergencyActions }
            VStack(alignment: .leading, spacing: 12) { emergencyActions }
          }
          Text(
            model.isEmergencyStopLatched
              ? "已锁存暂停。旧请求与待批准任务失效；资源回收完成后才能确认恢复。" : "急停将停止调度并作废待处理任务；恢复必须由你明确确认。"
          )
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
          DevPilotSettingsDivider()
          DevPilotSettingsRow(
            title: "高危动作强制点击确认",
            subtitle:
              "发消息、发邮件、删文件、安装软件、执行脚本、改系统设置一律需鼠标点击确认，不支持回车或口头放行；转账与安全凭据变更禁止自动提交。MVP 不接入这些执行器。",
            symbol: "hand.raised"
          ) {
            DevPilotStatusBadge(text: "强制开启", systemImage: "lock.fill", color: palette.sub)
          }
          DevPilotSettingsDivider()
          settingToggle(
            "高危视觉任务优先在沙盒虚拟机运行", subtitle: "V3 规划中 · 本版不可选；单机最多 2 台 macOS 虚拟机。",
            symbol: "desktopcomputer", value: .constant(true), id: "safety.vmSandboxToggle",
            available: false)
        }
      }
    }
  }

  @ViewBuilder private var emergencyActions: some View {
    Button(action: model.requestEmergencyStop) {
      Label("立即急停所有任务", systemImage: "octagon.fill").foregroundStyle(palette.danger)
    }.buttonStyle(DevPilotButtonStyle())
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.danger, lineWidth: 1))
      .disabled(!model.isEnabled || model.onEmergencyStop == nil)
      .accessibilityIdentifier(identifier("safety.killSwitchNow"))
    if model.isEmergencyStopLatched {
      DevPilotStatusBadge(text: "已锁存暂停", systemImage: "pause.circle.fill", color: palette.danger)
      Button("确认恢复") { confirmation = .resume }.buttonStyle(DevPilotButtonStyle())
        .disabled(!model.isEnabled || !model.canResumeAfterStop || model.onResumeAfterStop == nil)
        .accessibilityIdentifier(identifier("safety.resumeAfterStop"))
    }
  }

  private var memorySheet: some View {
    sheet(title: "新建本机记忆", subtitle: "仅记录你明确提供的偏好。不会自动读取其他来源。", id: "memory.createSheet") {
      TextEditor(text: $memoryDraft).font(DevPilotTypography.body).frame(height: 150)
        .padding(8).background(palette.well, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("记忆内容").accessibilityIdentifier(identifier("memory.createText"))
      Text("\(memoryDraft.utf8.count) / 8192 字节 · 保存到本机，开启共享时可将相关摘要发给 FireAI。")
        .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      HStack {
        Button("取消") {
          memoryDraft = ""
          showMemorySheet = false
        }.buttonStyle(DevPilotButtonStyle())
          .keyboardShortcut(.cancelAction)
        Spacer()
        Button("保存记忆") {
          let text = memoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
          guard model.canEditMemory, !text.isEmpty, text.utf8.count <= 8192,
            let action = model.onCreateMemory
          else { return }
          action(text)
          memoryDraft = ""
          showMemorySheet = false
        }.buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(
            !model.canEditMemory || model.onCreateMemory == nil
              || memoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || memoryDraft.utf8.count > 4096
          )
          .accessibilityIdentifier(identifier("memory.createConfirm"))
      }
    }
  }

  private var jobSheet: some View {
    sheet(title: "新增本机提醒", subtitle: "MVP 仅支持周期性文本提醒，不执行脚本或外部操作。", id: "cron.addSheet") {
      VStack(alignment: .leading, spacing: 12) {
        TextField("任务名称", text: $jobDraft.title).accessibilityIdentifier(
          identifier("cron.titleField"))
        TextField("提醒内容", text: $jobDraft.message).accessibilityIdentifier(
          identifier("cron.messageField"))
        TextField("Cron 表达式（分 时 日 月 周）", text: $jobDraft.cronExpression)
          .font(DevPilotTypography.mono).accessibilityIdentifier(identifier("cron.expressionField"))
        Text("例如：0 9 * * 1-5 表示工作日 09:00。添加时由本机校验表达式；不接受命令。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
        TextField("时区，例如 Asia/Shanghai", text: $jobDraft.timeZone)
          .font(DevPilotTypography.mono).accessibilityIdentifier(identifier("cron.timeZoneField"))
        Toggle("遵循静默时段", isOn: $jobDraft.respectQuietHours).toggleStyle(.switch).tint(
          palette.primary
        )
        .accessibilityIdentifier(identifier("cron.respectQuietHours"))
        Toggle("会议、全屏或低电量时跳过", isOn: .constant(true)).disabled(true).toggleStyle(.switch).tint(
          palette.primary
        )
        .accessibilityIdentifier(identifier("cron.suppressWhenBusy"))
        Text("应用退出期间不执行；错过的提醒默认跳过，不自动集中补发。")
          .font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      }.textFieldStyle(.roundedBorder)
      HStack {
        Button("取消") {
          showJobSheet = false
          jobDraft = .init()
        }.buttonStyle(DevPilotButtonStyle())
          .keyboardShortcut(.cancelAction)
        Spacer()
        Button("添加提醒") {
          guard validJobDraft, model.canEditMemory, model.scheduleNotice == nil,
            let action = model.onAddJob
          else { return }
          action(jobDraft)
          showJobSheet = false
          jobDraft = .init()
        }.buttonStyle(DevPilotButtonStyle(prominent: true))
          .disabled(
            !validJobDraft || !model.canEditMemory || model.onAddJob == nil
              || model.scheduleNotice != nil
          )
          .accessibilityIdentifier(identifier("cron.addConfirm"))
      }
    }
  }

  private var validJobDraft: Bool {
    !jobDraft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && jobDraft.title.utf8.count <= 256
      && !jobDraft.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && jobDraft.message.utf8.count <= 4096 && jobDraft.cronExpression.utf8.count <= 128
      && jobDraft.cronExpression.split(whereSeparator: \.isWhitespace).count == 5
      && TimeZone(identifier: jobDraft.timeZone) != nil
  }

  private func sheet<Content: View>(
    title: String, subtitle: String, id: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(title).font(DevPilotTypography.sectionTitle).accessibilityAddTraits(.isHeader)
      Text(subtitle).font(DevPilotTypography.body).foregroundStyle(palette.sub)
      content()
    }.padding(18).frame(width: 480).background(palette.window).foregroundStyle(palette.text)
      .accessibilityIdentifier(identifier(id))
  }

  private func makeAlert(_ choice: Confirmation) -> Alert {
    switch choice {
    case .jevDisclosure:
      jevDisclosureAlert
    case .resetDocuments:
      Alert(
        title: Text("恢复默认模板？"), message: Text("将替换性格与规则模板。请先导出备份；本机画像与长期记忆不在本次重置范围内。"),
        primaryButton: .destructive(Text("恢复模板")) {
          guard model.canEditMemory else { return }
          model.onResetDocuments?()
        }, secondaryButton: .cancel())
    case .forgetMemories:
      Alert(
        title: Text("彻底遗忘 \(selectedMemoryIDs.count) 条记忆？"),
        message: Text("同时清理关联轮次、待审提案与索引，防止再次整理恢复。此操作不可撤销，不保证擦除外部备份或 SSD 物理介质。"),
        primaryButton: .destructive(Text("彻底遗忘")) {
          guard model.canEditMemory, !selectedMemoryIDs.isEmpty else { return }
          model.onForgetMemories?(selectedMemoryIDs)
          selectedMemoryIDs.removeAll()
        }, secondaryButton: .cancel())
    case .newSession:
      Alert(
        title: Text("新建干净会话？"), message: Text("取消旧请求，剥离当前工作上下文并创建新会话；保留本机长期记忆。完成新建后，才可发送符合条件的新提问。"),
        primaryButton: .default(Text("新建会话")) {
          guard model.canEdit else { return }
          model.onNewSession?()
        }, secondaryButton: .cancel())
    case .deleteJob:
      Alert(
        title: Text("删除预设提醒？"), message: Text("\(pendingJob?.title ?? "所选提醒")将被移除，待执行的此项提醒也应失效。"),
        primaryButton: .destructive(Text("删除")) {
          guard model.canEditMemory, model.scheduleNotice == nil, let job = pendingJob else {
            return
          }
          model.onDeleteJob?(job.id)
          pendingJob = nil
        }, secondaryButton: .cancel())
    case .resume:
      Alert(
        title: Text("确认恢复伴侣？"), message: Text("仅恢复新的调度与请求，不重放已作废的操作。资源回收未完成时保持暂停。"),
        primaryButton: .default(Text("确认恢复")) {
          guard model.isEnabled, model.isEmergencyStopLatched, model.canResumeAfterStop else {
            return
          }
          model.onResumeAfterStop?()
        }, secondaryButton: .cancel())
    }
  }

  private var jevDisclosureAlert: Alert {
    // Bind approval to the endpoint actually displayed, even if a host snapshot changes mid-dialog.
    let region = disclosureRegion ?? model.preferences.jevRegion
    return Alert(
      title: Text("允许 Jev 云端快速决策？"),
      message: Text(
        "目标：\(region.endpoint)\n\n开启并设置密钥后，符合条件的下一次提问可能发送输入原文、必要选项和决策参数。该服务为云端服务。后台心跳与记忆排序仅本机；涉及私密记忆、剪贴板、文件或聊天记录的会话禁止外发。费用为估算，预算提醒并非扣费上限。"
      ),
      primaryButton: .default(Text("知晓并开启")) {
        guard model.canEdit, model.preferences.jevRegion == region else { return }
        model.jevConsentRegion = region
        model.requestJevEnabled(true)
      }, secondaryButton: .cancel())
  }

  private var canChangePreferences: Bool { model.canEdit && model.onPreferencesChanged != nil }

  private func preference<Value>(
    _ keyPath: WritableKeyPath<CompanionSettingsModel.Preferences, Value>
  ) -> Binding<Value> {
    Binding(get: { model.preferences[keyPath: keyPath] }, set: { model.change(keyPath, to: $0) })
  }

  private func quietTime(_ keyPath: WritableKeyPath<CompanionSettingsModel.Preferences, Int>)
    -> Binding<Date>
  {
    Binding(
      get: {
        let minutes = model.preferences[keyPath: keyPath]
        return Calendar.current.date(
          from: DateComponents(
            year: 2001, month: 1, day: 1, hour: minutes / 60, minute: minutes % 60))
          ?? Date(timeIntervalSinceReferenceDate: 0)
      },
      set: { date in
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        model.change(keyPath, to: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
      })
  }

  private func settingToggle(
    _ title: String, subtitle: String? = nil, symbol: String? = nil, value: Binding<Bool>,
    id: String, available: Bool = true
  ) -> some View {
    DevPilotSettingsRow(title: title, subtitle: subtitle, symbol: symbol) {
      Toggle(title, isOn: value).toggleStyle(.switch).labelsHidden().tint(palette.primary)
        .disabled(!available || !canChangePreferences).accessibilityIdentifier(identifier(id))
    }
  }

  private func unavailableMenu(_ title: String, current: String, choices: [String], id: String)
    -> some View
  {
    DevPilotSettingsRow(title: title, subtitle: "规划中 · 不可选") {
      Picker(title, selection: .constant(current)) {
        Text(current).tag(current)
        ForEach(choices, id: \.self) { Text("\($0) · 规划中").tag($0).disabled(true) }
      }.pickerStyle(.menu).labelsHidden().frame(width: DevPilotMetrics.pickerWidth).disabled(true)
        .accessibilityIdentifier(identifier(id))
    }
  }

  private func notice(_ text: String, symbol: String, color: Color? = nil) -> some View {
    Label {
      Text(text).font(DevPilotTypography.rowSubtitle).fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: symbol).accessibilityHidden(true)
    }.foregroundStyle(color ?? palette.sub).frame(maxWidth: .infinity, alignment: .leading)
  }

  private func emptyState(_ title: String, detail: String, symbol: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(title, systemImage: symbol).font(DevPilotTypography.rowTitle)
      Text(detail).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
  }

  private func statistic(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(DevPilotTypography.rowSubtitle).foregroundStyle(palette.sub)
      Text(value).font(DevPilotTypography.rowTitle)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func identifier(_ suffix: String) -> String { "devpilot.companion.\(suffix)" }
}
