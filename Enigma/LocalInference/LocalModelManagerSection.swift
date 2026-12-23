import SwiftUI
import UniformTypeIdentifiers

/// The models on this Mac in Settings, the one place to choose one: every model in one list, each
/// opening into its details, then a model file of your own and this Mac's numbers.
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

  /// What Settings' search can name.
  static func listed(advisor: LocalModelAdvisor, chat: LocalChatViewModel) -> [(id: String, name: String)] {
    LocalModelSettingsLogic.listed(advisor.recommendations(installedModels: chat.installedModels), installed: chat.installedModels,
                                   activeID: chat.installedModel?.id).map { ($0.id, $0.name) }
  }

  var body: some View {
    let recommendations = advisor.recommendations(installedModels: chat.installedModels)
    VStack(alignment: .leading, spacing: 0) {
      SettingsHeading("On this Mac", staysHere: true)
      if LocalModelSettingsLogic.showsOperation(chat: chat, advisor: advisor) {
        LocalModelOperationView(chat: chat, advisor: advisor, showsMetrics: false).padding(.vertical, 10)
      }
      notes(recommendations)
      ForEach(LocalModelSettingsLogic.listed(recommendations, installed: chat.installedModels,
                                             activeID: chat.installedModel?.id)) { row($0) }
      ownModel
      if let hardware = advisor.hardware { thisMac(hardware) }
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

  /// What to know before choosing, when the list alone doesn't say it.
  @ViewBuilder private func notes(_ recommendations: LocalModelRecommendations) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if LocalModelSettingsLogic.suggestsCloud(roles: recommendations.roles, cloudConnected: cloud.hasAnyCloudAccess) {
        EnigmaNote(LocalModelSettingsLogic.smallModelsCloudNote).enigmaTestMarker("Small model cloud note")
      }
      if recommendations.roles.isEmpty && !recommendations.needsDiskForUpdate {
        EnigmaStatusLine(.attention, "No suitable model found")
        EnigmaNote("No supported text-and-image model fits this Mac’s memory or disk budget. Each one below says why. A cloud account works too.")
      }
      if let note = recommendations.needsDiskNote { EnigmaNote(note).enigmaTestMarker("Better model needs disk") }
    }
  }

  // MARK: A model

  private func row(_ model: LocalModelSettingsLogic.ListedModel) -> some View {
    let isInUse = model.installed != nil && chat.installedModel?.id == model.id
    let inCatalogue = advisor.manifest.models.contains { $0.id == model.id }
    let subtitle = model.assessment?.model.summary
      ?? model.installed.map { LocalModelSettingsLogic.installedSubtitle(for: $0, inCatalogue: inCatalogue) }
    return SettingsOpenRow(model.name, id: .model(model.id), tag: model.tag, subtitle: subtitle, problem: Self.problem(model, isInUse: isInUse)) {
      HStack(spacing: 10) {
        if isInUse { SettingsInUse() }
        if let installed = model.installed, !isInUse { useButton(installed) }
        if let assessment = model.assessment ?? model.update { installButton(assessment) }
      }
    } content: {
      if let assessment = model.assessment { details(assessment, installed: model.installed) }
      else if let installed = model.installed { SettingsNote(LocalModelSettingsLogic.abilities(of: installed)) }
      if let update = model.update { SettingsNote("Its update: \(LocalModelSettingsLogic.facts(update))") }
      if isInUse, let installed = model.installed {
        LocalContextSizeRow(advisor: advisor, chat: chat)
        speed(of: installed)
      }
      footer(model)
    }
  }

  /// What the line says is wrong, whether it's open or closed.
  static func problem(_ model: LocalModelSettingsLogic.ListedModel, isInUse: Bool) -> (status: EnigmaStatusLine.Status, text: String)? {
    if let assessment = model.assessment, !assessment.fit.canRun { return (.attention, "\(assessment.fit.rawValue). \(assessment.reason)") }
    if isInUse, model.installed?.supportsVision == false {
      return (.attention, "Reads only the text in pictures. Choose another model for questions about them.")
    }
    return model.update.flatMap(LocalModelSettingsLogic.updateNote).map { (.attention, $0) }
  }

  private func useButton(_ model: LocalModel) -> some View {
    Button("Use") { chat.selectModel(id: model.id) }
      .enigmaButtonStyle(.secondary)
      .disabled(!chat.canChangeModels)
      .accessibilityLabel("Use \(model.displayName)")
      .enigmaTestMarker("Use \(model.displayName)")
  }

  /// Install with its size, or Update for a copy that's out of date. Nothing for one that's here and current.
  @ViewBuilder private func installButton(_ assessment: LocalModelAssessment) -> some View {
    let state = LocalModelSettingsLogic.managerAction(for: assessment, installed: chat.installedModels,
                                                      activeID: chat.installedModel?.id, isBusy: !chat.canChangeModels)
    let name = assessment.model.displayName
    let verb: String? = switch state.action {
    case .use: nil
    case .update: "Update"
    case .install: "Install"
    }
    if let verb {
      let bytes = assessment.downloadByteCount > 0 ? assessment.downloadByteCount : assessment.model.downloadByteCount
      Button("\(verb)\(assessment.permitsMemoryOverride ? " anyway" : ""), \(bytes.formatted(.byteCount(style: .file)))") {
        chat.downloadModel(assessment.model)
      }
      .enigmaButtonStyle(.secondary)
      .disabled(!state.isEnabled)
      .accessibilityHint(name)
      .enigmaTestMarker("\(verb) \(name)")
    }
  }

  @ViewBuilder private func details(_ assessment: LocalModelAssessment, installed: LocalModel?) -> some View {
    let model = assessment.model
    SettingsNote(LocalModelSettingsLogic.facts(assessment)).enigmaTestMarker("Facts \(model.displayName)")
    if assessment.permitsMemoryOverride { SettingsNote(LocalModelSettingsLogic.memoryWarning) }
    let context = LocalModelSettingsLogic.contextDetail(for: model, installed: chat.installedModels) { descriptor in
      advisor.hardware.map { LocalContextWindowChoice.runtimeSize(for: descriptor, preference: contextPreference,
                                                                  accepted: contextAccepted, hardware: $0) }
    }
    // The bundled models need no more than what they use.
    let minimum = model.minimumMemory > model.estimatedRuntimeMemory
      ? ", on a Mac with at least \(model.minimumMemory.formatted(.byteCount(style: .memory)))" : ""
    SettingsNote([
      "Uses about \(model.estimatedRuntimeMemory.formatted(.byteCount(style: .memory))) of memory\(minimum).",
      context + ".",
      model.modelSupportsAudio == true ? "It can also hear, which Enigma doesn’t use yet." : nil,
    ].compactMap(\.self).joined(separator: " "))
  }

  /// The model in use's last performance check, and the button that runs it.
  private func speed(of model: LocalModel) -> some View {
    EnigmaRow("Speed on this Mac", subtitle: "Times a short reply from this model.") {
      if let benchmark = advisor.latestBenchmark(for: model) { LocalModelMetricsView(metrics: benchmark.metrics).padding(.top, 4) }
    } trailing: {
      Button("Check") { chat.runModelBenchmark() }
        .enigmaButtonStyle(.secondary)
        .disabled(!chat.canChangeModels || advisor.isDetecting)
        .accessibilityLabel("Check performance")
        .enigmaTestMarker("Check performance")
    }
  }

  @ViewBuilder private func footer(_ model: LocalModelSettingsLogic.ListedModel) -> some View {
    if model.assessment != nil || model.installed != nil {
      HStack(spacing: 4) {
        if let descriptor = (model.assessment ?? model.update)?.model {
          Link("Model card and license", destination: descriptor.downloadURL
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
            .enigmaButtonStyle(.text)
        }
        if let installed = model.installed {
          Button("Delete…") { pendingDeletion = installed }
            .enigmaButtonStyle(.text)
            .disabled(!chat.canChangeModels)
            .accessibilityLabel("Delete \(installed.displayName)")
            .enigmaTestMarker("Delete \(installed.displayName)")
        }
        Spacer(minLength: 0)
      }
      .padding(.leading, -8)
      .padding(.vertical, 8)
      .settingsCardLine()
    }
  }

  // MARK: Your own model, and this Mac

  private var ownModel: some View {
    SettingsOpenRow("Use your own model file", id: .ownModel, subtitle: "A text GGUF you already have.") {
      LocalFileToolsRow(model: chat.installedModel)
      Button("Choose a file…") { isImporterPresented = true }
        .enigmaButtonStyle(.secondary)
        .disabled(!chat.canChangeModels)
        .enigmaTestMarker("Import a model file")
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardLine()
        .alert("Install the engine for imported models?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
               presenting: pendingImport) { url in
          Button("Install and Import") { chat.installModel(from: url, installsEngine: true) }
          Button("Cancel", role: .cancel) { }
        } message: { url in
          Text("“\(url.deletingPathExtension().lastPathComponent)” needs it to run. It is a 13 MB download, once, and sends nothing from this Mac.")
        }
    }
  }

  private func thisMac(_ hardware: LocalHardwareProfile) -> some View {
    SettingsOpenRow("This Mac", id: .thisMac, subtitle: LocalModelSettingsLogic.hardwareSummary(hardware) + ".") {
      SettingsNote("\(LocalModelSettingsLogic.hardwareDetails(hardware)). This decides which model is recommended.")
        .enigmaTestMarker("Hardware details")
      EnigmaRow("Look at this Mac again", subtitle: "And for new models. The list here is version \(advisor.manifest.version).") {
        Button("Check again") {
          Task {
            await advisor.detectHardware(remeasureBandwidth: true)
            await advisor.refreshCatalog(force: true)
          }
        }
        .enigmaButtonStyle(.secondary)
        .disabled(!chat.canChangeModels || advisor.isDetecting)
        .accessibilityLabel("Check this Mac again")
        .enigmaTestMarker("Check this Mac")
      }
    }
  }
}

/// How much of a chat the model in use remembers: the window local models run at (F35). A size over
/// the comfortable memory line asks first; one the model or memory rules out is disabled.
struct LocalContextSizeRow: View {
  @ObservedObject var advisor: LocalModelAdvisor
  @ObservedObject var chat: LocalChatViewModel
  @AppStorage(LocalContextWindowPreference.key, store: EnigmaStorage.defaults) private var preference = LocalContextWindowPreference.automatic
  @AppStorage(LocalContextWindowPreference.acceptedKey, store: EnigmaStorage.defaults) private var accepted = ""
  @State private var pending: LocalContextWindowPreference?

  static let title = "Chat memory"
  static let detail = "Larger remembers more of a long chat, uses more memory and answers a little slower."
  static let warning = "This size may not fit in this Mac's memory alongside other apps. Use it anyway?"
  static let waitingNote = "Until you choose Use It, this model runs at Automatic."

  static func ruledOutNote(_ preference: LocalContextWindowPreference) -> String {
    "This model can't use \(preference.title) on this Mac, so it runs at Automatic."
  }

  var body: some View {
    let asking = pending ?? unanswered
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow(Self.title, subtitle: Self.detail) {
        EnigmaMenu("Chat memory size", selection: Binding(get: { pending ?? preference }, set: { choose($0) }),
                   options: Self.options(model: chat.installedModel, hardware: advisor.hardware))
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
        EnigmaNote(Self.ruledOutNote(preference)).padding(.bottom, 10).enigmaTestMarker("Chat memory ruled out")
      }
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
