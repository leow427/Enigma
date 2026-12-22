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
    return "\(model.quantization) · \(size) token context · \(model.performanceClass)"
  }

  /// The choices that aren't installed yet, or whose installed copy is out of date.
  static func notInstalled(_ roles: [LocalModelRoleChoice], installed: [LocalModel]) -> [LocalModelRoleChoice] {
    roles.filter { role in !installed.contains { $0.id == role.id && !role.assessment.model.requiresUpdate($0) } }
  }

  /// The three facts for choosing, e.g. "8.3 GB · about 26 tokens a second · fits well". A measured
  /// speed isn't "about", and one that can't run has only its size: the reason has its own line.
  static func facts(_ assessment: LocalModelAssessment) -> String {
    let size = assessment.model.downloadByteCount.formatted(.byteCount(style: .file))
    let fit: String
    switch assessment.fit {
    case .excellent: fit = "fits well"
    case .good: fit = "fits"
    case .slow: fit = "may be slow"
    case .memory, .disk, .unsupported: return size
    }
    let speed = "\(Int(assessment.tokensPerSecond.rounded())) tokens a second"
    return "\(size) · \(assessment.isMeasured ? speed : "about \(speed)") · \(fit)"
  }

  /// This Mac in one line, e.g. "Apple M3 Pro · 19.2 GB for models · 228 GB free".
  static func hardwareSummary(_ hardware: LocalHardwareProfile) -> String {
    [hardware.chip, "\(hardware.inferenceMemoryBudget.formatted(.byteCount(style: .memory))) for models",
     "\(hardware.availableDiskBytes.formatted(.byteCount(style: .file))) free"].joined(separator: " · ")
  }

  /// The rest about this Mac, under Advanced, e.g.
  /// "10 CPUs · Metal · 21.3 GB Metal working set · 267 GB/s memory bandwidth".
  static func hardwareDetails(_ hardware: LocalHardwareProfile) -> String {
    var parts = ["\(hardware.cpuCount) CPUs", hardware.hasMetal ? "Metal" : "CPU inference"]
    if hardware.hasMetal, let limit = hardware.metalRecommendedWorkingSet {
      parts.append("\(limit.formatted(.byteCount(style: .memory))) Metal working set")
    }
    parts.append(hardware.measuredBandwidth.map { "\(Int($0.rounded())) GB/s memory bandwidth" } ?? "memory bandwidth not measured")
    return parts.joined(separator: " · ")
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
    return model.supportsVision ? "Imported or older model" : "Imported or older model · text only"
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
  static func canDismissModelSheet(chat: LocalChatViewModel) -> Bool { !chat.isBusy }

  /// Whether Local models shows the runtime's progress and notices. A check's numbers are under the
  /// model's details, unless it ran slower than it should have and a faster one fits.
  static func showsOperation(chat: LocalChatViewModel, advisor: LocalModelAdvisor) -> Bool {
    chat.modelOperation != nil || chat.modelFailure != nil || chat.benchmarkNotice != nil
      || fasterModel(chat: chat, advisor: advisor) != nil || advisor.notice != nil
  }

  /// What to try instead of the chosen model, once it was measured slower than it should be.
  static func fasterModel(chat: LocalChatViewModel, advisor: LocalModelAdvisor) -> LocalModelAssessment? {
    guard let benchmark = advisor.latestBenchmark(for: chat.installedModel), benchmark.underperformed else { return nil }
    return advisor.recommendations(installedModels: chat.installedModels).fasterAlternative(to: benchmark.modelID)
  }

  /// Loads what the model pages show: installed models, then the Mac and the catalog. The free
  /// space is read each time, since what fits depends on it.
  static func prepare(advisor: LocalModelAdvisor, chat: LocalChatViewModel) async {
    await chat.refreshInstalledModel()
    if await !advisor.start(installedModels: chat.installedModels, presentOnboarding: false) {
      await advisor.detectHardware()
    }
  }
}
