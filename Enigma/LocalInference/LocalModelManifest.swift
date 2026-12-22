import CryptoKit
import Foundation
import Synchronization

struct LocalModelDescriptor: Codable, Sendable, Equatable, Identifiable {
  let id: String
  let displayName: String
  let downloadURL: URL
  let expectedByteCount: Int64
  let license: String
  let checksumSHA256: String
  let revision: String
  let quantization: String
  let architecture: String
  let chatTemplate: String
  let minimumLlamaBuild: Int
  let estimatedRuntimeMemory: Int64
  let largestTensorBytes: Int64
  let recommendedContextSize: Int
  let qualityScore: Double
  let performanceClass: String
  let parameterBillions: Double
  let minimumMemory: Int64
  let recommendedMemory: Int64
  // Optional for decoding existing text-only installations and old signed catalogs.
  var projector: VerifiedModelArtifact? = nil
  var runtimeBuild: Int? = nil
  var publisher: String? = nil
  var modelSummary: String? = nil
  var inferenceProfile: LocalMultimodalProfile? = nil
  var advertisedMemoryRange: String? = nil
  var modelSupportsAudio: Bool? = nil
  /// Parameters read per token; nil in records saved before 0.11, meaning dense.
  var activeParameterBillions: Double? = nil
  /// The GGUF's `<arch>.context_length` (F35); nil in records and catalogues saved before it.
  var trainedContextLength: Int? = nil
  /// F27: the family was reviewed as reliable enough to change files and send messages. Nil
  /// (catalogues from before it) means blocked.
  var allowsSensitiveTools: Bool? = nil

  var summary: String {
    modelSummary ?? (supportsVision ? "A local model for general text answers and screenshot understanding."
      : "A legacy text-only model for chat and OCR text; direct image input is unsupported.")
  }
  var maker: String { publisher ?? (architecture == "qwen3vl" ? "Alibaba / Qwen" : "Imported model") }
  var resolvedProfile: LocalMultimodalProfile? {
    inferenceProfile ?? LocalMultimodalProfile.legacyQwen(parameters: parameterBillions)
  }
  /// Packages of one family share a name and differ only in quantization.
  var familyID: String { displayName }
  var resolvedActiveParameterBillions: Double { activeParameterBillions ?? parameterBillions }
  var isMixtureOfExperts: Bool { resolvedProfile?.isMixtureOfExperts ?? false }
  var supportsNativeTools: Bool { resolvedProfile?.nativeTools ?? false }
  /// Bytes read for each generated token: the whole file for a dense model,
  /// the active experts' share for a mixture-of-experts model.
  var activeWeightBytes: Double {
    Double(expectedByteCount) * resolvedActiveParameterBillions / parameterBillions
  }

  /// Memory estimates guide recommendations, but users may intentionally install
  /// any compatible package after seeing its warning. Artifact and runtime
  /// validation remain required; this does not admit an unsupported architecture.
  var permitsMemoryOverride: Bool {
    supportsVision && LocalModelCompatibility.supports(self) && (try? validate()) != nil
  }

  var downloadByteCount: Int64 {
    expectedByteCount + (projector?.expectedByteCount ?? 0)
      + (projector == nil ? 0 : LocalVisionRuntime.bundled.archive.expectedByteCount)
  }

  var packageRevision: String {
    "\(revision):\(checksumSHA256):\(projector?.checksumSHA256 ?? "text"):\(runtimeBuild ?? 5046)"
  }

  func requiresUpdate(_ installed: LocalModel) -> Bool {
    installed.id == id && (installed.catalogDescriptor?.packageRevision != packageRevision
      || installed.catalogDescriptor?.expectedByteCount != expectedByteCount
      || installed.catalogDescriptor?.projector?.expectedByteCount != projector?.expectedByteCount
      || (supportsVision && (installed.visionConfiguration?.packageRevision != packageRevision
        || installed.visionConfiguration?.contextWindow != recommendedContextSize
        || !FileManager.default.isExecutableFile(atPath: installed.visionConfiguration?.serverExecutableURL.path ?? ""))))
  }

  var visionDescriptor: LocalVisionModelDescriptor? {
    guard let projector else { return nil }
    return LocalVisionModelDescriptor(id: id, displayName: displayName,
      summary: summary,
      model: VerifiedModelArtifact(url: downloadURL, expectedByteCount: expectedByteCount, checksumSHA256: checksumSHA256),
      projector: projector, estimatedRuntimeMemory: estimatedRuntimeMemory)
  }

  func validate() throws {
    let components = downloadURL.pathComponents
    guard !id.isEmpty, id.count <= 160, !displayName.isEmpty,
          downloadURL.scheme == "https", downloadURL.host == "huggingface.co",
          downloadURL.user == nil, downloadURL.password == nil, downloadURL.port == nil,
          downloadURL.pathExtension == "gguf", components.count == 6,
          components[3] == "resolve", components[4] == revision,
          revision.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil,
          expectedByteCount > 0, expectedByteCount <= 1_000_000_000_000,
          checksumSHA256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
          !license.isEmpty, !quantization.isEmpty, !architecture.isEmpty, !chatTemplate.isEmpty,
          minimumLlamaBuild > 0, estimatedRuntimeMemory > expectedByteCount,
          estimatedRuntimeMemory <= 2_000_000_000_000,
          largestTensorBytes > 0, largestTensorBytes <= estimatedRuntimeMemory,
          (256...131_072).contains(recommendedContextSize),
          qualityScore.isFinite, (0...100).contains(qualityScore),
          !performanceClass.isEmpty, parameterBillions.isFinite, parameterBillions > 0,
          publisher.map({ !$0.isEmpty && $0.count <= 100 }) ?? true,
          modelSummary.map({ !$0.isEmpty && $0.count <= 300 && !$0.contains("\n") }) ?? true,
          minimumMemory >= estimatedRuntimeMemory, recommendedMemory >= minimumMemory,
          activeParameterBillions.map({ $0.isFinite && $0 > 0 && $0 <= parameterBillions }) ?? true,
          trainedContextLength.map({ (recommendedContextSize...16_777_216).contains($0) }) ?? true else {
      throw LocalModelCatalogError.invalidManifest(id)
    }
    if let projector {
      try visionDescriptor!.validate()
      guard runtimeBuild == LocalVisionRuntime.build,
            let profile = resolvedProfile,
            estimatedRuntimeMemory >= profile.memory(weights: expectedByteCount,
              projector: projector.expectedByteCount, context: recommendedContextSize) else {
        throw LocalModelCatalogError.invalidManifest(id)
      }
    } else if runtimeBuild != nil { throw LocalModelCatalogError.invalidManifest(id) }
  }
  static func multimodalMemory(weights: Int64, projector: Int64, parameters: Double, context: Int) -> Int64 {
    // Qwen3-VL dense: 36 layers (4/8B), 64 (32B), 8 KV heads, 128 head dim.
    // Full F16 K + V cache; 20% weight overhead plus 2 GiB for vision/compute/runtime.
    let layers: Int64 = parameters > 8 ? 64 : 36
    let kv = layers * 8 * 128 * 4 * Int64(context)
    return Int64(Double(weights + projector) * 1.2) + kv + 2 * LocalHardwareProfile.gib
  }
}

struct LocalModelManifest: Codable, Sendable, Equatable {
  let version: Int
  let models: [LocalModelDescriptor]

  func validate() throws {
    guard version > 0, !models.isEmpty, models.count <= 200,
          Set(models.map(\.id)).count == models.count,
          Set(models.map(\.checksumSHA256)).count == models.count else {
      throw LocalModelCatalogError.invalidManifest("catalog")
    }
    try models.forEach { try $0.validate() }
  }

  static let bundled = LocalModelManifest(version: 9, models: BundledLocalModels.models)
}

struct ModelDownloadProgress: Sendable, Equatable {
  enum Phase: Sendable, Equatable { case downloading, waitingForNetwork, verifying }

  let receivedByteCount: Int64
  let expectedByteCount: Int64
  /// In every update, because a slow reader sees only the newest.
  var phase = Phase.downloading

  var fractionCompleted: Double {
    guard expectedByteCount > 0 else { return 0 }
    return min(1, Double(receivedByteCount) / Double(expectedByteCount))
  }
}

enum LocalModelCatalogError: LocalizedError, Equatable {
  case invalidManifest(String)
  case unexpectedDownloadSize(expected: Int64, actual: Int64)
  case checksumMismatch
  case invalidResponse
  /// The server, or something between, can't send the rest of a file.
  case resumeRefused

  var errorDescription: String? {
    switch self {
    case .invalidManifest(let id):
      "The model manifest entry \(id) is invalid."
    case .unexpectedDownloadSize:
      "The downloaded model size did not match the manifest."
    case .checksumMismatch:
      "The downloaded model checksum did not match the manifest."
    case .invalidResponse, .resumeRefused:
      "The model server returned an invalid response."
    }
  }
}

struct LocalModelCatalog: Sendable {
  private let installationStore: LocalModelInstallationStore
  private let session: URLSession
  private let detectHardware: @Sendable (URL) -> LocalHardwareProfile
  private let availableDisk: @Sendable (URL) -> Int64
  private let transferPolicy: ArtifactTransferPolicy
  private let activity: DownloadActivity

  init(
    installationStore: LocalModelInstallationStore,
    session: URLSession = .shared,
    detectHardware: @escaping @Sendable (URL) -> LocalHardwareProfile = LocalHardwareProfile.detect,
    availableDisk: @escaping @Sendable (URL) -> Int64 = LocalHardwareProfile.availableDisk,
    transferPolicy: ArtifactTransferPolicy = .models,
    activity: DownloadActivity = .system
  ) {
    self.installationStore = installationStore
    self.session = session
    self.detectHardware = detectHardware
    self.availableDisk = availableDisk
    self.transferPolicy = transferPolicy
    self.activity = activity
  }

  func download(
    _ descriptor: LocalModelDescriptor,
    runtime: LocalVisionRuntime = .bundled,
    beforeCommit: @escaping @Sendable () async throws -> Void = {},
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void
  ) async throws -> LocalModel {
    try descriptor.validate()
    guard descriptor.supportsVision else {
      throw LocalInferenceError.bridgeFailure("Choose a recommended model that supports text and images. Existing text-only files remain available.")
    }
    let directory = installationStore.modelsDirectoryURL
    let assessment = LocalModelSelector.assess(descriptor, hardware: detectHardware(directory),
                                               keptBytes: installationStore.bytesOnHand(for: [descriptor])[descriptor.id] ?? 0)
    guard assessment.canInstall else { throw LocalInferenceError.bridgeFailure(assessment.reason) }
    return try await downloadVision(descriptor.visionDescriptor!, runtime: runtime, catalogDescriptor: descriptor,
                                    beforeCommit: beforeCommit, progress: progress)
  }

  func downloadVision(
    _ descriptor: LocalVisionModelDescriptor,
    runtime: LocalVisionRuntime = .bundled,
    catalogDescriptor: LocalModelDescriptor? = nil,
    beforeCommit: @escaping @Sendable () async throws -> Void = {},
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void
  ) async throws -> LocalModel {
    try descriptor.validate()
    try runtime.validate()
    let directory = installationStore.modelsDirectoryURL
    let hardware = detectHardware(directory)
    guard hardware.inferenceMemoryBudget >= descriptor.estimatedRuntimeMemory
      || catalogDescriptor?.permitsMemoryOverride == true else {
      throw LocalInferenceError.bridgeFailure("This model does not leave enough memory for macOS, image processing and context. Review Settings → On this Mac for a suitable package.")
    }
    // Downloading, verifying and installing must not be interrupted by idle sleep.
    let endActivity = activity.begin("Downloading the local model \(descriptor.displayName)")
    defer { endActivity() }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let staging = directory.appending(path: LocalModelInstallationStore.stagingPrefix + UUID().uuidString, directoryHint: .isDirectory)
    let runtimeDirectory = directory.appending(path: "vision-runtime-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    // Held until this returns; the system drops it if Enigma quits or crashes, and the next
    // launch then removes the folder.
    let stagingLock = FileLock(staging)
    defer { stagingLock?.release() }
    FileManager.default.excludeFromBackup(staging)
    var partials: [PartialDownload] = []
    // Cleanup is explicit rather than a throwing call in `defer`, so a failed
    // removal of a directory that was never created can never stand in for
    // the error that ended the download.
    do {
      let files = [staging.appending(path: "model.gguf"), staging.appending(path: "mmproj.gguf")]
      for (artifact, file) in zip([descriptor.model, descriptor.projector], files)
      where try await !reuse(artifact, as: file, progress: progress) {
        partials.append(PartialDownload(artifact, in: directory, staging: staging, destination: file))
      }
      let total = partials.reduce(runtime.archive.expectedByteCount) { $0 + $1.artifact.expectedByteCount }
      // What an earlier attempt left is already on the disk.
      let kept = partials.reduce(0) { $0 + PartialDownload.byteCount(of: $1.artifact, in: directory) }
      guard availableDisk(directory) >= LocalModelSelector.requiredDisk(download: total - kept) else {
        throw LocalInferenceError.bridgeFailure("Free more disk space before downloading this image model.")
      }
      let installed = try await installPackage(descriptor, runtime: runtime, catalogDescriptor: catalogDescriptor,
        files: files, partials: partials, staging: staging, runtimeDirectory: runtimeDirectory, total: total,
        beforeCommit: beforeCommit, progress: progress)
      FileManager.default.removeItemIfPresent(at: staging)
      return installed
    } catch {
      // A part that came wrong is gone already. Whatever else failed, the rest is still good.
      partials.forEach { $0.finish(keeps: !Task.isCancelled && !(error is CancellationError)) }
      FileManager.default.removeItemIfPresent(at: staging)
      FileManager.default.removeItemIfPresent(at: runtimeDirectory)
      throw error
    }
  }

  /// Whether an installed package has this file already, now copied to `file` and checked as a
  /// download would be. An update then fetches only what changed.
  private func reuse(_ artifact: VerifiedModelArtifact, as file: URL,
                     progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> Bool {
    guard let installed = installationStore.installedFile(matching: artifact) else { return false }
    await progress(ModelDownloadProgress(receivedByteCount: 0, expectedByteCount: artifact.expectedByteCount, phase: .verifying))
    do {
      // On APFS a copy takes no time and no space.
      try FileManager.default.copyItem(at: installed, to: file)
      if try VerifiedModelArtifact.sha256(of: file).caseInsensitiveCompare(artifact.checksumSHA256) == .orderedSame { return true }
    } catch {
      try Task.checkCancellation()
    }
    // Missing, unreadable or damaged: it is downloaded instead.
    FileManager.default.removeItemIfPresent(at: file)
    return false
  }

  private func installPackage(
    _ descriptor: LocalVisionModelDescriptor, runtime: LocalVisionRuntime, catalogDescriptor: LocalModelDescriptor?,
    files: [URL], partials: [PartialDownload], staging: URL, runtimeDirectory: URL, total: Int64,
    beforeCommit: @escaping @Sendable () async throws -> Void,
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void
  ) async throws -> LocalModel {
    let directory = installationStore.modelsDirectoryURL
    @Sendable func report(_ update: ModelDownloadProgress, after completed: Int64) async {
      await progress(ModelDownloadProgress(receivedByteCount: completed + update.receivedByteCount,
                                           expectedByteCount: total, phase: update.phase))
    }
    // The runtime is the smallest part and the only one that has to start on this Mac, so a
    // problem with it shows before the gigabytes.
    let archive = staging.appending(path: "runtime.tar.gz")
    try await runtime.archive.download(to: archive, part: "runtime", session: session, policy: transferPolicy) {
      await report($0, after: 0)
    }
    try Task.checkCancellation()
    let stagedRuntime = staging.appending(path: "runtime", directoryHint: .isDirectory)
    let stagedServer = try await runtime.install(archive: archive, staging: staging, destination: stagedRuntime)
    var completed = runtime.archive.expectedByteCount
    for partial in partials {
      let offset = completed, part = partial.artifact == descriptor.model ? "model" : "projector"
      try await partial.download(part: part, session: session, policy: transferPolicy) { await report($0, after: offset) }
      completed += partial.artifact.expectedByteCount
    }
    try Task.checkCancellation()
    // Everything is on the disk now, and installing only moves it. This is room for macOS.
    guard availableDisk(directory) >= LocalHardwareProfile.gib else {
      throw LocalInferenceError.bridgeFailure("Free disk space changed during the download. Free some space and try again.")
    }
    // The install below is the commit point and may select the new model.
    try await beforeCommit()
    try Task.checkCancellation()
    // Only now, so quitting during that wait leaves nothing outside the staging folder.
    try FileManager.default.moveItem(at: stagedRuntime, to: runtimeDirectory)
    let server = runtimeDirectory.appending(path: String(stagedServer.path.dropFirst(stagedRuntime.path.count + 1)))
    do {
      for partial in partials { try partial.move() }
      return try installationStore.install(LocalModel(id: descriptor.id, displayName: descriptor.displayName,
        fileURL: files[0], catalogDescriptor: catalogDescriptor,
        visionConfiguration: LocalVisionConfiguration(projectorURL: files[1],
          serverExecutableURL: server, contextWindow: catalogDescriptor?.recommendedContextSize ?? 8192,
          managedRuntimeDirectory: runtimeDirectory, packageRevision: catalogDescriptor?.packageRevision ?? descriptor.packageRevision)), movesFiles: true)
    } catch {
      // The files are whole, so another try needs only to install them.
      for partial in partials { partial.moveBack() }
      throw error
    }
  }
}

/// A `flock` on a file or folder, which the system drops when its owner quits or crashes. It tells
/// a download in progress, in this or another copy of Enigma, from one that was left behind.
final class FileLock: @unchecked Sendable {
  private let descriptor: Mutex<Int32?>

  /// Nil when another owner holds it, or the item can't be opened. `creating` makes a missing file.
  init?(_ url: URL, creating: Bool = false) {
    let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | (creating ? O_CREAT : 0), 0o600)
    guard descriptor >= 0 else { return nil }
    var info = stat()
    // An item removed between opening and locking is no longer the one with this name.
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0, fstat(descriptor, &info) == 0, info.st_nlink > 0 else {
      close(descriptor)
      return nil
    }
    self.descriptor = Mutex(descriptor)
  }

  deinit { release() }

  func release() {
    descriptor.withLock { open in
      if let descriptor = open { close(descriptor) }
      open = nil
    }
  }
}

/// A model file while it downloads. It stays for a week if the network or Enigma stops first, so
/// installing the same model again goes on from there; its name is the checksum it must have.
struct PartialDownload: Sendable {
  static let prefix = ".partial-"
  static let lifetime: TimeInterval = 7 * 24 * 60 * 60

  let artifact: VerifiedModelArtifact
  private let url: URL
  private let destination: URL
  private let lock: FileLock?

  /// `destination` is the name in the staging folder that a whole file is installed from.
  init(_ artifact: VerifiedModelArtifact, in directory: URL, staging: URL, destination: URL) {
    self.artifact = artifact
    self.destination = destination
    let kept = Self.url(of: artifact, in: directory)
    // The lock is on the file, not its name, so from here on it is only ever changed in place.
    lock = FileLock(kept, creating: true)
    // Another copy of Enigma is downloading the same file, so this one goes with its staging folder.
    url = lock == nil ? staging.appending(path: UUID().uuidString) : kept
    FileManager.default.excludeFromBackup(url)
  }

  private static func url(of artifact: VerifiedModelArtifact, in directory: URL) -> URL {
    directory.appending(path: prefix + artifact.checksumSHA256)
  }

  static func byteCount(of artifact: VerifiedModelArtifact, in directory: URL) -> Int64 {
    min(artifact.expectedByteCount, FileManager.default.byteCount(atPath: url(of: artifact, in: directory).path))
  }

  /// Whether a transfer's own error means its bytes are wrong, or that they filled the disk.
  private static func isDiscarded(after error: Error) -> Bool {
    switch error as? LocalModelCatalogError {
    case .checksumMismatch: return true
    case .unexpectedDownloadSize(let expected, let actual): return actual > expected
    default: break
    }
    let error = error as NSError
    return error.domain == NSCocoaErrorDomain && error.code == CocoaError.fileWriteOutOfSpace.rawValue
      || error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC)
  }

  func download(part: String, session: URLSession, policy: ArtifactTransferPolicy,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws {
    let hadBytes = FileManager.default.byteCount(atPath: url.path) > 0
    func transfer() async throws {
      try await artifact.download(to: url, part: part, resumesFile: true, session: session, policy: policy, progress: progress)
    }
    do {
      do { try await transfer() }
      catch let error as LocalModelCatalogError where error == .resumeRefused || error == .checksumMismatch && hadBytes {
        // It can't go on, or was damaged when Enigma stopped: once from the start before that's a
        // failure, or every install after it would meet the same.
        try empty()
        try await transfer()
      }
    } catch {
      if Self.isDiscarded(after: error) { try? empty() }
      throw error
    }
  }

  private func empty() throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: 0)
  }

  func move() throws { try FileManager.default.moveItem(at: url, to: destination) }
  func moveBack() { try? FileManager.default.moveItem(at: destination, to: url) }

  /// Ends a failed install, keeping the file only if it `keeps` anything.
  func finish(keeps: Bool) {
    if !keeps || FileManager.default.byteCount(atPath: url.path) == 0 { FileManager.default.removeItemIfPresent(at: url) }
    lock?.release()
  }
}

/// The same bounded, checksum-verified transfer is used for text models and
/// every part of a vision download. Callers own staging and atomic installation.
struct VerifiedModelArtifact: Codable, Sendable, Equatable {
  let url: URL
  let expectedByteCount: Int64
  let checksumSHA256: String

  func validate() throws {
    guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
          expectedByteCount > 0, expectedByteCount <= 1_000_000_000_000,
          checksumSHA256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
      throw LocalModelCatalogError.invalidManifest("download")
    }
  }

  /// Downloads to `temporaryURL`, resuming after transient network failures,
  /// then verifies the size and SHA-256. A failed transfer leaves no file behind, unless it
  /// `resumesFile`, whose owner decides whether it can go on later from what is there.
  func download(to temporaryURL: URL, part: String = "file", resumesFile: Bool = false,
                session: URLSession, policy: ArtifactTransferPolicy = .standard,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws {
    try validate()
    try Task.checkCancellation()
    // Only the newest update is kept, so a slow consumer never builds a backlog
    // and finishing waits for at most one pending update.
    let updates = AsyncStream<ModelDownloadProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let reporter = Task {
      for await update in updates.stream { await progress(update) }
    }
    do {
      try await ResumableArtifactTransfer(url: url, expectedByteCount: expectedByteCount,
        destination: temporaryURL, part: part, resumesFile: resumesFile, policy: policy,
        updates: updates.continuation).run(session: session)
      let size = FileManager.default.byteCount(atPath: temporaryURL.path)
      guard size == expectedByteCount else {
        throw LocalModelCatalogError.unexpectedDownloadSize(expected: expectedByteCount, actual: size)
      }
      updates.continuation.yield(ModelDownloadProgress(receivedByteCount: size, expectedByteCount: expectedByteCount,
                                                       phase: .verifying))
      updates.continuation.finish()
      await reporter.value
      try Task.checkCancellation()
      let started = policy.now()
      let matches = try Self.sha256(of: temporaryURL).caseInsensitiveCompare(checksumSHA256) == .orderedSame
      policy.log("Check of the \(part): \(matches ? "matches" : "doesn't match") after "
                 + String(format: "%.1f s", started.duration(to: policy.now()) / .seconds(1)))
      guard matches else { throw LocalModelCatalogError.checksumMismatch }
    } catch {
      updates.continuation.finish()
      await reporter.value
      if !resumesFile { FileManager.default.removeItemIfPresent(at: temporaryURL) }
      throw error
    }
  }

  static func sha256(of fileURL: URL) throws -> String {
    let fileHandle = try FileHandle(forReadingFrom: fileURL)
    defer { try? fileHandle.close() }
    var hash = SHA256()
    while true {
      try Task.checkCancellation()
      // Without a pool, every chunk stays in memory until the end: the size of the whole model.
      let isAtEnd = try autoreleasepool {
        let data = try fileHandle.read(upToCount: 1_048_576) ?? Data()
        hash.update(data: data)
        return data.isEmpty
      }
      if isAtEnd { break }
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }
}

struct LocalVisionModelDescriptor: Sendable, Equatable, Identifiable {
  let id: String
  let displayName: String
  let summary: String
  let model: VerifiedModelArtifact
  let projector: VerifiedModelArtifact
  let estimatedRuntimeMemory: Int64
  var downloadByteCount: Int64 {
    model.expectedByteCount + projector.expectedByteCount + LocalVisionRuntime.bundled.archive.expectedByteCount
  }
  var modelCardURL: URL { model.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

  var packageRevision: String { model.url.deletingLastPathComponent().lastPathComponent }

  func requiresUpdate(_ installed: LocalModel) -> Bool {
    guard installed.id == id, let configuration = installed.visionConfiguration else { return false }
    if let revision = configuration.packageRevision { return revision != packageRevision }
    return true
  }

  func validate() throws {
    try model.validate()
    try projector.validate()
    guard !id.isEmpty, !displayName.isEmpty, estimatedRuntimeMemory > model.expectedByteCount + projector.expectedByteCount,
          model.url != projector.url else { throw LocalModelCatalogError.invalidManifest(id) }
    for artifact in [model, projector] {
      try artifact.validate()
      let path = artifact.url.pathComponents
      guard artifact.url.host == "huggingface.co", (path.count == 6 || (path.count == 7 && path[5] == "vision")), ["ggml-org", "Qwen", "google", "mistralai", "openbmb", "unsloth", "bartowski", "prism-ml"].contains(path[1]),
            path[3] == "resolve", path[4].range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil,
            artifact.url.pathExtension == "gguf",
            Array(path.prefix(5)) == Array(model.url.pathComponents.prefix(5)) else {
        throw LocalModelCatalogError.invalidManifest(id)
      }
    }
  }

  // Internal package adapter; the ordinary catalog is the only recommendation source.
  static var bundled: [LocalVisionModelDescriptor] { BundledLocalModels.models.compactMap(\.visionDescriptor) }
}
