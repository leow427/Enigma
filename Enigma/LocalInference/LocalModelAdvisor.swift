import Combine
import Foundation

@MainActor
final class LocalModelAdvisor: ObservableObject {
  static let shared = LocalModelAdvisor(measureBandwidth: { LocalBandwidthProbe.measure() })
  nonisolated static let onboardingDismissedKey = "localModelOnboardingDismissed"

  @Published private(set) var hardware: LocalHardwareProfile?
  let manifest = LocalModelManifest.bundled
  @Published private(set) var measurements: [LocalModelBenchmark] = []
  @Published private(set) var notice: String?
  @Published private var check = Check.idle
  @Published var isOnboardingPresented = false
  private let directory: URL
  private let modelsDirectory: URL
  private let defaults: UserDefaults
  private let detect: @Sendable (URL) -> LocalHardwareProfile
  private let measureBandwidth: (@Sendable () -> Double?)?
  private var initialized = false

  private enum Check {
    case idle
    /// `next`: another was asked for meanwhile, since what this one read may have changed.
    case running(Task<Void, Never>, next: Request?)
  }
  /// `remeasures` runs the bandwidth test again.
  private struct Request { var remeasures: Bool }

  var isDetecting: Bool { if case .running = check { true } else { false } }
  /// What installing each model wouldn't download, as of the last hardware check.
  private var keptBytes: [String: Int64] = [:]
  /// Fingerprint and power mode of Macs whose bandwidth test failed this
  /// session. Kept in memory only, so the next launch tries again.
  private var failedBandwidthTests: Set<String> = []

  init(
    directory: URL = EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight/Model Recommendations"),
    modelsDirectory: URL = LocalModelInstallationStore().modelsDirectoryURL,
    defaults: UserDefaults = EnigmaStorage.defaults,
    detect: @escaping @Sendable (URL) -> LocalHardwareProfile = LocalHardwareProfile.detect,
    measureBandwidth: (@Sendable () -> Double?)? = nil
  ) {
    self.directory = directory
    self.modelsDirectory = modelsDirectory
    self.defaults = defaults
    self.detect = detect
    self.measureBandwidth = measureBandwidth
    if let data = try? Data(contentsOf: directory.appending(path: "benchmarks.json")),
       let saved = try? JSONDecoder().decode([LocalModelBenchmark].self, from: data) {
      measurements = Array(saved.filter { $0.metrics.isValid }.suffix(100))
    }
  }

  /// False when it had started before, and did nothing.
  @discardableResult
  func start(installedModels: [LocalModel], presentOnboarding: Bool = true) async -> Bool {
    guard !initialized else { return false }
    initialized = true
    await finishDetecting()
    if presentOnboarding && installedModels.isEmpty && !defaults.bool(forKey: Self.onboardingDismissedKey) {
      isOnboardingPresented = true
    }
    return true
  }

  /// The bandwidth test runs at most once per hardware fingerprint and Low
  /// Power Mode state; `remeasureBandwidth` (Check this Mac) runs it again.
  /// A failed test leaves the core-count prior in use and isn't retried until
  /// the next launch or Check this Mac. During another check it returns at once, and one more follows.
  func detectHardware(remeasureBandwidth: Bool = false) async {
    if case .running(let task, let next) = check {
      check = .running(task, next: Request(remeasures: remeasureBandwidth || next?.remeasures == true))
      return
    }
    let task = Task {
      await measure(remeasureBandwidth: remeasureBandwidth)
      while case .running(let task, let next?) = check {
        check = .running(task, next: nil)
        await measure(remeasureBandwidth: next.remeasures)
      }
      check = .idle
    }
    check = .running(task, next: nil)
    await task.value
  }

  /// Checks this Mac and waits until that's done, whatever else is being checked: `hardware` is fresh then.
  private func finishDetecting() async {
    await detectHardware()
    if case .running(let task, _) = check { await task.value }
  }

  private func measure(remeasureBandwidth: Bool) async {
    let directory = modelsDirectory
    let report = self.directory.appending(path: "hardware.json")
    let detect = detect
    let measure = measureBandwidth
    let current = remeasureBandwidth ? nil : hardware
    let failed = remeasureBandwidth ? [] : failedBandwidthTests
    let models = manifest.models
    let (profile, kept) = await Task.detached(priority: .utility) {
      var profile = detect(directory)
      func reusable(_ known: LocalHardwareProfile?) -> Double? {
        guard let known, known.fingerprint == profile.fingerprint, known.lowPowerMode == profile.lowPowerMode else { return nil }
        return known.measuredBandwidth
      }
      if !remeasureBandwidth, let saved = reusable(current) ?? reusable((try? Data(contentsOf: report))
        .flatMap { try? JSONDecoder().decode(LocalHardwareProfile.self, from: $0) }) {
        profile.measuredBandwidth = saved
      } else if !failed.contains(Self.bandwidthKey(profile)) {
        profile.measuredBandwidth = measure?()
      }
      return (profile, LocalModelInstallationStore(modelsDirectory: directory).bytesOnHand(for: models))
    }.value
    keptBytes = kept
    if measureBandwidth != nil, profile.measuredBandwidth == nil {
      failedBandwidthTests.insert(Self.bandwidthKey(profile))
    } else {
      failedBandwidthTests.remove(Self.bandwidthKey(profile))
    }
    hardware = profile
    do {
      try save(profile, name: "hardware.json")
    } catch { notice = "Could not save the Mac capability report: \(error.localizedDescription)" }
  }

  nonisolated private static func bandwidthKey(_ profile: LocalHardwareProfile) -> String {
    "\(profile.fingerprint)|\(profile.lowPowerMode)"
  }

  func recommendations(installedModels: [LocalModel]) -> LocalModelRecommendations {
    guard let hardware else {
      return LocalModelRecommendations(assessments: [], recommended: nil, faster: nil, smarter: nil)
    }
    // An update needs room like any other download.
    let current = installedModels.filter { installed in
      !manifest.models.contains { $0.id == installed.id && $0.requiresUpdate(installed) }
    }
    var recommendations = LocalModelSelector.select(manifest: manifest, hardware: hardware,
      measurements: measurements, installedIDs: Set(current.map(\.id)),
      contextSizes: Dictionary(installedModels.map { ($0.id, $0.contextWindow) }) { first, _ in first },
      keptBytes: keptBytes)
    recommendations.needsDiskForUpdate = installedModels.contains { $0.id == recommendations.needsDisk?.id }
    return recommendations
  }

  func confirmDownload(_ model: LocalModelDescriptor, installedModels: [LocalModel]) async throws -> LocalModelAssessment {
    await finishDetecting()
    guard let assessment = recommendations(installedModels: installedModels).assessments.first(where: { $0.model == model }),
          assessment.canInstall else {
      throw LocalInferenceError.bridgeFailure("This model no longer fits the available resources. Refresh the model choices.")
    }
    return assessment
  }

  func record(_ metrics: LocalBenchmarkMetrics, model: LocalModel, prediction: LocalModelAssessment?) {
    guard let hardware, metrics.isValid else { return }
    let descriptor = model.catalogDescriptor
    let record = LocalModelBenchmark(
      version: LocalModelBenchmark.version, llamaBuild: Self.runtimeBuild(of: model),
      hardwareFingerprint: hardware.fingerprint, lowPowerMode: hardware.lowPowerMode,
      modelID: model.id, modelChecksum: descriptor?.checksumSHA256 ?? "unverified-import",
      modelByteCount: descriptor?.expectedByteCount ?? 0, parameterBillions: descriptor?.parameterBillions ?? 0,
      architecture: descriptor?.architecture ?? "unverified", contextSize: model.contextWindow,
      recordedAt: .now, metrics: metrics,
      predictedTokensPerSecond: prediction?.tokensPerSecond ?? metrics.generationTokensPerSecond,
      predictedTimeToFirstToken: prediction?.timeToFirstToken ?? metrics.timeToFirstToken,
      // Installed records saved before 0.11 lack active parameters; their
      // profile knows them, and the total would overstate a mixture of experts.
      activeParameterBillions: descriptor.map {
        $0.activeParameterBillions ?? $0.resolvedProfile?.activeParameters ?? $0.parameterBillions
      },
      isMixtureOfExperts: descriptor?.isMixtureOfExperts
    )
    measurements.append(record)
    measurements = Array(measurements.suffix(100))
    do { try save(measurements, name: "benchmarks.json") }
    catch { notice = "The benchmark finished, but its results could not be saved: \(error.localizedDescription)" }
  }

  /// An installed package keeps the runtime it came with until it is updated; imports use today's.
  private static func runtimeBuild(of model: LocalModel) -> Int {
    model.catalogDescriptor?.runtimeBuild ?? LocalVisionRuntime.build
  }

  /// The last check of an installed model, on the runtime it has.
  func latestBenchmark(for model: LocalModel?) -> LocalModelBenchmark? {
    guard let model, let hardware else { return nil }
    return measurements.last { $0.modelID == model.id && $0.isApplicable(to: hardware, build: Self.runtimeBuild(of: model))
      && $0.modelChecksum == (model.catalogDescriptor?.checksumSHA256 ?? "unverified-import")
      && $0.contextSize == model.contextWindow }
  }

  func dismissOnboarding() {
    defaults.set(true, forKey: Self.onboardingDismissedKey)
    isOnboardingPresented = false
  }

  func replayOnboarding() async {
    await finishDetecting()
    isOnboardingPresented = true
  }

  private func save<T: Encodable>(_ value: T, name: String) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(value).write(to: directory.appending(path: name), options: .atomic)
  }
}
