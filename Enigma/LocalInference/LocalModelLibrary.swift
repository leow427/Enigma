import Foundation

/// The installed models: what is on this Mac, which one is selected, and how more arrive. The models
/// themselves run on `LlamaServerVisionEngine`.
actor LocalModelLibrary: LocalModelEngine {
  private let installationStore: LocalModelInstallationStore
  private let catalog: LocalModelCatalog

  init(installationStore: LocalModelInstallationStore = LocalModelInstallationStore()) {
    self.installationStore = installationStore
    catalog = LocalModelCatalog(installationStore: installationStore)
  }

  func checkLibrary() async throws { try installationStore.checkLibrary() }
  func startNewLibrary() async throws { try installationStore.startNewLibrary() }

  func install(_ model: LocalModel) async throws { _ = try installationStore.install(model) }

  func installedModel() async -> LocalModel? { installationStore.installedModel() }

  func installedModels() async -> [LocalModel] { installationStore.installedModels() }

  func selectModel(id: String) async throws { try installationStore.selectModel(id: id) }

  func deleteModel(id: String) async throws { try installationStore.deleteModel(id: id) }

  nonisolated func download(
    _ model: LocalModelDescriptor,
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void
  ) async throws -> LocalModel {
    try await download(model, beforeCommit: {}, progress: progress)
  }

  /// Downloads don't wait for the actor: the library stays readable while the package arrives.
  nonisolated func download(
    _ model: LocalModelDescriptor,
    beforeCommit: @escaping @Sendable () async throws -> Void,
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void
  ) async throws -> LocalModel {
    try await catalog.download(model, beforeCommit: beforeCommit, progress: progress)
  }
}
