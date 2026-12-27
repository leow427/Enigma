import Foundation

/// Throwaway: saves and rereads settings in the background for as long as the tests run, and writes
/// down every value that reads back old.
enum StaleSettingsProbe {
  nonisolated(unsafe) static var started = false
  static let lock = NSLock()
  nonisolated(unsafe) static var counts: [String: (writes: Int, stale: Int)] = [:]
  nonisolated(unsafe) static var test = ""
  nonisolated(unsafe) static var testSuites = 0
  static let log = ProcessInfo.processInfo.environment["STALE_PROBE_LOG"] ?? "/tmp/stale-probe.log"

  static func say(_ text: String) {
    lock.withLock {
      let line = Data((Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true)) + " " + text + "\n").utf8)
      if let handle = FileHandle(forWritingAtPath: log) { handle.seekToEndOfFile(); handle.write(line); try? handle.close() }
      else { try? line.write(to: URL(fileURLWithPath: log)) }
    }
  }

  static func start() {
    guard !started else { return }
    started = true
    say("start pid \(ProcessInfo.processInfo.processIdentifier)")
    // On a developer's Mac the test host's standard settings are the installed app's own.
    let everything = ProcessInfo.processInfo.environment["STALE_PROBE_ALL"] == "1"
    for mode in ["path", "path-other-thread"] + (everything ? ["named", "standard"] : []) {
      Thread { var n = 0; while true { autoreleasepool { one(mode, n) }; n += 1; if n % 200 == 0 { report() } } }.start()
    }
  }

  static func report() {
    let text = lock.withLock { counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.stale)/\($0.value.writes)" }.joined(separator: ", ") }
    say("counts " + text + ", opened by tests \(lock.withLock { testSuites })")
  }

  static func one(_ mode: String, _ n: Int) {
    let folder = scratchRoot.appending(path: "probe-\(UUID())")
    let path = folder.appending(path: "Settings").path
    nonisolated(unsafe) let defaults: UserDefaults = switch mode {
    case "named": UserDefaults(suiteName: "StaleSettingsProbe")!
    case "standard": .standard
    default: UserDefaults(suiteName: path)!
    }
    var stale = 0
    for i in 0..<8 {
      let value = "\(n)-\(i)"
      defaults.set(nil, forKey: "probe.refused")
      defaults.set(value, forKey: "probe.model")
      defaults.set(nil, forKey: "probe.typed")
      usleep(UInt32.random(in: 0...6000))
      nonisolated(unsafe) var got: String?
      if mode == "path-other-thread" {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { got = defaults.string(forKey: "probe.model"); done.signal() }
        done.wait()
      } else { got = defaults.string(forKey: "probe.model") }
      guard got != value else { continue }
      stale += 1
      let again = defaults.string(forKey: "probe.model") ?? "nil"
      usleep(200_000)
      let later = defaults.string(forKey: "probe.model") ?? "nil"
      let file = (NSDictionary(contentsOfFile: path + ".plist") ?? NSDictionary(contentsOfFile: path))?["probe.model"] as? String
      say("STALE \(lock.withLock { test }) suite \(n) \(mode) \(path) wrote \(value) read \(got ?? "nil") again \(again) later \(later) file \(file ?? "none")")
    }
    lock.withLock { let c = counts[mode] ?? (0, 0); counts[mode] = (c.writes + 8, c.stale + stale) }
    if mode.hasPrefix("path") { try? FileManager.default.removeItem(at: folder) }
  }
}
