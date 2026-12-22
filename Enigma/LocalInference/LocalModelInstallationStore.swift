import Foundation

struct LocalModelInstallationStore: Sendable {
  struct FileOperations: Sendable {
    var copyItem: @Sendable (URL, URL) throws -> Void = {
      try FileManager.default.copyItem(at: $0, to: $1)
    }
    var moveItem: @Sendable (URL, URL) throws -> Void = {
      try FileManager.default.moveItem(at: $0, to: $1)
    }
    var writeMetadata: @Sendable (Data, URL) throws -> Void = {
      try $0.write(to: $1, options: .atomic)
    }
    var removeItem: @Sendable (URL) throws -> Void = {
      try FileManager.default.removeItem(at: $0)
    }
  }

  private struct Record: Codable {
    let id: String
    let displayName: String
    let fileName: String
    var catalogDescriptor: LocalModelDescriptor? = nil
    var visionConfiguration: LocalVisionConfiguration? = nil
    /// The whole record as it was saved, when this version can't read it (a newer one wrote it, or
    /// it is damaged). It isn't listed, but it is saved again unchanged, and the ID and files that
    /// could still be read keep those files from being removed. Installing the same model replaces it.
    var unread: CodexValue? = nil

    private enum CodingKeys: CodingKey { case id, displayName, fileName, catalogDescriptor, visionConfiguration }

    init(id: String, displayName: String, fileName: String, catalogDescriptor: LocalModelDescriptor?,
         visionConfiguration: LocalVisionConfiguration?) {
      self.id = id
      self.displayName = displayName
      self.fileName = fileName
      self.catalogDescriptor = catalogDescriptor
      self.visionConfiguration = visionConfiguration
    }

    init(from decoder: Decoder) throws {
      guard let values = try? decoder.container(keyedBy: CodingKeys.self) else {
        // Not even an object.
        self.init(id: "", displayName: "", fileName: "", catalogDescriptor: nil, visionConfiguration: nil)
        unread = try CodexValue(from: decoder)
        return
      }
      let isRead = (try? values.decode(String.self, forKey: .displayName)) != nil
        && Self.reads(LocalModelDescriptor.self, .catalogDescriptor, in: values)
        && Self.reads(LocalVisionConfiguration.self, .visionConfiguration, in: values)
      let id = try? values.decode(String.self, forKey: .id), fileName = try? values.decode(String.self, forKey: .fileName)
      self.init(id: id ?? "", displayName: (try? values.decode(String.self, forKey: .displayName)) ?? "",
                fileName: fileName ?? "",
                catalogDescriptor: try? values.decode(LocalModelDescriptor.self, forKey: .catalogDescriptor),
                visionConfiguration: try? values.decode(LocalVisionConfiguration.self, forKey: .visionConfiguration))
      if !isRead || id == nil || fileName == nil { unread = try CodexValue(from: decoder) }
    }

    private static func reads<T: Decodable>(_ type: T.Type, _ key: CodingKeys, in values: KeyedDecodingContainer<CodingKeys>) -> Bool {
      (try? values.decodeIfPresent(type, forKey: key)) != nil || !values.contains(key) || (try? values.decodeNil(forKey: key)) == true
    }

    func encode(to encoder: Encoder) throws {
      if let unread { return try unread.encode(to: encoder) }
      var values = encoder.container(keyedBy: CodingKeys.self)
      try values.encode(id, forKey: .id)
      try values.encode(displayName, forKey: .displayName)
      try values.encode(fileName, forKey: .fileName)
      try values.encodeIfPresent(catalogDescriptor, forKey: .catalogDescriptor)
      try values.encodeIfPresent(visionConfiguration, forKey: .visionConfiguration)
    }
  }

  private struct Library: Codable {
    var selectedModelID: String?
    var models: [Record]
  }

  private let modelsDirectory: URL
  private let recordURL: URL
  private let fileOperations: FileOperations
  /// The window a catalogue package runs at on this Mac (F35); nil keeps the package's.
  private let contextWindow: @Sendable (LocalModelDescriptor) -> Int?

  // Downloads and imports can finish on different executors/store instances.
  // Serialize library transactions, including cleanup, within this process.
  private static let libraryLock = NSLock()

  var modelsDirectoryURL: URL { modelsDirectory }

  /// The folder a download is put together in, locked while its owner runs.
  static let stagingPrefix = ".download-"

  init(modelsDirectory: URL? = nil, fileOperations: FileOperations = FileOperations(),
       contextWindow: @escaping @Sendable (LocalModelDescriptor) -> Int? = LocalContextWindowChoice.current) {
    let resolvedDirectory = modelsDirectory ?? EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight/Models", directoryHint: .isDirectory)
    self.modelsDirectory = resolvedDirectory
    recordURL = resolvedDirectory.appending(path: "installed-model.json")
    self.fileOperations = fileOperations
    self.contextWindow = contextWindow
  }

  /// Throws when the list of installed models can't be read, so nothing is downloaded or copied
  /// that couldn't be installed.
  func checkLibrary() throws {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    _ = try loadLibrary()
  }

  /// Sets an unreadable list aside, under a name nothing else has, so models can be installed again.
  func startNewLibrary() throws {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    do {
      _ = try loadLibrary()
      return
    } catch LocalInferenceError.unreadableLibrary {}
    var kept = modelsDirectory.appending(path: "installed-model.unreadable.json")
    var number = 2
    while FileManager.default.fileExists(atPath: kept.path) {
      kept = modelsDirectory.appending(path: "installed-model.unreadable-\(number).json")
      number += 1
    }
    try fileOperations.moveItem(recordURL, kept)
  }

  /// Installs a copy of the model's files. `movesFiles` moves them instead, for a download already
  /// in this folder, and puts them back if the install fails.
  func install(_ model: LocalModel, movesFiles: Bool = false) throws -> LocalModel {
    try Task.checkCancellation()
    let sourceURL = model.fileURL.standardizedFileURL
    guard sourceURL.pathExtension.lowercased() == "gguf",
          FileManager.default.isReadableFile(atPath: sourceURL.path) else {
      throw LocalInferenceError.invalidModelFile
    }

    if model.supportsVision { try LocalVisionModelValidation.validate(model) }

    // Refuse to replace unreadable/corrupt metadata with an empty library.
    try checkLibrary()
    try FileManager.default.createDirectory(
      at: modelsDirectory,
      withIntermediateDirectories: true
    )
    // Every import gets a fresh immutable file, including same-ID replacement.
    // The atomic metadata write is the commit point; existing bytes stay intact
    // until then. moveItem refuses to overwrite an occupied destination.
    let installationID = UUID().uuidString
    let fileName = "model-\(installationID).gguf"
    let destinationURL = modelsDirectory.appending(path: fileName)
    let projectorDestination = modelsDirectory.appending(path: "mmproj-\(installationID).gguf")
    var files = [(source: sourceURL, ready: sourceURL, destination: destinationURL)]
    if let vision = model.visionConfiguration {
      files.append((vision.projectorURL, vision.projectorURL, projectorDestination))
    }
    // A copy from another drive can take minutes, so nothing waits for the library meanwhile.
    defer { if !movesFiles { for file in files where file.ready != file.source { try? fileOperations.removeItem(file.ready) } } }
    if !movesFiles {
      for index in files.indices {
        files[index].ready = modelsDirectory.appending(
          path: ".installing-\(index == 0 ? "" : "mmproj-")\(installationID).gguf")
        try fileOperations.copyItem(files[index].source, files[index].ready)
        try Task.checkCancellation()
      }
    }
    let installedVision = model.visionConfiguration.map {
      LocalVisionConfiguration(projectorURL: projectorDestination,
        serverExecutableURL: $0.serverExecutableURL, contextWindow: $0.contextWindow,
        managedRuntimeDirectory: $0.managedRuntimeDirectory, packageRevision: $0.packageRevision)
    }

    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    // Another install may have finished during the copy.
    var library = try loadLibrary()
    let replacedRecords = library.models.filter { $0.id == model.id }
    let record = Record(id: model.id, displayName: model.displayName, fileName: fileName,
                        catalogDescriptor: model.catalogDescriptor, visionConfiguration: installedVision)
    var moved: [(source: URL, ready: URL, destination: URL)] = []
    do {
      for file in files {
        try fileOperations.moveItem(file.ready, file.destination)
        moved.append(file)
      }
      // An import may be the only copy; a catalogue package can be downloaded again.
      if model.catalogDescriptor != nil { excludeFromBackup(record) }
      library.models.removeAll { $0.id == record.id }
      library.models.append(record)
      // Multimodal upgrades preserve the current selection. A new main package
      // becomes selected only at the same atomic commit as its complete files.
      if library.selectedModelID == nil || !model.supportsVision
        || (model.catalogDescriptor?.supportsVision == true && replacedRecords.isEmpty) {
        library.selectedModelID = record.id
      }
      try Task.checkCancellation()
      try saveLibrary(library)
    } catch {
      for file in moved.reversed() {
        if movesFiles { try? fileOperations.moveItem(file.destination, file.source) }
        else { try? fileOperations.removeItem(file.destination) }
      }
      throw error
    }

    // Legacy IDs may already share a file. Never remove another record's bytes.
    // Cleanup failure leaves an unused file, not a failed/rolled-back install.
    let retainedPaths = library.models.compactMap(modelFileURL(from:))
      .map { $0.resolvingSymlinksInPath().path }
    for previous in replacedRecords {
      guard let previousURL = modelFileURL(from: previous),
            !retainedPaths.contains(where: {
              $0.caseInsensitiveCompare(previousURL.resolvingSymlinksInPath().path) == .orderedSame
            }) else { continue }
      try? fileOperations.removeItem(previousURL)
      if let runtime = previous.visionConfiguration?.managedRuntimeDirectory,
         runtime.deletingLastPathComponent().standardizedFileURL == modelsDirectory.standardizedFileURL,
         runtime.lastPathComponent.hasPrefix("vision-runtime-"),
         !library.models.contains(where: { $0.visionConfiguration?.managedRuntimeDirectory == runtime }) {
        try? fileOperations.removeItem(runtime)
      }
      if let projector = previous.visionConfiguration?.projectorURL,
         projector.deletingLastPathComponent().standardizedFileURL == modelsDirectory.standardizedFileURL,
         !library.models.contains(where: { $0.visionConfiguration?.projectorURL == projector }) {
        try? fileOperations.removeItem(projector)
      }
    }
    return LocalModel(id: record.id, displayName: record.displayName, fileURL: destinationURL, catalogDescriptor: record.catalogDescriptor, visionConfiguration: installedVision,
                      runtimeContextWindow: runtimeWindow(of: record, at: destinationURL))
  }

  func installedModel() -> LocalModel? {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    guard let library = try? loadLibrary(),
          let selectedModelID = library.selectedModelID,
          let record = library.models.first(where: { $0.id == selectedModelID }) else { return nil }
    return localModel(from: record)
  }

  func installedModels() -> [LocalModel] {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    return ((try? loadLibrary())?.models ?? []).compactMap(localModel(from:))
      .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
  }

  func selectModel(id: String) throws {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    var library = try loadLibrary()
    guard let record = library.models.first(where: { $0.id == id }),
          localModel(from: record) != nil else {
      throw LocalInferenceError.unknownInstalledModel
    }
    library.selectedModelID = id
    try saveLibrary(library)
  }

  func deleteModel(id: String) throws {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }

    var library = try loadLibrary()
    guard let record = library.models.first(where: { $0.id == id }) else {
      throw LocalInferenceError.unknownInstalledModel
    }
    let remainingRecords = library.models.filter { $0.id != id }
    var retainedPaths = Set(remainingRecords.compactMap(modelFileURL(from:)).map {
      $0.resolvingSymlinksInPath().path
    })
    for remaining in remainingRecords {
      if let projector = remaining.visionConfiguration?.projectorURL {
        retainedPaths.insert(projector.resolvingSymlinksInPath().path)
      }
      if let runtime = remaining.visionConfiguration?.managedRuntimeDirectory {
        retainedPaths.insert(runtime.resolvingSymlinksInPath().path)
      }
    }

    var resources: [URL] = []
    func appendManagedResource(_ url: URL?) {
      guard let url,
            !retainedPaths.contains(url.resolvingSymlinksInPath().path),
            !resources.contains(where: {
              $0.standardizedFileURL == url.standardizedFileURL
            }) else { return }
      resources.append(url)
    }
    appendManagedResource(modelFileURL(from: record))
    if let projector = record.visionConfiguration?.projectorURL,
       projector.deletingLastPathComponent().standardizedFileURL == modelsDirectory.standardizedFileURL {
      appendManagedResource(projector)
    }
    if let runtime = record.visionConfiguration?.managedRuntimeDirectory,
       runtime.deletingLastPathComponent().standardizedFileURL == modelsDirectory.standardizedFileURL,
       runtime.lastPathComponent.hasPrefix("vision-runtime-") {
      appendManagedResource(runtime)
    }

    // Move managed resources aside first so a metadata failure can restore the
    // complete installation. The atomic library write is the deletion commit.
    let deletionID = UUID().uuidString
    var stagedResources: [(source: URL, staged: URL)] = []
    do {
      for source in resources
      where FileManager.default.fileExists(atPath: source.path) {
        // With its own name, so a delete that never finished can be undone.
        let staged = modelsDirectory.appending(path: "\(Self.deletionPrefix)\(deletionID)-\(source.lastPathComponent)")
        try fileOperations.moveItem(source, staged)
        stagedResources.append((source, staged))
      }
    } catch {
      for resource in stagedResources.reversed() {
        try? fileOperations.moveItem(resource.staged, resource.source)
      }
      throw error
    }

    library.models = remainingRecords
    if library.selectedModelID == id {
      library.selectedModelID = remainingRecords.compactMap(localModel(from:)).first?.id
    }
    do {
      try saveLibrary(library)
    } catch {
      for resource in stagedResources.reversed() {
        try? fileOperations.moveItem(resource.staged, resource.source)
      }
      throw error
    }

    // Cleanup after the commit is best effort. A failed cleanup can only leave
    // an unreferenced hidden tombstone, never a selectable partial model.
    for resource in stagedResources {
      try? fileOperations.removeItem(resource.staged)
    }
  }

  /// The installed file with exactly these bytes by its record, which a package that shares it can
  /// copy instead of downloading. The caller still checks what it copied.
  func installedFile(matching artifact: VerifiedModelArtifact) -> URL? {
    Self.file(matching: artifact, in: installedModels())
  }

  private static func file(matching artifact: VerifiedModelArtifact, in models: [LocalModel]) -> URL? {
    for model in models {
      guard let installed = model.catalogDescriptor?.visionDescriptor else { continue }
      for (part, file) in [(installed.model, model.fileURL), (installed.projector, model.visionConfiguration?.projectorURL)] {
        guard let file, part.checksumSHA256 == artifact.checksumSHA256, part.expectedByteCount == artifact.expectedByteCount,
              FileManager.default.byteCount(atPath: file.path) == artifact.expectedByteCount else { continue }
        return file
      }
    }
    return nil
  }

  /// What installing each package wouldn't download, by its ID: files another installed package
  /// shares with it, and what a stopped download left.
  func bytesOnHand(for descriptors: [LocalModelDescriptor]) -> [String: Int64] {
    let models = installedModels()
    return descriptors.reduce(into: [:]) { bytes, descriptor in
      bytes[descriptor.id] = [descriptor.visionDescriptor?.model, descriptor.visionDescriptor?.projector].compactMap { $0 }.reduce(0) {
        $0 + (Self.file(matching: $1, in: models) == nil ? PartialDownload.byteCount(of: $1, in: modelsDirectory) : $1.expectedByteCount)
      }
    }
  }

  /// Keeps the files a catalogue package can download again out of Time Machine, in installs
  /// made before that was done as they were installed.
  func excludeCataloguePackagesFromBackup() {
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    for record in (try? loadLibrary())?.models ?? [] where record.catalogDescriptor != nil { excludeFromBackup(record) }
  }

  private func excludeFromBackup(_ record: Record) {
    for url in [modelFileURL(from: record), record.visionConfiguration?.projectorURL,
                record.visionConfiguration?.managedRuntimeDirectory] {
      if let url, url.deletingLastPathComponent().standardizedFileURL == modelsDirectory.standardizedFileURL {
        FileManager.default.excludeFromBackup(url)
      }
    }
  }

  private static let deletionPrefix = ".deleting-"

  /// Removes what a quit, a crash or an update in the middle of an install or a delete left behind:
  /// hidden names that only Enigma makes, and only when nothing can still be using them. Installed
  /// files (`model-*`, `mmproj-*`, `vision-runtime-*`) are never touched, even if no record names
  /// them, because a record may still be on its way.
  func removeAbandonedStaging(now: Date = Date()) {
    let day: TimeInterval = 24 * 60 * 60
    // Relative to the Models folder's parent, where the file-tools runtime is staged.
    for directory in [modelsDirectory, modelsDirectory.deletingLastPathComponent()] {
      for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] {
        let url = directory.appending(path: name)
        func isOlder(than age: TimeInterval) -> Bool {
          Self.newestChange(in: url).map { now.timeIntervalSince($0) > age } ?? false
        }
        func isStaging(_ prefix: String, suffix: String = "") -> Bool {
          name.hasPrefix(prefix) && name.hasSuffix(suffix)
            && UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count))) != nil
        }
        if directory != modelsDirectory {
          if isStaging(".file-tools-"), isOlder(than: day) { try? fileOperations.removeItem(url) }
        } else if isStaging(Self.stagingPrefix) {
          // Its owner may be about to lock it.
          guard isOlder(than: 60), let lock = FileLock(url) else { continue }
          try? fileOperations.removeItem(url)
          lock.release()
        } else if name.hasPrefix(PartialDownload.prefix) {
          guard name.dropFirst(PartialDownload.prefix.count).wholeMatch(of: /[0-9a-f]{64}/) != nil,
                isOlder(than: PartialDownload.lifetime), let lock = FileLock(url) else { continue }
          try? fileOperations.removeItem(url)
          lock.release()
        } else if isStaging(".vision-download-") || isStaging(".installing-", suffix: ".gguf")
                    || isStaging(".installing-mmproj-", suffix: ".gguf") {
          // Older versions' downloads, and copies, which nothing locks.
          if isOlder(than: day) { try? fileOperations.removeItem(url) }
        } else if name.hasPrefix(Self.deletionPrefix), isOlder(than: day) {
          finishDeletion(of: url)
        }
      }
    }
  }

  /// Finishes a delete that was cut short, or undoes it if the library still names the file.
  private func finishDeletion(of url: URL) {
    let rest = url.lastPathComponent.dropFirst(Self.deletionPrefix.count)
    guard UUID(uuidString: String(rest.prefix(36))) != nil, rest.dropFirst(36).first == "-" else { return }
    let name = String(rest.dropFirst(37))
    Self.libraryLock.lock()
    defer { Self.libraryLock.unlock() }
    guard let library = try? loadLibrary(),
          // One this version can't read could be the one that names it.
          library.models.allSatisfy({ $0.unread == nil || !$0.fileName.isEmpty && $0.visionConfiguration != nil }) else { return }
    let named = library.models.flatMap { record in
      [modelFileURL(from: record), record.visionConfiguration?.projectorURL, record.visionConfiguration?.managedRuntimeDirectory]
        .compactMap { $0 }
    }
    if Int(name) != nil {
      // An older version's number in place of the name: it could be any file that is missing.
      guard named.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return }
    } else if let original = named.first(where: { $0.lastPathComponent == name }),
              !FileManager.default.fileExists(atPath: original.path) {
      try? fileOperations.moveItem(url, original)
      return
    }
    try? fileOperations.removeItem(url)
  }

  /// The last change to an item or anything in it. Not its modification date, which a copy
  /// inherits, nor a folder's own, which stays while a file inside it grows.
  private static func newestChange(in url: URL) -> Date? {
    let key = URLResourceKey.attributeModificationDateKey
    func change(_ url: URL) -> Date? { (try? url.resourceValues(forKeys: [key]))?.attributeModificationDate }
    guard var newest = change(url) else { return nil }
    let contents = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [key])
    while let item = contents?.nextObject() as? URL {
      if let date = change(item) { newest = max(newest, date) }
    }
    return newest
  }

  private func saveLibrary(_ library: Library) throws {
    try fileOperations.writeMetadata(JSONEncoder().encode(library), recordURL)
  }

  private func loadLibrary() throws -> Library {
    let data: Data
    do {
      data = try Data(contentsOf: recordURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return Library(selectedModelID: nil, models: [])
    }
    if var library = try? JSONDecoder().decode(Library.self, from: data) {
      for index in library.models.indices {
        library.models[index].visionConfiguration = library.models[index].visionConfiguration.map(inThisFolder)
      }
      return library
    }
    // Checkpoint 3 stored a single record. Keep that model when upgrading.
    guard let record = try? JSONDecoder().decode(Record.self, from: data), record.unread == nil else {
      throw LocalInferenceError.unreadableLibrary
    }
    return Library(selectedModelID: record.id, models: [record])
  }

  /// Records keep whole paths, which are wrong once the home folder has another name. The projector
  /// and the package's own runtime are always beside the model; a server elsewhere stays as it is.
  private func inThisFolder(_ vision: LocalVisionConfiguration) -> LocalVisionConfiguration {
    let folder = vision.projectorURL.deletingLastPathComponent().standardizedFileURL
    guard folder != modelsDirectory.standardizedFileURL else { return vision }
    var runtime = vision.managedRuntimeDirectory, server = vision.serverExecutableURL
    if let recorded = runtime, recorded.lastPathComponent.hasPrefix("vision-runtime-"),
       recorded.deletingLastPathComponent().standardizedFileURL == folder {
      let moved = modelsDirectory.appending(path: recorded.lastPathComponent, directoryHint: .isDirectory)
      let prefix = recorded.standardizedFileURL.path + "/", path = server.standardizedFileURL.path
      if path.hasPrefix(prefix) { server = moved.appending(path: String(path.dropFirst(prefix.count))) }
      runtime = moved
    }
    return LocalVisionConfiguration(projectorURL: modelsDirectory.appending(path: vision.projectorURL.lastPathComponent),
      serverExecutableURL: server, contextWindow: vision.contextWindow, managedRuntimeDirectory: runtime,
      packageRevision: vision.packageRevision)
  }

  private func modelFileURL(from record: Record) -> URL? {
    let recordedFileURL = URL(fileURLWithPath: record.fileName)
    guard record.fileName == recordedFileURL.lastPathComponent,
          recordedFileURL.pathExtension.lowercased() == "gguf" else {
      return nil
    }

    return modelsDirectory.appending(path: record.fileName)
  }

  private func localModel(from record: Record) -> LocalModel? {
    guard record.unread == nil, let fileURL = modelFileURL(from: record),
          FileManager.default.isReadableFile(atPath: fileURL.path) else {
      return nil
    }
    if let vision = record.visionConfiguration {
      guard vision.projectorURL.deletingLastPathComponent().standardizedFileURL == modelsDirectory.standardizedFileURL,
            FileManager.default.isReadableFile(atPath: vision.projectorURL.path) else { return nil }
    }
    return LocalModel(
      id: record.id,
      displayName: record.displayName,
      fileURL: fileURL,
      catalogDescriptor: record.catalogDescriptor,
      visionConfiguration: record.visionConfiguration,
      runtimeContextWindow: runtimeWindow(of: record, at: fileURL)
    )
  }

  /// An imported model trained on less than Enigma asks for gets no more than that from the server, so
  /// everything that plans a request for it must know.
  private func runtimeWindow(of record: Record, at url: URL) -> Int? {
    if let descriptor = record.catalogDescriptor { return contextWindow(descriptor) }
    guard record.visionConfiguration == nil else { return nil }
    return LocalVisionModelValidation.trainedWindow(url).map { min($0, ModelContextPolicy.localContextWindow) }
  }
}
