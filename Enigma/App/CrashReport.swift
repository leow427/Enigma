import Foundation

/// What Enigma's developer needs to find a crash (R5), read from macOS's own crash file: where the code
/// stopped, Enigma's version, the Mac's model and its macOS version.
///
/// The file itself also holds paths, messages, names and IDs, and `asi` can quote what someone typed. So
/// `text` is put together from the few fields below, each checked against the only form it can have, and
/// nothing is copied because it looked harmless.
///
/// The format: https://developer.apple.com/documentation/xcode/interpreting-the-json-format-of-a-crash-report
struct CrashReport: Equatable, Sendable {
  static let maximumFileSize = 10_000_000
  /// Of each list. The top of a stack says where it stopped, and endless recursion only repeats below it.
  static let maximumFrames = 128
  private static let executable = "Enigma"

  let text: String

  /// Nil unless `ips` is a crash of the copy of Enigma at `appPath`.
  init?(ips: Data, bundleID: String, appPath: String) {
    guard ips.count <= Self.maximumFileSize, let lineEnd = ips.firstIndex(of: 0x0A),
          let header = Self.object(ips[..<lineEnd]), let body = Self.object(ips[(lineEnd + 1)...]),
          header["bug_type"] as? String == "309", header["bundleID"] as? String == bundleID,
          let path = body["procPath"] as? String, Self.isExecutable(path, ofAppAt: appPath),
          Self.isFailure(exception: body["exception"], termination: body["termination"]) else { return nil }

    let version = [
      Self.checked(header["app_version"], /[0-9]{1,4}(\.[0-9]{1,4}){0,3}/),
      Self.checked(header["build_version"], /[0-9]{1,8}(\.[0-9]{1,4}){0,2}/).map { "(\($0))" },
    ]
    let system = body["osVersion"] as? [String: Any]
    let macOS = [
      Self.checked(system?["train"], /macOS [0-9]{1,3}(\.[0-9]{1,3}){0,2}/).map { String($0.dropFirst("macOS ".count)) },
      Self.checked(system?["build"], /[0-9]{2}[A-Z][0-9]{1,5}[a-z]?/).map { "(\($0))" },
    ]
    let model = Self.checked(body["modelCode"],
      /(Mac|MacBook|MacBookAir|MacBookPro|Macmini|MacPro|iMac|iMacPro|VirtualMac)[0-9]{1,3},[0-9]{1,3}/)
    let facts = [("Enigma", version), ("macOS", macOS), ("Mac", [model])].compactMap { name, values in
      let known = values.compactMap(\.self)
      return known.isEmpty ? nil : "\(name): \(known.joined(separator: " "))"
    }

    let images = Images(body["usedImages"], appPath: appPath)
    let stopped = Self.frames(Self.crashedThread(body))
    let thrown = Self.frames(body["lastExceptionBacktrace"])
    let builds = images.builds(usedBy: stopped + thrown)
    func section(_ title: String, _ lines: [String]) -> String? {
      lines.isEmpty ? nil : ([title] + lines).joined(separator: "\n")
    }
    func lines(_ frames: [Frame]) -> [String] { frames.map { "\(images.name($0.image)) + 0x\(String($0.offset, radix: 16))" } }
    text = [
      section("Crash", facts),
      section("Where it stopped", lines(stopped)),
      section("Where the exception was thrown", lines(thrown)),
      section("Builds", builds),
    ].compactMap(\.self).joined(separator: "\n\n")
  }

  // MARK: Whether it's a crash

  /// The code failed. Not macOS or the person ending it, an update replacing the app under it, or a limit
  /// macOS only noted.
  private static func isFailure(exception: Any?, termination: Any?) -> Bool {
    let exception = exception as? [String: Any]
    let signal = exception?["signal"] as? String ?? ""
    guard !signal.contains("Code Signature"), (termination as? [String: Any])?["namespace"] as? String != "CODESIGNING" else { return false }
    switch exception?["type"] as? String {
    // A Swift trap can end as EXC_BREAKPOINT with SIGKILL, so the signal says nothing here.
    case "EXC_BREAKPOINT", "EXC_BAD_ACCESS", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC", "EXC_SOFTWARE": return true
    case "EXC_CRASH": return !["SIGKILL", "SIGTERM", "SIGHUP", "SIGINT", "SIGQUIT"].contains(signal.prefix { $0 != " " })
    default: return false
    }
  }

  /// Whether `path`, as macOS writes it, is the executable of the app at `appPath`. The person's folder is
  /// USER there, and a * stands for one or more folders it leaves out.
  private static func isExecutable(_ path: String, ofAppAt appPath: String) -> Bool {
    let own = parts("\(appPath)/Contents/MacOS/\(executable)")
    // How much of `own` the path so far can stand for.
    var reached: Set<Int> = [0]
    for part in parts(path) {
      guard let first = reached.min() else { return false }
      reached = part == "*" ? Set(own.indices.map { $0 + 1 }.filter { $0 > first })
        : Set(reached.filter { $0 < own.count && own[$0] == part }.map { $0 + 1 })
    }
    return reached.contains(own.count)
  }

  private static func parts(_ path: String) -> [String] {
    let home = NSHomeDirectory()
    let path = path.hasPrefix(home + "/") ? "/Users/USER" + path.dropFirst(home.count) : path
    var parts = path.split(separator: "/").map(String.init)
    if parts.count > 1, parts[0] == "Users", parts[1] != "Shared" { parts[1] = "USER" }
    return parts
  }

  // MARK: What is copied

  private struct Frame {
    let image: Int
    let offset: Int
  }

  private static func object(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  /// `value` when it's nothing but `pattern`.
  private static func checked(_ value: Any?, _ pattern: some RegexComponent) -> String? {
    guard let value = value as? String, value.utf8.count <= 64, value.utf8.allSatisfy({ $0 < 0x80 }),
          value.wholeMatch(of: pattern) != nil else { return nil }
    return value
  }

  private static func crashedThread(_ body: [String: Any]) -> Any? {
    guard let threads = body["threads"] as? [Any], let index = body["faultingThread"] as? Int, threads.indices.contains(index) else { return nil }
    return (threads[index] as? [String: Any])?["frames"]
  }

  private static func frames(_ list: Any?) -> [Frame] {
    (list as? [Any] ?? []).prefix(maximumFrames).compactMap { frame in
      guard let frame = frame as? [String: Any], let offset = frame["imageOffset"] as? Int, offset >= 0 else { return nil }
      return Frame(image: frame["imageIndex"] as? Int ?? -1, offset: offset)
    }
  }

  /// The programs and libraries in memory. Only Enigma and what comes with macOS are named, with the UUID that
  /// its addresses are read with: anything else is something this person installed.
  private struct Images {
    private let list: [Any]
    private let appPath: String

    init(_ list: Any?, appPath: String) {
      self.list = list as? [Any] ?? []
      self.appPath = appPath
    }

    func name(_ index: Int) -> String { known(index)?.name ?? "other" }

    /// Enigma's first, even when no frame is in it.
    func builds(usedBy frames: [Frame]) -> [String] {
      let own = list.indices.first { known($0)?.name == CrashReport.executable }
      var seen: Set<Int> = []
      return ([own].compactMap(\.self) + frames.map(\.image)).filter { seen.insert($0).inserted }.compactMap { index in
        guard let image = known(index), let uuid = image.uuid else { return nil }
        return "\(image.name) \(uuid.uuidString)"
      }
    }

    private func known(_ index: Int) -> (name: String, uuid: UUID?)? {
      guard list.indices.contains(index), let image = list[index] as? [String: Any], let path = image["path"] as? String else { return nil }
      let uuid = (image["uuid"] as? String).flatMap(UUID.init(uuidString:))
      if CrashReport.isExecutable(path, ofAppAt: appPath) { return (CrashReport.executable, uuid) }
      guard Self.isApple(path), let name = CrashReport.checked(image["name"], /[A-Za-z0-9._+\-]{1,64}/),
            path.hasSuffix("/" + name) else { return nil }
      return (name, uuid)
    }

    /// Where only macOS puts files. /System/Volumes also leads to the person's own.
    private static func isApple(_ path: String) -> Bool {
      guard !path.split(separator: "/").contains("..") else { return false }
      return path.hasPrefix("/usr/lib/") || path.hasPrefix("/System/Volumes/Preboot/Cryptexes/")
        || path.hasPrefix("/System/") && !path.hasPrefix("/System/Volumes/")
    }
  }
}
