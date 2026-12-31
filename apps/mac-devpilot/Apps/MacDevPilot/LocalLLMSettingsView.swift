import DevPilotCore
import SwiftUI

struct LocalLLMSettingsView: View {
  @Environment(\.devPilotPalette) private var palette
  @ObservedObject var controller: LocalLLMController
  @State private var customSHA256Input: String = ""
  @State private var isInstallLogExpanded: Bool = false

  var body: some View {
    VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
      headerRow
      backendAndLifecycleSection
      installedModelsSection
      recommendedCatalogSection
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .task { await controller.refreshAll() }
    .accessibilityIdentifier("devpilot.settings.localLLM")
  }

  private var headerRow: some View {
    HStack(alignment: .top, spacing: 16) {
      DevPilotSettingsTitle(
        title: "本机大模型",
        subtitle: "通过托管 llama-server 或本机 Ollama (127.0.0.1) 进行离线 @bot 与剪贴板智能整理。",
        symbol: "cpu"
      )
      Spacer(minLength: 12)
      runtimeStatusBadge
    }
  }

  private var runtimeStatusBadge: some View {
    let (label, color, icon): (String, Color, String) = {
      switch controller.runtimeState {
      case .unloaded:
        ("未加载", palette.muted, "circle")
      case .starting(let port, _):
        (port > 0 ? "启动中 (:\(port))" : "启动中…", palette.accent, "hourglass")
      case .ready(let port, _, let backend, _):
        ("就绪 · \(backend == .managedLlamaServer ? "llama-server" : "Ollama") (:\(port))",
          palette.success, "checkmark.circle.fill")
      case .stopping:
        ("正在卸载", palette.warning, "stop.circle")
      }
    }()

    return DevPilotStatusBadge(text: label, systemImage: icon, color: color)
      .accessibilityIdentifier("devpilot.localLLM.runtimeBadge")
  }

  private var backendAndLifecycleSection: some View {
    DevPilotSettingsSection(title: "推理后端与生命周期") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          DevPilotSettingsRow(
            title: "后端模式",
            subtitle: "仅允许本机进程或 127.0.0.1 回环接口，不转发到公网。",
            symbol: "server.rack"
          ) {
            Picker(
              "后端模式",
              selection: Binding(
                get: { controller.preferences.backendMode },
                set: { mode in Task { await controller.setBackendMode(mode) } }
              )
            ) {
              ForEach(LocalLLMPreferences.BackendMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 220)
            .accessibilityIdentifier("devpilot.localLLM.backendMode")
          }

          DevPilotSettingsDivider()

          if controller.preferences.backendMode == .managedLlamaServer {
            managedBinaryRow
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: "Ollama 回环回退",
              subtitle: "当托管 llama-server 或模型不可用时，尝试连接 127.0.0.1:11434。",
              symbol: "arrow.triangle.branch"
            ) {
              Toggle(
                "Ollama 回环回退",
                isOn: Binding(
                  get: { controller.preferences.enableOllamaFallback },
                  set: { enabled in Task { await controller.setEnableOllamaFallback(enabled) } }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()
              .tint(palette.primary)
            }
            DevPilotSettingsDivider()
          }

          if controller.preferences.backendMode == .externalOllama
            || controller.preferences.enableOllamaFallback
          {
            ollamaRow
            DevPilotSettingsDivider()
          }

          idleTimeoutRow

          DevPilotSettingsDivider()

          DevPilotSettingsRow(
            title: "@bot 优先使用本机大模型",
            subtitle: "未配置远程 AI 网关时默认使用本机模型；开启后优先走本机推理。",
            symbol: "sparkles"
          ) {
            Toggle(
              "@bot 优先使用本机大模型",
              isOn: Binding(
                get: { controller.preferences.preferLocalBot },
                set: { controller.preferences.preferLocalBot = $0 }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(palette.primary)
          }

          if let status = controller.statusMessage {
            DevPilotSettingsDivider()
            Label(status, systemImage: "checkmark.circle")
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.success)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          }
          if let error = controller.errorMessage {
            DevPilotSettingsDivider()
            runtimeErrorSection(error)
          }
        }
      }
    }
  }

  private var idleTimeoutRow: some View {
    HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Image(systemName: "timer")
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(palette.muted)
        .frame(width: 20)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text("空闲自动卸载")
          .font(DevPilotTypography.rowTitle)
        Text("无请求超时后自动发送 SIGTERM 释放内存。")
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: DevPilotMetrics.controlTrailingGap)
      HStack(spacing: 10) {
        Picker(
          "空闲自动卸载",
          selection: Binding(
            get: { controller.preferences.idleTimeoutSeconds },
            set: { seconds in Task { await controller.setIdleTimeoutSeconds(seconds) } }
          )
        ) {
          ForEach(LocalLLMPreferences.idleTimeoutOptions, id: \.seconds) { option in
            Text(option.label).tag(option.seconds)
          }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: DevPilotMetrics.pickerWidth)
        .accessibilityIdentifier("devpilot.localLLM.idleTimeout")

        Button("卸载模型") {
          Task { await controller.unloadModel() }
        }
        .buttonStyle(DevPilotButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(
          controller.runtimeState == .unloaded || controller.runtimeState == .stopping
            || controller.isWorking
        )
        .accessibilityIdentifier("devpilot.localLLM.unload")
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }

  private func runtimeErrorSection(_ error: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(error, systemImage: "exclamationmark.triangle")
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.warning)
        .fixedSize(horizontal: false, vertical: true)

      if !controller.runtimeInstallFullLog.isEmpty {
        DisclosureGroup("查看安装日志", isExpanded: $isInstallLogExpanded) {
          VStack(alignment: .leading, spacing: 8) {
            ScrollView {
              Text(controller.runtimeInstallFullLog)
                .font(DevPilotTypography.monoSmall)
                .foregroundStyle(palette.sub)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(maxHeight: 180)
            .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
              RoundedRectangle(cornerRadius: 8)
                .strokeBorder(palette.separator, lineWidth: 1)
                .allowsHitTesting(false)
            }

            HStack {
              Spacer()
              let isCopied = controller.copiedCommandKey == "install-log"
              Button {
                controller.copyText(
                  controller.runtimeInstallFullLog,
                  key: "install-log",
                  feedback: "已复制安装日志。"
                )
              } label: {
                Label(
                  isCopied ? "已复制" : "复制日志",
                  systemImage: isCopied ? "checkmark" : "doc.on.doc"
                )
              }
              .buttonStyle(DevPilotButtonStyle())
              .fixedSize(horizontal: true, vertical: false)
            }
          }
          .padding(.top, 8)
        }
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.text)
        .accessibilityIdentifier("devpilot.localLLM.installLogDisclosure")
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
  }

  private func commandStrip(command: String, copyKey: String, feedback: String) -> some View {
    let isCopied = controller.copiedCommandKey == copyKey
    return HStack(spacing: 10) {
      Image(systemName: "terminal")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      Text(command)
        .font(DevPilotTypography.mono)
        .foregroundStyle(palette.text)
        .textSelection(.enabled)
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        controller.copyText(command, key: copyKey, feedback: feedback)
      } label: {
        Label(isCopied ? "已复制" : "复制命令", systemImage: isCopied ? "checkmark" : "doc.on.doc")
      }
      .buttonStyle(DevPilotButtonStyle())
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(palette.well, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(palette.separator, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private var managedBinaryRow: some View {
    let subtitle =
      controller.binaryInfo.map {
        $0.source == .managedUserData ? "应用托管目录" : "系统 / Homebrew 检测"
      } ?? (controller.brewExecutableURL != nil
        ? "未安装，可一键安装或复制下方命令。"
        : "未检测到运行时和 Homebrew，可复制命令或手动导入。")

    return VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsRow(
        title: "llama-server 运行时",
        subtitle: subtitle,
        symbol: "terminal",
        badge: controller.binaryInfo == nil
          ? DevPilotStatusBadge(
            text: "未安装", systemImage: "exclamationmark.triangle", color: palette.warning)
          : DevPilotStatusBadge(
            text: "已就绪", systemImage: "checkmark.circle.fill", color: palette.success)
      ) {
        HStack(spacing: 8) {
          if controller.isInstallingRuntime {
            Button("取消安装") {
              controller.cancelRuntimeInstall()
            }
            .buttonStyle(DevPilotButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
          } else {
            if controller.brewExecutableURL != nil && controller.binaryInfo == nil {
              Button("一键安装") {
                Task { await controller.installLlamaServerViaHomebrew() }
              }
              .buttonStyle(DevPilotButtonStyle(prominent: true))
              .fixedSize(horizontal: true, vertical: false)
              .disabled(controller.isWorking)
              .accessibilityIdentifier("devpilot.localLLM.installRuntime")
            }

            Button("重新检测") {
              Task { await controller.refreshAll() }
            }
            .buttonStyle(DevPilotButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .disabled(controller.isWorking)

            Button("导入二进制") {
              controller.chooseAndImportLlamaServerBinary()
            }
            .buttonStyle(DevPilotButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .disabled(controller.isWorking)
            .accessibilityIdentifier("devpilot.localLLM.importBinary")
          }
        }
        .fixedSize(horizontal: true, vertical: false)
      }

      if controller.isInstallingRuntime {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
          Text(controller.runtimeInstallLog ?? "正在执行 brew install llama.cpp…")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.sub)
            .lineLimit(2)
            .textSelection(.enabled)
        }
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, 10)
      }

      if let info = controller.binaryInfo {
        commandStrip(
          command: info.executableURL.path,
          copyKey: "llama-path",
          feedback: "已复制 llama-server 路径。"
        )
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      } else {
        let installCmd =
          controller.brewExecutableURL != nil
          ? "brew install llama.cpp"
          : "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\" && brew install llama.cpp"
        commandStrip(
          command: installCmd,
          copyKey: "brew-llama",
          feedback: "已复制安装命令，可粘贴到终端执行。"
        )
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      }
    }
  }

  private var ollamaRow: some View {
    let badge: DevPilotStatusBadge = {
      if controller.ollamaHealthy && !controller.ollamaInstalledModels.isEmpty {
        return DevPilotStatusBadge(
          text: "已连接 · \(controller.ollamaInstalledModels.count) 个模型",
          systemImage: "checkmark.circle.fill",
          color: palette.success
        )
      }
      if controller.ollamaHealthy {
        return DevPilotStatusBadge(
          text: "已连接 · 无模型",
          systemImage: "exclamationmark.triangle",
          color: palette.warning
        )
      }
      return DevPilotStatusBadge(
        text: "未检测到",
        systemImage: "exclamationmark.circle",
        color: palette.muted
      )
    }()

    return VStack(alignment: .leading, spacing: 0) {
      DevPilotSettingsRow(
        title: "Ollama 回环 (127.0.0.1:11434)",
        subtitle: "仅允许本机 127.0.0.1:11434，不发起外部网络请求。",
        symbol: "network",
        badge: badge
      ) {
        HStack(spacing: 10) {
          if !controller.ollamaInstalledModels.isEmpty {
            Picker(
              "Ollama 模型",
              selection: Binding(
                get: { controller.preferences.ollamaModelName },
                set: { controller.preferences.ollamaModelName = $0 }
              )
            ) {
              ForEach(controller.ollamaInstalledModels, id: \.self) { model in
                Text(model).tag(model)
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 180)
          } else {
            TextField(
              "Ollama 模型名",
              text: Binding(
                get: { controller.preferences.ollamaModelName },
                set: { controller.preferences.ollamaModelName = $0 }
              )
            )
            .textFieldStyle(.roundedBorder)
            .font(DevPilotTypography.mono)
            .frame(width: 160)
          }
          Button("检测连接") {
            Task { await controller.refreshAll() }
          }
          .buttonStyle(DevPilotButtonStyle())
          .fixedSize(horizontal: true, vertical: false)
          .disabled(controller.isWorking)
        }
        .fixedSize(horizontal: true, vertical: false)
      }

      if !controller.ollamaHealthy || controller.ollamaInstalledModels.isEmpty {
        let modelName = controller.preferences.ollamaModelName
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = modelName.isEmpty ? "qwen2.5:3b" : modelName
        commandStrip(
          command: "ollama pull \(effectiveName)",
          copyKey: "ollama-pull",
          feedback: "已复制 Ollama 模型拉取命令。"
        )
        .padding(.leading, 20 + DevPilotMetrics.rowHorizontalSpacing)
        .padding(.bottom, DevPilotMetrics.rowVerticalPadding)
      }
    }
  }

  private var installedModelsSection: some View {
    DevPilotSettingsSection(title: "已安装模型") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          if controller.installedModels.isEmpty {
            HStack {
              Text("尚未导入任何 .gguf 模型。")
                .font(DevPilotTypography.body)
                .foregroundStyle(palette.sub)
              Spacer()
            }
            .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
            .frame(minHeight: DevPilotMetrics.rowMinHeight)
          } else {
            ForEach(Array(controller.installedModels.enumerated()), id: \.element.id) {
              index, model in
              if index > 0 { DevPilotSettingsDivider() }
              installedModelRow(model)
            }
          }

          DevPilotSettingsDivider()

          HStack(spacing: 10) {
            TextField("可选：期望 SHA-256（64 位十六进制）", text: $customSHA256Input)
              .textFieldStyle(.roundedBorder)
              .font(DevPilotTypography.mono)
            Button("导入本地 .gguf") {
              controller.chooseAndImportCustomGGUF(expectedSHA256: customSHA256Input)
            }
            .buttonStyle(DevPilotButtonStyle(prominent: true))
            .fixedSize(horizontal: true, vertical: false)
            .disabled(controller.isWorking)
            .accessibilityIdentifier("devpilot.localLLM.importGGUF")
          }
          .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
          .frame(minHeight: DevPilotMetrics.rowMinHeight)
        }
      }
    }
  }

  private func installedModelRow(_ model: LocalLLMInstalledModel) -> some View {
    let isActive = controller.activeInstalledModel?.id == model.id
    return HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
      Button {
        Task { await controller.selectActiveModel(id: model.id) }
      } label: {
        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isActive ? palette.accent : palette.muted)
          .font(.system(size: 16, weight: .medium))
          .frame(width: 20)
      }
      .buttonStyle(.plain)
      .help(isActive ? "当前活动模型" : "设为活动模型")
      .accessibilityLabel(isActive ? "当前活动模型" : "设为活动模型")

      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(model.manifest.displayName).font(DevPilotTypography.rowTitle)
          if isActive {
            DevPilotStatusBadge(
              text: "活动", systemImage: "checkmark.circle.fill", color: palette.accent)
          }
        }
        let sizeText = ByteCountFormatter.string(
          fromByteCount: Int64(model.manifest.sizeBytes), countStyle: .file)
        Text(
          "\(model.manifest.quantization) · \(sizeText) · 上下文 \(model.manifest.contextLength) · SHA-256: \(String(model.manifest.sha256.prefix(12)))…"
        )
        .font(DevPilotTypography.mono)
        .foregroundStyle(palette.sub)
      }

      Spacer(minLength: DevPilotMetrics.controlTrailingGap)

      HStack(spacing: 8) {
        Button("校验 SHA-256") {
          Task { await controller.verifyModel(id: model.id) }
        }
        .buttonStyle(DevPilotButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(controller.isWorking)

        Button("删除", role: .destructive) {
          Task { await controller.deleteModel(id: model.id) }
        }
        .buttonStyle(DevPilotButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(controller.isWorking)
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }

  private var recommendedCatalogSection: some View {
    DevPilotSettingsSection(title: "推荐端侧模型目录") {
      DevPilotSettingsCardBox {
        VStack(alignment: .leading, spacing: 0) {
          DevPilotSettingsRow(
            title: "模型下载源",
            subtitle: "默认使用 Hugging Face 官方源；国内网络受限时可切换镜像源。",
            symbol: "arrow.down.circle"
          ) {
            Picker(
              "模型下载源",
              selection: Binding(
                get: { controller.preferences.useChinaMirror },
                set: { controller.preferences.useChinaMirror = $0 }
              )
            ) {
              Text("官方源").tag(false)
              Text("国内镜像").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
          }

          ForEach(Array(LocalLLMCatalogEntry.recommendedCatalog.enumerated()), id: \.element.id) {
            _, entry in
            DevPilotSettingsDivider()
            catalogEntryRow(entry)
          }
        }
      }
    }
  }

  private func catalogEntryRow(_ entry: LocalLLMCatalogEntry) -> some View {
    let installed = controller.installedModels.contains(where: { $0.id == entry.id })
    let isDownloading = controller.downloadingModelID == entry.id
    let anyDownloading = controller.downloadingModelID != nil
    let sizeText = ByteCountFormatter.string(
      fromByteCount: Int64(entry.expectedSizeBytes), countStyle: .file)
    let downloadURL = entry.resolvedDownloadURL(useMirror: controller.preferences.useChinaMirror)

    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: DevPilotMetrics.rowHorizontalSpacing) {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 8) {
            Text(entry.displayName).font(DevPilotTypography.rowTitle)
            DevPilotStatusBadge(
              text: "\(String(format: "%.1f", entry.parameterBillions))B · \(entry.quantization)",
              systemImage: "shippingbox",
              color: palette.sub
            )
            if installed {
              DevPilotStatusBadge(
                text: "已安装", systemImage: "checkmark.circle.fill", color: palette.success)
            }
          }
          Text(entry.summary)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
            .fixedSize(horizontal: false, vertical: true)
          Text(
            "大小约 \(sizeText) · 建议内存 ≥ \(entry.minimumRAMGiB) GiB · SHA-256: \(String(entry.expectedSHA256.prefix(16)))…"
          )
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.muted)
          .textSelection(.enabled)
        }

        Spacer(minLength: DevPilotMetrics.controlTrailingGap)

        HStack(spacing: 8) {
          if isDownloading {
            Button("取消下载") {
              controller.cancelModelDownload()
            }
            .buttonStyle(DevPilotButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
          } else {
            Button(installed ? "重新下载" : "一键下载安装") {
              controller.downloadAndInstallCatalogModel(entry)
            }
            .buttonStyle(DevPilotButtonStyle(prominent: !installed))
            .fixedSize(horizontal: true, vertical: false)
            .disabled(controller.isWorking || anyDownloading || downloadURL == nil)

            Button("本地导入") {
              controller.chooseAndImportCatalogModel(entry)
            }
            .buttonStyle(DevPilotButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .disabled(controller.isWorking || anyDownloading)
          }
        }
        .fixedSize(horizontal: true, vertical: false)
      }

      if isDownloading {
        let writtenText = ByteCountFormatter.string(
          fromByteCount: controller.downloadWrittenBytes, countStyle: .file)
        let expectedText = ByteCountFormatter.string(
          fromByteCount: controller.downloadExpectedBytes, countStyle: .file)
        let percent = Int((controller.downloadProgress * 100).rounded())
        VStack(alignment: .leading, spacing: 5) {
          ProgressView(value: controller.downloadProgress)
            .progressViewStyle(.linear)
          Text("正在下载并校验 SHA-256… \(percent)% · \(writtenText) / \(expectedText)")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.sub)
        }
      } else if let url = downloadURL {
        let curlKey = "curl-\(entry.id)"
        let curlCommand = "curl -L -o \(entry.filename) \"\(url.absoluteString)\""
        HStack(spacing: 8) {
          Spacer()
          let isCopied = controller.copiedCommandKey == curlKey
          Button {
            controller.copyText(
              curlCommand,
              key: curlKey,
              feedback: "已复制 \(entry.filename) 的 curl 下载命令。"
            )
          } label: {
            Label(
              isCopied ? "已复制" : "复制 curl 命令",
              systemImage: isCopied ? "checkmark" : "doc.on.doc"
            )
          }
          .buttonStyle(DevPilotButtonStyle())
          .fixedSize(horizontal: true, vertical: false)
        }
      }
    }
    .padding(.vertical, DevPilotMetrics.rowVerticalPadding)
    .frame(minHeight: DevPilotMetrics.rowMinHeight)
  }
}
