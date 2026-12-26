import Foundation

/// What a model's button in Settings does.
enum LocalModelAction: Equatable, Sendable {
  /// Switch to an installed, current package. Selected when it's already in use.
  case use(isSelected: Bool)
  /// Replace an installed package with the catalog's newer one.
  case update
  case install
}

struct LocalModelActionState: Equatable, Sendable {
  let action: LocalModelAction
  let isEnabled: Bool
}

/// The model actions and summary lines behind Local models.
@MainActor
enum LocalModelSettingsLogic {
  /// A package's details line, with the window it runs at here (F35): an installed copy's, else
  /// `runtimeSize`'s, else the package's.
  static func contextDetail(for model: LocalModelDescriptor, installed: [LocalModel],
                            runtimeSize: (LocalModelDescriptor) -> Int? = { _ in nil }) -> String {
    let size = installed.first { $0.id == model.id }?.contextWindow ?? runtimeSize(model) ?? model.recommendedContextSize
    return "\(model.quantization), \(size) token context, \(model.performanceClass)"
  }

  /// Whether this Mac was checked and nothing fits. Before the check nobody knows.
  static func hasNoSuitableModel(_ recommendations: LocalModelRecommendations, hardware: LocalHardwareProfile?) -> Bool {
    hardware != nil && recommendations.roles.isEmpty && !recommendations.needsDiskForUpdate
  }

  /// One model on Models: its place in the catalogue, the installed copy, or both.
  struct ListedModel: Identifiable {
    let id: String
    let name: String
    /// How the catalogue's package suits this Mac. Nil for an installed copy it doesn't describe.
    var assessment: LocalModelAssessment?
    /// The newer package of an installed copy that needs an update. Its limits are the update's: the copy still works.
    var update: LocalModelAssessment?
    var installed: LocalModel?
    /// A short tag after the name, like "recommended".
    var tag: String?
  }

  /// Every model Models lists, each once: the one in use, the other installed ones, the choices for
  /// this Mac, then the rest of the catalogue, a package for each family.
  static func listed(_ recommendations: LocalModelRecommendations, installed: [LocalModel], activeID: String?) -> [ListedModel] {
    var listed: [ListedModel] = []
    for model in installed.filter({ $0.id == activeID }) + installed.filter({ $0.id != activeID }) {
      let assessment = recommendations.assessments.first { $0.id == model.id }
      let isOutdated = assessment?.model.requiresUpdate(model) == true
      listed.append(ListedModel(id: model.id, name: model.displayName, assessment: isOutdated ? nil : assessment,
                                update: isOutdated ? assessment : nil, installed: model))
    }
    for assessment in recommendations.roles.map(\.assessment) + recommendations.allFamilies
    where !listed.contains(where: { $0.id == assessment.id }) {
      listed.append(ListedModel(id: assessment.id, name: assessment.model.displayName, assessment: assessment))
    }
    return listed.map { model in
      var model = model
      model.tag = recommendations.roles.first { $0.id == model.id }?.tag
      return model
    }
  }

  /// What choosing needs, e.g. "About 26 tokens a second. Fits this Mac well. 8.3 GB, by Google, Apache 2.0.
  /// Can see images, change files and send messages." A measured speed isn't "about", and one that
  /// can't run has no speed: the reason is on its row.
  static func facts(_ assessment: LocalModelAssessment) -> String {
    let model = assessment.model
    let speed = "\(Int(assessment.tokensPerSecond.rounded())) tokens a second"
    let running = assessment.isMeasured ? "Measured at \(speed)." : "About \(speed)."
    let fit: String? = switch assessment.fit {
    case .excellent: "\(running) Fits this Mac well."
    case .good: "\(running) Fits this Mac."
    case .slow: "\(running) May be slow on this Mac."
    case .memory, .disk, .unsupported: nil
    }
    let package = "\(model.downloadByteCount.formatted(.byteCount(style: .file))), by \(model.maker), \(model.license)."
    let abilities = model.allowsSensitiveTools == true ? "Can see images, change files and send messages."
      : "Can see images. \(noSensitiveToolsLine)."
    return [fit, package, abilities].compactMap(\.self).joined(separator: " ")
  }

  /// What an installed copy the catalogue doesn't describe can do.
  static func abilities(of model: LocalModel) -> String {
    if model.supportsVision, model.allowsSensitiveTools { return "Can see images, change files and send messages." }
    let sees = model.supportsVision ? "Can see images." : "Reads only the text in pictures."
    return "\(sees) \(model.allowsSensitiveTools ? "Can change files and send messages" : noSensitiveToolsLine)."
  }

  /// Why an update can't be installed, or may not run well. Nil when nothing stands in its way.
  static func updateNote(_ update: LocalModelAssessment) -> String? {
    guard !update.fit.canRun else { return nil }
    return (update.canInstall ? "Its update may not run well here. " : "Its update can’t be installed yet. ") + update.reason
  }

  /// This Mac in one line, e.g. "Apple M3 Pro, 19.2 GB for models, 228 GB free".
  static func hardwareSummary(_ hardware: LocalHardwareProfile) -> String {
    [hardware.chip, "\(hardware.inferenceMemoryBudget.formatted(.byteCount(style: .memory))) for models",
     "\(hardware.availableDiskBytes.formatted(.byteCount(style: .file))) free"].joined(separator: ", ")
  }

  /// The rest about this Mac, e.g.
  /// "10 CPUs, Metal, 21.3 GB Metal working set, 267 GB/s memory bandwidth".
  static func hardwareDetails(_ hardware: LocalHardwareProfile) -> String {
    var parts = ["\(hardware.cpuCount) CPUs", hardware.hasMetal ? "Metal" : "CPU inference"]
    if hardware.hasMetal, let limit = hardware.metalRecommendedWorkingSet {
      parts.append("\(limit.formatted(.byteCount(style: .memory))) Metal working set")
    }
    parts.append(hardware.measuredBandwidth.map { "\(Int($0.rounded())) GB/s memory bandwidth" } ?? "memory bandwidth not measured")
    return parts.joined(separator: ", ")
  }

  /// F27: said only of a model that may not, since most may.
  static let noSensitiveToolsLine = "Can't change files or send messages"

  /// F27 (was F6): setup and Settings point Macs that only run small models at the cloud.
  static let smallModelsCloudNote = "The models that suit this Mac can't change files or send messages. Free models or another cloud provider can."

  static func suggestsCloud(roles: [LocalModelRoleChoice], cloudConnected: Bool) -> Bool {
    !cloudConnected && !roles.isEmpty && !roles.contains { $0.assessment.model.allowsSensitiveTools == true }
  }

  static let memoryWarning = "Memory warning: this model may run slowly, use swap or fail to load on this Mac. You can still install it."

  /// The line under an installed model the catalogue no longer offers as it is.
  static func installedSubtitle(for model: LocalModel, inCatalogue: Bool) -> String {
    if inCatalogue, let descriptor = model.catalogDescriptor {
      return descriptor.summary
    }
    return model.supportsVision ? "Imported or older model" : "Imported or older model, text only"
  }

  /// Local models: use or update an installed package, or install one. A
  /// package this Mac can't install keeps a disabled Install.
  static func managerAction(for assessment: LocalModelAssessment, installed: [LocalModel], activeID: String?,
                            isBusy: Bool) -> LocalModelActionState {
    if let existing = installed.first(where: { $0.id == assessment.id }) {
      if !assessment.model.requiresUpdate(existing) {
        let selected = activeID == assessment.id
        return LocalModelActionState(action: .use(isSelected: selected),
                                     isEnabled: !isBusy && !selected)
      }
      return LocalModelActionState(action: .update, isEnabled: !isBusy && assessment.canInstall)
    }
    return LocalModelActionState(action: .install, isEnabled: !isBusy && assessment.canInstall)
  }

  /// The model sheet closes during a download; only work that holds the engines keeps it open.
  static func canDismissModelSheet(chat: ChatViewModel) -> Bool { !chat.isBusy }

  /// Whether Local models shows the runtime's progress and notices. A check's numbers are under the
  /// model's details, unless it ran slower than it should have and a faster one fits.
  static func showsOperation(chat: ChatViewModel, advisor: LocalModelAdvisor) -> Bool {
    chat.modelOperation != nil || chat.modelFailure != nil || chat.benchmarkNotice != nil
      || fasterModel(chat: chat, advisor: advisor) != nil || advisor.notice != nil
  }

  /// What to try instead of the chosen model, once it was measured slower than it should be.
  static func fasterModel(chat: ChatViewModel, advisor: LocalModelAdvisor) -> LocalModelAssessment? {
    guard let benchmark = advisor.latestBenchmark(for: chat.installedModel), benchmark.underperformed else { return nil }
    return advisor.recommendations(installedModels: chat.installedModels).fasterAlternative(to: benchmark.modelID)
  }

  /// Loads what the model pages show: installed models, then the Mac and the catalog. The free
  /// space is read each time, since what fits depends on it.
  static func prepare(advisor: LocalModelAdvisor, chat: ChatViewModel) async {
    await chat.refreshInstalledModel()
    if await !advisor.start(installedModels: chat.installedModels, presentOnboarding: false) {
      await advisor.detectHardware()
    }
  }
}
