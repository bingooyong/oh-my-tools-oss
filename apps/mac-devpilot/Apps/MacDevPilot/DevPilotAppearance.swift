import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Keep persisted identifiers and search aliases independent of the display language.
enum DevPilotLanguage: Sendable {
  case chinese, english

  static let current = resolve(Locale.preferredLanguages)

  static func resolve(_ languages: [String]) -> Self {
    for language in languages {
      switch Locale.Language(identifier: language).languageCode?.identifier {
      case "zh": return .chinese
      case "en": return .english
      default: continue
      }
    }
    return .chinese
  }

  static func text(_ chinese: String, _ english: String) -> String {
    current == .english ? english : chinese
  }
}

enum DevPilotTheme: String, CaseIterable, Identifiable {
  case midnight, daylight, pine, dusk

  var id: Self { self }

  var title: String {
    switch self {
    case .midnight: "夜航"
    case .daylight: "晴空"
    case .pine: "松林"
    case .dusk: "暮紫"
    }
  }

  var name: String { rawValue.capitalized }
}

enum DevPilotAppearanceMode: String, CaseIterable, Identifiable {
  case system, light, dark

  var id: Self { self }
  var title: String {
    switch self {
    case .system: "跟随系统"
    case .light: "浅色"
    case .dark: "深色"
    }
  }

  func theme(_ selection: DevPilotTheme, system: ColorScheme) -> DevPilotTheme {
    let light = self == .light || (self == .system && system == .light)
    if light { return .daylight }
    return selection == .daylight ? .midnight : selection
  }
}

enum DevPilotDensity: String, CaseIterable, Identifiable {
  case compact, standard, comfortable

  var id: Self { self }
  var title: String {
    switch self {
    case .compact: "紧凑"
    case .standard: "标准"
    case .comfortable: "宽松"
    }
  }
  var rowHeight: CGFloat {
    switch self {
    case .compact: 40
    case .standard: 48
    case .comfortable: 56
    }
  }
}

struct DevPilotMenuMetrics: Sendable {
  let width: CGFloat
  let height: CGFloat
  let headerAndTabs: CGFloat
  let tabHeight: CGFloat
  let footer: CGFloat
  let serviceRow: CGFloat
  let serviceIcon: CGFloat
  let portRow: CGFloat
  let countdownRadius: CGFloat
  let timerDigits: CGFloat
}

enum DevPilotMenuSize: Int, CaseIterable, Identifiable {
  case compact = 400
  case standard = 480
  case wide = 540

  var id: Self { self }
  var metrics: DevPilotMenuMetrics {
    switch self {
    case .compact:
      DevPilotMenuMetrics(
        width: 400, height: 560, headerAndTabs: 84, tabHeight: 34, footer: 46, serviceRow: 56,
        serviceIcon: 31, portRow: 39, countdownRadius: 85, timerDigits: 36)
    case .standard:
      DevPilotMenuMetrics(
        width: 480, height: 640, headerAndTabs: 97, tabHeight: 38, footer: 52, serviceRow: 69,
        serviceIcon: 36, portRow: 40, countdownRadius: 102, timerDigits: 45)
    case .wide:
      DevPilotMenuMetrics(
        width: 540, height: 680, headerAndTabs: 97, tabHeight: 38, footer: 52, serviceRow: 75,
        serviceIcon: 36, portRow: 44, countdownRadius: 117, timerDigits: 45)
    }
  }
}

enum DevPilotAppearanceKey {
  static let theme = "devpilot.appearance.v1.theme"
  static let mode = "devpilot.appearance.v1.mode"
  static let density = "devpilot.appearance.v1.density"
  static let menu = "devpilot.appearance.v1.menuWidth"
  static let transparency = "devpilot.appearance.v1.transparency"
  static let decoration = "devpilot.appearance.v1.decoration"
}

struct DevPilotPalette: Sendable {
  let window: Color
  let sidebar: Color
  let list: Color
  let panel: Color
  let raised: Color
  let well: Color
  let text: Color
  let sub: Color
  let muted: Color
  let primary: Color
  let accent: Color
  let success: Color
  let warning: Color
  let danger: Color
  let sky1: Color
  let sky2: Color
  let sky3: Color
  let isLight: Bool

  init(_ theme: DevPilotTheme, increasedContrast: Bool = false) {
    let values: [UInt32]
    switch theme {
    case .midnight:
      values = [
        0x121521, 0x171B2A, 0x181C2A, 0x1D2131, 0x32374A, 0x11141F, 0xF2F5FF, 0xC2C9DC,
        0x939DB6, 0x4B59DF, 0xA3AEFF, 0x50DBAE, 0xFFBC65, 0xFF8891, 0x535BAD, 0x254699, 0x080E24,
      ]
    case .daylight:
      values = [
        0xF7F9FD, 0xEDF1FA, 0xF1F4FA, 0xFFFFFF, 0xFFFFFF, 0xF2F5FA, 0x19213A, 0x43516C,
        0x53627D, 0x315BDA, 0x2455CF, 0x007759, 0x944B04, 0xAC2D42, 0xC4D4FF, 0xAAC6F2, 0xEBF2FF,
      ]
    case .pine:
      values = [
        0x0E1B20, 0x11272B, 0x132328, 0x172B30, 0x2A4245, 0x0C1A1E, 0xF0FBF9, 0xB6D0D1,
        0x8BAAAA, 0x0D796D, 0x64D6BE, 0x67E6AE, 0xFFC378, 0xFF958F, 0x256C6B, 0x135466, 0x041A20,
      ]
    case .dusk:
      values = [
        0x1C1724, 0x291F34, 0x241D2D, 0x2B2336, 0x42334E, 0x191520, 0xFBF3FF, 0xD4C2E0,
        0xAD9BBE, 0x894BC9, 0xDAAFFB, 0x6CDDAD, 0xFFC177, 0xFF8F9E, 0x844C89, 0x493587, 0x190F27,
      ]
    }
    let colors = values.map(Self.rgb)
    window = colors[0]
    sidebar = colors[1]
    list = colors[2]
    panel = colors[3]
    raised = colors[4]
    well = colors[5]
    text = colors[6]
    sub = increasedContrast ? colors[6] : colors[7]
    muted = increasedContrast ? colors[7] : colors[8]
    primary = colors[9]
    accent = colors[10]
    success = colors[11]
    warning = colors[12]
    danger = colors[13]
    sky1 = colors[14]
    sky2 = colors[15]
    sky3 = colors[16]
    isLight = theme == .daylight
  }

  static func rgb(_ hex: UInt32) -> Color {
    Color(
      .sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
      blue: Double(hex & 255) / 255, opacity: 1)
  }

  var separator: Color { text.opacity(isLight ? 0.10 : 0.08) }
  var selection: Color { primary.opacity(isLight ? 0.15 : 0.24) }
}

struct DevPilotDesign: Sendable {
  var menu = DevPilotMenuSize.standard.metrics
  var rowHeight = DevPilotDensity.standard.rowHeight
  var usesDecoration = true
  var usesTransparency = true
  var reduceMotion = false
}

private struct DevPilotSettingsGutterKey: EnvironmentKey {
  static let defaultValue: CGFloat = 42
}

extension EnvironmentValues {
  var devPilotSettingsGutter: CGFloat {
    get { self[DevPilotSettingsGutterKey.self] }
    set { self[DevPilotSettingsGutterKey.self] = newValue }
  }
}

private struct DevPilotPaletteKey: EnvironmentKey {
  static let defaultValue = DevPilotPalette(.midnight)
}

private struct DevPilotDesignKey: EnvironmentKey {
  static let defaultValue = DevPilotDesign()
}

extension EnvironmentValues {
  var devPilotPalette: DevPilotPalette {
    get { self[DevPilotPaletteKey.self] }
    set { self[DevPilotPaletteKey.self] = newValue }
  }

  var devPilotDesign: DevPilotDesign {
    get { self[DevPilotDesignKey.self] }
    set { self[DevPilotDesignKey.self] = newValue }
  }
}

private struct DevPilotAppearanceModifier: ViewModifier {
  @Environment(\.colorScheme) private var systemScheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @AppStorage(DevPilotAppearanceKey.theme) private var theme = DevPilotTheme.midnight
  @AppStorage(DevPilotAppearanceKey.mode) private var mode = DevPilotAppearanceMode.system
  @AppStorage(DevPilotAppearanceKey.density) private var density = DevPilotDensity.standard
  @AppStorage(DevPilotAppearanceKey.menu) private var menu = DevPilotMenuSize.standard
  @AppStorage(DevPilotAppearanceKey.transparency) private var transparency = true
  @AppStorage(DevPilotAppearanceKey.decoration) private var decoration = true

  func body(content: Content) -> some View {
    let palette = DevPilotPalette(
      mode.theme(theme, system: systemScheme), increasedContrast: contrast == .increased)
    return
      content
      .tint(palette.primary)
      .foregroundStyle(palette.text)
      .environment(\.devPilotPalette, palette)
      .environment(
        \.devPilotDesign,
        DevPilotDesign(
          menu: menu.metrics, rowHeight: density.rowHeight, usesDecoration: decoration,
          usesTransparency: transparency && !reduceTransparency, reduceMotion: reduceMotion)
      )
      .environment(\.colorScheme, palette.isLight ? .light : .dark)
  }
}

extension View {
  func devPilotAppearance() -> some View {
    modifier(DevPilotAppearanceModifier())
  }
}

struct DevPilotGlider: View {
  var body: some View {
    Image("DevPilotGlider")
      .resizable()
      .scaledToFit()
      .accessibilityHidden(true)
  }
}

struct DevPilotSection<Content: View>: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(title).font(.system(size: 15, weight: .semibold))
      VStack(alignment: .leading, spacing: 12, content: content)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
          RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator, lineWidth: 1)
            .allowsHitTesting(false)
        }
    }
  }
}

struct DevPilotPageTitle: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String
  let subtitle: String
  let symbol: String
  var color: Color? = nil

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: symbol)
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 48, height: 48)
        .background((color ?? palette.primary).gradient, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 28, weight: .semibold)).accessibilityAddTraits(.isHeader)
        Text(subtitle).font(.system(size: 13)).foregroundStyle(palette.muted)
      }
    }
  }
}

struct DevPilotKeycap: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String

  var body: some View {
    Text(title)
      .font(.system(size: 12, weight: .medium, design: .monospaced))
      .foregroundStyle(palette.sub)
      .padding(.horizontal, 7)
      .frame(minHeight: 23)
      .background(palette.raised, in: RoundedRectangle(cornerRadius: 6))
  }
}

struct DevPilotButtonStyle: ButtonStyle {
  @Environment(\.devPilotPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  var prominent = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .medium))
      .padding(.horizontal, 12)
      .frame(minHeight: 33)
      .foregroundStyle(prominent ? .white : palette.text)
      .background(
        (prominent ? palette.primary : palette.raised)
          .opacity(configuration.isPressed ? 0.78 : 1),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay {
        if !prominent {
          RoundedRectangle(cornerRadius: 8)
            .strokeBorder(palette.separator, lineWidth: 1)
            .allowsHitTesting(false)
        }
      }
      .opacity(isEnabled ? 1 : 0.46)
      .contentShape(RoundedRectangle(cornerRadius: 8))
  }
}

enum DevPilotTypography {
  static let pageTitle = Font.system(size: 26, weight: .semibold)
  static let pageSubtitle = Font.system(size: 13, weight: .regular)
  static let sectionTitle = Font.system(size: 15, weight: .semibold)
  static let rowTitle = Font.system(size: 14, weight: .medium)
  static let rowSubtitle = Font.system(size: 12, weight: .regular)
  static let body = Font.system(size: 13, weight: .regular)
  static let badge = Font.system(size: 11.5, weight: .medium)
  static let mono = Font.system(size: 12, weight: .regular, design: .monospaced)
  static let monoSmall = Font.system(size: 11, weight: .regular, design: .monospaced)
}

enum DevPilotMetrics {
  static let sectionSpacing: CGFloat = 26
  static let sectionHeaderSpacing: CGFloat = 14
  static let cardCornerRadius: CGFloat = 13
  static let cardHorizontalPadding: CGFloat = 18
  static let cardFreeformPadding: CGFloat = 18
  static let rowMinHeight: CGFloat = 58
  static let rowVerticalPadding: CGFloat = 12
  static let rowHorizontalSpacing: CGFloat = 12
  static let controlTrailingGap: CGFloat = 16
  static let pickerWidth: CGFloat = 210
}

struct DevPilotSettingsTitle: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String
  let subtitle: String
  let symbol: String
  var color: Color? = nil

  var body: some View {
    HStack(spacing: 18) {
      Image(systemName: symbol)
        .font(.system(size: 22, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 52, height: 52)
        .background(
          (color ?? palette.primary).gradient,
          in: RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
        )
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(DevPilotTypography.pageTitle).accessibilityAddTraits(.isHeader)
        Text(subtitle).font(DevPilotTypography.pageSubtitle).foregroundStyle(palette.sub)
      }
    }
  }
}

struct DevPilotSettingsSection<Content: View>: View {
  let title: String
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionHeaderSpacing) {
      Text(title).font(DevPilotTypography.sectionTitle).accessibilityAddTraits(.isHeader)
      content()
    }
  }
}

struct DevPilotSettingsCard: ViewModifier {
  @Environment(\.devPilotPalette) private var palette

  func body(content: Content) -> some View {
    content
      .background(
        palette.panel, in: RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
      )
      .overlay {
        RoundedRectangle(cornerRadius: DevPilotMetrics.cardCornerRadius)
          .strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }
  }
}

struct DevPilotSettingsCardBox<Content: View>: View {
  let horizontalPadding: CGFloat
  let verticalPadding: CGFloat
  private let content: Content

  init(
    horizontalPadding: CGFloat = DevPilotMetrics.cardHorizontalPadding,
    verticalPadding: CGFloat = 0,
    @ViewBuilder content: () -> Content
  ) {
    self.horizontalPadding = horizontalPadding
    self.verticalPadding = verticalPadding
    self.content = content()
  }

  var body: some View {
    content
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, verticalPadding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .modifier(DevPilotSettingsCard())
  }
}

struct DevPilotSettingsDivider: View {
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }
}

struct DevPilotStatusBadge: View {
  let text: String
  let systemImage: String
  let color: Color

  var body: some View {
    Label(text, systemImage: systemImage)
      .font(DevPilotTypography.badge)
      .foregroundStyle(color)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
      .overlay {
        RoundedRectangle(cornerRadius: 7)
          .strokeBorder(color.opacity(0.22), lineWidth: 1)
          .allowsHitTesting(false)
      }
      .lineLimit(1)
  }
}

struct DevPilotSettingsRow<Control: View>: View {
  @Environment(\.devPilotPalette) private var palette
  let title: String
  let subtitle: String?
  let symbol: String?
  let badge: DevPilotStatusBadge?
  private let control: Control

  init(
    title: String,
    subtitle: String? = nil,
    symbol: String? = nil,
    badge: DevPilotStatusBadge? = nil,
    @ViewBuilder control: () -> Control
  ) {
    self.title = title
    self.subtitle = subtitle
    self.symbol = symbol
    self.badge = badge
    self.control = control()
  }

  var body: some View {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      if let symbol {
        Image(systemName: symbol)
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(palette.muted)
          .frame(width: 20)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(title)
            .font(DevPilotTypography.rowTitle)
          if let badge {
            badge
          }
        }
        if let subtitle {
          Text(subtitle)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }
      }
      Spacer(minLength: Control.self == EmptyView.self ? 0 : DevPilotMetrics.controlTrailingGap)
      if Control.self != EmptyView.self {
        control
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }
}

extension DevPilotSettingsRow where Control == EmptyView {
  init(
    title: String,
    subtitle: String? = nil,
    symbol: String? = nil,
    badge: DevPilotStatusBadge? = nil
  ) {
    self.init(title: title, subtitle: subtitle, symbol: symbol, badge: badge) {
      EmptyView()
    }
  }
}

struct DevPilotAppearanceSettings: View {
  var onOpenToolbox: (@MainActor () -> Void)?
  @Environment(\.devPilotPalette) private var palette
  @AppStorage(DevPilotAppearanceKey.theme) private var theme = DevPilotTheme.midnight
  @AppStorage(DevPilotAppearanceKey.mode) private var mode = DevPilotAppearanceMode.system
  @AppStorage(DevPilotAppearanceKey.density) private var density = DevPilotDensity.standard
  @AppStorage(DevPilotAppearanceKey.menu) private var menu = DevPilotMenuSize.standard
  @AppStorage(DevPilotAppearanceKey.transparency) private var transparency = true
  @AppStorage(DevPilotAppearanceKey.decoration) private var decoration = true

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        DevPilotSettingsTitle(
          title: "外观", subtitle: "选择配色、界面密度和窗口材质。", symbol: "paintpalette",
          color: DevPilotPalette(.dusk).primary)
        Spacer()
        Button(action: restoreDefaults) {
          Label("恢复默认", systemImage: "arrow.counterclockwise")
        }
        .buttonStyle(DevPilotButtonStyle())
        .accessibilityIdentifier("devpilot.appearance.restoreDefaults")
      }
      VStack(alignment: .leading, spacing: 21) {
        HStack {
          Text("主题皮肤").font(.system(size: 16, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
          Spacer()
          Picker("色彩模式", selection: $mode) {
            ForEach(DevPilotAppearanceMode.allCases) { Text($0.title).tag($0) }
          }
          .pickerStyle(.segmented).controlSize(.large)
          .labelsHidden().frame(width: 240)
          .accessibilityIdentifier("devpilot.appearance.mode")
        }
        .frame(minHeight: 34)
        ViewThatFits(in: .horizontal) {
          themeGrid(columns: 4).frame(minWidth: 635)
          themeGrid(columns: 2)
        }
      }
      .padding(.top, 38)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 24) {
          layoutSettings.frame(minWidth: 420)
          themePreview.frame(width: 365)
        }
        VStack(alignment: .leading, spacing: 20) {
          layoutSettings
          themePreview
        }
      }
      .padding(.top, 28)
    }
  }

  private func themeGrid(columns: Int) -> some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: columns),
      spacing: 16
    ) {
      ForEach(DevPilotTheme.allCases) { candidate in
        Button {
          theme = candidate
          mode = candidate == .daylight ? .light : .dark
        } label: {
          VStack(alignment: .leading, spacing: 12) {
            DevPilotThemeSwatch(theme: candidate)
              .overlay {
                if theme == candidate {
                  RoundedRectangle(cornerRadius: 12).strokeBorder(palette.accent, lineWidth: 2)
                    .padding(-3)
                }
              }
            HStack(spacing: 8) {
              Text(candidate.title).font(.system(size: 14, weight: .semibold))
              Text(candidate.name).font(DevPilotTypography.badge).foregroundStyle(palette.muted)
              Spacer()
              Image(systemName: theme == candidate ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(theme == candidate ? palette.accent : palette.muted)
                .accessibilityHidden(true)
            }
            .frame(minHeight: 24)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(theme == candidate ? .isSelected : [])
        .accessibilityIdentifier("devpilot.appearance.theme.\(candidate.rawValue)")
      }
    }
  }

  private var layoutSettings: some View {
    DevPilotSettingsSection(title: "布局与材质") {
      DevPilotSettingsCardBox {
        VStack(spacing: 0) {
          appearanceRow("界面密度", detail: "调整列表和设置项的行高。", symbol: "list.bullet") {
            Picker("界面密度", selection: $density) {
              ForEach(DevPilotDensity.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).controlSize(.large)
            .labelsHidden().frame(width: 193)
            .accessibilityIdentifier("devpilot.appearance.density")
          }
          appearanceDivider
          appearanceRow("菜单窗口宽度", detail: "打开菜单时按可用屏幕空间适配。", symbol: "sidebar.left") {
            Picker("菜单窗口宽度", selection: $menu) {
              ForEach(DevPilotMenuSize.allCases) { Text(String($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented).controlSize(.large)
            .labelsHidden().frame(width: 193)
            .accessibilityIdentifier("devpilot.appearance.menuWidth")
          }
          appearanceDivider
          appearanceRow("半透明侧栏", detail: "遵循系统的降低透明度设置。", symbol: "circle.lefthalf.filled") {
            Toggle("半透明侧栏", isOn: $transparency)
              .toggleStyle(.switch).labelsHidden().tint(palette.primary)
              .accessibilityIdentifier("devpilot.appearance.transparency")
          }
          appearanceDivider
          appearanceRow("装饰图形", detail: "在服务概览中显示飞行轨迹。", symbol: "sparkles") {
            Toggle("装饰图形", isOn: $decoration)
              .toggleStyle(.switch).labelsHidden().tint(palette.primary)
              .accessibilityIdentifier("devpilot.appearance.decoration")
          }
        }
      }
    }
  }

  private var appearanceDivider: some View {
    Rectangle().fill(palette.separator).frame(height: 1)
  }

  private func appearanceRow<Control: View>(
    _ title: String, detail: String, symbol: String, @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.system(size: 15, weight: .medium))
        .foregroundStyle(palette.muted).frame(width: 19)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 14, weight: .medium))
        Text(detail).font(.system(size: 12)).foregroundStyle(palette.sub)
      }
      Spacer(minLength: 4)
      control()
    }
    .frame(minHeight: 64)
  }

  private var themePreview: some View {
    DevPilotSettingsSection(title: "主题预览") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 13) {
            Image(systemName: "server.rack")
              .font(.system(size: 17, weight: .medium))
              .foregroundStyle(.white)
              .frame(width: 38, height: 38)
              .background(palette.primary.gradient, in: RoundedRectangle(cornerRadius: 10))
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text("服务示例").font(.system(size: 16, weight: .semibold))
              HStack(spacing: 5) {
                Circle().fill(palette.success).frame(width: 6, height: 6)
                  .accessibilityHidden(true)
                Text("运行中 · 样式示意").font(.system(size: 13)).foregroundStyle(palette.success)
              }
            }
            Spacer()
            if decoration { DevPilotGlider().frame(width: 92, height: 54) }
          }
          .frame(minHeight: 86)
          appearanceDivider
          previewSetting("在菜单栏中显示", enabled: true)
          appearanceDivider
          previewSetting("自动启动", enabled: false)
          appearanceDivider
          HStack(spacing: 10) {
            if let onOpenToolbox {
              Button(action: onOpenToolbox) {
                Label("打开内置工具箱设置", systemImage: "wrench.and.screwdriver")
              }
              .buttonStyle(DevPilotButtonStyle())
              .accessibilityIdentifier("devpilot.appearance.openToolboxSettings")
            }
          }
          .frame(minHeight: 76)
        }
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .leading)
      }
      .accessibilityElement(children: .contain)
    }
  }

  private func previewSetting(_ title: String, enabled: Bool) -> some View {
    HStack {
      Text(title).font(.system(size: 13)).foregroundStyle(palette.sub)
      Spacer()
      Capsule()
        .fill(enabled ? palette.primary : palette.raised)
        .frame(width: 36, height: 21)
        .overlay(alignment: enabled ? .trailing : .leading) {
          Circle().fill(.white).frame(width: 15, height: 15).padding(.horizontal, 3)
        }
        .accessibilityHidden(true)
    }
    .frame(minHeight: 43)
  }

  private func restoreDefaults() {
    theme = .midnight
    mode = .system
    density = .standard
    menu = .standard
    transparency = true
    decoration = true
  }
}

private struct DevPilotThemeSwatch: View {
  let theme: DevPilotTheme

  var body: some View {
    let colors = DevPilotPalette(theme)
    ZStack {
      LinearGradient(
        colors: [colors.sky1, colors.sky2], startPoint: .topLeading, endPoint: .bottomTrailing)
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 7) {
          HStack(spacing: 3) {
            ForEach([Color.red, .yellow, .green], id: \.self) { color in
              Circle().fill(color).frame(width: 3, height: 3)
            }
          }
          ForEach(0..<6) { _ in
            Capsule().fill(colors.muted.opacity(0.65)).frame(width: 19, height: 2)
          }
        }
        .padding(7)
        .frame(width: 44, height: 98, alignment: .topLeading)
        .background(colors.sidebar)
        VStack(alignment: .leading, spacing: 6) {
          Capsule().fill(colors.text).frame(width: 27, height: 3)
          ForEach([colors.primary, colors.warning, colors.success, colors.accent], id: \.self) {
            color in
            HStack(spacing: 4) {
              RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7)
              Capsule().fill(colors.muted).frame(width: 18, height: 2)
            }
          }
        }
        .padding(7)
        .frame(width: 55, height: 98, alignment: .topLeading)
        .background(colors.list)
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
              Capsule().fill(colors.text).frame(width: 18, height: 3)
              Capsule().fill(colors.success).frame(width: 12, height: 2)
            }
            Spacer(minLength: 0)
            DevPilotGlider().frame(maxWidth: 33, maxHeight: 23)
          }
          Capsule().fill(colors.primary).frame(width: 23, height: 5)
          ForEach(0..<3) { _ in
            RoundedRectangle(cornerRadius: 3).fill(colors.panel).frame(height: 9)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .frame(height: 98, alignment: .topLeading)
      }
      .background(colors.window)
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .padding(.horizontal, 14)
    }
    .frame(height: 130)
    .clipShape(RoundedRectangle(cornerRadius: 12))
    .accessibilityHidden(true)
  }
}

struct DevPilotUndoToastBanner: View {
  @Environment(\.devPilotPalette) private var palette
  let message: String
  var undoTitle: String = "撤销"
  let onUndo: () -> Void
  let onDismiss: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "arrow.uturn.backward.circle.fill")
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(palette.accent)
        .accessibilityHidden(true)
      Text(message)
        .font(DevPilotTypography.body)
        .foregroundStyle(palette.text)
        .lineLimit(1)
        .truncationMode(.tail)
      Button(undoTitle, action: onUndo)
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .accessibilityIdentifier("devpilot.clipboard.undoToast.undo")
      Button(action: onDismiss) {
        Image(systemName: "xmark")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(palette.sub)
          .frame(width: 26, height: 26)
          .background(palette.panel, in: Circle())
          .overlay {
            Circle()
              .strokeBorder(palette.accent.opacity(0.85), lineWidth: 1)
              .allowsHitTesting(false)
          }
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("关闭提示")
      .help("关闭提示")
      .accessibilityIdentifier("devpilot.clipboard.undoToast.dismiss")
    }
    .padding(.leading, 14)
    .padding(.trailing, 8)
    .padding(.vertical, 7)
    .background(palette.raised, in: Capsule())
    .overlay {
      Capsule()
        .strokeBorder(palette.accent.opacity(0.85), lineWidth: 1.5)
        .allowsHitTesting(false)
    }
    .shadow(color: Color.black.opacity(palette.isLight ? 0.14 : 0.36), radius: 12, x: 0, y: 4)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.clipboard.undoToast")
  }
}

struct DevPilotApplicationPickerSheet: View {
  struct ApplicationEntry: Identifiable, Hashable, Sendable {
    let bundleID: String
    let name: String
    let bundleURL: URL?
    var id: String { bundleID }
  }

  @Environment(\.devPilotPalette) private var palette
  let title: String
  let existingBundleIDs: Set<String>
  let normalizeBundleIDs: (Set<String>) -> Set<String>
  let onConfirm: (Set<String>) -> Void
  let onCancel: () -> Void

  @State private var searchText = ""
  @State private var runningApps: [ApplicationEntry] = []
  @State private var browsedApps: [ApplicationEntry] = []
  @State private var selectedBundleIDs: Set<String> = []
  @State private var browseMessage: String?

  init(
    title: String = "选择应用",
    existingBundleIDs: Set<String>,
    normalizeBundleIDs: @escaping (Set<String>) -> Set<String> = Self.defaultNormalizeBundleIDs,
    onConfirm: @escaping (Set<String>) -> Void,
    onCancel: @escaping () -> Void
  ) {
    self.title = title
    self.existingBundleIDs = existingBundleIDs
    self.normalizeBundleIDs = normalizeBundleIDs
    self.onConfirm = onConfirm
    self.onCancel = onCancel
  }

  nonisolated static func defaultNormalizeBundleIDs(_ values: Set<String>) -> Set<String> {
    Set(
      values.compactMap { input -> String? in
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (3...255).contains(value.utf8.count), value.contains("."),
          value.utf8.allSatisfy({
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46
          })
        else { return nil }
        return value
      }
      .sorted()
      .prefix(100))
  }

  private var normalizedExisting: Set<String> {
    normalizeBundleIDs(existingBundleIDs)
  }

  private var allApps: [ApplicationEntry] {
    var seen = Set<String>()
    var merged: [ApplicationEntry] = []
    for entry in browsedApps + runningApps {
      if seen.insert(entry.bundleID).inserted {
        merged.append(entry)
      }
    }
    return merged.sorted { lhs, rhs in
      let comparison = lhs.name.localizedStandardCompare(rhs.name)
      return comparison == .orderedSame ? lhs.bundleID < rhs.bundleID : comparison == .orderedAscending
    }
  }

  private var filteredApps: [ApplicationEntry] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return allApps }
    return allApps.filter {
      $0.name.localizedCaseInsensitiveContains(query)
        || $0.bundleID.localizedCaseInsensitiveContains(query)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(title)
          .font(DevPilotTypography.sectionTitle)
          .foregroundStyle(palette.text)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Button(action: onCancel) {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.sub)
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭")
      }

      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(palette.muted)
          .accessibilityHidden(true)
        TextField("搜索运行中的应用或标识…", text: $searchText)
          .textFieldStyle(.plain)
          .font(DevPilotTypography.body)
          .foregroundStyle(palette.text)
          .accessibilityIdentifier("devpilot.appPicker.search")
        if !searchText.isEmpty {
          Button {
            searchText = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 13))
              .foregroundStyle(palette.muted)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("清除搜索")
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8)
          .strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }

      DevPilotSettingsCardBox(horizontalPadding: 0, verticalPadding: 0) {
        let items = filteredApps
        if items.isEmpty {
          VStack(spacing: 8) {
            Image(systemName: "app.dashed")
              .font(.system(size: 22, weight: .regular))
              .foregroundStyle(palette.muted)
              .accessibilityHidden(true)
            Text(searchText.isEmpty ? "当前没有可选的运行中应用。" : "未找到匹配的应用。")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(18)
        } else {
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let alreadyAdded = normalizedExisting.contains(item.bundleID)
                let isSelected = selectedBundleIDs.contains(item.bundleID)
                DevPilotApplicationPickerRow(
                  entry: item,
                  isAlreadyAdded: alreadyAdded,
                  isSelected: isSelected
                ) {
                  toggleSelection(item.bundleID)
                }
                if index < items.count - 1 {
                  DevPilotSettingsDivider()
                    .padding(.horizontal, 12)
                }
              }
            }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      if let browseMessage {
        Text(browseMessage)
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.warning)
      }

      HStack(spacing: 10) {
        Button {
          browseForApplication()
        } label: {
          Label("浏览 .app...", systemImage: "folder")
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .accessibilityIdentifier("devpilot.appPicker.browse")

        if !selectedBundleIDs.isEmpty {
          Text("已选 \(selectedBundleIDs.count) 项")
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
        }

        Spacer(minLength: 8)

        Button("取消", action: onCancel)
          .buttonStyle(DevPilotButtonStyle(prominent: false))
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("devpilot.appPicker.cancel")

        Button("添加") {
          onConfirm(normalizeBundleIDs(selectedBundleIDs))
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(selectedBundleIDs.isEmpty)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("devpilot.appPicker.confirm")
      }
    }
    .padding(18)
    .frame(minWidth: 480, idealWidth: 520, minHeight: 420, idealHeight: 460)
    .background(palette.window)
    .accessibilityIdentifier("devpilot.appPicker.sheet")
    .onAppear(perform: reloadRunningApplications)
  }

  private func reloadRunningApplications() {
    var seen = Set<String>()
    var entries: [ApplicationEntry] = []
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      guard let rawID = app.bundleIdentifier,
        let normalized = normalizeBundleIDs([rawID]).first,
        seen.insert(normalized).inserted
      else { continue }
      let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let displayName = (name?.isEmpty == false ? name! : normalized)
      entries.append(ApplicationEntry(bundleID: normalized, name: displayName, bundleURL: app.bundleURL))
    }
    runningApps = entries
  }

  private func toggleSelection(_ bundleID: String) {
    guard !normalizedExisting.contains(bundleID) else { return }
    browseMessage = nil
    if selectedBundleIDs.contains(bundleID) {
      selectedBundleIDs.remove(bundleID)
    } else {
      selectedBundleIDs.insert(bundleID)
    }
  }

  private func browseForApplication() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = false
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.treatsFilePackagesAsDirectories = false
    panel.prompt = "选择"
    panel.message = "请选择要添加的应用程序（.app）"

    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard let rawID = Bundle(url: url)?.bundleIdentifier,
      let normalized = normalizeBundleIDs([rawID]).first
    else {
      browseMessage = "无法从所选应用读取有效的应用标识。"
      return
    }
    if normalizedExisting.contains(normalized) {
      browseMessage = "该应用已在列表中。"
      return
    }
    browseMessage = nil
    let displayName =
      FileManager.default.displayName(atPath: url.path)
      .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
    let entry = ApplicationEntry(
      bundleID: normalized,
      name: displayName.isEmpty ? normalized : displayName,
      bundleURL: url
    )
    if !browsedApps.contains(where: { $0.bundleID == normalized }) {
      browsedApps.append(entry)
    }
    selectedBundleIDs.insert(normalized)
  }
}

private struct DevPilotApplicationPickerRow: View {
  @Environment(\.devPilotPalette) private var palette
  let entry: DevPilotApplicationPickerSheet.ApplicationEntry
  let isAlreadyAdded: Bool
  let isSelected: Bool
  let onToggle: () -> Void

  @State private var icon: NSImage?

  var body: some View {
    Button(action: onToggle) {
      HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
        Image(systemName: isAlreadyAdded || isSelected ? "checkmark.square.fill" : "square")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(isAlreadyAdded ? palette.muted : (isSelected ? palette.accent : palette.sub))
          .frame(width: 20)
          .accessibilityHidden(true)

        Group {
          if let icon {
            Image(nsImage: icon)
              .resizable()
              .scaledToFit()
          } else {
            Image(systemName: "app.fill")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(palette.muted)
          }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 2) {
          Text(entry.name)
            .font(DevPilotTypography.rowTitle)
            .foregroundStyle(isAlreadyAdded ? palette.muted : palette.text)
            .lineLimit(1)
          Text(entry.bundleID)
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.sub)
            .lineLimit(1)
        }

        Spacer(minLength: 12)

        if isAlreadyAdded {
          DevPilotStatusBadge(text: "已添加", systemImage: "checkmark.circle", color: palette.muted)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(isSelected && !isAlreadyAdded ? palette.selection : Color.clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(isAlreadyAdded)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityValue(isAlreadyAdded ? "已添加" : (isSelected ? "已选择" : "未选择"))
    .accessibilityIdentifier("devpilot.appPicker.row.\(entry.bundleID)")
    .task(id: entry.bundleID) {
      guard icon == nil else { return }
      if let path = entry.bundleURL?.path {
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 24, height: 24)
        icon = image
      }
    }
  }
}
