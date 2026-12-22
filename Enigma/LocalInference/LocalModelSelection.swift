import Foundation

enum LocalModelCompatibility {
  // Tied to Packages/LlamaBridge/Package.swift. A remote catalog cannot expand
  // native capabilities; new architectures require an app/bridge review.
  static let llamaBuild = 5_046
  static let minimumContext = 4_096

  static func supports(_ model: LocalModelDescriptor) -> Bool {
    if model.supportsVision {
      guard let profile = model.resolvedProfile, profile != .miniCPMO45 else { return false }
      return model.runtimeBuild == LocalVisionRuntime.build && model.minimumLlamaBuild <= LocalVisionRuntime.build
        && model.architecture == profile.architecture && model.chatTemplate == profile.chatTemplate
        && model.parameterBillions == profile.parameters
        && profile.quantizations.contains(model.quantization) && model.recommendedContextSize == 8192
    }
    return model.minimumLlamaBuild <= llamaBuild && model.architecture == "qwen2"
      && model.chatTemplate == "chatml"
      && ["Q4_K_M", "Q5_K_M", "Q8_0"].contains(model.quantization)
      && model.recommendedContextSize >= minimumContext
      && model.recommendedContextSize <= 32_768
  }
}

/// The quantizations the catalogue ships, by precision, and how much of a
/// family's quality score each keeps.
enum LocalQuantization {
  /// Highest precision first.
  static let precisionOrder = ["Q8_0", "Q5_K_M", "Q4_K_M", "Q4_0", "IQ4_XS", "Q3_K_M", "IQ3_S", "IQ3_XXS", "Q2_0", "PTQ1_0"]

  /// Higher is more precise; a label outside `precisionOrder` ranks below every known one.
  static func precision(_ quantization: String) -> Int {
    precisionOrder.firstIndex(of: quantization).map { precisionOrder.count - $0 } ?? 0
  }

  /// Unknown and imported labels keep the whole score; they never take part in role selection.
  static func qualityFactor(_ quantization: String) -> Double {
    switch quantization {
    case "Q5_K_M": 0.99
    case "Q4_K_M", "Q4_0": 0.97
    case "IQ4_XS": 0.96
    case "Q3_K_M", "IQ3_S", "IQ3_XXS": 0.85
    // Two packings of the same ternary Bonsai weights, whose family score already includes the ternary loss.
    case "Q2_0", "PTQ1_0": 1
    default: 1
    }
  }
}

extension LocalModelDescriptor {
  /// The family's quality score after its quantization's factor; roles rank by this.
  var rankedQualityScore: Double { qualityScore * LocalQuantization.qualityFactor(quantization) }
}

enum LocalModelFit: String, Sendable {
  case excellent = "Excellent fit"
  case good = "Good fit"
  case slow = "May be slow"
  case memory = "Insufficient memory"
  case disk = "Insufficient disk space"
  case unsupported = "Unsupported"

  var canRun: Bool { self == .excellent || self == .good || self == .slow }
}

struct LocalModelAssessment: Identifiable, Sendable {
  let model: LocalModelDescriptor
  let fit: LocalModelFit
  let reason: String
  let tokensPerSecond: Double
  let timeToFirstToken: Double
  let isMeasured: Bool
  /// What installing it would download now, less than the package when part of it is here already.
  var downloadByteCount: Int64 = 0
  /// It fits in four fifths of the memory budget, so other apps keep comfortable room.
  var leavesRoom = false
  var id: String { model.id }
  /// Users can install compatible packages above the recommended memory budget.
  /// Disk space and runtime compatibility still determine whether installation
  /// is possible.
  var permitsMemoryOverride: Bool { fit == .memory && model.permitsMemoryOverride }
  var canInstall: Bool { fit.canRun || permitsMemoryOverride }
  /// Fast: at least 20 tok/s and a first token within 2 s on a 256-token prompt.
  var isFast: Bool {
    fit.canRun && tokensPerSecond >= LocalModelSelector.fastTokensPerSecond
      && timeToFirstToken <= LocalModelSelector.fastTimeToFirstToken
  }
  var isUsable: Bool { fit.canRun && tokensPerSecond >= LocalModelSelector.usableTokensPerSecond }
  var performanceDescription: String {
    if !fit.canRun { return reason }
    let prefix = isMeasured ? "Measured" : "Estimated"
    return "\(prefix) \(Int(tokensPerSecond.rounded())) tokens/sec · "
      + (isFast ? "Responsive everyday chat" : "Longer waits for replies")
  }
}

/// The three choices every picker shows, in this order.
enum LocalModelRole: String, Sendable, CaseIterable {
  case recommended, faster, smarter

  func tag(isFast: Bool) -> String {
    switch self {
    case .recommended: isFast ? "recommended" : "best available, expect longer waits"
    case .faster: "faster"
    case .smarter: "smarter, slower replies"
    }
  }
}

struct LocalModelRoleChoice: Identifiable, Sendable {
  let role: LocalModelRole
  let assessment: LocalModelAssessment
  var id: String { assessment.id }
  // A Bonsai is Recommended on purpose, never as a best-available fallback.
  var tag: String {
    role.tag(isFast: assessment.isFast || (role == .recommended && assessment.model.resolvedProfile?.isTernary == true))
  }
}

struct LocalModelRecommendations: Sendable {
  /// Every package in the catalogue.
  let assessments: [LocalModelAssessment]
  let recommended: LocalModelAssessment?
  let faster: LocalModelAssessment?
  let smarter: LocalModelAssessment?
  /// One package per family, in quality order.
  var allFamilies: [LocalModelAssessment] = []
  /// What Recommended would be with more free space, when that is a better model.
  var needsDisk: LocalModelAssessment?
  /// How much more free space it needs.
  var missingDisk: Int64 = 0
  /// Whether it is installed already, and only its update has no room.
  var needsDiskForUpdate = false

  /// Names the better model, or the update, that only disk space rules out.
  var needsDiskNote: String? {
    needsDisk.map {
      let space = missingDisk.formatted(.byteCount(style: .file))
      return needsDiskForUpdate ? "\($0.model.displayName) has an update. Free \(space) more to install it."
        : "\($0.model.displayName) would suit this Mac better. Free \(space) more to install it."
    }
  }

  var roles: [LocalModelRoleChoice] {
    [(LocalModelRole.recommended, recommended), (.faster, faster), (.smarter, smarter)].compactMap { role, assessment in
      assessment.map { LocalModelRoleChoice(role: role, assessment: $0) }
    }
  }

  func fasterAlternative(to modelID: String) -> LocalModelAssessment? {
    guard let current = assessments.first(where: { $0.id == modelID }) else { return nil }
    return assessments.filter {
      $0.id != modelID && $0.isFast
        && $0.model.estimatedRuntimeMemory < current.model.estimatedRuntimeMemory
        && $0.tokensPerSecond >= current.tokensPerSecond * 1.2
    }.sorted(by: LocalModelSelector.qualityOrder).first
  }
}

enum LocalModelSelector {
  static let fastTokensPerSecond = 20.0
  static let fastTimeToFirstToken = 2.0
  static let usableTokensPerSecond = 8.0
  /// Above this Recommended already feels instant, so no Faster role is offered.
  static let instantTokensPerSecond = 40.0
  static let fasterSpeedup = 1.5

  /// A quantization keeping at least this share of quality counts as 4-bit or better.
  static let fourBitQualityFactor = 0.96

  /// The family's package: the highest-precision fast package; else its smallest usable
  /// package of IQ4_XS or better; else its smallest runnable one; else nil.
  static func choice(in family: [LocalModelAssessment]) -> LocalModelAssessment? {
    func precision(_ assessment: LocalModelAssessment) -> (Int, Int64) {
      (LocalQuantization.precision(assessment.model.quantization), assessment.model.expectedByteCount)
    }
    if let fast = family.filter(\.isFast).max(by: { precision($0) < precision($1) }) {
      return fast
    }
    return smallestUsableFourBit(in: family)
      ?? family.filter(\.fit.canRun).min { $0.model.expectedByteCount < $1.model.expectedByteCount }
  }

  /// The smallest package that fits, reaches 8 tok/s and keeps a quality factor of 0.96 or more.
  static func smallestUsableFourBit(in family: [LocalModelAssessment]) -> LocalModelAssessment? {
    family.filter { $0.isUsable && LocalQuantization.qualityFactor($0.model.quantization) >= fourBitQualityFactor }
      .min { $0.model.expectedByteCount < $1.model.expectedByteCount }
  }

  /// Speed and memory are gates; quality ranks only what passes them.
  static func select(
    manifest: LocalModelManifest, hardware: LocalHardwareProfile,
    measurements: [LocalModelBenchmark] = [], installedIDs: Set<String> = [], contextSizes: [String: Int] = [:],
    keptBytes: [String: Int64] = [:]
  ) -> LocalModelRecommendations {
    let assessments = manifest.models.map {
      assess($0, hardware: hardware, measurements: measurements, installed: installedIDs.contains($0.id),
             contextSize: contextSizes[$0.id], keptBytes: keptBytes[$0.id] ?? 0)
    }
    var families: [String: [LocalModelAssessment]] = [:]
    var familyOrder: [String] = []
    for assessment in assessments {
      let family = assessment.model.familyID
      if families[family] == nil { familyOrder.append(family) }
      families[family, default: []].append(assessment)
    }
    let grouped = familyOrder.compactMap { families[$0] }
    let candidates = grouped.compactMap { choice(in: $0) }.sorted(by: qualityOrder)
    let allFamilies = grouped.compactMap { family in
      choice(in: family) ?? family.min { $0.model.expectedByteCount < $1.model.expectedByteCount }
    }.sorted(by: qualityOrder)
    // A Bonsai is Recommended whenever one is usable, even when it misses the speed bar,
    // and Faster prefers it too, ahead of better-ranked families (owner, 2026-10-31). One that
    // leaves other apps comfortable room comes first, so the 27B doesn't fill a 16 GB Mac.
    func isBonsai(_ assessment: LocalModelAssessment) -> Bool { assessment.model.resolvedProfile?.isTernary ?? false }
    let recommended = candidates.first { isBonsai($0) && $0.isUsable && $0.leavesRoom }
      ?? candidates.first { isBonsai($0) && $0.isUsable }
      ?? candidates.first(where: \.isFast) ?? candidates.first(where: \.isUsable)
    var faster: LocalModelAssessment?
    var smarter: LocalModelAssessment?
    if let recommended, recommended.isFast || isBonsai(recommended) {
      if recommended.tokensPerSecond < instantTokensPerSecond {
        let eligible = candidates.filter {
          $0.isFast && $0.model.familyID != recommended.model.familyID
            && $0.tokensPerSecond >= recommended.tokensPerSecond * fasterSpeedup
        }
        faster = eligible.first(where: isBonsai) ?? eligible.first
      }
      // A 3-bit Recommended may also be outranked by a 4-bit size of its own family.
      var smarterCandidates = candidates
      if LocalQuantization.qualityFactor(recommended.model.quantization) < fourBitQualityFactor,
         let ownFourBit = smallestUsableFourBit(in: families[recommended.model.familyID] ?? []) {
        smarterCandidates = (smarterCandidates + [ownFourBit]).sorted(by: qualityOrder)
      }
      // Above a Bonsai, a family whose fast size ranks lower can still offer a slower 4-bit size.
      if isBonsai(recommended) {
        smarterCandidates = (smarterCandidates + grouped.compactMap { smallestUsableFourBit(in: $0) }).sorted(by: qualityOrder)
      }
      // Above a Bonsai Recommended, any family that ranks higher and is slower keeps a role.
      smarter = smarterCandidates.first {
        $0.isUsable && $0.model.rankedQualityScore > recommended.model.rankedQualityScore
          && (isBonsai(recommended) ? $0.tokensPerSecond < recommended.tokensPerSecond : !$0.isFast)
      }
    }
    var recommendations = LocalModelRecommendations(assessments: assessments, recommended: recommended,
                                                    faster: faster, smarter: smarter, allFamilies: allFamilies)
    if assessments.contains(where: { $0.fit == .disk }) {
      var roomy = hardware
      roomy.availableDiskBytes = .max
      let best = select(manifest: manifest, hardware: roomy, measurements: measurements, installedIDs: installedIDs,
                        contextSizes: contextSizes, keptBytes: keptBytes).recommended
      if let best, assessments.first(where: { $0.id == best.id })?.fit == .disk {
        recommendations.needsDisk = best
        recommendations.missingDisk = requiredDisk(download: best.downloadByteCount) - hardware.availableDiskBytes
      }
    }
    return recommendations
  }

  /// Ranked quality (the family's score after the quantization factor), then speed.
  static func qualityOrder(_ lhs: LocalModelAssessment, _ rhs: LocalModelAssessment) -> Bool {
    if lhs.model.rankedQualityScore != rhs.model.rankedQualityScore {
      return lhs.model.rankedQualityScore > rhs.model.rankedQualityScore
    }
    if lhs.tokensPerSecond != rhs.tokensPerSecond { return lhs.tokensPerSecond > rhs.tokensPerSecond }
    return lhs.id < rhs.id
  }

  /// The free space an install or an update needs, for everything that asks.
  static func requiredDisk(download: Int64) -> Int64 { download + 2 * LocalHardwareProfile.gib }

  static func assess(
    _ model: LocalModelDescriptor, hardware: LocalHardwareProfile,
    measurements: [LocalModelBenchmark] = [], installed: Bool = false, contextSize: Int? = nil,
    keptBytes: Int64 = 0
  ) -> LocalModelAssessment {
    let usable = measurements.filter { $0.isApplicable(to: hardware) }
    // A run counts only at the window the model runs at here (F35), the package's when not given.
    let exact = usable.filter { $0.modelChecksum == model.checksumSHA256
      && $0.contextSize == (contextSize ?? model.recommendedContextSize) }.max { $0.recordedAt < $1.recordedAt }
    let estimate = estimate(model, hardware: hardware,
      calibration: measurements.filter { $0.isApplicableForCalibration(to: hardware) })
    let speed = exact?.metrics.generationTokensPerSecond ?? estimate.speed
    let ttft = exact?.metrics.timeToFirstToken ?? estimate.ttft
    let runtimeMemory = max(model.estimatedRuntimeMemory, exact?.metrics.peakMemoryBytes ?? 0)
    let comfortable = runtimeMemory <= hardware.inferenceMemoryBudget * 4 / 5
      && hardware.physicalMemory >= model.recommendedMemory
    func result(_ fit: LocalModelFit, _ reason: String) -> LocalModelAssessment {
      LocalModelAssessment(model: model, fit: fit, reason: reason, tokensPerSecond: speed,
                           timeToFirstToken: ttft, isMeasured: exact != nil,
                           downloadByteCount: model.downloadByteCount - (installed ? 0 : keptBytes),
                           leavesRoom: comfortable)
    }
    guard model.supportsVision, (try? model.validate()) != nil, LocalModelCompatibility.supports(model) else {
      return result(.unsupported, "Requires an unsupported architecture, chat format, context, or llama.cpp build.")
    }
    // The bridge uses GPU offload when Metal exists. Discrete GPU memory needs
    // a separately validated policy; do not assume it is unified CPU memory.
    guard !hardware.hasMetal || (hardware.isAppleSilicon && hardware.hasUnifiedMemory) else {
      return result(.unsupported, "This catalog currently supports Apple unified-memory Metal or CPU inference.")
    }
    if hardware.hasMetal, let bufferLimit = hardware.metalMaximumBufferLength,
       model.largestTensorBytes > bufferLimit {
      return result(.unsupported, "This model requires larger Metal buffers than this Mac supports.")
    }
    // Installing moves the verified download, so it needs no room for a copy. What is here
    // already (`keptBytes`) is on the disk.
    guard installed || hardware.availableDiskBytes >= requiredDisk(download: model.downloadByteCount - keptBytes) else {
      return result(.disk, "Needs room for the download and 2 GB of free space.")
    }
    guard hardware.physicalMemory >= model.minimumMemory,
          runtimeMemory <= hardware.inferenceMemoryBudget else {
      return result(.memory, "Does not leave enough memory for macOS and other apps.")
    }
    if speed < 8 || ttft > 5 { return result(.slow, "Fits in memory, but replies may take longer.") }
    return result(comfortable ? .excellent : .good, "Fits with memory reserved for macOS.")
  }

  static let denseEfficiency = 0.75
  static let mixtureEfficiency = 0.45
  static let promptFactor = 1.3

  /// GB/s: the measured bandwidth when present (measured in the current power
  /// mode); otherwise a conservative prior from CPU resources, never chip names.
  static func bandwidth(for hardware: LocalHardwareProfile) -> Double {
    if let measured = hardware.measuredBandwidth { return measured }
    let cores = Double(max(1, min(hardware.performanceCPUCount, hardware.cpuCount)))
    let prior = hardware.hasMetal ? min(100, 18 + 5 * cores) : min(16, 2 * cores)
    return hardware.lowPowerMode ? prior * 0.65 : prior
  }

  /// The latest benchmark of the same kind (dense or mixture-of-experts, ternary or not),
  /// preferring the same architecture. Pass only calibration-applicable runs.
  static func calibration(for model: LocalModelDescriptor, from benchmarks: [LocalModelBenchmark]) -> LocalModelBenchmark? {
    let ternary = model.resolvedProfile?.isTernary ?? false
    let kind = benchmarks.filter {
      $0.calibrationIsMixtureOfExperts == model.isMixtureOfExperts && ($0.calibrationProfile?.isTernary ?? false) == ternary
    }
    func latest(_ runs: [LocalModelBenchmark]) -> LocalModelBenchmark? { runs.max { $0.recordedAt < $1.recordedAt } }
    return latest(kind.filter { $0.architecture == model.architecture }) ?? latest(kind)
  }

  /// Decode is memory-bound: bandwidth × efficiency ÷ active weight bytes. Ternary weights also
  /// take time to unpack, so those models go by their measured pace. A benchmark on this Mac
  /// replaces the starting efficiency or pace, and the prompt factor.
  static func estimate(_ model: LocalModelDescriptor, hardware: LocalHardwareProfile,
                       calibration benchmarks: [LocalModelBenchmark]) -> (speed: Double, ttft: Double) {
    let bandwidth = bandwidth(for: hardware)
    let parameters = model.resolvedActiveParameterBillions
    let pace = model.resolvedProfile?.ternaryPace
    var decode: Double
    if let pace {
      decode = bandwidth * pace / parameters
    } else {
      let efficiency = model.isMixtureOfExperts ? mixtureEfficiency : denseEfficiency
      decode = bandwidth * 1e9 * efficiency / model.activeWeightBytes
    }
    var factor = promptFactor
    if let run = calibration(for: model, from: benchmarks) {
      let measured = run.metrics.generationTokensPerSecond
      if let pace, let runPace = run.calibrationProfile?.ternaryPace {
        // How this Mac compares with the one the paces are from. It goes by parameters because a
        // model's packings hold the same weights and run about as fast, in files of different sizes.
        decode = measured * run.calibrationActiveParameterBillions / runPace * pace / parameters
      } else {
        decode = measured * run.calibrationActiveWeightBytes / model.activeWeightBytes
      }
      // A short benchmark prompt understates prompt speed, so a run may only
      // raise the prior; an exact measurement of the package still wins.
      factor = max(promptFactor,
                   run.metrics.promptTokensPerSecond * run.calibrationActiveParameterBillions / (bandwidth * 7))
    }
    let prompt = factor * bandwidth * 7 / parameters
    return (decode, 256 / max(1, prompt) + 1 / max(0.1, decode))
  }
}
