import Network
import SwiftUI

// Local model views shared by setup and Settings: a choice row, the install
// progress, and the model sheet.

/// One local model in a list of choices, with a selection dot.
struct LocalModelChoiceRow: View {
  let assessment: LocalModelAssessment
  /// A short tag after the name, like "recommended". VoiceOver reads it too.
  var role: String?
  let isSelected: Bool
  let select: () -> Void
  @Environment(\.enigmaPalette) private var palette

  /// The monospace lines under the summary: the fit and speed, then the package.
  static func details(for assessment: LocalModelAssessment) -> [String] {
    let model = assessment.model
    return [
      "\(assessment.fit.rawValue) · \(assessment.performanceDescription)",
      "\(model.quantization) · \(model.performanceClass) · \(model.license)",
    ]
  }

  static func accessibilityLabel(for assessment: LocalModelAssessment, role: String?) -> String {
    [role, assessment.model.displayName, assessment.fit.rawValue].compactMap { $0 }.joined(separator: ", ")
  }

  var body: some View {
    EnigmaRow(assessment.model.displayName, badge: role, subtitle: assessment.model.summary,
              selection: isSelected, action: select) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Self.details(for: assessment), id: \.self) { line in
          Text(line)
            .font(EnigmaTypography.mono(11))
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .padding(.top, 3)
    } trailing: {
      Text(assessment.downloadByteCount, format: .byteCount(style: .file))
        .font(EnigmaTypography.mono(11.5))
        .foregroundStyle(palette.textSecondary.color)
    }
    .accessibilityLabel(Self.accessibilityLabel(for: assessment, role: role))
    .accessibilityHint("\(ByteCountFormatter.string(fromByteCount: assessment.downloadByteCount, countStyle: .file)) download")
  }
}

/// Asks before gigabytes are downloaded over a phone's hotspot or in Low Data Mode.
enum MeteredDownloadPrompt {
  /// Whether macOS says this connection costs money or should carry less.
  static func isMetered() async -> Bool {
    for await path in NWPathMonitor() { return path.isExpensive || path.isConstrained }
    return false
  }

  static func title(_ name: String) -> String {
    "Download \(name) on this connection?"
  }

  static func message(bytes: Int64) -> String {
    "The download is \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)). This Mac is using a hotspot or Low Data Mode, so it may cost you money or use up your data."
  }

  /// A runtime update is about 12 MB, not worth a question.
  static let smallestAsked: Int64 = 100_000_000

  @MainActor static func allows(_ name: String, bytes: Int64) async -> Bool {
    guard bytes >= smallestAsked, await isMetered(), !Task.isCancelled else { return true }
    // From the run loop, not this task, so a reply goes on while the question waits.
    return await withCheckedContinuation { continuation in
      RunLoop.main.perform(inModes: [.common]) {
        MainActor.assumeIsolated {
          let alert = NSAlert()
          alert.messageText = title(name)
          alert.informativeText = message(bytes: bytes)
          alert.addButton(withTitle: "Download")
          alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
          NSApp.activate()
          continuation.resume(returning: alert.runModal() == .alertFirstButtonReturn)
        }
      }
    }
  }
}

/// What a performance check measured.
struct LocalModelMetricsView: View {
  let metrics: LocalBenchmarkMetrics
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.enigmaSettingsStyle) private var settingsStyle

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("first token \(metrics.timeToFirstToken, specifier: "%.2f") s · generation \(metrics.generationTokensPerSecond, specifier: "%.1f") tokens/s")
      Text("prompt \(metrics.promptTokensPerSecond, specifier: "%.0f") tokens/s · peak app memory \(metrics.peakMemoryBytes, format: .byteCount(style: .memory))")
    }
    .font(EnigmaTypography.detail(11, settings: settingsStyle))
    .foregroundStyle(palette.textSecondary.color)
    .enigmaTestMarker("Performance check")
  }
}

/// What the local model runtime is doing: download progress, verification,
/// the performance check, failures, and the last measured speed.
struct LocalModelOperationView: View {
  @ObservedObject var chat: LocalChatViewModel
  @ObservedObject var advisor: LocalModelAdvisor
  /// Closes the sheet once its download is ready.
  var use: (() -> Void)?
  /// Whether Return presses **Use it**.
  var useTakesReturn = false
  /// Off where the model's own details show the last check's numbers.
  var showsMetrics = true
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.enigmaSettingsStyle) private var settingsStyle

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      switch chat.modelOperation {
      case .downloading(let progress) where !settingsStyle:
        ModelDownloadLine(name: chat.downloadedModelName ?? "The model", progress: progress) { chat.cancelInstallation() }
      case .downloading(let progress):
        HStack(spacing: 12) {
          EnigmaStatusLine(.busy, Self.text(for: progress))
          EnigmaProgressBar(fraction: progress.fractionCompleted)
          Spacer(minLength: 0)
          Button("Cancel") { chat.cancelInstallation() }.enigmaButtonStyle(.text)
        }
      case .waitingToInstall:
        HStack(spacing: 12) {
          EnigmaStatusLine(.busy, "waiting for the reply to finish before installing…")
          Spacer(minLength: 0)
          Button("Cancel") { chat.cancelInstallation() }.enigmaButtonStyle(.text)
        }
      case .installing:
        EnigmaStatusLine(.busy, "installing model…")
      case .deleting:
        EnigmaStatusLine(.busy, "deleting model…")
      case .benchmarking:
        HStack(spacing: 12) {
          EnigmaStatusLine(.busy, "checking performance on this Mac…")
          Spacer(minLength: 0)
          Button("Cancel") { chat.cancelInstallation() }.enigmaButtonStyle(.text)
        }
      case nil:
        if let failure = chat.modelFailure {
          EnigmaStatusLine(.problem, failure)
          if chat.needsNewModelList {
            Button("Start a new list") { chat.startNewModelList() }
              .enigmaButtonStyle(.secondary)
              .disabled(!chat.canChangeModels)
              .enigmaTestMarker("Start a new list")
          }
        } else {
          if !settingsStyle, let name = Self.readyModel(in: chat) {
            HStack(spacing: 12) {
              EnigmaPlaceLine(staysHere: true, text: "\(name) is ready. It answers on this Mac.")
                .enigmaTestMarker("Model ready")
              Spacer(minLength: 0)
              if let use {
                Button(action: use) {
                  HStack(spacing: 7) {
                    Text("Use it")
                    if useTakesReturn { EnigmaKeycap("↵") }
                  }
                }
                .enigmaAnswerStyle()
                .keyboardShortcut(useTakesReturn ? .defaultAction : nil)
                .accessibilityLabel("Use it")
                .enigmaTestMarker("Use it")
              }
            }
          }
          if let notice = chat.benchmarkNotice { note(notice) }
        }
      }
      if let benchmark = advisor.latestBenchmark(for: chat.installedModel), chat.modelOperation == nil {
        if showsMetrics { LocalModelMetricsView(metrics: benchmark.metrics) }
        if let faster = LocalModelSettingsLogic.fasterModel(chat: chat, advisor: advisor) {
          EnigmaStatusLine(.attention, "This model ran slower than expected. For quicker replies, try \(faster.model.displayName) in the model manager.")
        }
      }
      if let notice = advisor.notice { note(notice) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// The model that just finished installing, while it is the one in use.
  static func readyModel(in chat: LocalChatViewModel) -> String? {
    guard chat.modelFailure == nil else { return nil }
    return chat.downloadedModelName.flatMap { $0 == chat.installedModel?.displayName ? $0 : nil }
  }

  static func text(for progress: ModelDownloadProgress) -> String {
    if progress.fractionCompleted >= 1 { return "verifying and installing package…" }
    let percent = "\(Int(progress.fractionCompleted * 100))%"
    return switch progress.phase {
    case .downloading: "downloading \(percent)"
    case .waitingForNetwork: "\(percent) · waiting to try again…"
    case .verifying: "\(percent) · verifying…"
    }
  }

  private func note(_ text: String) -> some View {
    Text(text)
      .font(EnigmaTypography.ui(12))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// A download as a line from Hugging Face to this Mac, filling toward this Mac.
struct ModelDownloadLine: View {
  let name: String
  let progress: ModelDownloadProgress
  let cancel: () -> Void
  @Environment(\.enigmaPalette) private var palette

  /// "43% of 4.9 GB", or what it waits for.
  static func text(for progress: ModelDownloadProgress) -> String {
    let size = ByteCountFormatter.string(fromByteCount: progress.expectedByteCount, countStyle: .file)
    let done = "\(Int(progress.fractionCompleted * 100))% of \(size)"
    if progress.fractionCompleted >= 1 { return "verifying and installing…" }
    return switch progress.phase {
    case .downloading: done
    case .waitingForNetwork: "\(done), waiting to try again…"
    case .verifying: "\(done), verifying…"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        EnigmaSmallPlace(staysHere: false, text: "Hugging Face").fixedSize()
        EnigmaProgressBar(fraction: progress.fractionCompleted, width: nil)
        EnigmaSmallPlace(staysHere: true, text: "this Mac").fixedSize()
      }
      HStack(spacing: 12) {
        (Text(name).fontWeight(.semibold).foregroundStyle(palette.textPrimary.color)
          + Text(", \(Self.text(for: progress))").foregroundStyle(palette.textSecondary.color))
          .font(EnigmaTypography.ui(13))
          .monospacedDigit()
        Spacer(minLength: 0)
        Button("Cancel", action: cancel).enigmaButtonStyle(.text)
      }
    }
    .accessibilityElement(children: .contain)
  }
}

/// The model sheet: the recommended choices for this Mac and their actions.
struct LocalModelOnboardingView: View {
  @ObservedObject var advisor: LocalModelAdvisor
  @ObservedObject var chat: LocalChatViewModel
  /// Makes questions go to the model chosen here.
  let useThisMac: () -> Void
  @State private var selectedID: String?
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let recommendations = advisor.recommendations(installedModels: chat.installedModels)
    let selected = recommendations.assessments.first { $0.id == selectedID && $0.fit.canRun }
      ?? recommendations.recommended
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .center, spacing: 14) {
        EnigmaMark(style: .filled).frame(width: 30, height: 30)
        VStack(alignment: .leading, spacing: 3) {
          Text("Your Mac. Your AI.")
            .font(EnigmaTypography.ui(20, weight: .semibold))
            .tracking(-0.3)
            .foregroundStyle(palette.textPrimary.color)
          Text("Choose one model for private text chat and screenshots. We leave room for macOS and your other apps.")
            .font(EnigmaTypography.ui(13))
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      VStack(alignment: .leading, spacing: 4) {
        if let hardware = advisor.hardware {
          EnigmaHint("\(hardware.chip) · \(hardware.physicalMemory.formatted(.byteCount(style: .memory))) memory")
        }
      }
      .padding(.top, 12)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if !recommendations.roles.isEmpty {
            EnigmaSectionHeader("For this Mac")
            ForEach(recommendations.roles) { choice in
              LocalModelChoiceRow(assessment: choice.assessment, role: choice.tag,
                isSelected: selected?.id == choice.id) { selectedID = choice.id }
                .disabled(!choice.assessment.fit.canRun)
            }
            EnigmaHairline()
          }
          if let note = recommendations.needsDiskNote { EnigmaNote(note).padding(.top, 10) }
          if recommendations.roles.isEmpty && !recommendations.needsDiskForUpdate {
            VStack(alignment: .leading, spacing: 4) {
              EnigmaStatusLine(.attention, "No suitable model found")
              Text("No supported text-and-image model fits this Mac’s memory or disk budget. Review Settings → On this Mac for the specific limits. Cloud is also available.")
                .font(EnigmaTypography.ui(12))
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 20)
          }
        }
        .padding(.horizontal, 10)
        .disabled(!chat.canChangeModels)
      }
      .padding(.horizontal, -10)
      .padding(.top, 4)
      LocalModelOperationView(chat: chat, advisor: advisor, use: use,
                              useTakesReturn: selected?.id == chat.installedModel?.id).padding(.top, 12)
      Text("One download includes the model, matching image support and runtime. Every component is verified before installation.")
        .font(EnigmaTypography.ui(12))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 10)
      HStack(spacing: 12) {
        Button(chat.installedModels.isEmpty ? "Set Up Later" : "Done") { advisor.dismissOnboarding() }
          .enigmaButtonStyle(.text)
          .disabled(!LocalModelSettingsLogic.canDismissModelSheet(chat: chat))
        Spacer()
        if let selected {
          let existing = chat.installedModels.first { $0.id == selected.id }
          let installed = existing.map { !selected.model.requiresUpdate($0) } ?? false
          // Once a model is ready, its own line has the button for it.
          if !installed || chat.modelOperation != nil || selected.id != chat.installedModel?.id || LocalModelOperationView.readyModel(in: chat) == nil {
            Button {
              if installed {
                chat.selectModel(id: selected.id)
                use()
              } else {
                chat.downloadModel(selected.model)
              }
            } label: {
              HStack(spacing: 10) {
                Text(installed ? "Use Model" : "\(existing == nil ? "Download" : "Update") · \(ByteCountFormatter.string(fromByteCount: selected.downloadByteCount, countStyle: .file))")
                if installed { EnigmaKeycap("↵") }
              }
            }
            .enigmaButtonStyle(.primary)
            // Return never starts a download.
            .keyboardShortcut(installed ? .defaultAction : nil)
            .disabled(!chat.canChangeModels)
          }
        }
      }
      .padding(.top, 16)
    }
    .padding(24)
    .frame(width: 560, height: 650)
    .background(palette.background.color)
    .tint(palette.accent.color)
    .interactiveDismissDisabled(!LocalModelSettingsLogic.canDismissModelSheet(chat: chat))
  }

  private func use() {
    useThisMac()
    advisor.dismissOnboarding()
  }
}
