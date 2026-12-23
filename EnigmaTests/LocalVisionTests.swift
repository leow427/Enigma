import AppKit
import Combine
import CryptoKit
import Darwin
import SwiftUI
import Synchronization
import XCTest
@testable import Enigma

final class LocalVisionTests: XCTestCase {
  func testOnlyAdoptedServersInEnigmasFolderAreOrphans() {
    let root = "/Users/a/Library/Application Support/AI Spotlight"
    let server = root + "/Models/vision-runtime-1/llama-prism-b12387-38ae4ab/llama-server"
    XCTAssertTrue(OrphanedServers.isOrphan(path: server, parent: 1, root: root))
    // A live Enigma's server, the user's own Homebrew server, a look-alike folder, another binary.
    XCTAssertFalse(OrphanedServers.isOrphan(path: server, parent: 4242, root: root))
    XCTAssertFalse(OrphanedServers.isOrphan(path: "/opt/homebrew/bin/llama-server", parent: 1, root: root))
    XCTAssertFalse(OrphanedServers.isOrphan(path: root + " Old/llama-server", parent: 1, root: root))
    XCTAssertFalse(OrphanedServers.isOrphan(path: root + "/Models/llama-cli", parent: 1, root: root))
  }

  func testVisionPairPersistsAndDoesNotReplaceTextSelection() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalModelInstallationStore(modelsDirectory: directory.appendingPathComponent("library"))
    let input = try fixture(in: directory)
    let text = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: input.fileURL))
    let vision = try store.install(input)
    XCTAssertEqual(store.installedModel()?.id, text.id)
    let restored = try XCTUnwrap(store.installedModels().first(where: \.supportsVision))
    XCTAssertEqual(restored, vision)
    XCTAssertNotEqual(restored.visionConfiguration?.projectorURL, input.visionConfiguration?.projectorURL)
    XCTAssertEqual(try Data(contentsOf: restored.visionConfiguration!.projectorURL), try Data(contentsOf: input.visionConfiguration!.projectorURL))
    XCTAssertTrue(restored.screenModel.canUseVision)
  }

  func testProjectorFailureRollsBackBothFilesAndPreservesSelection() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = directory.appendingPathComponent("library")
    let store = LocalModelInstallationStore(modelsDirectory: library)
    let input = try fixture(in: directory)
    let original = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: input.fileURL))
    let before = try FileManager.default.contentsOfDirectory(atPath: library.path).sorted()
    var operations = LocalModelInstallationStore.FileOperations()
    operations.copyItem = { source, destination in
      if source == input.visionConfiguration?.projectorURL { throw CocoaError(.fileWriteOutOfSpace) }
      try FileManager.default.copyItem(at: source, to: destination)
    }
    XCTAssertThrowsError(try LocalModelInstallationStore(modelsDirectory: library, fileOperations: operations).install(input))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.path).sorted(), before)
    XCTAssertEqual(store.installedModel(), original)
  }

  func testServerLaunchUsesModelAndProjectorOfflineOnLoopback() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try fixture(in: directory)
    let args = try LlamaServerVisionEngine.arguments(model: model, port: 55432, alias: "test")
    XCTAssertEqual(Array(args.prefix(4)), ["-m", model.fileURL.path, "--mmproj", model.visionConfiguration!.projectorURL.path])
    XCTAssertTrue(args.contains("--offline"))
    XCTAssertEqual(args[args.firstIndex(of: "--host")! + 1], "127.0.0.1")
    XCTAssertEqual(args[args.firstIndex(of: "--port")! + 1], "55432")
    XCTAssertEqual(args[args.firstIndex(of: "--image-max-tokens")! + 1], "4096")
    XCTAssertFalse(args.contains("--ubatch-size"))
  }

  // MARK: F35 CP2: the window chosen for this Mac

  func testServerGetsChosenCtxSize() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    var model = try fixture(in: directory)
    func ctxSize() throws -> String {
      let args = try LlamaServerVisionEngine.arguments(model: model, port: 55432, alias: "test")
      return args[try XCTUnwrap(args.firstIndex(of: "--ctx-size")) + 1]
    }
    XCTAssertEqual(try ctxSize(), "8192", "The package's window")
    model.runtimeContextWindow = 32_768
    XCTAssertEqual(try ctxSize(), "32768")
    model.runtimeContextWindow = 65_536
    XCTAssertThrowsError(try ctxSize(), "The 4,096–32,768 range still applies")
  }

  func testFileModeUsesChosenWindow() throws {
    var text = LocalModel(id: "text", displayName: "Text", fileURL: URL(fileURLWithPath: "/tmp/t.gguf"),
                          catalogDescriptor: try XCTUnwrap(LocalModelManifest.bundled.models.first))
    XCTAssertEqual(text.contextWindow, 8_192)
    text.runtimeContextWindow = 32_768
    XCTAssertEqual(text.contextWindow, 32_768, "No 16,384 clamp below 32K")
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    var vision = try fixture(in: directory)
    vision.runtimeContextWindow = 16_384
    XCTAssertEqual(vision.contextWindow, 16_384)
    XCTAssertNoThrow(try LocalFileRuntime.validateBudget(promptTokens: 20_000, maximumTokens: 4_096,
                                                         contextWindow: text.contextWindow))
  }

  func testBudgetsUseChosenWindow() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    var model = try fixture(in: directory)
    model.runtimeContextWindow = 32_768
    XCTAssertEqual(model.contextWindow, 32_768)
    XCTAssertEqual(model.packageContextWindow, 8_192)
    let messages = [ChatMessage(role: .user, content: "Hi")]
    let toolbox = AssistantToolbox(parts: [], requiredTool: nil, extraInstructions: [])
    XCTAssertEqual(LocalToolAgent.budget(messages, model: model, toolbox: toolbox).contextWindow, 32_768)
    XCTAssertEqual(try LocalToolAgent.prepare(messages, model: model, toolbox: toolbox).budget.contextWindow, 32_768)
    XCTAssertEqual(try LlamaServerVisionEngine.prepare(messages: messages, image: nil, model: model).budget.contextWindow, 32_768)
    // About 10,000 tokens: too long for the package's own window, not for the chosen one.
    let long = String(repeating: "word ", count: 6_000)
    XCTAssertEqual(autoRoute(long, model: model)?.mode, .local)
    model.runtimeContextWindow = nil
    XCTAssertEqual(autoRoute(long, model: model)?.mode, .cloud)
  }

  func testChosenWindowDoesNotRequireUpdate() throws {
    let descriptor = try XCTUnwrap(LocalModelManifest.bundled.models.first)
    var installed = LocalModel(id: descriptor.id, displayName: descriptor.displayName,
      fileURL: URL(fileURLWithPath: "/tmp/m.gguf"), catalogDescriptor: descriptor,
      visionConfiguration: LocalVisionConfiguration(projectorURL: URL(fileURLWithPath: "/tmp/p.gguf"),
        serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), contextWindow: descriptor.recommendedContextSize,
        packageRevision: descriptor.packageRevision))
    XCTAssertFalse(descriptor.requiresUpdate(installed))
    installed.runtimeContextWindow = 32_768
    XCTAssertFalse(descriptor.requiresUpdate(installed), "The runtime size never trips the Update check")
    // Written into the vision configuration, it would.
    installed.visionConfiguration?.contextWindow = 32_768
    XCTAssertTrue(descriptor.requiresUpdate(installed))
  }

  func testChangingPreferenceReloadsRuntime() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let suite = "LocalVisionTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let hardware = LocalHardwareProfile(physicalMemory: 64 * LocalHardwareProfile.gib, isAppleSilicon: true,
      hasMetal: true, hasUnifiedMemory: true, chip: "Fixture", device: "Fixture", cpuCount: 12, performanceCPUCount: 8,
      availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
      metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appendingPathComponent("Models"),
      contextWindow: { descriptor in
        LocalContextWindowChoice.runtimeSize(for: descriptor, preference: .saved(in: UserDefaults(suiteName: suite)!),
                                             accepted: "", hardware: hardware)
      })
    var input = try fixture(in: directory)
    input.catalogDescriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "qwen3.5-2b-q4_k_m" })
    let installed = try store.install(input)
    XCTAssertEqual(installed.contextWindow, 32_768, "Automatic on a 64 GB Mac")
    XCTAssertEqual(store.installedModel(), installed)
    XCTAssertEqual(installed.visionConfiguration?.contextWindow, 8_192, "The package's value is unchanged")
    defaults.set(LocalContextWindowPreference.larger.rawValue, forKey: LocalContextWindowPreference.key)
    let changed = try XCTUnwrap(store.installedModel())
    XCTAssertEqual(changed.contextWindow, 16_384)
    // The server starts again for a model that isn't the one it runs.
    XCTAssertNotEqual(changed, installed)
    XCTAssertEqual(try LlamaServerVisionEngine.arguments(model: changed, port: 1, alias: "a").drop { $0 != "--ctx-size" }.dropFirst().first, "16384")
  }

  func testGemmaLaunchKeepsWholeScreenshotsInOneBatch() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    var model = try fixture(in: directory)
    model.catalogDescriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "gemma-4-12b-q5_k_m" })
    var args = try LlamaServerVisionEngine.arguments(model: model, port: 55432, alias: "test")
    XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "--ubatch-size")) + 1], "1024")
    XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "--image-max-tokens")) + 1], "1024")
    model.catalogDescriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "qwen3.5-4b-q5_k_m" })
    args = try LlamaServerVisionEngine.arguments(model: model, port: 55432, alias: "test")
    XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "--image-max-tokens")) + 1], "4096")
    XCTAssertFalse(args.contains("--ubatch-size"))
    XCTAssertEqual(LlamaServerVisionEngine.imageArguments(for: nil), ["--image-max-tokens", "4096"])
  }

  func testInstallsOnAnOlderRuntimeKeepTheirImageArguments() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    var model = try fixture(in: directory)
    // Gemma 4 12B installed by 0.10.x with llama.cpp b10797, which has no image-batch cap.
    let current = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "gemma-4-12b-q5_k_m" })
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
    json["runtimeBuild"] = 10797
    json["minimumLlamaBuild"] = 10797
    model.catalogDescriptor = try JSONDecoder().decode(LocalModelDescriptor.self,
      from: JSONSerialization.data(withJSONObject: json))
    XCTAssertEqual(model.catalogDescriptor?.runtimeBuild, 10797)
    XCTAssertEqual(model.catalogDescriptor?.supportsVision, false, "The descriptor is pinned to the old runtime")
    let args = try LlamaServerVisionEngine.arguments(model: model, port: 55432, alias: "test")
    XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "--image-max-tokens")) + 1], "4096")
    XCTAssertFalse(args.contains("--ubatch-size"))
  }

  func testLaunchUsesOnlyArgumentsTheRuntimeKnows() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let known: Set<String> = ["-m", "--mmproj", "--host", "--port", "--alias", "--ctx-size", "--parallel",
      "--offline", "--no-webui", "--jinja", "--no-context-shift", "--cache-ram", "--reasoning-budget", "--fit",
      "--image-max-tokens", "--ubatch-size", "--ctx-checkpoints", "--cache-type-k", "--cache-type-v", "--spec-type"]
    for id in ["gemma-4-12b-q5_k_m", "qwen3.5-4b-q5_k_m"] + LocalModelManifest.bundled.models.map(\.id) {
      var model = try fixture(in: directory)
      model.catalogDescriptor = try XCTUnwrap((LocalModelManifest.bundled.models + WiderCatalogue.models).first { $0.id == id })
      let args = try LlamaServerVisionEngine.arguments(model: model, port: 55432, alias: "test")
      XCTAssertEqual(args.drop { $0 != "--ctx-checkpoints" }.dropFirst().first, "2", id)
      for (index, argument) in args.enumerated() where argument.hasPrefix("-") {
        if index > 0 && args[index - 1] == "--reasoning-budget" { continue }
        XCTAssertTrue(known.contains(argument), "\(id): \(argument)")
      }
      for removed in ["--mmap", "--no-mmap", "--mlock", "-dio"] { XCTAssertFalse(args.contains(removed)) }
    }
  }

  /// The smaller cache and drafting from the chat's own text: only on what was measured with them.
  func testOnlyBonsaiPackagesUseTheSmallerCacheAndDrafting() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let lean = ["--cache-type-k", "q8_0", "--cache-type-v", "q8_0", "--spec-type", "ngram-simple"]
    var model = try fixture(in: directory)
    for package in LocalModelManifest.bundled.models {
      model.catalogDescriptor = package
      XCTAssertEqual(Array(try LlamaServerVisionEngine.arguments(model: model, port: 1, alias: "a").suffix(6)), lean, package.id)
    }
    // Installed ones too, unless their runtime is from before the options.
    let old = try XCTUnwrap(WiderCatalogue.bonsai2Small.first?.descriptors.first)
    model.catalogDescriptor = WiderCatalogue.installed(old)
    XCTAssertEqual(Array(try LlamaServerVisionEngine.arguments(model: model, port: 1, alias: "a").suffix(6)), lean)
    model.catalogDescriptor = WiderCatalogue.installed(old, build: 10_797)
    XCTAssertFalse(try LlamaServerVisionEngine.arguments(model: model, port: 1, alias: "a").contains("--spec-type"))
    model.catalogDescriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "gemma-4-12b-q5_k_m" })
    XCTAssertFalse(try LlamaServerVisionEngine.arguments(model: model, port: 1, alias: "a").contains("--spec-type"))
  }

  /// An imported model's file tools go on working after an update of Enigma that wants newer ones.
  func testOlderFileToolsWorkUntilReplaced() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let imported = LocalModel(id: "import:m", displayName: "Mine", fileURL: directory.appending(path: "m.gguf"))
    let tools = directory.appending(path: "File Tools"), server = tools.appending(path: "llama-b11734/llama-server")
    XCTAssertNil(LocalFileRuntime.executable(for: imported, environment: [:], tools: tools))
    try FileManager.default.createDirectory(at: server.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\n".utf8).write(to: server)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
    XCTAssertEqual(LocalFileRuntime.executable(for: imported, environment: [:], tools: tools)?.path, server.path)
    XCTAssertFalse(LocalFileRuntime.hasOwnRuntime(for: imported, environment: [:]), "Settings still offers Install")
    let current = ["AI_SPOTLIGHT_LLAMA_SERVER_PATH": "/bin/echo"]
    XCTAssertEqual(LocalFileRuntime.executable(for: imported, environment: current, tools: tools)?.path, "/bin/echo",
                   "The older one is only for when there is no other")
  }

  /// Text models reach the server by another list of arguments.
  func testATextModelKeepsTheSameTwoCheckpoints() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let args = try LocalFileRuntime.textArguments(model: try fixture(in: directory), port: 1, alias: "a")
    XCTAssertEqual(args.drop { $0 != "--ctx-checkpoints" }.dropFirst().first, "2")
  }

  func testInvalidOrMissingProjectorCannotBecomeAVisionProfile() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try fixture(in: directory)
    try Data("not GGUF".utf8).write(to: model.visionConfiguration!.projectorURL)
    XCTAssertThrowsError(try LocalVisionModelValidation.validate(model))
    XCTAssertThrowsError(try LocalModelInstallationStore(modelsDirectory: directory.appendingPathComponent("library")).install(model))
  }

  func testLocalSessionDisablesProxyCacheAndCloudRedirects() async {
    let session = LocalOnlyNetworking.makeSession()
    defer { session.invalidateAndCancel() }
    XCTAssertEqual(session.configuration.connectionProxyDictionary?.count, 0)
    XCTAssertNil(session.configuration.urlCache)
    XCTAssertGreaterThan(session.configuration.timeoutIntervalForResource, 24 * 60 * 60, "A long reply isn't cut off while it is written")
    XCTAssertEqual(session.configuration.timeoutIntervalForRequest, 180)
    let delegate = LocalOnlyRedirectDelegate()
    let task = session.dataTask(with: URL(string: "http://127.0.0.1:1234")!)
    let response = HTTPURLResponse(url: task.originalRequest!.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!
    let request = URLRequest(url: URL(string: "https://example.com/upload")!)
    await withCheckedContinuation { continuation in
      delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) { redirected in
        XCTAssertNil(redirected)
        continuation.resume()
      }
    }
  }

  func testBundledVisionPackagesPinMatchingPairsAndOfficialRuntime() throws {
    XCTAssertEqual(BundledLocalModels.models.count, 3)
    for descriptor in BundledLocalModels.models {
      let model = try XCTUnwrap(descriptor.visionDescriptor)
      try model.validate()
      XCTAssertEqual(Array(model.model.url.pathComponents.prefix(5)), Array(model.projector.url.pathComponents.prefix(5)))
      XCTAssertGreaterThan(descriptor.downloadByteCount, model.model.expectedByteCount + model.projector.expectedByteCount)
    }
    try LocalVisionRuntime.bundled.validate()
    XCTAssertTrue(LocalVisionRuntime.bundled.archive.url.absoluteString.hasPrefix(
      "https://github.com/PrismML-Eng/llama.cpp/releases/download/prism-b12387-38ae4ab/llama-prism-b12387-38ae4ab-bin-macos-"))
    XCTAssertEqual(LocalVisionRuntime.directoryName, "llama-prism-b12387-38ae4ab")
    let input = try XCTUnwrap(BundledLocalModels.models[0].visionDescriptor)
    let mismatched = LocalVisionModelDescriptor(id: input.id, displayName: input.displayName, summary: input.summary,
      model: input.model, projector: try XCTUnwrap(BundledLocalModels.models.compactMap(\.projector).first { $0 != input.projector }),
      estimatedRuntimeMemory: 4 * LocalHardwareProfile.gib)
    XCTAssertThrowsError(try mismatched.validate())
  }

  func testLegacyPackageExplainsMigrationWithoutChangingItsFiles() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = try fixture(in: directory)
    let legacy = LocalModel(id: "smolvlm-2b-q4:vision", displayName: "SmolVLM 2.2B", fileURL: source.fileURL,
      visionConfiguration: source.visionConfiguration)
    let restored = try JSONDecoder().decode(LocalModel.self, from: JSONEncoder().encode(legacy))
    XCTAssertEqual(restored, legacy)
    let image = PreparedScreenImage(data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg", pixelWidth: 10, pixelHeight: 10)
    XCTAssertNoThrow(try LlamaServerVisionEngine.prepare(messages: [ChatMessage(role: .user, content: "Define serendipity.")], image: nil, model: restored))
    XCTAssertThrowsError(try LlamaServerVisionEngine.prepare(messages: [ChatMessage(role: .user, content: "Describe the shapes.")], image: image, model: restored)) { error in
      XCTAssertTrue(error.localizedDescription.contains("Settings → Models"))
      XCTAssertTrue(error.localizedDescription.contains("draft has been kept"))
    }
    var repaired = restored
    repaired.visionConfiguration?.packageRevision = "1bc3c9f74ceafd4c8d4411cc9cf188bba3798f91"
    XCTAssertNoThrow(try LlamaServerVisionEngine.prepare(messages: [ChatMessage(role: .user, content: "Describe the shapes.")], image: image, model: repaired))
    XCTAssertTrue(FileManager.default.fileExists(atPath: source.fileURL.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: source.visionConfiguration!.projectorURL.path))
    XCTAssertFalse(LocalModelManifest.bundled.models.contains { $0.id == "smolvlm-2b-q4:vision" })
    XCTAssertFalse(LocalModelManifest.bundled.models.contains { $0.id == "smolvlm2-2.2b-q8_0" })
  }

  func testPackageReplacementPreservesSelectedVisionAndRollsBackOnFailure() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = directory.appending(path: "library")
    let store = LocalModelInstallationStore(modelsDirectory: library)
    let source = try fixture(in: directory)
    let descriptor = try XCTUnwrap(WiderCatalogue.models.compactMap(\.visionDescriptor).first { $0.id == "qwen3.5-4b-q5_k_m" })
    let legacy = LocalModel(id: descriptor.id, displayName: "SmolVLM 2.2B", fileURL: source.fileURL,
      visionConfiguration: source.visionConfiguration)
    let original = try store.install(legacy)
    try store.selectModel(id: original.id)
    var updated = LocalModel(id: descriptor.id, displayName: descriptor.displayName, fileURL: source.fileURL,
      visionConfiguration: source.visionConfiguration)
    updated.visionConfiguration?.packageRevision = descriptor.packageRevision
    var operations = LocalModelInstallationStore.FileOperations()
    operations.writeMetadata = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
    XCTAssertThrowsError(try LocalModelInstallationStore(modelsDirectory: library, fileOperations: operations).install(updated))
    XCTAssertEqual(store.installedModel(), original)
    XCTAssertTrue(FileManager.default.fileExists(atPath: original.fileURL.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: original.visionConfiguration!.projectorURL.path))
    let replacement = try store.install(updated)
    let restored = LocalModelInstallationStore(modelsDirectory: library)
    XCTAssertEqual(restored.installedModel(), replacement)
    XCTAssertEqual(restored.installedModels().count, 1)
    XCTAssertEqual(replacement.id, original.id, "Keep both the primary selection and persisted Screen model ID valid")
    XCTAssertEqual(replacement.visionConfiguration?.packageRevision, descriptor.packageRevision)
    XCTAssertFalse(FileManager.default.fileExists(atPath: original.fileURL.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: original.visionConfiguration!.projectorURL.path))
  }

  func testReadinessProbeDistinguishesBoundAndListeningLoopbackPort() throws {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    XCTAssertGreaterThanOrEqual(descriptor, 0)
    guard descriptor >= 0 else { return }
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        XCTAssertEqual(Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)), 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        XCTAssertEqual(getsockname(descriptor, $0, &size), 0)
      }
    }
    let port = UInt16(bigEndian: address.sin_port)
    let start = ContinuousClock.now
    XCTAssertFalse(LocalOnlyNetworking.isListening(on: port))
    XCTAssertLessThan(start.duration(to: .now), .seconds(1), "A non-listening port must not stall startup on TCP retries")
    XCTAssertEqual(listen(descriptor, 1), 0)
    XCTAssertTrue(LocalOnlyNetworking.isListening(on: port))
  }

  func testGuidedDownloadInstallsAllPartsAndPreservesTextModel() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    let original = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: package.source.fileURL))
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    let progress = VisionProgressProbe()
    let catalog = LocalModelCatalog(installationStore: store, session: session, availableDisk: { _ in 100 * LocalHardwareProfile.gib })
    let installed = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { await progress.record($0) }
    XCTAssertEqual(store.installedModel(), original)
    XCTAssertEqual(store.installedModels().count, 2)
    XCTAssertTrue(installed.supportsVision)
    let config = try XCTUnwrap(installed.visionConfiguration)
    XCTAssertEqual(config.packageRevision, package.descriptor.packageRevision)
    let managed = try XCTUnwrap(config.managedRuntimeDirectory)
    XCTAssertTrue(config.serverExecutableURL.path.hasPrefix(managed.path + "/"))
    XCTAssertTrue(FileManager.default.isExecutableFile(atPath: config.serverExecutableURL.path))
    XCTAssertEqual(try Data(contentsOf: installed.fileURL), try Data(contentsOf: package.source.fileURL))
    XCTAssertEqual(try Data(contentsOf: config.projectorURL), try Data(contentsOf: package.source.visionConfiguration!.projectorURL))
    let updates = await progress.values
    XCTAssertEqual(updates.last?.fractionCompleted, 1)
    XCTAssertEqual(updates.map(\.receivedByteCount), updates.map(\.receivedByteCount).sorted())
    let expected = package.descriptor.model.expectedByteCount + package.descriptor.projector.expectedByteCount + package.runtime.archive.expectedByteCount
    XCTAssertTrue(updates.allSatisfy { $0.expectedByteCount == expected })
    XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).contains { $0.hasPrefix(".") })
    // Replacing the package retires only the old app-owned runtime.
    let replacement = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { _ in }
    XCTAssertNotEqual(replacement.visionConfiguration?.managedRuntimeDirectory, managed)
    XCTAssertFalse(FileManager.default.fileExists(atPath: managed.path))
    XCTAssertEqual(store.installedModel(), original)
  }

  func testNormalInstallationSelectsCompletePackageAndUpgradeFailureKeepsItUsable() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    let text = try store.install(LocalModel(id: "old-text", displayName: "Old text", fileURL: package.source.fileURL))
    let descriptor = try catalogDescriptor(package.descriptor)
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    let progress = VisionProgressProbe()
    let hardware = Self.fixtureMac
    let catalog = LocalModelCatalog(installationStore: store, session: session, detectHardware: { _ in hardware })
    let installed = try await catalog.download(descriptor, runtime: package.runtime) { await progress.record($0) }
    XCTAssertEqual(store.installedModel(), installed)
    XCTAssertTrue(installed.supportsVision)
    XCTAssertEqual(installed.catalogDescriptor, descriptor)
    XCTAssertFalse(descriptor.requiresUpdate(installed))
    XCTAssertEqual(installed.visionConfiguration?.contextWindow, 8192)
    XCTAssertTrue(FileManager.default.fileExists(atPath: text.fileURL.path), "Migration retains legacy weights")
    let values = await progress.values
    XCTAssertEqual(values.last?.receivedByteCount, package.descriptor.model.expectedByteCount
      + package.descriptor.projector.expectedByteCount + package.runtime.archive.expectedByteCount)
    var operations = LocalModelInstallationStore.FileOperations()
    operations.writeMetadata = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
    let failed = LocalModelCatalog(installationStore: LocalModelInstallationStore(modelsDirectory: store.modelsDirectoryURL,
      fileOperations: operations), session: session, detectHardware: { _ in hardware })
    let before = try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted()
    do { _ = try await failed.download(descriptor, runtime: package.runtime) { _ in }; XCTFail("Expected rollback") }
    catch { }
    XCTAssertEqual(store.installedModel(), installed)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted(), before,
                   "The installed files were copied, so there is nothing to keep for another try")
    let upgraded = try await catalog.download(descriptor, runtime: package.runtime) { _ in }
    XCTAssertEqual(store.installedModel(), upgraded)
    XCTAssertNotEqual(upgraded.fileURL, installed.fileURL)
    XCTAssertFalse(descriptor.requiresUpdate(upgraded))
    XCTAssertTrue(FileManager.default.fileExists(atPath: text.fileURL.path))
  }

  func testArtifactReportsProgressBeforeCompletionAndCanCancelMidTransfer() async throws {
    for cancel in [false, true] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let bytes = Data(repeating: 42, count: 512 * 1024)
      let url = URL(string: "https://example.test/\(UUID()).gguf")!
      let gate = VisionDownloadGate()
      StreamingArtifactProtocol.set(url, data: bytes, gate: gate)
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [StreamingArtifactProtocol.self]
      let session = URLSession(configuration: configuration)
      defer { session.invalidateAndCancel() }
      let artifact = VerifiedModelArtifact(url: url, expectedByteCount: Int64(bytes.count),
        checksumSHA256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
      let received = expectation(description: "Progress before the server sends its second half")
      received.assertForOverFulfill = false
      let finished = expectation(description: "Download finishes")
      let output = directory.appending(path: "model.gguf")
      let task = Task {
        defer { finished.fulfill() }
        try await artifact.download(to: output, session: session) { update in
          if update.receivedByteCount > 0 && update.receivedByteCount < update.expectedByteCount { received.fulfill() }
        }
      }
      await fulfillment(of: [received], timeout: 3)
      if cancel {
        task.cancel()
        await fulfillment(of: [finished], timeout: 3)
      }
      await gate.release()
      if !cancel { await fulfillment(of: [finished], timeout: 3) }
      do {
        try await task.value
        XCTAssertFalse(cancel, "A cancelled transfer must not complete successfully")
        XCTAssertEqual(try Data(contentsOf: output), bytes)
      } catch {
        XCTAssertTrue(cancel, error.localizedDescription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
      }
    }
  }

  func testOversizedArtifactStopsBeforeTheServerFinishesSending() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = URL(string: "https://example.test/\(UUID()).gguf")!
    let gate = VisionDownloadGate()
    StreamingArtifactProtocol.set(url, data: Data(repeating: 42, count: 512 * 1024), gate: gate)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamingArtifactProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let artifact = VerifiedModelArtifact(url: url, expectedByteCount: 65_536, checksumSHA256: String(repeating: "a", count: 64))
    let finished = expectation(description: "Size limit terminates the transfer while the server is paused")
    let output = directory.appending(path: "model.gguf")
    let task = Task {
      defer { finished.fulfill() }
      try await artifact.download(to: output, session: session) { _ in }
    }
    await fulfillment(of: [finished], timeout: 3)
    await gate.release()
    do { try await task.value; XCTFail("Expected the in-flight byte limit") }
    catch {
      guard case .unexpectedDownloadSize(let expected, let actual) = error as? LocalModelCatalogError else {
        return XCTFail("Wrong download error: \(error)")
      }
      XCTAssertEqual(expected, 65_536)
      XCTAssertGreaterThan(actual, expected)
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
  }

  func testEachDownloadFailureRollsBackAndKeepsExistingSelection() async throws {
    for scenario in ["model checksum", "projector checksum", "runtime checksum", "truncated", "http", "runtime launch", "metadata", "disk"] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let package = try downloadFixture(in: directory, runnable: scenario != "runtime launch")
      let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
      let original = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: package.source.fileURL))
      let before = try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted()
      if scenario.contains("checksum") || scenario == "truncated" || scenario == "http" {
        let artifact = scenario.hasPrefix("model") ? package.descriptor.model
          : scenario.hasPrefix("runtime") ? package.runtime.archive : package.descriptor.projector
        let data = VisionDownloadProtocol.data(for: artifact.url)!
        let body = scenario == "truncated" ? Data(data.dropLast()) : Data(repeating: 0, count: data.count)
        VisionDownloadProtocol.set(artifact.url, data: body, status: scenario == "http" ? 503 : 200)
      }
      var operations = LocalModelInstallationStore.FileOperations()
      if scenario == "metadata" { operations.writeMetadata = { _, _ in throw CocoaError(.fileWriteOutOfSpace) } }
      let session = downloadSession()
      defer { session.invalidateAndCancel() }
      let catalog = LocalModelCatalog(installationStore: LocalModelInstallationStore(modelsDirectory: store.modelsDirectoryURL, fileOperations: operations),
        session: session, availableDisk: { _ in scenario == "disk" ? 0 : 100 * LocalHardwareProfile.gib },
        transferPolicy: .immediate)
      do {
        _ = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { _ in }
        XCTFail("Expected \(scenario) failure")
      } catch { }
      XCTAssertEqual(store.installedModel(), original, scenario)
      // Only a part that came wrong goes; what is good stays for the next attempt.
      let kept: [VerifiedModelArtifact] = switch scenario {
      // The fixture gives no length, so what ended early can't be told from a page that isn't the file.
      case "projector checksum", "http", "truncated": [package.descriptor.model]
      case "metadata": [package.descriptor.model, package.descriptor.projector]
      default: []
      }
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted(),
                     (before + kept.map(Self.partial)).sorted(), scenario)
    }
  }

  /// Problems that aren't the file's own never cost what an earlier attempt downloaded.
  func testAPartialSurvivesFailuresThatArentItsOwn() async throws {
    for scenario in ["runtime launch", "disk", "commit"] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let package = try downloadFixture(in: directory, runnable: scenario != "runtime launch")
      let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
      try FileManager.default.createDirectory(at: store.modelsDirectoryURL, withIntermediateDirectories: true)
      let model = package.descriptor.model, kept = store.modelsDirectoryURL.appending(path: Self.partial(model))
      let start = VisionDownloadProtocol.data(for: model.url)!.prefix(10)
      try start.write(to: kept)
      let checks = Mutex(0)
      let session = downloadSession()
      defer { session.invalidateAndCancel() }
      let catalog = LocalModelCatalog(installationStore: store, session: session, availableDisk: { _ in
        let check = checks.withLock { $0 += 1; return $0 }
        return scenario == "disk" && check > 1 ? 0 : 100 * LocalHardwareProfile.gib
      }, transferPolicy: .immediate)
      do {
        _ = try await catalog.downloadVision(package.descriptor, runtime: package.runtime,
          beforeCommit: { if scenario == "commit" { throw LocalModelCatalogError.invalidManifest("test") } }) { _ in }
        XCTFail("Expected \(scenario) failure")
      } catch {}
      let left = try Data(contentsOf: kept)
      XCTAssertTrue(left.starts(with: start), scenario)
      XCTAssertGreaterThanOrEqual(left.count, start.count, scenario)
    }
  }

  /// Two installs of one package: the second must not write into the first one's file.
  func testTwoInstallsNeverShareAPartial() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let artifact = try downloadFixture(in: directory).descriptor.model
    let staging = directory.appending(path: "staging")
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    // Damaged, so it starts over, which must not let go of the lock.
    let name = directory.appending(path: Self.partial(artifact))
    try Data(repeating: 0, count: Int(artifact.expectedByteCount)).write(to: name)
    let first = PartialDownload(artifact, in: directory, staging: staging, destination: staging.appending(path: "model.gguf"))
    try await first.download(part: "model", session: session, policy: .immediate) { _ in }
    XCTAssertEqual(try Data(contentsOf: name), VisionDownloadProtocol.data(for: artifact.url))
    XCTAssertNil(FileLock(name, creating: true), "Still the first one's")
    let second = PartialDownload(artifact, in: directory, staging: staging, destination: staging.appending(path: "model.gguf"))
    try await second.download(part: "model", session: session, policy: .immediate) { _ in }
    second.finish(keeps: false)
    XCTAssertTrue(FileManager.default.fileExists(atPath: name.path), "Only the first one's owner removes it")
    first.finish(keeps: true)
    XCTAssertNotNil(FileLock(name))
  }

  /// While a package installs, another launch's clean-up leaves its staging folder alone, and
  /// nothing stands outside that folder until the commit.
  func testAnInstallInProgressIsSafeAndShowsItsPhases() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    let catalog = LocalModelCatalog(installationStore: store, session: session,
      availableDisk: { _ in 100 * LocalHardwareProfile.gib }, transferPolicy: .immediate)
    let names = Mutex<[String]>([]), phases = Mutex<[ModelDownloadProgress.Phase]>([])
    _ = try await catalog.downloadVision(package.descriptor, runtime: package.runtime, beforeCommit: {
      store.removeAbandonedStaging(now: Date(timeIntervalSinceNow: 3_600))
      let found = try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path)
      names.withLock { $0 = found }
    }) { update in phases.withLock { $0.append(update.phase) } }
    let found = names.withLock { $0 }
    XCTAssertTrue(found.contains { $0.hasPrefix(LocalModelInstallationStore.stagingPrefix) }, "\(found)")
    XCTAssertFalse(found.contains { $0.hasPrefix("vision-runtime-") }, "\(found)")
    XCTAssertTrue(phases.withLock { $0 }.contains(.verifying))
  }

  /// A package that fitted when its download began must be able to go on after it stopped.
  func testWhatWasDownloadedCountsTowardTheRoomItNeeds() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    try FileManager.default.createDirectory(at: store.modelsDirectoryURL, withIntermediateDirectories: true)
    let descriptor = try catalogDescriptor(package.descriptor)
    let kept: Int64 = 20
    try VisionDownloadProtocol.data(for: package.descriptor.model.url)!.prefix(Int(kept))
      .write(to: store.modelsDirectoryURL.appending(path: Self.partial(package.descriptor.model)))
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    var hardware = Self.fixtureMac
    hardware.availableDiskBytes = descriptor.downloadByteCount - kept + 2 * LocalHardwareProfile.gib
    XCTAssertEqual(LocalModelSelector.assess(descriptor, hardware: hardware).fit, .disk)
    let catalog = LocalModelCatalog(installationStore: store, session: session, detectHardware: { [hardware] _ in hardware },
      availableDisk: { _ in 100 * LocalHardwareProfile.gib }, transferPolicy: .immediate)
    let installed = try await catalog.download(descriptor, runtime: package.runtime) { _ in }
    XCTAssertEqual(installed.id, descriptor.id)
  }

  /// Only the runtime changed, so only the runtime is downloaded, unless the installed copy is damaged.
  func testAnUpdateDownloadsOnlyWhatChanged() async throws {
    for damaged in [false, true] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let package = try downloadFixture(in: directory)
      let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
      let descriptor = try catalogDescriptor(package.descriptor)
      let session = downloadSession()
      defer { session.invalidateAndCancel() }
      let catalog = LocalModelCatalog(installationStore: store, session: session, detectHardware: { _ in Self.fixtureMac },
        availableDisk: { _ in 100 * LocalHardwareProfile.gib }, transferPolicy: .immediate)
      let first = try await catalog.download(descriptor, runtime: package.runtime) { _ in }
      let artifacts = [package.descriptor.model, package.descriptor.projector]
      XCTAssertEqual(store.bytesOnHand(for: [descriptor])[descriptor.id], artifacts.reduce(0) { $0 + $1.expectedByteCount })
      if damaged { try Data(repeating: 9, count: Int(package.descriptor.model.expectedByteCount)).write(to: first.fileURL) }
      for artifact in artifacts { VisionDownloadProtocol.fail(artifact.url, with: nil) }

      let totals = Mutex<Set<Int64>>([])
      let updated = try await catalog.download(descriptor, runtime: package.runtime) { update in
        if update.phase == .downloading { totals.withLock { _ = $0.insert(update.expectedByteCount) } }
      }
      XCTAssertEqual(artifacts.map { VisionDownloadProtocol.requestCount(for: $0.url) }, [damaged ? 1 : 0, 0])
      let fetched = package.runtime.archive.expectedByteCount + (damaged ? package.descriptor.model.expectedByteCount : 0)
      XCTAssertEqual(totals.withLock { $0 }, [fetched], "The progress counts only what is downloaded")
      XCTAssertEqual(store.installedModels(), [updated])
      XCTAssertEqual(try Data(contentsOf: updated.fileURL), VisionDownloadProtocol.data(for: package.descriptor.model.url))
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).count, 4,
                     "One model, projector, runtime and list")
    }
  }

  /// File tools are unpacked away from the folder in use, so a failed install leaves the old build.
  func testFileToolsArePutInPlaceOnlyWhenWhole() async throws {
    for runnable in [false, true] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let package = try downloadFixture(in: directory, runnable: runnable)
      let session = downloadSession()
      defer { session.invalidateAndCancel() }
      let root = directory.appending(path: "support"), tools = root.appending(path: "File Tools")
      let older = tools.appending(path: "llama-b1/llama-server")
      try FileManager.default.createDirectory(at: older.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("older".utf8).write(to: older)
      do {
        try await LocalFileRuntimeSetup.install(in: tools, runtime: package.runtime, session: session) { _ in }
        XCTAssertTrue(runnable)
      } catch { XCTAssertFalse(runnable, "\(error)") }
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tools.path),
                     [runnable ? LocalVisionRuntime.directoryName : "llama-b1"])
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["File Tools"], "No staging is left")
    }
  }

  func testNothingIsDownloadedIntoAnUnreadableLibrary() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalModelInstallationStore(modelsDirectory: directory)
    try Data("{".utf8).write(to: directory.appending(path: "installed-model.json"))
    let engine = LocalModelLibrary(installationStore: store)
    let chat = await LocalChatViewModel(engine: engine,
      sessionStore: ChatSessionStore(applicationSupportDirectory: directory.appending(path: "sessions")))
    await chat.refreshInstalledModel()
    let shown = await chat.modelFailure
    XCTAssertEqual(shown, LocalInferenceError.unreadableLibrary.localizedDescription, "Not just an empty list")
    let model = LocalModelManifest.bundled.models[0]
    await chat.downloadModel(model)
    while await chat.isManagingModels { try await Task.sleep(for: .milliseconds(5)) }
    let failure = await chat.modelFailure, offers = await chat.needsNewModelList
    XCTAssertEqual(failure, "Couldn't install \(model.displayName): \(LocalInferenceError.unreadableLibrary.localizedDescription)")
    XCTAssertTrue(offers)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix(".") }, [])
    await chat.startNewModelList()
    for _ in 0..<200 where !FileManager.default.fileExists(atPath: directory.appending(path: "installed-model.unreadable.json").path) {
      try await Task.sleep(for: .milliseconds(5))
    }
    let after = await chat.modelFailure
    XCTAssertNil(after)
    XCTAssertNoThrow(try store.checkLibrary())
  }

  func testARuntimeThatIgnoresBeingStoppedIsKilled() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appending(path: "stubborn")
    try Data("#!/bin/sh\ntrap '' TERM\nwhile :; do :; done\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let started = ContinuousClock.now
    _ = try? await LocalVisionRuntime.run(script, [], in: directory, timeout: .milliseconds(300), grace: .milliseconds(200))
    XCTAssertLessThan(started.duration(to: .now), .seconds(10))
  }

  /// The setup tool's limit is 30 seconds; cancelling must not wait for it.
  func testCancellingTheInstallKillsAToolThatIgnoresBeingStopped() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appending(path: "stubborn")
    let ready = directory.appending(path: "ready")
    try Data("#!/bin/sh\ntrap '' TERM\necho $$ > '\(ready.path)'\nwhile :; do :; done\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let install = Task {
      try await LocalVisionRuntime.run(script, [], in: directory, timeout: .seconds(8), grace: .milliseconds(200))
    }
    for _ in 0..<1_000 where !FileManager.default.fileExists(atPath: ready.path) { try await Task.sleep(for: .milliseconds(5)) }
    let cancelled = ContinuousClock.now
    install.cancel()
    let result = await install.result
    XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
    XCTAssertLessThan(cancelled.duration(to: .now), .seconds(4))
  }

  /// One message for a tool that failed and for one that ran out of time.
  func testASetupToolsOutputEnvironmentAndFailures() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let shell = URL(fileURLWithPath: "/bin/sh")
    let output = try await LocalVisionRuntime.run(shell, ["-c", "echo \"$PATH $LC_ALL ${HOME-none}\"; echo problem >&2; /bin/cat"], in: directory)
    XCTAssertEqual(output, "/usr/bin:/bin en_US.UTF-8 none\nproblem\n")
    for (script, limit) in [("exit 3", Duration.seconds(30)), ("exec /bin/sleep 20", .milliseconds(200))] {
      do {
        _ = try await LocalVisionRuntime.run(shell, ["-c", script], in: directory, timeout: limit)
        XCTFail("Expected a failure")
      } catch {
        XCTAssertEqual(error.localizedDescription,
          LocalInferenceError.bridgeFailure("The local engine could not be installed. Try downloading again.").localizedDescription)
      }
    }
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [], "The output file goes too")
  }

  private static let fixtureMac = LocalHardwareProfile(physicalMemory: 64 * LocalHardwareProfile.gib, isAppleSilicon: true,
    hasMetal: true, hasUnifiedMemory: true, chip: "Fixture", device: "Fixture", cpuCount: 12, performanceCPUCount: 8,
    availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
    metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)

  /// A bundled model whose files are the fixture's.
  private func catalogDescriptor(_ package: LocalVisionModelDescriptor) throws -> LocalModelDescriptor {
    let base = LocalModelManifest.bundled.models[0]
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
    json["downloadURL"] = package.model.url.absoluteString
    json["expectedByteCount"] = package.model.expectedByteCount
    json["checksumSHA256"] = package.model.checksumSHA256
    json["projector"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(package.projector))
    return try JSONDecoder().decode(LocalModelDescriptor.self, from: JSONSerialization.data(withJSONObject: json))
  }

  private static func partial(_ artifact: VerifiedModelArtifact) -> String { PartialDownload.prefix + artifact.checksumSHA256 }

  func testAProblemWithTheRuntimeShowsBeforeTheModelIsDownloaded() async throws {
    for launches in [true, false] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let package = try downloadFixture(in: directory, runnable: launches)
      VisionDownloadProtocol.fail(package.descriptor.model.url, with: nil)
      VisionDownloadProtocol.fail(package.runtime.archive.url, with: launches ? .cannotFindHost : nil)
      defer { VisionDownloadProtocol.fail(package.runtime.archive.url, with: nil) }
      let session = downloadSession()
      defer { session.invalidateAndCancel() }
      let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
      let catalog = LocalModelCatalog(installationStore: store, session: session,
        availableDisk: { _ in 100 * LocalHardwareProfile.gib }, transferPolicy: .immediate)
      do {
        _ = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { _ in }
        XCTFail("Expected the runtime to fail")
      } catch {}
      XCTAssertEqual(VisionDownloadProtocol.requestCount(for: package.descriptor.model.url), 0)
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path), [])
    }
  }

  /// A kept file that was damaged is downloaded again rather than failing the install.
  func testADamagedPartialDownloadStartsOver() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    try FileManager.default.createDirectory(at: store.modelsDirectoryURL, withIntermediateDirectories: true)
    let model = package.descriptor.model
    try Data(repeating: 0, count: Int(model.expectedByteCount))
      .write(to: store.modelsDirectoryURL.appending(path: Self.partial(model)))
    VisionDownloadProtocol.fail(model.url, with: nil)
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    let catalog = LocalModelCatalog(installationStore: store, session: session,
      availableDisk: { _ in 100 * LocalHardwareProfile.gib }, transferPolicy: .immediate)
    let installed = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { _ in }
    XCTAssertEqual(try Data(contentsOf: installed.fileURL), VisionDownloadProtocol.data(for: model.url))
    XCTAssertEqual(VisionDownloadProtocol.requestCount(for: model.url), 1)
    XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).contains { $0.hasPrefix(".") })
  }

  func testPersistentConnectionDropReportsTheNetworkErrorAndEndsTheActivity() async throws {
    for artifactIndex in 0..<3 {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let package = try downloadFixture(in: directory)
      let artifact = [package.descriptor.model, package.descriptor.projector, package.runtime.archive][artifactIndex]
      VisionDownloadProtocol.fail(artifact.url, with: .networkConnectionLost)
      let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
      let original = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: package.source.fileURL))
      let before = try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted()
      let session = downloadSession()
      defer { session.invalidateAndCancel() }
      let activity = DownloadActivityRecorder()
      let catalog = LocalModelCatalog(installationStore: store, session: session,
        availableDisk: { _ in 100 * LocalHardwareProfile.gib }, transferPolicy: .immediate, activity: activity.activity)
      do {
        _ = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { _ in
          XCTAssertEqual(activity.active, 1, "The Mac stays awake while bytes arrive")
        }
        XCTFail("Expected the dropped connection to fail the package")
      } catch {
        XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost, "Artifact \(artifactIndex): \(error)")
      }
      XCTAssertEqual(VisionDownloadProtocol.requestCount(for: artifact.url), 5)
      XCTAssertEqual(activity.began, 1)
      XCTAssertEqual(activity.ended, 1)
      XCTAssertEqual(store.installedModel(), original)
      // The model was whole when the projector failed.
      let kept = artifactIndex == 1 ? [Self.partial(package.descriptor.model)] : []
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted(), (before + kept).sorted())

      VisionDownloadProtocol.fail(artifact.url, with: nil)
      VisionDownloadProtocol.fail(package.descriptor.model.url, with: nil)
      let installed = try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { _ in }
      XCTAssertTrue(installed.supportsVision)
      XCTAssertEqual(VisionDownloadProtocol.requestCount(for: package.descriptor.model.url), artifactIndex == 1 ? 0 : 1)
      XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).contains { $0.hasPrefix(".") })
      XCTAssertEqual(activity.began, 2)
      XCTAssertEqual(activity.ended, 2)
    }
  }

  func testCancellingGuidedDownloadRemovesPartialPackage() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    let gate = VisionDownloadGate()
    let received = expectation(description: "First artifact downloaded")
    let catalog = LocalModelCatalog(installationStore: store, session: session, availableDisk: { _ in 100 * LocalHardwareProfile.gib })
    let task = Task {
      try await catalog.downloadVision(package.descriptor, runtime: package.runtime) { update in
        // The runtime comes first.
        if update.receivedByteCount == package.runtime.archive.expectedByteCount + package.descriptor.model.expectedByteCount {
          await gate.wait { received.fulfill() }
        }
      }
    }
    await fulfillment(of: [received], timeout: 3)
    task.cancel()
    await gate.release()
    do { _ = try await task.value; XCTFail("Expected cancellation") } catch { }
    XCTAssertTrue(store.installedModels().isEmpty)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path), [])
  }

  func testCancellingWhileTheCommitWaitsRemovesTheStagedPackageAndKeepsTheSelection() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = try downloadFixture(in: directory)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    let original = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: package.source.fileURL))
    let before = try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted()
    let session = downloadSession()
    defer { session.invalidateAndCancel() }
    let waiting = expectation(description: "The commit is waiting")
    let catalog = LocalModelCatalog(installationStore: store, session: session, availableDisk: { _ in 100 * LocalHardwareProfile.gib })
    let task = Task {
      try await catalog.downloadVision(package.descriptor, runtime: package.runtime, beforeCommit: {
        waiting.fulfill()
        while true { try await Task.sleep(for: .milliseconds(10)) }
      }) { _ in }
    }
    await fulfillment(of: [waiting], timeout: 5)
    task.cancel()
    do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    XCTAssertEqual(store.installedModel(), original)
    XCTAssertEqual(store.installedModels(), [original])
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.modelsDirectoryURL.path).sorted(), before,
                   "The staged package and unpacked runtime are removed")
  }

  @MainActor
  func testObsoleteVisionPreferenceIsRetiredWithoutSelectingOrDeletingModels() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let suite = "VisionChoice-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    let source = try fixture(in: directory)
    let text = try store.install(LocalModel(id: "text", displayName: "Text", fileURL: source.fileURL))
    let vision = try store.install(source)
    defaults.set(vision.id, forKey: "screen.localVisionModelID")
    defaults.set(true, forKey: "screen.allowCloudScreenshots")
    defaults.set(true, forKey: "screen.hasExplainedCloudPermission")
    let settings = ScreenSettings(defaults: defaults)
    XCTAssertNil(defaults.object(forKey: "screen.localVisionModelID"))
    XCTAssertEqual(store.installedModel(), text)
    XCTAssertEqual(store.installedModels().count, 2)
    XCTAssertTrue(FileManager.default.fileExists(atPath: vision.fileURL.path))
    XCTAssertTrue(settings.allowCloudScreenshots)
    XCTAssertTrue(settings.hasExplainedCloudPermission)
  }

  @MainActor
  func testDownloadActionSerializesCancellationAndActivatesOnlyCompletedModel() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let engine = VisionDownloadEngineFixture(model: try fixture(in: directory))
    let chat = LocalChatViewModel(engine: engine, sessionStore: ChatSessionStore(applicationSupportDirectory: directory))
    for cancelled in [true, false] {
      let started = expectation(description: "Download producer started")
      await engine.setStarted(started)
      let done = expectation(description: "Download lifecycle finished")
      let token = chat.$modelOperation.dropFirst().filter { $0 == nil }.prefix(1).sink { _ in done.fulfill() }
      chat.downloadModel(LocalModelManifest.bundled.models[0])
      chat.downloadModel(LocalModelManifest.bundled.models[0])
      await fulfillment(of: [started], timeout: 3)
      XCTAssertTrue(chat.isManagingModels)
      XCTAssertFalse(chat.isBusy, "Chat stays available while the package downloads")
      if cancelled {
        chat.cancelInstallation()
        XCTAssertTrue(chat.isManagingModels, "Keep model changes blocked until cancellation is acknowledged")
      }
      await engine.complete()
      await fulfillment(of: [done], timeout: 3)
      token.cancel()
      XCTAssertFalse(chat.isManagingModels)
      XCTAssertFalse(chat.isBusy)
      XCTAssertEqual(chat.installedModels.count, cancelled ? 0 : 1)
    }
    let calls = await engine.calls
    XCTAssertEqual(calls, 2)
  }

  @MainActor
  func testGuidedDownloadViewShowsChoicesWithoutFilePickers() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let chat = LocalChatViewModel(engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: directory)))
    // The ranked list excludes unsuitable models; use the same Mac profile
    // on CI and locally so these assertions verify layout, not host resources.
    let profile = LocalHardwareProfile(physicalMemory: 24 * LocalHardwareProfile.gib,
      isAppleSilicon: true, hasMetal: true, hasUnifiedMemory: true,
      chip: "Apple Silicon (24 GB fixture)", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 6,
      availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
      metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)
    let advisor = LocalModelAdvisor(directory: directory, modelsDirectory: directory, detect: { _ in profile })
    await advisor.detectHardware()
    let view = NSHostingView(rootView: localModelsPage(advisor: advisor, chat: chat, height: 950))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 950), styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = view
    view.frame = NSRect(x: 0, y: 0, width: 880, height: 950)
    await Task.yield()
    view.layoutSubtreeIfNeeded()
    // CI can render at a lower backing scale than a Retina Mac, making exact
    // model names ambiguous to OCR. Keep assertions exact and render at 3x.
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
      pixelsWide: Int(view.bounds.width * 3), pixelsHigh: Int(view.bounds.height * 3),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    XCTAssertEqual(bitmap.pixelsWide, Int(view.bounds.width * 3))
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "Guided image-model downloads"
    attachment.lifetime = .keepAlways
    add(attachment)
    let text = try await ScreenOCRService().recognize(try XCTUnwrap(bitmap.cgImage)).text
    XCTAssertTrue(text.contains("On this Mac"), text)
    XCTAssertFalse(text.contains("Image understanding"), text)
    for assessment in advisor.recommendations(installedModels: []).allFamilies {
      XCTAssertTrue(text.contains(assessment.model.displayName), "\(assessment.model.displayName) isn't in: \(text)")
      XCTAssertTrue(LocalModelSettingsLogic.facts(assessment).contains("Can see images"))
    }
    XCTAssertTrue(text.contains("recommended"), text)
    XCTAssertFalse(text.contains("Lightweight"), text)
    XCTAssertFalse(text.contains("Middleweight"), text)
    XCTAssertTrue(text.contains("Use your own model file"), text)
    XCTAssertTrue(text.contains("This Mac"), text)
    XCTAssertFalse(text.contains("Detect Mac"), text)
    XCTAssertFalse(text.contains("Download files"), text)
    XCTAssertFalse(text.contains("Models for other memory sizes"), text)
    XCTAssertFalse(text.contains("SmolVLM"), text)
    XCTAssertTrue(text.contains("Install"), text)
    XCTAssertFalse(text.contains("Choose a file"), text)
  }

  @MainActor
  func testLegacyPackageViewOffersAnUpdateInsteadOfReady() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = try fixture(in: directory)
    // The legacy files sit under the ID of the package this Mac is offered,
    // so its row must offer an update.
    let profile = LocalHardwareProfile(physicalMemory: 24 * LocalHardwareProfile.gib,
      isAppleSilicon: true, hasMetal: true, hasUnifiedMemory: true,
      chip: "Apple Silicon (24 GB fixture)", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 6,
      availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
      metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)
    let descriptor = try XCTUnwrap(LocalModelSelector.select(manifest: .bundled, hardware: profile).recommended?.model)
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "library"))
    _ = try store.install(LocalModel(id: descriptor.id, displayName: "SmolVLM 2.2B", fileURL: source.fileURL,
      visionConfiguration: source.visionConfiguration))
    let chat = LocalChatViewModel(engine: LocalModelLibrary(installationStore: store),
      sessionStore: ChatSessionStore(applicationSupportDirectory: directory))
    await chat.refreshInstalledModel()
    let advisor = LocalModelAdvisor(directory: directory, modelsDirectory: directory, detect: { _ in profile })
    await advisor.detectHardware()
    let view = NSHostingView(rootView: localModelsPage(advisor: advisor, chat: chat, height: 1200))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 1200),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = view
    view.frame = NSRect(x: 0, y: 0, width: 880, height: 1200)
    await Task.yield()
    view.layoutSubtreeIfNeeded()
    // CI can render at a lower backing scale than a Retina Mac, making exact
    // model names ambiguous to OCR. Keep assertions exact and render at 3x.
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
      pixelsWide: Int(view.bounds.width * 3), pixelsHigh: Int(view.bounds.height * 3),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    XCTAssertEqual(bitmap.pixelsWide, Int(view.bounds.width * 3))
    let text = try await ScreenOCRService().recognize(try XCTUnwrap(bitmap.cgImage)).text
    // The size after Update verifies the button, not just a sentence. The row has the
    // installed copy's name.
    XCTAssertNotNil(text.range(of: #"\bUpdate, \d"#, options: .regularExpression), text)
    XCTAssertTrue(text.contains("SmolVLM"), text)
    XCTAssertFalse(text.contains("Ready for Screen"), text)
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "Update the incompatible 2.2B package"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Settings' Local models page, as the Settings window shows it, with
  /// offline cloud settings.
  @MainActor
  private func localModelsPage(advisor: LocalModelAdvisor, chat: LocalChatViewModel, height: CGFloat) -> some View {
    let credentials = ScreenTestCredentialStore()
    let cloud = CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "ModelCache-\(UUID())")),
      codexAvailable: { false })
    return SettingsView(settings: cloud, initialDestination: .local, advisor: advisor, chat: chat,
                        search: .offline(defaults: EnigmaStorage.defaults),
                        size: CGSize(width: SettingsView.windowSize.width, height: height)).enigmaTheme(.paper)
  }

  func testServerPreparationUsesRealTokenCountsAndReusesPreparedContextForGeneration() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    var model = try controlledRuntimeModel(in: directory)
    model.visionConfiguration?.contextWindow = 16_384
    let runtime = LlamaServerVisionEngine()
    let messages = [ChatMessage(role: .user, content: String(repeating: "Unicode evidence 🌍 ", count: 900))]
    let prepared = try await runtime.prepare(messages: messages, image: nil, model: model)
    XCTAssertEqual(prepared.budget.contextWindow, 16_384)
    XCTAssertEqual(prepared.messages, messages, "UTF-8 size must not reject text that the tokenizer says fits")
    XCTAssertLessThan(prepared.inputTokenCount, messages[0].content.utf8.count / 2)
    let before = await runtime.runtimeProcessIdentifier()
    let output = try await ScreenSearchContext.collect(runtime.stream(messages: prepared.messages, image: nil, model: model), maximumBytes: 100)
    XCTAssertEqual(output, "fixture answer")
    let after = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(before, after)
    let log = try String(contentsOf: directory.appending(path: "requests.jsonl"), encoding: .utf8)
      .split(separator: "\n").map { try JSONDecoder().decode(CodexValue.self, from: Data($0.utf8)) }
    let template = try XCTUnwrap(log.first { $0["path"].string == "/apply-template" })
    let completion = try XCTUnwrap(log.first { $0["path"].string == "/v1/chat/completions" })
    XCTAssertEqual(template["body"]["messages"], completion["body"]["messages"])
    XCTAssertEqual(template["body"]["chat_template_kwargs"], completion["body"]["chat_template_kwargs"])
    XCTAssertEqual(template["body"]["messages"].array?.first?["content"].string, ChatResponseStyle.instructions)
    let tokenize = try XCTUnwrap(log.first { $0["path"].string == "/tokenize" })
    XCTAssertEqual(tokenize["body"]["add_special"], .bool(true))
    XCTAssertEqual(tokenize["body"]["parse_special"], .bool(true))
    let image = PreparedScreenImage(data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg", pixelWidth: 10, pixelHeight: 10)
    let imagePrepared = try await runtime.prepare(messages: messages, image: image, model: model)
    XCTAssertEqual(imagePrepared.inputTokenCount, prepared.inputTokenCount + 4_096)
    await runtime.unload()
  }

  // MARK: Imported text models

  /// A text-only import runs on the installed engine, which here hands over to the stub server.
  private func importedRuntimeModel(in directory: URL, file: Data = GGUFFixture.chat) throws -> LocalModel {
    let source = try controlledRuntimeModel(in: directory)
    try file.write(to: source.fileURL)
    let engine = LocalFileRuntimeSetup.executable
    try FileManager.default.createDirectory(at: engine.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexec '\(directory.appending(path: "controlled-server").path)' \"$@\"\n".utf8).write(to: engine)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: engine.path)
    addTeardownBlock { try? FileManager.default.removeItem(at: LocalFileRuntimeSetup.directory) }
    return LocalModel(id: "import:mine", displayName: "Mine", fileURL: source.fileURL)
  }

  func testAnImportedTextModelAnswersOnTheServerWithoutAnImageFile() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try importedRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine()
    let messages = [ChatMessage(role: .user, content: "Hello")]
    let prepared = try await runtime.prepare(messages: messages, image: nil, model: model)
    XCTAssertEqual(prepared.budget.contextWindow, 8_192)
    let reply = try await ScreenSearchContext.collect(runtime.stream(messages: prepared.messages, image: nil, model: model), maximumBytes: 100)
    XCTAssertEqual(reply, "fixture answer")
    let launches = try String(contentsOf: directory.appending(path: "launches"), encoding: .utf8)
    XCTAssertEqual(launches, "x", "Preparing and answering share one server")
    let arguments = try LlamaServerVisionEngine.arguments(model: model, port: 1, alias: "a")
    XCTAssertFalse(arguments.contains("--mmproj"))
    XCTAssertEqual(arguments.drop { $0 != "--ctx-size" }.dropFirst().first, "8192")
    let image = PreparedScreenImage(data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg", pixelWidth: 10, pixelHeight: 10)
    do {
      _ = try await runtime.prepare(messages: messages, image: image, model: model)
      XCTFail("A text-only model can't take an image")
    } catch { XCTAssertEqual(error as? ScreenRequestError, .textOnlyModel) }
    await runtime.unload()
  }

  /// A model trained on less than Enigma asks for gets only that from the server.
  func testAnImportedModelsChatFitsTheWindowTheServerGaveIt() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try importedRuntimeModel(in: directory)
    let long = [ChatMessage(role: .user, content: String(repeating: "word ", count: 3_600))]
    for (window, expected) in [("2048", 2_048), ("32768", 8_192), ("", 8_192)] {
      try Data(window.utf8).write(to: directory.appending(path: "window"))
      let runtime = LlamaServerVisionEngine()
      let prepared = try await runtime.prepare(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model)
      XCTAssertEqual(prepared.budget.contextWindow, expected, window)
      do {
        _ = try await runtime.prepare(messages: long, image: nil, model: model)
        XCTAssertEqual(expected, 8_192, "Too long for the model's own window")
      } catch { XCTAssertEqual(expected, 2_048, "\(error)") }
      await runtime.unload()
    }
  }

  /// Auto and tool turns plan a request before the server runs, so they know a small model's window too.
  func testARequestForASmallImportedModelIsPlannedForItsOwnWindow() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalModelInstallationStore(modelsDirectory: directory.appending(path: "Models"))
    func install(_ name: String, _ sizes: Data) throws -> LocalModel {
      let file = directory.appending(path: "\(name).gguf")
      try (GGUFFixture.header + Data(repeating: 0, count: 16) + sizes + GGUFFixture.template("{{ messages }}")).write(to: file)
      let installed = try store.install(LocalModel(id: "import:\(name)", displayName: name, fileURL: file))
      XCTAssertEqual(store.installedModels().first { $0.id == installed.id }, installed, "Read the same from the library")
      return installed
    }
    let large = try install("large", GGUFFixture.trained(on: 131_072))
    XCTAssertEqual(large.contextWindow, 8_192)
    XCTAssertEqual(try install("unsaid", Data()).contextWindow, 8_192)
    let small = try install("small", GGUFFixture.trained(on: 4_096))
    XCTAssertEqual(small.contextWindow, 4_096)

    let toolbox = AssistantToolbox(parts: [], requiredTool: nil, extraInstructions: [])
    let turns = (0..<13).map { ChatMessage(role: $0 % 2 == 0 ? .user : .assistant, content: String(repeating: "word ", count: 300)) }
    XCTAssertEqual(LocalToolAgent.budget(turns, model: small, toolbox: toolbox).contextWindow, 4_096)
    XCTAssertLessThan(try LocalToolAgent.prepare(turns, model: small, toolbox: toolbox).messages.count, turns.count)
    // About 5,000 tokens: too long for this model's window, not for the usual one.
    let long = String(repeating: "word ", count: 3_000)
    XCTAssertEqual(autoRoute(long, model: small)?.mode, .cloud)
    XCTAssertEqual(autoRoute(long, model: large)?.mode, .local)
  }

  /// Where Auto sends a message of this size, with a cloud model to fall back on.
  private func autoRoute(_ text: String, model: LocalModel) -> Route? {
    AutoRouter.decide(AutoRouter.Request(prompt: text, contextMessages: [], localModel: model,
                                         cloud: AutoRouter.CloudConfiguration(provider: .openAI, modelID: "cloud-model"))).route
  }

  /// Some imported models think whatever they're told, so half of every reply is kept for the answer.
  func testAnImportedModelCannotSpendItsWholeReplyThinking() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try importedRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine()
    let question = ChatMessage(role: .user, content: "Hello")
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [question], image: nil, model: model), maximumBytes: 100)
    _ = try? await runtime.completeTools(messages: [.init(role: "user", content: "Hello")], tools: [], model: model)
    await runtime.unload()
    let bodies = try String(contentsOf: directory.appending(path: "requests.jsonl"), encoding: .utf8).split(separator: "\n")
      .map { try JSONDecoder().decode(CodexValue.self, from: Data($0.utf8)) }
      .filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }
    XCTAssertEqual(bodies.count, 2)
    for body in bodies {
      XCTAssertEqual(body["reasoning_budget_tokens"].integer, (body["max_tokens"].integer ?? 0) / 2)
    }
  }

  func testACatalogueModelWithoutItsEngineIsReinstalled() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try? FileManager.default.removeItem(at: LocalFileRuntimeSetup.directory)
    var model = try controlledRuntimeModel(in: directory)
    model.catalogDescriptor = try XCTUnwrap(BundledLocalModels.models.first)
    try FileManager.default.removeItem(at: directory.appending(path: "controlled-server"))
    do {
      _ = try await LlamaServerVisionEngine().prepare(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model)
      XCTFail("Nothing can run it")
    } catch { XCTAssertEqual(error.localizedDescription, "This model's engine is missing. Reinstall the model in Settings → Models.") }
  }

  func testAModelWithoutAChatTemplateNeverStarts() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try importedRuntimeModel(in: directory, file: GGUFFixture.header + Data(repeating: 0, count: 24))
    let runtime = LlamaServerVisionEngine()
    do {
      _ = try await runtime.prepare(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model)
      XCTFail("It has no format to chat in")
    } catch { XCTAssertEqual(error.localizedDescription, "This model has no chat template. Choose a GGUF instruct/chat model.") }
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "launches").path))
  }

  func testAnImportedModelWithoutTheEngineSaysWhereToGetIt() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try importedRuntimeModel(in: directory)
    try FileManager.default.removeItem(at: LocalFileRuntimeSetup.directory)
    do {
      _ = try await LlamaServerVisionEngine().prepare(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model)
      XCTFail("Nothing can run it")
    } catch { XCTAssertEqual(error.localizedDescription, LocalFileToolsInstallation.neededText) }
  }

  // MARK: Failures

  /// Nothing a local reply does uses the internet or a provider, so its errors name neither.
  func testAFailedLocalReplyBlamesTheModelNotTheInternet() async throws {
    let cases = [("crash", "The local model stopped working. It may have run out of memory. Try again, or choose a smaller model in Settings → Models."),
                 ("break", "The local model stopped before finishing its reply. Try again."),
                 ("error", "The local model returned an error. Try again, or choose another model in Settings → Models."),
                 ("refuse", "The local model returned an error. Try again, or choose another model in Settings → Models.")]
    for (mode, expected) in cases {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = try controlledRuntimeModel(in: directory, mode: mode)
      let runtime = LlamaServerVisionEngine()
      do {
        _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
          image: nil, model: model), maximumBytes: 100)
        XCTFail(mode)
      } catch { XCTAssertEqual(error.localizedDescription, expected, mode) }
      let left = await runtime.runtimeProcessIdentifier()
      XCTAssertNil(left, mode)
    }
    let image = LocalInferenceError.serverError(hasImage: true).localizedDescription
    XCTAssertTrue(image.contains("screenshot"))
  }

  func testASilentServerSaysItTookTooLong() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory, mode: "hold")
    let runtime = LlamaServerVisionEngine(silenceLimit: 1)
    do {
      _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
        image: nil, model: model), maximumBytes: 100)
      XCTFail("Expected a time-out")
    } catch {
      XCTAssertEqual(error.localizedDescription,
                     "The local model took too long to answer. Try again, or choose a smaller model in Settings → Models.")
    }
    let left = await runtime.runtimeProcessIdentifier()
    XCTAssertNil(left)
  }

  /// A server that ends at once is started once more, and one macOS killed isn't.
  func testAServerThatEndsWhileLoadingIsStartedOnceMore() async throws {
    let cases: [(mode: String, launches: Int, error: String?)] = [
      ("exit-once", 2, nil), ("exit", 2, "could not load"), ("killed", 1, "memory ran out")]
    for (mode, launches, expected) in cases {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = try controlledRuntimeModel(in: directory, mode: mode)
      let runtime = LlamaServerVisionEngine()
      var message: String?
      do {
        _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
          image: nil, model: model), maximumBytes: 100)
      } catch { message = error.localizedDescription }
      if let expected { XCTAssertTrue(message?.contains(expected) == true, "\(mode): \(message ?? "no error")") } else { XCTAssertNil(message, mode) }
      XCTAssertEqual(try String(contentsOf: directory.appending(path: "launches"), encoding: .utf8).count, launches, mode)
      await runtime.unload()
    }
  }

  func testTheServersKeyIsNotInItsArguments() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine()
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
      image: nil, model: model), maximumBytes: 100)
    let log = try String(contentsOf: directory.appending(path: "requests.jsonl"), encoding: .utf8)
      .split(separator: "\n").map { try JSONDecoder().decode(CodexValue.self, from: Data($0.utf8)) }
    XCTAssertFalse(log.isEmpty)
    XCTAssertTrue(log.allSatisfy { $0["authorized"] == .bool(true) }, "Every request carries the key from the environment")
    XCTAssertTrue(log.allSatisfy { $0["exposed"] == .bool(false) })
    await runtime.unload()
  }

  func testAReplyAtItsLengthLimitSaysSo() async throws {
    for mode in ["length", ""] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = try controlledRuntimeModel(in: directory, mode: mode)
      let runtime = LlamaServerVisionEngine()
      let cutOffs = Mutex(0)
      let output = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
        image: nil, model: model, maximumTokens: nil, temperature: 0, onCutOff: { cutOffs.withLock { $0 += 1 } }), maximumBytes: 100)
      XCTAssertEqual(output, "fixture answer")
      XCTAssertEqual(cutOffs.withLock { $0 }, mode == "length" ? 1 : 0)
      await runtime.unload()
    }
  }

  func testAPerformanceCheckThatTakesTooLongSaysSo() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory, mode: "hold")
    let runtime = LlamaServerVisionEngine(benchmarkLimit: .seconds(2))
    do {
      _ = try await runtime.benchmark(model: model)
      XCTFail("Expected a time-out")
    } catch { XCTAssertTrue(error.localizedDescription.contains("took too long"), error.localizedDescription) }
    let left = await runtime.runtimeProcessIdentifier()
    XCTAssertNil(left)
  }

  /// One failed count is estimated, and the next is exact again.
  func testAPassingTokenizerFailureDoesNotEndExactCounts() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory, tokenizer: "busy")
    let runtime = LlamaServerVisionEngine()
    let messages = [ChatMessage(role: .user, content: String(repeating: "Unicode evidence 🌍 ", count: 60))]
    let estimated = try await runtime.prepare(messages: messages, image: nil, model: model)
    XCTAssertEqual(estimated, try LlamaServerVisionEngine.prepare(messages: messages, image: nil, model: model,
                                                                 countText: ContextEstimate.tokens))
    try Data("available".utf8).write(to: directory.appending(path: "tokenizer-mode"))
    let exact = try await runtime.prepare(messages: messages, image: nil, model: model)
    XCTAssertNotEqual(exact.inputTokenCount, estimated.inputTokenCount)
    await runtime.unload()
  }

  /// A model whose images are capped reserves only that much for one.
  func testAnImageReservesWhatItsModelIsCappedAt() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    for (id, tokens) in [("gemma-4-12b-q5_k_m", 1_024), ("qwen3.5-4b-q5_k_m", 4_096)] {
      var model = try fixture(in: directory)
      model.catalogDescriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == id })
      XCTAssertEqual(LlamaServerVisionEngine.imageTokens(for: model), tokens, id)
      let image = PreparedScreenImage(data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg", pixelWidth: 10, pixelHeight: 10)
      let messages = [ChatMessage(role: .user, content: "What is this?")]
      let with = try LlamaServerVisionEngine.prepare(messages: messages, image: image, model: model).inputTokenCount
      let without = try LlamaServerVisionEngine.prepare(messages: messages, image: nil, model: model).inputTokenCount
      XCTAssertEqual(with - without, tokens, id)
      let args = try LlamaServerVisionEngine.arguments(model: model, port: 1, alias: "a")
      XCTAssertEqual(args.drop { $0 != "--image-max-tokens" }.dropFirst().first, String(tokens), id)
    }
    XCTAssertEqual(LlamaServerVisionEngine.imageTokens(for: try fixture(in: directory)), 4_096)
  }

  func testUnavailableOrMalformedTokenizerFallsBackWithoutRepeatedEndpointRequests() async throws {
    for mode in ["unavailable", "malformed"] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = try controlledRuntimeModel(in: directory, tokenizer: mode)
      let runtime = LlamaServerVisionEngine()
      let messages = [ChatMessage(role: .user, content: "Small question")]
      let fallback = try LlamaServerVisionEngine.prepare(messages: messages, image: nil, model: model)
      for _ in 0..<2 {
        let prepared = try await runtime.prepare(messages: messages, image: nil, model: model)
        XCTAssertEqual(prepared, fallback)
      }
      let log = try String(contentsOf: directory.appending(path: "requests.jsonl"), encoding: .utf8)
        .split(separator: "\n").map { try JSONDecoder().decode(CodexValue.self, from: Data($0.utf8)) }
      XCTAssertEqual(log.filter { $0["path"].string == "/apply-template" }.count, 1)
      do {
        _ = try await runtime.prepare(messages: [ChatMessage(role: .user, content: String(repeating: "x", count: 10_000))], image: nil, model: model)
        XCTFail("Fallback must still enforce the full output reserve")
      } catch { XCTAssertTrue(error is ChatContextError) }
      await runtime.unload()
    }
  }

  func testCancellingTokenizerPreparationClosesRuntimeInsteadOfFallingBack() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine()
    let task = Task { try await runtime.prepare(messages: [ChatMessage(role: .user, content: "hold-tokenizer")], image: nil, model: model) }
    try await waitForRuntimeCondition { FileManager.default.fileExists(atPath: directory.appending(path: "tokenizer-started").path) }
    task.cancel()
    do { _ = try await task.value; XCTFail("Expected cancellation") }
    catch { XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled) }
    try await waitForRuntimeCondition { await runtime.runtimeProcessIdentifier() == nil }
  }

  func testResidentRuntimeReusesModelForTextImagesAndPlanningThenSwitchesAndUnloads() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine()
    let image = PreparedScreenImage(data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg", pixelWidth: 10, pixelHeight: 10)
    var firstPID: Int32?
    for inputImage in [nil, image, nil, image] {
      let output = try await ScreenSearchContext.collect(runtime.stream(
        messages: [ChatMessage(role: .user, content: "A controlled request")], image: inputImage, model: model), maximumBytes: 100)
      XCTAssertEqual(output, "fixture answer")
      let pid = await runtime.runtimeProcessIdentifier()
      XCTAssertNotNil(pid)
      if let firstPID { XCTAssertEqual(pid, firstPID, "Text/image stages must not reload the same model") }
      else { firstPID = pid }
    }
    let replacement = LocalModel(id: "replacement", displayName: "Replacement", fileURL: model.fileURL,
      visionConfiguration: model.visionConfiguration)
    _ = try await ScreenSearchContext.collect(runtime.stream(
      messages: [ChatMessage(role: .user, content: "Switch")], image: nil, model: replacement), maximumBytes: 100)
    let nextPID = await runtime.runtimeProcessIdentifier()
    XCTAssertNotEqual(nextPID, firstPID)
    await runtime.unload()
    let unloaded = await runtime.runtimeProcessIdentifier()
    XCTAssertNil(unloaded)
    for pid in [firstPID, nextPID].compactMap({ $0 }) {
      try await waitForRuntimeCondition { Darwin.kill(pid, 0) != 0 }
    }
  }

  func testResidentRuntimeCancellationAndIdleCleanupReleaseTheChild() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine(idleDelay: .milliseconds(30))
    let task = Task {
      try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "hold")],
        image: nil, model: model), maximumBytes: 100)
    }
    let marker = directory.appending(path: "request-started")
    try await waitForRuntimeCondition { FileManager.default.fileExists(atPath: marker.path) }
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(pid)
    task.cancel()
    do { _ = try await task.value; XCTFail("Expected cancellation") } catch { }
    // The server stays for the next turn, until it has been idle.
    try await waitForRuntimeCondition { await runtime.runtimeProcessIdentifier() == nil }
    if let pid { try await waitForRuntimeCondition { Darwin.kill(pid, 0) != 0 } }
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Retry")],
      image: nil, model: model), maximumBytes: 100)
    try await waitForRuntimeCondition { await runtime.runtimeProcessIdentifier() == nil }
  }

  func testResidentRuntimeDefaultIdleDeadlineReleasesPreparedAndGeneratedModels() async throws {
    for prepareOnly in [true, false] {
      let directory = try temporaryDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = try controlledRuntimeModel(in: directory)
      let deadline = ControlledLocalIdleSleep()
      let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
      addTeardownBlock { await runtime.unload(); await deadline.close() }
      let messages = [ChatMessage(role: .user, content: "Hello")]
      if prepareOnly {
        _ = try await runtime.prepare(messages: messages, image: nil, model: model)
      } else {
        _ = try await ScreenSearchContext.collect(runtime.stream(messages: messages, image: nil, model: model), maximumBytes: 100)
      }
      await fulfillment(of: [deadline.armed[0]], timeout: 2)
      let identifier = await runtime.runtimeProcessIdentifier()
      let pid = try XCTUnwrap(identifier)
      let delays = await deadline.delays
      XCTAssertEqual(delays, [.seconds(60)])

      await deadline.expire(0)
      try await waitForRuntimeCondition { await runtime.runtimeProcessIdentifier() == nil }
      try await waitForRuntimeCondition { Darwin.kill(pid, 0) != 0 }
    }
  }

  func testResidentRuntimeOldIdleDeadlineCannotInterruptFollowup() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory)
    let deadline = ControlledLocalIdleSleep(expectedSleeps: 3)
    let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
    addTeardownBlock { await runtime.unload(); await deadline.close() }
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
      image: nil, model: model), maximumBytes: 100)
    await fulfillment(of: [deadline.armed[0]], timeout: 2)
    let originalPID = await runtime.runtimeProcessIdentifier()

    let followup = Task {
      try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "hold")],
        image: nil, model: model), maximumBytes: 100)
    }
    defer { followup.cancel() }
    try await waitForRuntimeCondition { FileManager.default.fileExists(atPath: directory.appending(path: "request-started").path) }
    await deadline.expire(0)
    let activePID = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(activePID, originalPID)
    followup.cancel()
    do { _ = try await followup.value; XCTFail("Expected cancellation") } catch { }
    await fulfillment(of: [deadline.armed[1]], timeout: 2)

    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Retry")],
      image: nil, model: model), maximumBytes: 100)
    await fulfillment(of: [deadline.armed[2]], timeout: 2)
    await deadline.expire(1)
    let retryPID = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(retryPID, originalPID, "A stop keeps the server, and its own deadline doesn't end the next turn's")
    await deadline.expire(2)
    try await waitForRuntimeCondition { await runtime.runtimeProcessIdentifier() == nil }
    if let retryPID { try await waitForRuntimeCondition { Darwin.kill(retryPID, 0) != 0 } }
  }

  func testApplicationTerminationDoesNotLeaveTheModelProcessRunning() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try controlledRuntimeModel(in: directory)
    let runtime = LlamaServerVisionEngine()
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
      image: nil, model: model), maximumBytes: 100)
    let identifier = await runtime.runtimeProcessIdentifier()
    let pid = try XCTUnwrap(identifier)
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
    try await waitForRuntimeCondition { Darwin.kill(pid, 0) != 0 }
    await runtime.unload()
  }

  private func waitForRuntimeCondition(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !(await condition()) {
      guard ContinuousClock.now < deadline else { XCTFail("Runtime condition did not complete"); return }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  private func controlledRuntimeModel(in directory: URL, tokenizer: String = "available", mode: String = "") throws -> LocalModel {
    let source = try fixture(in: directory)
    let server = directory.appending(path: "controlled-server")
    try Data(tokenizer.utf8).write(to: directory.appending(path: "tokenizer-mode"))
    try Data(mode.utf8).write(to: directory.appending(path: "mode"))
    let script = #"""
    #!/usr/bin/python3
    import http.server, json, os, signal, sys, pathlib, threading
    root = pathlib.Path(__file__).parent
    mode = (root / 'mode').read_text()
    with (root / 'launches').open('a') as log: log.write('x')
    if mode == 'exit' or mode == 'exit-once' and (root / 'launches').read_text() == 'x': sys.exit(1)
    if mode == 'killed': os.kill(os.getpid(), signal.SIGKILL)
    port = int(sys.argv[sys.argv.index('--port') + 1])
    alias = sys.argv[sys.argv.index('--alias') + 1]
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def do_GET(self):
            self.send_response(200); self.end_headers()
            window = (root / 'window').read_text() if (root / 'window').exists() else ''
            if self.path == '/props' and window:
                self.wfile.write(json.dumps({'default_generation_settings': {'n_ctx': int(window)}}).encode()); return
            self.wfile.write(json.dumps({'data': [{'id': alias}]} if self.path == '/v1/models' else {'status': 'ok'}).encode())
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            key = os.environ.get('LLAMA_API_KEY', '')
            with (root / 'requests.jsonl').open('a') as log:
                log.write(json.dumps({'path': self.path, 'body': body, 'exposed': key in ' '.join(sys.argv),
                                      'authorized': key != '' and self.headers.get('Authorization') == 'Bearer ' + key}) + '\n')
            if self.path in ['/apply-template', '/tokenize']:
                tokenizer = (root / 'tokenizer-mode').read_text()
                if tokenizer == 'busy':
                    self.send_response(503); self.end_headers(); return
                if tokenizer == 'unavailable':
                    self.send_response(404); self.end_headers(); return
                if self.path == '/tokenize' and 'hold-tokenizer' in body['content']:
                    (root / 'tokenizer-started').write_text('ready')
                    threading.Event().wait()
                result = {'prompt': json.dumps(body['messages'], ensure_ascii=False)} if self.path == '/apply-template' else {'tokens': list(range((len(body['content']) + 3) // 4))}
                if tokenizer == 'malformed' and self.path == '/tokenize': result = {'tokens': 'invalid'}
                self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers()
                self.wfile.write(json.dumps(result).encode()); return
            if mode == 'refuse':
                self.send_response(500); self.end_headers(); self.wfile.write(b'no'); return
            self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
            if mode in ['crash', 'break', 'error', 'length']:
                self.wfile.write(b'data: {"choices":[{"delta":{"content":"fixture answer"}}]}\n\n')
                if mode == 'error': self.wfile.write(b'data: {"error":{"message":"no"}}\n\n')
                if mode == 'length': self.wfile.write(b'data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\ndata: [DONE]\n\n')
                self.wfile.flush()
                if mode == 'crash': os._exit(3)
                return
            if mode == 'hold' or body['messages'][-1]['content'] == 'hold':
                pathlib.Path(__file__).with_name('request-started').write_text('ready')
                self.wfile.write(b': waiting\n\n'); self.wfile.flush(); threading.Event().wait()
            else:
                self.wfile.write(b'data: {"choices":[{"delta":{"content":"fixture answer"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')
                self.wfile.flush()
    http.server.ThreadingHTTPServer(('127.0.0.1', port), Handler).serve_forever()
    """#
    try Data(script.utf8).write(to: server)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
    return LocalModel(id: source.id, displayName: source.displayName, fileURL: source.fileURL,
      visionConfiguration: LocalVisionConfiguration(projectorURL: source.visionConfiguration!.projectorURL, serverExecutableURL: server))
  }

  private func downloadSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [VisionDownloadProtocol.self]
    return URLSession(configuration: configuration)
  }

  private func downloadFixture(in directory: URL, runnable: Bool = true) throws
    -> (descriptor: LocalVisionModelDescriptor, runtime: LocalVisionRuntime, source: LocalModel) {
    let source = try fixture(in: directory)
    let input = try XCTUnwrap(BundledLocalModels.models[0].visionDescriptor)
    func artifact(_ url: URL, _ bytes: Data) -> VerifiedModelArtifact {
      // Unique URLs isolate simultaneous test processes while retaining pinned paths.
      let url = URL(string: url.absoluteString + "?fixture=" + directory.lastPathComponent)!
      VisionDownloadProtocol.set(url, data: bytes)
      return VerifiedModelArtifact(url: url, expectedByteCount: Int64(bytes.count),
        checksumSHA256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    let descriptor = LocalVisionModelDescriptor(id: input.id, displayName: input.displayName, summary: input.summary,
      model: artifact(input.model.url, try Data(contentsOf: source.fileURL)),
      projector: artifact(input.projector.url, try Data(contentsOf: source.visionConfiguration!.projectorURL)),
      estimatedRuntimeMemory: 1024)
    let runtimeRoot = directory.appending(path: LocalVisionRuntime.directoryName)
    try FileManager.default.createDirectory(at: runtimeRoot, withIntermediateDirectories: true)
    let server = runtimeRoot.appending(path: "llama-server")
    try Data((runnable ? "#!/bin/sh\nprintf '%s' '--mmproj --offline'\n" : "#!/bin/sh\nexit 1\n").utf8).write(to: server)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
    let archive = directory.appending(path: "runtime.tar.gz")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    // PrismML's archives list the folder they were made in as "./", so this one does too.
    process.arguments = ["-czf", archive.path, "-C", directory.path, "--no-recursion", "./",
                         LocalVisionRuntime.directoryName, LocalVisionRuntime.directoryName + "/llama-server"]
    try process.run()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    let bytes = try Data(contentsOf: archive)
    let runtimeURL = LocalVisionRuntime.bundled.archive.url
    VisionDownloadProtocol.set(runtimeURL, data: bytes)
    let runtime = LocalVisionRuntime(archive: VerifiedModelArtifact(url: runtimeURL, expectedByteCount: Int64(bytes.count),
      checksumSHA256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()))
    return (descriptor, runtime, source)
  }

  private func fixture(in directory: URL) throws -> LocalModel {
    let model = directory.appendingPathComponent("model.gguf")
    let projector = directory.appendingPathComponent("mmproj.gguf")
    let bytes = Data([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0]) + Data(repeating: 0, count: 24)
    try bytes.write(to: model)
    // Not the model's own bytes: files with one checksum would share a partial file.
    try (bytes.dropLast() + [1]).write(to: projector)
    return LocalModel(id: "visual", displayName: "Vision", fileURL: model,
      visionConfiguration: LocalVisionConfiguration(projectorURL: projector, serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true")))
  }

  private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("LocalVisionTests-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
}

private actor VisionProgressProbe {
  var values: [ModelDownloadProgress] = []
  func record(_ progress: ModelDownloadProgress) { values.append(progress) }
}

private actor VisionDownloadGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var released = false
  func wait(onReady: @Sendable () -> Void) async {
    guard !released else { return }
    await withCheckedContinuation { continuation = $0; onReady() }
  }
  func release() { released = true; continuation?.resume(); continuation = nil }
}

private final class VisionDownloadProtocol: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var responses: [URL: (Data, Int)] = [:]
  nonisolated(unsafe) private static var failures: [URL: URLError.Code] = [:]
  nonisolated(unsafe) private static var requests: [URL: Int] = [:]
  static func set(_ url: URL, data: Data, status: Int = 200) { lock.withLock { responses[url] = (data, status) } }
  static func data(for url: URL) -> Data? { lock.withLock { responses[url]?.0 } }
  /// Fails every request for `url` with `code` (nil restores the response) and resets its request count.
  static func fail(_ url: URL, with code: URLError.Code?) { lock.withLock { failures[url] = code; requests[url] = 0 } }
  static func requestCount(for url: URL) -> Int { lock.withLock { requests[url] ?? 0 } }
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let failure = request.url.flatMap { url in
      Self.lock.withLock { () -> URLError.Code? in Self.requests[url, default: 0] += 1; return Self.failures[url] }
    }
    if let failure { client?.urlProtocol(self, didFailWithError: URLError(failure)); return }
    guard let url = request.url, let (data, status) = Self.lock.withLock({ Self.responses[url] }) else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return
    }
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() { }
}

private actor VisionDownloadEngineFixture: ScriptedLocalEngine {
  let model: LocalModel
  var calls = 0
  private var started: XCTestExpectation?
  private var continuation: CheckedContinuation<Void, Never>?
  private var installed: [LocalModel] = []
  init(model: LocalModel) { self.model = model }
  func setStarted(_ expectation: XCTestExpectation) { started = expectation }
  func complete() { continuation?.resume(); continuation = nil }
  func download(_ descriptor: LocalModelDescriptor,
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    calls += 1
    await progress(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2))
    await withCheckedContinuation { continuation = $0; started?.fulfill() }
    if Task.isCancelled { throw URLError(.cancelled) }
    installed = [model]
    return model
  }
  func install(_ model: LocalModel) async throws { }
  func installedModel() async -> LocalModel? { nil }
  func installedModels() async -> [LocalModel] { installed }
  func selectModel(id: String) async throws { }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { $0.finish() } }
  func unload() async { }
}

/// A paused response proves that progress, cancellation, and byte limits work
/// before download completion, without timing sleeps or external networking.
private final class StreamingArtifactProtocol: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var responses: [URL: (Data, VisionDownloadGate)] = [:]
  private let producerLock = NSLock()
  private var producer: Task<Void, Never>?
  static func set(_ url: URL, data: Data, gate: VisionDownloadGate) { lock.withLock { responses[url] = (data, gate) } }
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    guard let url = request.url, let (data, gate) = Self.lock.withLock({ Self.responses.removeValue(forKey: url) }) else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return
    }
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Length": String(data.count)])!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(data.prefix(data.count / 2)))
    producerLock.withLock {
      producer = Task { @Sendable [self, data, gate] in
        await gate.wait(onReady: {})
        guard !Task.isCancelled else { return }
        client?.urlProtocol(self, didLoad: Data(data.suffix(data.count - data.count / 2)))
        client?.urlProtocolDidFinishLoading(self)
      }
    }
  }
  override func stopLoading() { producerLock.withLock { producer?.cancel() } }
}
