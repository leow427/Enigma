import Foundation
import XCTest
@testable import Enigma

final class LocalModelInstallationStoreTests: XCTestCase {
  /// What an interrupted install or delete left is removed at the next launch, and nothing else.
  func testAbandonedStagingIsRemovedAndEverythingElseStays() throws {
    let fixture = try makeFixture()
    let library = fixture.store.modelsDirectoryURL, parent = library.deletingLastPathComponent()
    let installed = try fixture.store.install(try fixture.input(id: "kept", bytes: "kept"))
    func add(_ name: String, in directory: URL? = nil, isFolder: Bool = false) throws -> URL {
      let url = (directory ?? library).appending(path: name)
      if isFolder {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("part".utf8).write(to: url.appending(path: "model.gguf"))
      } else { try Data("part".utf8).write(to: url) }
      return url
    }
    let id = UUID().uuidString, checksum = String(repeating: "a", count: 64)
    let staging = try add(".download-\(id)", isFolder: true)
    let oldStaging = try add(".vision-download-\(id)", isFolder: true)
    let tools = try add(".file-tools-\(id)", in: parent, isFolder: true)
    let copy = try add(".installing-\(id).gguf"), projectorCopy = try add(".installing-mmproj-\(id).gguf")
    let deleted = try add(".deleting-\(id)-model-\(id).gguf"), oldDeleted = try add(".deleting-\(id)-0")
    let partial = try add(".partial-\(checksum)")
    let abandoned = [staging, oldStaging, tools, copy, projectorCopy, deleted, oldDeleted, partial]
    let untouched = try [add("model-\(id).gguf"), add("mmproj-\(id).gguf"), add("vision-runtime-\(id)", isFolder: true),
      add(".download-mine"), add(".deleting-mine"), add(".partial-mine"), add(".installing-mine.gguf"), add("notes.txt"), installed.fileURL]
    func remaining() -> [URL] { abandoned.filter { FileManager.default.fileExists(atPath: $0.path) } }

    fixture.store.removeAbandonedStaging()
    XCTAssertEqual(remaining(), abandoned, "All of it is new, so it may be in use")
    let minutes = Date(timeIntervalSinceNow: 5 * 60), days = Date(timeIntervalSinceNow: 2 * 86_400)
    let lock = try XCTUnwrap(FileLock(staging))
    fixture.store.removeAbandonedStaging(now: minutes)
    XCTAssertEqual(remaining(), abandoned, "Its owner still runs")
    lock.release()
    fixture.store.removeAbandonedStaging(now: minutes)
    XCTAssertEqual(remaining(), Array(abandoned.dropFirst()), "Nothing holds the lock any more")
    fixture.store.removeAbandonedStaging(now: days)
    XCTAssertEqual(remaining(), [partial], "Kept for a week")
    fixture.store.removeAbandonedStaging(now: Date(timeIntervalSinceNow: 8 * 86_400))
    XCTAssertEqual(remaining(), [])
    for url in untouched { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent) }
    XCTAssertEqual(fixture.store.installedModel(), installed)
  }

  func testAnInterruptedDeleteIsUndoneAndAnUnreadableLibraryKeepsIt() throws {
    let fixture = try makeFixture()
    let library = fixture.store.modelsDirectoryURL, later = Date(timeIntervalSinceNow: 2 * 86_400)
    let model = try fixture.store.install(try fixture.input(id: "model", bytes: "bytes"))
    let aside = library.appending(path: ".deleting-\(UUID().uuidString)-\(model.fileURL.lastPathComponent)")
    let old = library.appending(path: ".deleting-\(UUID().uuidString)-0")
    try FileManager.default.moveItem(at: model.fileURL, to: aside)
    try Data("unknown".utf8).write(to: old)

    let record = library.appending(path: "installed-model.json")
    let metadata = try Data(contentsOf: record)
    try Data("{".utf8).write(to: record)
    fixture.store.removeAbandonedStaging(now: later)
    XCTAssertTrue(FileManager.default.fileExists(atPath: aside.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))

    try metadata.write(to: record)
    try FileManager.default.moveItem(at: old, to: library.appending(path: ".hold"))
    fixture.store.removeAbandonedStaging(now: later)
    XCTAssertEqual(fixture.store.installedModel(), model, "The library still named it")
    XCTAssertFalse(FileManager.default.fileExists(atPath: aside.path))
  }

  /// The chosen model's file can go, as when someone deletes it in Finder. Another one answers, as after Delete.
  func testAnotherModelIsUsedWhileTheChosenOneIsMissing() throws {
    let fixture = try makeFixture()
    let other = try fixture.store.install(fixture.input(id: "other", bytes: "other"))
    let chosen = try fixture.store.install(fixture.input(id: "chosen", bytes: "chosen"))
    let aside = fixture.root.appending(path: "aside.gguf")
    let record = try Data(contentsOf: fixture.recordURL)
    try FileManager.default.moveItem(at: chosen.fileURL, to: aside)
    XCTAssertEqual(fixture.store.installedModels(), [other])
    XCTAssertEqual(fixture.store.installedModel(), other)
    XCTAssertEqual(try Data(contentsOf: fixture.recordURL), record, "The choice itself stays saved")
    try FileManager.default.moveItem(at: aside, to: chosen.fileURL)
    XCTAssertEqual(fixture.store.installedModel(), chosen)
  }

  func testPunctuationCollisionsKeepIndependentBytesAndSelectionsAfterReload() throws {
    let fixture = try makeFixture()
    let first = try fixture.store.install(fixture.input(id: "model.v1", bytes: "first", name: "model.v1.gguf"))
    let second = try fixture.store.install(fixture.input(id: "model-v1", bytes: "second", name: "model-v1.gguf"))

    XCTAssertNotEqual(first.fileURL, second.fileURL)
    XCTAssertEqual(fixture.store.installedModels().count, 2)
    XCTAssertEqual(fixture.store.installedModel(), second)
    for (model, bytes) in [(first, "first"), (second, "second")] {
      try fixture.store.selectModel(id: model.id)
      let restored = try XCTUnwrap(fixture.store.installedModel())
      XCTAssertEqual(restored, model)
      XCTAssertEqual(try Data(contentsOf: restored.fileURL), Data(bytes.utf8))
    }
  }

  func testLongAndCaseCollidingIdentitiesHaveDistinctBoundedFilenames() throws {
    let fixture = try makeFixture()
    let prefix = String(repeating: "x", count: 80)
    let ids = [prefix + "-first", prefix + "-second", "MODEL", "model", "🦙", "--"]
    let installed = try ids.map { id in
      try fixture.store.install(fixture.input(id: id, bytes: id))
    }
    XCTAssertEqual(Set(installed.map { $0.fileURL.lastPathComponent.lowercased() }).count, ids.count)
    XCTAssertEqual(Set(fixture.store.installedModels().map(\.id)), Set(ids))
    for model in installed {
      XCTAssertLessThan(model.fileURL.lastPathComponent.utf8.count, 255)
      try fixture.store.selectModel(id: model.id)
      XCTAssertEqual(fixture.store.installedModel(), model)
      XCTAssertEqual(try Data(contentsOf: model.fileURL), Data(model.id.utf8))
    }
  }

  func testSameIdentityCommitsNewBytesBeforeRemovingItsPreviousFile() throws {
    let fixture = try makeFixture()
    let original = try fixture.store.install(fixture.input(id: "model.v1", bytes: "original"))
    let unrelated = try fixture.store.install(fixture.input(id: "unrelated", bytes: "unrelated"))
    let metadata = try Data(contentsOf: fixture.recordURL)
    let input = try fixture.input(id: original.id, bytes: "replacement")
    var operations = LocalModelInstallationStore.FileOperations()
    operations.writeMetadata = { data, url in
      XCTAssertEqual(try Data(contentsOf: original.fileURL), Data("original".utf8))
      XCTAssertEqual(try Data(contentsOf: url), metadata)
      let library = try JSONDecoder().decode(FixtureLibrary.self, from: data)
      let record = try XCTUnwrap(library.models.first { $0.id == original.id })
      let newURL = url.deletingLastPathComponent().appending(path: record.fileName)
      XCTAssertEqual(try Data(contentsOf: newURL), Data("replacement".utf8))
      try data.write(to: url, options: .atomic)
    }
    let replacement = try fixture.store(using: operations).install(input)

    XCTAssertEqual(replacement.id, original.id)
    XCTAssertNotEqual(replacement.fileURL, original.fileURL)
    XCTAssertFalse(FileManager.default.fileExists(atPath: original.fileURL.path))
    XCTAssertEqual(fixture.store.installedModel(), replacement)
    XCTAssertEqual(fixture.store.installedModels().count, 2)
    XCTAssertEqual(try Data(contentsOf: unrelated.fileURL), Data("unrelated".utf8))
  }

  func testReimportingTheInstalledFileItselfPreservesItsContents() throws {
    let fixture = try makeFixture()
    let first = try fixture.store.install(fixture.input(id: "model", bytes: "original"))
    let second = try fixture.store.install(first)
    XCTAssertNotEqual(first.fileURL, second.fileURL)
    XCTAssertEqual(try Data(contentsOf: second.fileURL), Data("original".utf8))
    XCTAssertEqual(fixture.store.installedModel(), second)
    XCTAssertEqual(fixture.store.installedModels(), [second])
  }

  func testLegacySingleRecordUpgradesWithoutMovingBytesOrChangingSelection() throws {
    let fixture = try makeFixture()
    let record = FixtureRecord(id: "model.v1", displayName: "Legacy", fileName: "model-v1.gguf")
    let originalURL = fixture.modelsURL.appending(path: record.fileName)
    try Data("legacy".utf8).write(to: originalURL)
    try JSONEncoder().encode(record).write(to: fixture.recordURL)
    let before = try fixture.snapshot()

    let selected = try XCTUnwrap(fixture.store.installedModel())
    XCTAssertEqual(selected.id, record.id)
    XCTAssertEqual(selected.fileURL, originalURL)
    XCTAssertEqual(fixture.store.installedModels(), [selected])
    XCTAssertEqual(try fixture.snapshot(), before, "Loading must not eagerly migrate files or metadata")

    try fixture.store.selectModel(id: selected.id)
    XCTAssertEqual(fixture.store.installedModel(), selected)
    let migrated = try JSONDecoder().decode(FixtureLibrary.self, from: Data(contentsOf: fixture.recordURL))
    XCTAssertEqual(migrated.selectedModelID, record.id)
    XCTAssertEqual(migrated.models.map(\.fileName), [record.fileName])

    _ = try fixture.store.install(fixture.input(id: "model-v1", bytes: "new"))
    try fixture.store.selectModel(id: selected.id)
    XCTAssertEqual(fixture.store.installedModel(), selected)
    XCTAssertEqual(try Data(contentsOf: selected.fileURL), Data("legacy".utf8))
  }

  func testExistingLibraryPreservesSelectionEntriesAndUntrackedFiles() throws {
    let fixture = try makeFixture()
    let records = [
      FixtureRecord(id: "first", displayName: "First", fileName: "old-first.gguf"),
      FixtureRecord(id: "model.v1", displayName: "Selected", fileName: "model-v1.gguf"),
      FixtureRecord(id: "last", displayName: "Last", fileName: "old-last.gguf"),
    ]
    for record in records {
      try Data(record.id.utf8).write(to: fixture.modelsURL.appending(path: record.fileName))
    }
    let untrackedURL = fixture.modelsURL.appending(path: "untracked.gguf")
    try Data("untracked bytes".utf8).write(to: untrackedURL)
    try fixture.writeLibrary(records, selected: "model.v1")
    let before = try fixture.snapshot()
    let selected = try XCTUnwrap(fixture.store.installedModel())
    XCTAssertEqual(selected.id, "model.v1")
    XCTAssertEqual(fixture.store.installedModels().count, 3)
    XCTAssertEqual(try fixture.snapshot(), before)

    try fixture.store.selectModel(id: selected.id)
    XCTAssertEqual(fixture.store.installedModel(), selected)
    _ = try fixture.store.install(fixture.input(id: "model-v1", bytes: "new"))
    XCTAssertEqual(fixture.store.installedModels().count, 4)
    for record in records {
      try fixture.store.selectModel(id: record.id)
      let model = try XCTUnwrap(fixture.store.installedModel())
      XCTAssertEqual(try Data(contentsOf: model.fileURL), Data(record.id.utf8))
    }
    XCTAssertEqual(try Data(contentsOf: untrackedURL), Data("untracked bytes".utf8))
  }

  func testReimportDoesNotRemoveFilesSharedByLegacyRecordsOrSymlinks() throws {
    for aliasName in ["model-v1.gguf", "MODEL-V1.gguf", "alias.gguf"] {
      let fixture = try makeFixture()
      let sharedURL = fixture.modelsURL.appending(path: "model-v1.gguf")
      try Data("surviving legacy bytes".utf8).write(to: sharedURL)
      if aliasName == "alias.gguf" {
        try FileManager.default.createSymbolicLink(
          at: fixture.modelsURL.appending(path: aliasName), withDestinationURL: sharedURL
        )
      } else if !FileManager.default.fileExists(atPath: fixture.modelsURL.appending(path: aliasName).path) {
        // Also run on case-sensitive test volumes, where these are separate files.
        try Data("surviving legacy bytes".utf8).write(to: fixture.modelsURL.appending(path: aliasName))
      }
      try fixture.writeLibrary([
        FixtureRecord(id: "model.v1", displayName: "First", fileName: "model-v1.gguf"),
        FixtureRecord(id: "model-v1", displayName: "Second", fileName: aliasName),
      ], selected: "model-v1")

      let replacement = try fixture.store.install(fixture.input(id: "model.v1", bytes: "new first"))
      XCTAssertEqual(try Data(contentsOf: replacement.fileURL), Data("new first".utf8))
      try fixture.store.selectModel(id: "model-v1")
      let remaining = try XCTUnwrap(fixture.store.installedModel())
      XCTAssertEqual(try Data(contentsOf: remaining.fileURL), Data("surviving legacy bytes".utf8))
      XCTAssertEqual(try Data(contentsOf: sharedURL), Data("surviving legacy bytes".utf8))
      XCTAssertEqual(fixture.store.installedModels().count, 2)
    }
  }

  func testCopyMoveAndMetadataFailuresLeaveExistingLibraryByteForByteIntact() throws {
    for failure in InstallationFailure.allCases {
      for replacing in [false, true] {
        let fixture = try makeFixture()
        _ = try fixture.store.install(fixture.input(id: "model.v1", bytes: "original"))
        let selected = try fixture.store.install(fixture.input(id: "selected", bytes: "selected bytes"))
        let before = try fixture.snapshot()
        let input = try fixture.input(id: replacing ? "model.v1" : "model-v1", bytes: "new")
        let failingStore = fixture.store(using: failure.operations)

        XCTAssertThrowsError(try failingStore.install(input))
        XCTAssertEqual(try fixture.snapshot(), before, "Failure: \(failure), replacing: \(replacing)")
        XCTAssertEqual(fixture.store.installedModel(), selected)
        XCTAssertEqual(fixture.store.installedModels().count, 2)
        try fixture.store.selectModel(id: "model.v1")
        let original = try XCTUnwrap(fixture.store.installedModel())
        XCTAssertEqual(try Data(contentsOf: original.fileURL), Data("original".utf8))
      }
    }
  }

  func testFailedFirstImportDoesNotPublishMetadataOrLeavePartialFiles() throws {
    for failure in InstallationFailure.allCases {
      let fixture = try makeFixture()
      let input = try fixture.input(id: "first", bytes: "first")
      XCTAssertThrowsError(try fixture.store(using: failure.operations).install(input))
      XCTAssertNil(fixture.store.installedModel())
      XCTAssertTrue(fixture.store.installedModels().isEmpty)
      XCTAssertTrue(try fixture.snapshot().isEmpty)
    }
  }

  func testOccupiedDestinationIsNeverOverwrittenOrDeletedOnMoveFailure() throws {
    let fixture = try makeFixture()
    let selected = try fixture.store.install(fixture.input(id: "selected", bytes: "selected"))
    let before = try fixture.snapshot()
    var operations = LocalModelInstallationStore.FileOperations()
    operations.moveItem = { source, destination in
      try Data("pre-existing destination".utf8).write(to: destination)
      try FileManager.default.moveItem(at: source, to: destination)
    }
    let input = try fixture.input(id: "new", bytes: "new")
    XCTAssertThrowsError(try fixture.store(using: operations).install(input))
    let after = try fixture.snapshot()
    for (name, data) in before { XCTAssertEqual(after[name], data) }
    let occupied = after.filter { before[$0.key] == nil }
    XCTAssertEqual(occupied.count, 1)
    XCTAssertEqual(occupied.values.first, Data("pre-existing destination".utf8))
    XCTAssertEqual(fixture.store.installedModel(), selected)
  }

  func testFailedSelectionSaveKeepsPreviousSelection() throws {
    let fixture = try makeFixture()
    let first = try fixture.store.install(fixture.input(id: "first", bytes: "first"))
    let selected = try fixture.store.install(fixture.input(id: "selected", bytes: "selected"))
    let before = try fixture.snapshot()
    XCTAssertThrowsError(try fixture.store(using: InstallationFailure.metadata.operations).selectModel(id: first.id))
    XCTAssertEqual(try fixture.snapshot(), before)
    XCTAssertEqual(fixture.store.installedModel(), selected)
  }

  func testDeletingSelectedModelRemovesItsBytesAndSelectsTheRemainingModel() throws {
    let fixture = try makeFixture()
    let remaining = try fixture.store.install(fixture.input(id: "remaining", bytes: "remaining"))
    let deleted = try fixture.store.install(fixture.input(id: "deleted", bytes: "deleted"))

    try fixture.store.deleteModel(id: deleted.id)

    XCTAssertFalse(FileManager.default.fileExists(atPath: deleted.fileURL.path))
    XCTAssertEqual(fixture.store.installedModels(), [remaining])
    XCTAssertEqual(fixture.store.installedModel(), remaining)
  }

  func testDeletingUnselectedModelPreservesSelectionAndUntrackedFiles() throws {
    let fixture = try makeFixture()
    let selected = try fixture.store.install(fixture.input(id: "selected", bytes: "selected"))
    let deleted = try fixture.store.install(fixture.input(id: "deleted", bytes: "deleted"))
    try fixture.store.selectModel(id: selected.id)
    let untracked = fixture.modelsURL.appending(path: "keep-me.gguf")
    try Data("untracked".utf8).write(to: untracked)

    try fixture.store.deleteModel(id: deleted.id)

    XCTAssertEqual(fixture.store.installedModels(), [selected])
    XCTAssertEqual(fixture.store.installedModel(), selected)
    XCTAssertEqual(try Data(contentsOf: untracked), Data("untracked".utf8))
  }

  func testDeletionFailuresRestoreTheCompleteLibrary() throws {
    for failure in [InstallationFailure.move, .metadata] {
      let fixture = try makeFixture()
      let selected = try fixture.store.install(fixture.input(id: "selected", bytes: "selected"))
      let before = try fixture.snapshot()

      XCTAssertThrowsError(try fixture.store(using: failure.operations).deleteModel(id: selected.id))

      XCTAssertEqual(try fixture.snapshot(), before)
      XCTAssertEqual(fixture.store.installedModel(), selected)
      XCTAssertEqual(fixture.store.installedModels(), [selected])
    }
  }

  func testDeletingVisionModelRemovesProjectorAndManagedRuntime() throws {
    let fixture = try makeFixture()
    let modelURL = fixture.modelsURL.appending(path: "vision.gguf")
    let projectorURL = fixture.modelsURL.appending(path: "vision-projector.gguf")
    let runtimeURL = fixture.modelsURL.appending(path: "vision-runtime-fixture", directoryHint: .isDirectory)
    let serverURL = runtimeURL.appending(path: "llama-server")
    try Data("model".utf8).write(to: modelURL)
    try Data("projector".utf8).write(to: projectorURL)
    try FileManager.default.createDirectory(at: runtimeURL, withIntermediateDirectories: true)
    try Data("server".utf8).write(to: serverURL)
    let vision = LocalVisionConfiguration(projectorURL: projectorURL, serverExecutableURL: serverURL,
      managedRuntimeDirectory: runtimeURL)
    try fixture.writeLibrary([
      FixtureRecord(id: "vision", displayName: "Vision", fileName: modelURL.lastPathComponent,
        visionConfiguration: vision)
    ], selected: "vision")

    try fixture.store.deleteModel(id: "vision")

    XCTAssertTrue(fixture.store.installedModels().isEmpty)
    XCTAssertNil(fixture.store.installedModel())
    XCTAssertFalse(FileManager.default.fileExists(atPath: modelURL.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: projectorURL.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: runtimeURL.path))
  }

  func testCorruptMetadataCannotBeSilentlyReplacedWithANewLibrary() throws {
    let fixture = try makeFixture()
    let selected = try fixture.store.install(fixture.input(id: "selected", bytes: "selected"))
    let validMetadata = try Data(contentsOf: fixture.recordURL)
    try Data("{incomplete".utf8).write(to: fixture.recordURL)
    let before = try fixture.snapshot()
    let input = try fixture.input(id: "new", bytes: "new")
    XCTAssertThrowsError(try fixture.store.install(input))
    XCTAssertThrowsError(try fixture.store.selectModel(id: selected.id))
    XCTAssertEqual(try fixture.snapshot(), before)
    try validMetadata.write(to: fixture.recordURL, options: .atomic)
    XCTAssertEqual(fixture.store.installedModel(), selected)
    XCTAssertEqual(try Data(contentsOf: selected.fileURL), Data("selected".utf8))
  }

  func testCleanupFailureAfterCommitLeavesTheNewModelUsable() throws {
    let fixture = try makeFixture()
    let original = try fixture.store.install(fixture.input(id: "model", bytes: "original"))
    var operations = LocalModelInstallationStore.FileOperations()
    operations.removeItem = { url in
      if url == original.fileURL { throw CocoaError(.fileWriteNoPermission) }
      try FileManager.default.removeItem(at: url)
    }
    let replacement = try fixture.store(using: operations).install(fixture.input(id: "model", bytes: "replacement"))
    XCTAssertEqual(fixture.store.installedModel(), replacement)
    XCTAssertEqual(fixture.store.installedModels(), [replacement])
    XCTAssertEqual(try Data(contentsOf: replacement.fileURL), Data("replacement".utf8))
    XCTAssertEqual(try Data(contentsOf: original.fileURL), Data("original".utf8))
  }

  func testRollbackCleanupFailureDoesNotInvalidateThePreviousModel() throws {
    let fixture = try makeFixture()
    let selected = try fixture.store.install(fixture.input(id: "model", bytes: "original"))
    let metadata = try Data(contentsOf: fixture.recordURL)
    var operations = InstallationFailure.metadata.operations
    operations.removeItem = { _ in throw CocoaError(.fileWriteNoPermission) }
    let input = try fixture.input(id: "model", bytes: "replacement")
    XCTAssertThrowsError(try fixture.store(using: operations).install(input))
    XCTAssertEqual(try Data(contentsOf: fixture.recordURL), metadata)
    XCTAssertEqual(fixture.store.installedModels(), [selected])
    XCTAssertEqual(fixture.store.installedModel(), selected)
    XCTAssertEqual(try Data(contentsOf: selected.fileURL), Data("original".utf8))
  }

  func testConcurrentStoreInstancesDoNotLoseLibraryEntries() async throws {
    let fixture = try makeFixture()
    let inputs = try (0..<8).map { try fixture.input(id: "model.\($0)", bytes: "bytes \($0)") }
    let installed = try await withThrowingTaskGroup(of: LocalModel.self) { group in
      for input in inputs {
        group.addTask { try fixture.store.install(input) }
      }
      var results: [LocalModel] = []
      for try await model in group { results.append(model) }
      return results
    }
    XCTAssertEqual(Set(fixture.store.installedModels().map(\.id)), Set(inputs.map(\.id)))
    XCTAssertEqual(Set(installed.map(\.fileURL)).count, inputs.count)
    for input in inputs {
      try fixture.store.selectModel(id: input.id)
      let selected = try XCTUnwrap(fixture.store.installedModel())
      XCTAssertEqual(try Data(contentsOf: selected.fileURL), try Data(contentsOf: input.fileURL))
    }
  }

  // MARK: Records this version can't read

  /// A record from a newer version hides only itself, and is still there for that version afterwards.
  func testOneUnreadableRecordHidesOnlyItself() throws {
    let fixture = try makeFixture()
    let installed = try fixture.store.install(fixture.input(id: "known", bytes: "known"))
    try Data("newer".utf8).write(to: fixture.modelsURL.appending(path: "model-newer.gguf"))
    // Named only by the record that can't be read whole, so its delete can't be finished.
    let aside = fixture.modelsURL.appending(path: ".deleting-\(UUID().uuidString)-mmproj-newer.gguf")
    try Data("projector".utf8).write(to: aside)
    let newer: [String: Any] = ["id": "newer", "displayName": "Newer", "fileName": "model-newer.gguf",
                                "catalogDescriptor": ["profile": "a-later-kind", "expectedByteCount": 5]]
    var library = try fixture.json()
    library["models"] = try XCTUnwrap(library["models"] as? [Any]) + [newer, NSNull()]
    try JSONSerialization.data(withJSONObject: library).write(to: fixture.recordURL)

    XCTAssertEqual(fixture.store.installedModels(), [installed])
    XCTAssertNoThrow(try fixture.store.checkLibrary())
    let second = try fixture.store.install(fixture.input(id: "second", bytes: "second"))
    try fixture.store.selectModel(id: installed.id)
    try fixture.store.deleteModel(id: second.id)
    XCTAssertEqual(fixture.store.installedModel(), installed)
    let saved = try XCTUnwrap(fixture.json()["models"] as? [NSObject])
    XCTAssertTrue(saved.contains(newer as NSDictionary), "\(saved)")
    fixture.store.removeAbandonedStaging(now: Date(timeIntervalSinceNow: 2 * 86_400))
    XCTAssertTrue(FileManager.default.fileExists(atPath: aside.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.modelsURL.appending(path: "model-newer.gguf").path))
  }

  func testAnUnreadableListIsSetAsideOnlyWhenAsked() throws {
    let fixture = try makeFixture()
    _ = try fixture.store.install(fixture.input(id: "model", bytes: "bytes"))
    try fixture.store.startNewLibrary()
    XCTAssertEqual(fixture.store.installedModels().count, 1, "A list that reads fine is never set aside")

    for name in ["installed-model.unreadable.json", "installed-model.unreadable-2.json"] {
      try Data("{\(name)".utf8).write(to: fixture.recordURL)
      XCTAssertThrowsError(try fixture.store.checkLibrary()) { XCTAssertEqual($0 as? LocalInferenceError, .unreadableLibrary) }
      try fixture.store.startNewLibrary()
      XCTAssertNoThrow(try fixture.store.checkLibrary())
      XCTAssertEqual(try Data(contentsOf: fixture.modelsURL.appending(path: name)), Data("{\(name)".utf8))
    }
    let again = try fixture.store.install(fixture.input(id: "again", bytes: "again"))
    XCTAssertEqual(fixture.store.installedModel(), again)
  }

  // MARK: Copies, moves and backups

  func testTheLibraryCanBeReadDuringASlowCopy() async throws {
    let fixture = try makeFixture()
    let installed = try fixture.store.install(fixture.input(id: "installed", bytes: "installed"))
    let input = try fixture.input(id: "slow", bytes: "slow")
    let copying = DispatchSemaphore(value: 0), mayFinish = DispatchSemaphore(value: 0)
    var operations = LocalModelInstallationStore.FileOperations()
    operations.copyItem = { source, destination in
      copying.signal()
      mayFinish.wait()
      try FileManager.default.copyItem(at: source, to: destination)
    }
    let store = fixture.store(using: operations)
    let finished = expectation(description: "The copy finished")
    let read = expectation(description: "The library was read")
    DispatchQueue.global().async {
      do { _ = try store.install(input) } catch { XCTFail("\(error)") }
      finished.fulfill()
    }
    DispatchQueue.global().async {
      copying.wait()
      XCTAssertEqual(fixture.store.installedModels(), [installed])
      read.fulfill()
    }
    await fulfillment(of: [read], timeout: 5)
    mayFinish.signal()
    await fulfillment(of: [finished], timeout: 5)
    XCTAssertEqual(fixture.store.installedModels().count, 2)
  }

  func testAFailedMoveInstallPutsTheFilesBack() throws {
    let fixture = try makeFixture()
    let input = try fixture.input(id: "model", bytes: "bytes")
    XCTAssertThrowsError(try fixture.store(using: InstallationFailure.metadata.operations).install(input, movesFiles: true))
    XCTAssertEqual(try Data(contentsOf: input.fileURL), Data("bytes".utf8))
    XCTAssertTrue(try fixture.snapshot().isEmpty)
    let installed = try fixture.store.install(input, movesFiles: true)
    XCTAssertFalse(FileManager.default.fileExists(atPath: input.fileURL.path))
    XCTAssertEqual(try Data(contentsOf: installed.fileURL), Data("bytes".utf8))
  }

  /// The home folder has another name after moving to an account with another short name.
  func testAVisionModelSurvivesAnotherHomeFolder() throws {
    let fixture = try makeFixture()
    let old = URL(fileURLWithPath: "/Users/before/Models", isDirectory: true)
    let runtime = "vision-runtime-\(UUID().uuidString)"
    try fixture.writeLibrary([FixtureRecord(id: "vision", displayName: "Vision", fileName: "model-1.gguf",
      visionConfiguration: LocalVisionConfiguration(projectorURL: old.appending(path: "mmproj-1.gguf"),
        serverExecutableURL: old.appending(path: "\(runtime)/llama-b1/llama-server"),
        managedRuntimeDirectory: old.appending(path: runtime, directoryHint: .isDirectory), packageRevision: "one")),
      FixtureRecord(id: "own server", displayName: "Own", fileName: "model-1.gguf",
        visionConfiguration: LocalVisionConfiguration(projectorURL: old.appending(path: "mmproj-1.gguf"),
          serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true")))], selected: "vision")
    for name in ["model-1.gguf", "mmproj-1.gguf"] { try Data(name.utf8).write(to: fixture.modelsURL.appending(path: name)) }

    let model = try XCTUnwrap(fixture.store.installedModel()), vision = try XCTUnwrap(model.visionConfiguration)
    let folder = fixture.modelsURL.path
    XCTAssertEqual(vision.projectorURL.path, "\(folder)/mmproj-1.gguf")
    XCTAssertEqual(vision.serverExecutableURL.path, "\(folder)/\(runtime)/llama-b1/llama-server")
    XCTAssertEqual(vision.managedRuntimeDirectory?.standardizedFileURL.path, "\(folder)/\(runtime)")
    XCTAssertEqual(vision.packageRevision, "one")
    let own = fixture.store.installedModels().first { $0.id == "own server" }
    XCTAssertEqual(own?.visionConfiguration?.serverExecutableURL.path, "/usr/bin/true")
    try fixture.store.deleteModel(id: "vision")
    XCTAssertEqual(fixture.store.installedModels().map(\.id), ["own server"])
  }

  /// Time Machine skips what can be downloaded again. An import may be the only copy.
  func testOnlyCataloguePackagesAreLeftOutOfBackups() throws {
    func isExcluded(_ url: URL) throws -> Bool? {
      try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
    }
    let fixture = try makeFixture()
    let imported = try fixture.store.install(fixture.input(id: "import", bytes: "import"))
    var input = try fixture.input(id: "package", bytes: "package")
    input = LocalModel(id: input.id, displayName: input.displayName, fileURL: input.fileURL,
                       catalogDescriptor: LocalModelManifest.bundled.models[0])
    let package = try fixture.store.install(input)
    XCTAssertEqual(try isExcluded(package.fileURL), true)
    XCTAssertEqual(try isExcluded(imported.fileURL), false)
    XCTAssertEqual(try isExcluded(fixture.recordURL), false)

    // One installed by an older version, at launch.
    var values = URLResourceValues(), file = package.fileURL
    values.isExcludedFromBackup = false
    try file.setResourceValues(values)
    fixture.store.excludeCataloguePackagesFromBackup()
    XCTAssertEqual(try isExcluded(package.fileURL), true)
    XCTAssertEqual(try isExcluded(imported.fileURL), false)
  }

  // MARK: File tools

  func testFileToolsInstallBesideAnOlderBuildAndReplaceIt() throws {
    let root = scratchPath()
    let tools = root.appending(path: "File Tools"), staged = root.appending(path: "staging/llama-b2")
    func add(_ path: String) throws {
      let url = root.appending(path: path)
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(path.utf8).write(to: url)
    }
    for path in ["File Tools/llama-b1/llama-server", "File Tools/llama-prism-b1-0ab/llama-server", "File Tools/notes.txt", "File Tools/llama-b2/unfinished"] { try add(path) }
    XCTAssertThrowsError(try LocalFileRuntimeSetup.place(staged, in: tools), "Nothing was staged")
    XCTAssertTrue(FileManager.default.fileExists(atPath: tools.appending(path: "llama-b1/llama-server").path))

    try add("staging/llama-b2/llama-server")
    try LocalFileRuntimeSetup.place(staged, in: tools)
    XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: tools.path)), ["llama-b2", "notes.txt"])
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tools.appending(path: "llama-b2").path), ["llama-server"])
  }

  private func makeFixture() throws -> InstallationFixture {
    let root = scratchPath()
    let fixture = InstallationFixture(root: root)
    try FileManager.default.createDirectory(at: fixture.modelsURL, withIntermediateDirectories: true)
    return fixture
  }
}

private enum InstallationFailure: CaseIterable {
  case copy, move, metadata

  var operations: LocalModelInstallationStore.FileOperations {
    var operations = LocalModelInstallationStore.FileOperations()
    switch self {
    case .copy:
      operations.copyItem = { _, destination in
        try Data("partial copy".utf8).write(to: destination)
        throw CocoaError(.fileWriteOutOfSpace)
      }
    case .move:
      operations.moveItem = { _, _ in throw CocoaError(.fileWriteNoPermission) }
    case .metadata:
      operations.writeMetadata = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
    }
    return operations
  }
}

private struct FixtureRecord: Codable, Sendable {
  let id: String
  let displayName: String
  let fileName: String
  var catalogDescriptor: LocalModelDescriptor? = nil
  var visionConfiguration: LocalVisionConfiguration? = nil
}

private struct FixtureLibrary: Codable, Sendable {
  let selectedModelID: String?
  let models: [FixtureRecord]
}

private struct InstallationFixture: Sendable {
  let root: URL
  var modelsURL: URL { root.appending(path: "models", directoryHint: .isDirectory) }
  var recordURL: URL { modelsURL.appending(path: "installed-model.json") }
  var store: LocalModelInstallationStore { LocalModelInstallationStore(modelsDirectory: modelsURL) }

  func store(using operations: LocalModelInstallationStore.FileOperations) -> LocalModelInstallationStore {
    LocalModelInstallationStore(modelsDirectory: modelsURL, fileOperations: operations)
  }

  func input(id: String, bytes: String, name: String = "\(UUID().uuidString).gguf") throws -> LocalModel {
    let url = root.appending(path: name)
    try Data(bytes.utf8).write(to: url)
    return LocalModel(id: id, displayName: id, fileURL: url)
  }

  func json() throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any] ?? [:]
  }

  func snapshot() throws -> [String: Data] {
    let files = try FileManager.default.contentsOfDirectory(at: modelsURL, includingPropertiesForKeys: nil)
    return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
  }

  func writeLibrary(_ records: [FixtureRecord], selected: String) throws {
    try JSONEncoder().encode(FixtureLibrary(selectedModelID: selected, models: records))
      .write(to: recordURL, options: .atomic)
  }
}
