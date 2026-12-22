import SwiftUI
import UniformTypeIdentifiers

/// Local models in Settings, the one place to choose a model: installed models first, then the
/// choices picked for this Mac, every catalogue family, the engine for imports, and this Mac's numbers.
struct LocalModelManagerSection: View {
  @ObservedObject var advisor: LocalModelAdvisor
  @ObservedObject var chat: LocalChatViewModel
  @ObservedObject var cloud: CloudSettingsModel = .shared
  @State private var isImporterPresented = false
  @State private var pendingDeletion: LocalModel?
  /// A picked file that waits for the answer to installing the engine it needs.
  @State private var pendingImport: URL?
  @AppStorage(LocalContextWindowPreference.key, store: EnigmaStorage.defaults) private var contextPreference = LocalContextWindowPreference.automatic
  @AppStorage(LocalContextWindowPreference.acceptedKey, store: EnigmaStorage.defaults) private var contextAccepted = ""
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let recommendations = advisor.recommendations(installedModels: chat.installedModels)
    let suggestsCloud = LocalModelSettingsLogic.suggestsCloud(roles: recommendations.roles, cloudConnected: cloud.hasAnyCloudAccess)
    let suggested = LocalModelSettingsLogic.notInstalled(recommendations.roles, installed: chat.installedModels)
    VStack(alignment: .leading, spacing: 0) {
      if LocalModelSettingsLogic.showsOperation(chat: chat, advisor: advisor) {
        LocalModelOperationView(chat: chat, advisor: advisor, showsMetrics: false).padding(.top, 14)
      }

      if !chat.installedModels.isEmpty {
        EnigmaSectionHeader("On this Mac")
        if chat.installedModels.count > 1 {
          EnigmaNote("The selected model answers chat, screenshots and searches.")
        }
        ForEach(chat.installedModels) { model in installedRow(model, in: recommendations) }
        EnigmaHairline()
      }

      if !suggested.isEmpty || suggestsCloud || recommendations.needsDiskNote != nil || recommendations.roles.isEmpty {
        EnigmaSectionHeader("For this Mac")
        if !suggested.isEmpty { EnigmaNote("Picked for this Mac's memory and speed. Each one can also see images.") }
        if suggestsCloud {
          EnigmaNote(LocalModelSettingsLogic.smallModelsCloudNote).enigmaTestMarker("Small model cloud note")
        }
        if recommendations.roles.isEmpty && !recommendations.needsDiskForUpdate {
          VStack(alignment: .leading, spacing: 4) {
            EnigmaStatusLine(.attention, "No suitable model found")
            Text("No supported text-and-image model fits this Mac's memory or disk budget. All models below shows the specific limits. Cloud is also available.")
              .font(EnigmaTypography.ui(12))
              .foregroundStyle(palette.textSecondary.color)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.vertical, 10)
        }
        if let note = recommendations.needsDiskNote { EnigmaNote(note).enigmaTestMarker("Better model needs disk") }
        ForEach(suggested) { choice in modelRow(choice.assessment, badge: choice.tag) }
        EnigmaHairline()
      }

      if !recommendations.allFamilies.isEmpty {
        EnigmaDisclosure("All models") {
          VStack(alignment: .leading, spacing: 0) {
            EnigmaNote("Each one can also see images.")
            ForEach(recommendations.allFamilies) { assessment in modelRow(assessment) }
            EnigmaHairline()
          }
        }
        .padding(.top, 12)
      }

      EnigmaSectionHeader("Files")
      LocalFileToolsRow(model: chat.installedModel)
      FileRecoveryRow(files: chat.files)
      EnigmaHairline()
      Button("Advanced: Import text GGUF…") { isImporterPresented = true }
        .enigmaButtonStyle(.text)
        .disabled(!chat.canChangeModels)
        .padding(.leading, -8)
        .padding(.top, 8)
        .alert("Install the engine for imported models?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
               presenting: pendingImport) { url in
          Button("Install and Import") { chat.installModel(from: url, installsEngine: true) }
          Button("Cancel", role: .cancel) { }
        } message: { url in
          Text("“\(url.deletingPathExtension().lastPathComponent)” needs it to run. It is a 13 MB download, once, and sends nothing from this Mac.")
        }
      if let hardware = advisor.hardware { thisMac(hardware).padding(.top, 6) }
      SettingsAdvanced {
        LocalContextSizeRow(advisor: advisor, chat: chat)
        if let hardware = advisor.hardware {
          EnigmaNote(LocalModelSettingsLogic.hardwareDetails(hardware)).enigmaTestMarker("Hardware details")
        }
        EnigmaHint("approved model catalog · version \(advisor.manifest.version)").padding(.top, 6)
      }
    }
    .task { await LocalModelSettingsLogic.prepare(advisor: advisor, chat: chat) }
    .fileImporter(isPresented: $isImporterPresented,
      allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data], allowsMultipleSelection: false) { result in
      switch result {
      case .success(let urls):
        guard let url = urls.first else { return }
        if chat.importNeedsEngine(url) { pendingImport = url } else { chat.installModel(from: url) }
      case .failure(let error): chat.reportImportFailure(error)
      }
    }
    .alert(item: $pendingDeletion) { model in
      Alert(
        title: Text("Delete \(model.displayName)?"),
        message: Text("This removes the downloaded model and its local support files from this Mac."),
        primaryButton: .destructive(Text("Delete")) { chat.deleteModel(id: model.id) },
        secondaryButton: .cancel()
      )
    }
  }

  /// This Mac in one line, with the button that measures it again.
  private func thisMac(_ hardware: LocalHardwareProfile) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      line(LocalModelSettingsLogic.hardwareSummary(hardware))
        .enigmaTestMarker("This Mac")
      Button("Check again") {
        Task {
          await advisor.detectHardware(remeasureBandwidth: true)
          await advisor.refreshCatalog(force: true)
        }
      }
      .enigmaButtonStyle(.text)
      .disabled(!chat.canChangeModels || advisor.isDetecting)
      .accessibilityLabel("Check this Mac again")
      .enigmaTestMarker("Check this Mac")
    }
  }

  /// What choosing needs: what it is, whether it fits, how fast it is. The rest is under Model details.
  private func modelRow(_ assessment: LocalModelAssessment, badge: String? = nil) -> some View {
    let model = assessment.model
    let installed = chat.installedModels.first { $0.id == assessment.id }
    return EnigmaRow(model.displayName, badge: badge, subtitle: model.summary) {
      VStack(alignment: .leading, spacing: 2) {
        line(LocalModelSettingsLogic.facts(assessment)).enigmaTestMarker("Facts \(model.displayName)")
        if !assessment.fit.canRun {
          EnigmaStatusLine(.attention, "\(assessment.fit.rawValue). \(assessment.reason)")
          if assessment.permitsMemoryOverride { line(LocalModelSettingsLogic.memoryWarning) }
        }
        if model.allowsSensitiveTools != true { line(LocalModelSettingsLogic.noSensitiveToolsLine) }
        EnigmaDisclosure("Model details") {
          VStack(alignment: .leading, spacing: 2) {
            if assessment.fit.canRun { line(assessment.performanceDescription) }
            line(LocalModelSettingsLogic.contextDetail(for: model, installed: chat.installedModels) { descriptor in
              advisor.hardware.map { LocalContextWindowChoice.runtimeSize(for: descriptor, preference: contextPreference,
                                                                                     accepted: contextAccepted, hardware: $0) }
            })
            line("Estimated memory \(model.estimatedRuntimeMemory.formatted(.byteCount(style: .memory))) · Minimum Mac memory \(model.minimumMemory.formatted(.byteCount(style: .memory)))")
            if let range = model.advertisedMemoryRange { line("~\(range) GB RAM planning estimate") }
            if model.modelSupportsAudio == true { line("Vision + Audio model · Audio is not yet available in Enigma.") }
            line("\(model.maker) · \(model.license)")
            Link("Model card and license", destination: model.downloadURL
              .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
              .enigmaButtonStyle(.text)
              .padding(.leading, -8)
            if let installed, installed.id == chat.installedModel?.id { performance(of: installed) }
          }
        }
      }
      .padding(.top, 1)
    } trailing: {
      HStack(spacing: 6) {
        actionButton(for: assessment)
        if let installed { deleteButton(installed) }
      }
    }
  }

  /// The selected model's last performance check, and the button that runs it.
  @ViewBuilder private func performance(of model: LocalModel) -> some View {
    if let benchmark = advisor.latestBenchmark(for: model) { LocalModelMetricsView(metrics: benchmark.metrics) }
    Button("Check performance") { chat.runModelBenchmark() }
      .enigmaButtonStyle(.secondary)
      .disabled(!chat.canChangeModels || advisor.isDetecting)
      .enigmaTestMarker("Check performance")
      .padding(.top, 4)
  }

  @ViewBuilder private func actionButton(for assessment: LocalModelAssessment) -> some View {
    let state = LocalModelSettingsLogic.managerAction(for: assessment, installed: chat.installedModels,
                                                      activeID: chat.installedModel?.id, isBusy: !chat.canChangeModels)
    let title = switch state.action {
    case .use(let isSelected): isSelected ? "Selected" : "Use"
    case .update: assessment.permitsMemoryOverride ? "Update anyway" : "Update"
    case .install: "Install"
    }
    Button(title) {
      switch state.action {
      case .use: chat.selectModel(id: assessment.id)
      case .update, .install: chat.downloadModel(assessment.model)
      }
    }
    .enigmaButtonStyle(.secondary)
    .disabled(!state.isEnabled)
    .accessibilityHint(assessment.model.displayName)
    .enigmaTestMarker("\(title) \(assessment.model.displayName)")
  }

  /// An installed model. One the catalogue still offers as it is gets the full row; an imported,
  /// retired or outdated one stays usable, while For this Mac or All models offers an update.
  @ViewBuilder private func installedRow(_ model: LocalModel, in recommendations: LocalModelRecommendations) -> some View {
    if let assessment = recommendations.assessments.first(where: { $0.id == model.id && !$0.model.requiresUpdate(model) }) {
      modelRow(assessment, badge: recommendations.roles.first { $0.id == model.id }?.tag)
    } else {
      let selected = chat.installedModel?.id == model.id
      let inCatalogue = advisor.manifest.models.contains { $0.id == model.id }
      EnigmaRow(model.displayName,
                subtitle: LocalModelSettingsLogic.installedSubtitle(for: model, inCatalogue: inCatalogue)) {
        VStack(alignment: .leading, spacing: 2) {
          if !model.allowsSensitiveTools { line(LocalModelSettingsLogic.noSensitiveToolsLine) }
          if selected {
            if !model.supportsVision {
              EnigmaStatusLine(.attention, "Reads only the text in pictures. Choose another model for questions about them.")
            }
            EnigmaDisclosure("Model details") { VStack(alignment: .leading, spacing: 2) { performance(of: model) } }
          }
        }
        .padding(.top, 1)
      } trailing: {
        HStack(spacing: 6) {
          Button(selected ? "Selected" : "Use") { chat.selectModel(id: model.id) }
            .enigmaButtonStyle(.secondary)
            .disabled(!chat.canChangeModels || selected)
            .enigmaTestMarker("\(selected ? "Selected" : "Use") \(model.displayName)")
          deleteButton(model)
        }
      }
    }
  }

  private func deleteButton(_ model: LocalModel) -> some View {
    Button("Delete") { pendingDeletion = model }
      .enigmaButtonStyle(.text)
      .disabled(!chat.canChangeModels)
      .accessibilityLabel("Delete \(model.displayName)")
      .enigmaTestMarker("Delete \(model.displayName)")
  }

  private func line(_ text: String) -> some View {
    Text(text)
      .font(EnigmaTypography.ui(12))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// Settings → On this Mac → › Advanced: the window local models run at (F35). A size over the
/// comfortable memory line asks first; one the model or memory rules out is disabled.
struct LocalContextSizeRow: View {
  @ObservedObject var advisor: LocalModelAdvisor
  @ObservedObject var chat: LocalChatViewModel
  @AppStorage(LocalContextWindowPreference.key, store: EnigmaStorage.defaults) private var preference = LocalContextWindowPreference.automatic
  @AppStorage(LocalContextWindowPreference.acceptedKey, store: EnigmaStorage.defaults) private var accepted = ""
  @State private var pending: LocalContextWindowPreference?

  static let title = "Context size"
  static let detail = "Larger sizes remember more of a long chat but use more memory and answer a little slower."
  static let warning = "This size may not fit in this Mac's memory alongside other apps. Use it anyway?"
  static let waitingNote = "Until you choose Use It, this model runs at Automatic."

  static func ruledOutNote(_ preference: LocalContextWindowPreference) -> String {
    "This model can't use \(preference.title) on this Mac, so it runs at Automatic."
  }

  var body: some View {
    let asking = pending ?? unanswered
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow(Self.title, subtitle: Self.detail) {
        EnigmaSegmentedControl(Self.title, selection: Binding(get: { pending ?? preference }, set: { choose($0) }),
                               options: Self.options(model: chat.installedModel, hardware: advisor.hardware))
          .fixedSize()
      }
      if let asking {
        VStack(alignment: .leading, spacing: 8) {
          EnigmaStatusLine(.attention, pending == nil ? "\(Self.warning) \(Self.waitingNote)" : Self.warning)
          HStack(spacing: 8) {
            Button("Use It") { apply(asking) }
              .enigmaButtonStyle(.secondary)
              .enigmaTestMarker("Use It")
            Button("Cancel") { if pending == nil { apply(.automatic) } else { pending = nil } }
              .enigmaButtonStyle(.text)
              .enigmaTestMarker("Cancel")
          }
        }
        .padding(.bottom, 10)
      } else if let model = chat.installedModel, let hardware = advisor.hardware,
                LocalContextWindowChoice.size(for: preference, model: model, hardware: hardware) == nil {
        EnigmaNote(Self.ruledOutNote(preference)).padding(.bottom, 10).enigmaTestMarker("Context size ruled out")
      }
      EnigmaHairline()
    }
    // Until this Mac's memory is known nothing can be ruled out or warned about.
    .disabled(!chat.canChangeModels || advisor.hardware == nil)
    .onChange(of: pending) { _, asking in
      if asking != nil { AccessibilityNotification.Announcement(Self.warning).post() }
    }
    // A question about one model doesn't carry over to another.
    .onChange(of: chat.installedModel?.id) { pending = nil }
  }

  /// The saved preset is over the line for the selected model, which hasn't been answered yet.
  private var unanswered: LocalContextWindowPreference? {
    guard let model = chat.installedModel, let hardware = advisor.hardware,
          LocalContextWindowChoice.needsWarning(preference, model: model, hardware: hardware),
          !LocalContextWindowPreference.isAccepted(preference, modelID: model.id, in: accepted) else { return nil }
    return preference
  }

  /// Without a selected model or this Mac's hardware, nothing is ruled out yet.
  static func options(model: LocalModel?, hardware: LocalHardwareProfile?) -> [EnigmaOption<LocalContextWindowPreference>] {
    LocalContextWindowPreference.allCases.map { preference in
      let allowed = preference == .automatic || model.flatMap { model in
        hardware.map { LocalContextWindowChoice.size(for: preference, model: model, hardware: $0) != nil }
      } ?? true
      return EnigmaOption(preference, preference.title, isEnabled: allowed, accessibilityLabel: preference.accessibilityLabel)
    }
  }

  private func choose(_ choice: LocalContextWindowPreference) {
    guard choice != preference || unanswered != nil else { pending = nil; return }
    guard Self.options(model: chat.installedModel, hardware: advisor.hardware).contains(where: { $0.value == choice && $0.isEnabled })
    else { return }
    if let model = chat.installedModel, let hardware = advisor.hardware,
       LocalContextWindowChoice.needsWarning(choice, model: model, hardware: hardware),
       !LocalContextWindowPreference.isAccepted(choice, modelID: model.id, in: accepted) {
      pending = choice
    } else {
      apply(choice)
    }
  }

  /// The runtime starts again at the next request, with the new size; nothing is downloaded. A
  /// size this model hasn't been measured at gets the performance check, as after an install.
  private func apply(_ choice: LocalContextWindowPreference) {
    pending = nil
    if let model = chat.installedModel, let hardware = advisor.hardware,
       LocalContextWindowChoice.needsWarning(choice, model: model, hardware: hardware) {
      accepted = LocalContextWindowPreference.accepting(choice, modelID: model.id, in: accepted)
    }
    preference = choice
    let before = chat.installedModel?.contextWindow
    Task {
      await chat.refreshInstalledModel()
      guard let model = chat.installedModel, model.contextWindow != before,
            advisor.latestBenchmark(for: model) == nil else { return }
      chat.runModelBenchmark()
    }
  }
}
