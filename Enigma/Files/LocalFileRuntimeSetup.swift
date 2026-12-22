import Foundation
import SwiftUI

enum LocalFileRuntimeSetup {
  static var directory: URL {
    EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight/File Tools", directoryHint: .isDirectory)
  }
  static var executable: URL { directory.appending(path: LocalVisionRuntime.directoryName + "/llama-server") }

  /// File tools installed by an earlier Enigma, which work until Install replaces them.
  static func olderExecutables(in directory: URL) -> [String] {
    builds(in: directory).filter { $0 != LocalVisionRuntime.directoryName }
      .map { directory.appending(path: $0 + "/llama-server").path }
  }

  private static func builds(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
      .filter { $0.wholeMatch(of: /llama-(prism-)?b[0-9]+(-[0-9a-f]+)?/) != nil }
  }

  static func install(in directory: URL = directory, runtime: LocalVisionRuntime = .bundled,
                      session: URLSession = .shared, activity: DownloadActivity = .system,
                      progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws {
    let executable = directory.appending(path: LocalVisionRuntime.directoryName + "/llama-server")
    if FileManager.default.isExecutableFile(atPath: executable.path) { return }
    try runtime.validate()
    let endActivity = activity.begin("Installing the file-tools runtime")
    defer { endActivity() }
    let staging = directory.deletingLastPathComponent().appending(path: ".file-tools-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { FileManager.default.removeItemIfPresent(at: staging) }
    let archive = staging.appendingPathComponent("runtime.tar.gz")
    try await runtime.archive.download(to: archive, part: "file-tools runtime", session: session, progress: progress)
    // Existing verified download/extraction path; this is app setup, never an agent command.
    let tools = staging.appending(path: "tools", directoryHint: .isDirectory)
    _ = try await runtime.install(archive: archive, staging: staging, destination: tools)
    try place(tools.appending(path: LocalVisionRuntime.directoryName, directoryHint: .isDirectory), in: directory)
  }

  /// Moves a build's folder in beside any other build, then removes the others.
  static func place(_ build: URL, in directory: URL) throws {
    let files = FileManager.default, destination = directory.appending(path: build.lastPathComponent, directoryHint: .isDirectory)
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    // One with no server in it is left from an install that never finished.
    files.removeItemIfPresent(at: destination)
    try files.moveItem(at: build, to: destination)
    for name in builds(in: directory) where name != build.lastPathComponent {
      files.removeItemIfPresent(at: directory.appending(path: name))
    }
  }
}

/// Installs the engine that runs imported models once, with progress and cancellation. The app owns it, so
/// leaving the page doesn't stop it.
@MainActor
final class LocalFileToolsInstallation: ObservableObject {
  static let shared = LocalFileToolsInstallation()
  typealias Install = @Sendable (@escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> Void

  @Published private(set) var isInstalling = false
  @Published private(set) var progress: Double = 0
  @Published private(set) var error: String?
  @Published private(set) var didInstall = false
  /// The model last checked and what it was found to have.
  @Published private var checked: (model: LocalModel?, isReady: Bool)?
  private var task: Task<Void, Never>?
  private let install: Install

  init(install: @escaping Install = { try await LocalFileRuntimeSetup.install(progress: $0) }) {
    self.install = install
  }

  /// Ready once installed here, or when the model already has a runtime. Nil until `check` has looked.
  func isReady(for model: LocalModel?) -> Bool? {
    if didInstall { return true }
    guard let checked, checked.model == model else { return nil }
    return checked.isReady
  }

  /// Looks on the disk, away from the window.
  func check(_ model: LocalModel?) async {
    let isReady = await Task.detached { model.map { LocalFileRuntime.hasOwnRuntime(for: $0) } ?? false }.value
    guard !Task.isCancelled else { return }
    checked = (model, isReady)
  }

  func start() {
    guard !isInstalling else { return }
    isInstalling = true
    progress = 0
    error = nil
    task = Task { @MainActor in
      defer { isInstalling = false; task = nil }
      do {
        try await install { update in
          await MainActor.run {
            self.progress = Double(update.receivedByteCount) / Double(max(1, update.expectedByteCount))
          }
        }
        didInstall = true
      } catch is CancellationError { }
      catch { self.error = error.localizedDescription }
    }
  }

  func cancel() { task?.cancel() }
}

extension LocalFileToolsInstallation {
  static let name = "The engine for imported models"
  static let readyText = "Ready · Imported models can chat and analyze files."
  static let installText = "Runs models you import, in chat and with files. It downloads once and sends nothing from this Mac."
  nonisolated static let neededText = "Imported models need a small engine to run. Open Settings → On this Mac → Engine for imported models → Install, or choose another model."
}
