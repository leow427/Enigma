import Foundation

/// Finds a crash since the last launch and offers its report once (R5). macOS writes the files; Enigma only
/// reads them, and keeps nothing but the names of those it has dealt with.
@MainActor
final class CrashOffers: ObservableObject {
  /// The test host never looks at the developer's own crashes.
  static let shared = CrashOffers(
    folder: TestHost.isActive ? FileManager.default.temporaryDirectory.appending(path: "EnigmaTestHost-NoCrashes")
      : FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appending(path: "Logs/DiagnosticReports"),
    bundleID: Bundle.main.bundleIdentifier ?? "", appPath: Bundle.main.bundlePath, defaults: EnigmaStorage.defaults)
  static let handledKey = "crashReports.handledFiles.v1"

  /// The latest new crash, until it's answered.
  @Published private(set) var offer: CrashReport?
  /// The file it's from, so that another crash is another card.
  private(set) var offeredFile: String?

  private let folder: URL
  private let bundleID: String
  private let appPath: String
  private let defaults: UserDefaults
  /// Every crash file there was at the last look.
  private var found: Set<String> = []

  init(folder: URL, bundleID: String, appPath: String, defaults: UserDefaults) {
    self.folder = folder
    self.bundleID = bundleID
    self.appPath = appPath
    self.defaults = defaults
  }

  /// At launch, and again once macOS has surely finished a file it was still writing.
  func lookAfterLaunch(wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async {
    await look()
    guard (try? await wait(.seconds(15))) != nil else { return }
    await look()
  }

  func look() async {
    let (folder, bundleID, appPath) = (folder, bundleID, appPath)
    let known = handled
    let scan = await Task.detached(priority: .utility) {
      Scan(folder: folder, bundleID: bundleID, appPath: appPath, handled: known)
    }.value
    // Not allowed to read them: nothing is known, so nothing changes.
    guard let scan else { return }
    found = scan.names
    guard let handled else {
      // The first launch that can ask. Crashes from before it aren't news.
      handled = scan.names
      return
    }
    // macOS deletes old files, and their names go too.
    let kept = handled.intersection(scan.names)
    if kept != handled { self.handled = kept }
    if let latest = scan.latest, !kept.contains(latest.file) {
      offeredFile = latest.file
      offer = latest.report
    }
  }

  /// The offer is on screen, so it isn't made again even if nobody answers it.
  func shown() {
    if offer != nil, markHandled() { EnigmaLog.event("Crash report offered") }
  }

  func dismiss() {
    markHandled()
    offer = nil
    offeredFile = nil
  }

  /// Nil before the first look.
  private var handled: Set<String>? {
    get { defaults.stringArray(forKey: Self.handledKey).map(Set.init) }
    set { defaults.set(newValue?.sorted(), forKey: Self.handledKey) }
  }

  /// Whether any was new.
  @discardableResult private func markHandled() -> Bool {
    let before = handled ?? []
    guard !found.isSubset(of: before) else { return false }
    handled = before.union(found)
    return true
  }

  private struct Scan: Sendable {
    var names: Set<String> = []
    var latest: (file: String, report: CrashReport)?

    /// Nil when a folder can't be read. `handled` is nil when no crash counts as new.
    init?(folder: URL, bundleID: String, appPath: String, handled: Set<String>?) {
      // macOS moves the ones it has sent to Apple into Retired. In this order one that moves meanwhile isn't missed.
      guard let waiting = Self.crashFiles(in: folder), let retired = Self.crashFiles(in: folder.appending(path: "Retired")) else { return nil }
      let files = waiting + retired
      names = Set(files.map(\.lastPathComponent))
      guard let handled else { return }
      let new = files.filter { !handled.contains($0.lastPathComponent) }.compactMap { file -> (file: URL, date: Date)? in
        let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
        guard let values, values.isRegularFile == true, let size = values.fileSize, size <= CrashReport.maximumFileSize else { return nil }
        return (file, values.contentModificationDate ?? .distantPast)
      }
      for (file, _) in new.sorted(by: { ($0.date, $0.file.lastPathComponent) > ($1.date, $1.file.lastPathComponent) }) {
        guard let data = try? Data(contentsOf: file), let report = CrashReport(ips: data, bundleID: bundleID, appPath: appPath) else { continue }
        latest = (file.lastPathComponent, report)
        return
      }
    }

    private static func crashFiles(in folder: URL) -> [URL]? {
      do {
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
          .filter { $0.lastPathComponent.hasPrefix("Enigma-") && $0.pathExtension == "ips" }
      } catch CocoaError.fileReadNoSuchFile {
        return []
      } catch {
        return nil
      }
    }
  }
}
