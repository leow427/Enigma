import Foundation
// many <path|names|pool> <seconds>: opens settings files as fast as it can and says after how many a value reads back old.
let mode = CommandLine.arguments[1], seconds = Double(CommandLine.arguments[2])!, threads = 6
let root = FileManager.default.temporaryDirectory.appending(path: "many-\(UUID())")
let start = Date(), end = start.addingTimeInterval(seconds)
let lock = NSLock()
nonisolated(unsafe) var opened = 0, writes = 0, stale = 0
func one(_ t: Int, _ n: Int) {
  let folder = root.appending(path: mode == "pool" ? "pool-\(t)" : UUID().uuidString)
  let name = mode == "names" ? "probe.\(UUID())" : mode == "onename" ? "probe.fixed.\(t)" : folder.appending(path: "Settings").path
  let defaults = UserDefaults(suiteName: name)!
  let index = lock.withLock { opened += 1; return opened }
  if mode == "pool" || mode == "onename" { for key in defaults.persistentDomain(forName: name)?.keys.map({ $0 }) ?? [] { defaults.removeObject(forKey: key) } }
  if defaults.string(forKey: "model") != nil { lock.withLock { print("NOT EMPTY at \(index)") } }
  for i in 0..<5 {
    let value = "\(n)-\(i)"
    defaults.set(value, forKey: "model"); defaults.set(nil, forKey: "typed")
    usleep(UInt32.random(in: 1000...6000))
    if mode == "sync" { defaults.synchronize() }
    let got = defaults.string(forKey: "model")
    lock.withLock {
      writes += 1
      if got != value { stale += 1; if stale <= 400 { print("STALE \(Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))) thread \(t) suite \(index) wrote \(value) read \(got ?? "nil")") } }
    }
  }
  if mode == "names" { defaults.removePersistentDomain(forName: name) }
  if mode == "path" || mode == "sync" { try? FileManager.default.removeItem(at: folder) }
}
let group = DispatchGroup()
for t in 0..<threads { group.enter(); Thread { var n = 0; while Date() < end { autoreleasepool { one(t, n) }; n += 1 }; group.leave() }.start() }
group.wait()
print("TOTAL \(mode): \(opened) suites, \(writes) writes, \(stale) stale")
