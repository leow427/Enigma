import Foundation
// Usage: probe <mode> <seconds> [threads]
// mode: missing = suite at a path whose folder doesn't exist (what scratchDefaults() does)
//       exists  = same, folder made first
//       named   = plain suite name (kept in ~/Library/Preferences)
//       standard = UserDefaults.standard
let mode = CommandLine.arguments[1]
let seconds = Double(CommandLine.arguments[2])!
let threads = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3])! : 4
let root = FileManager.default.temporaryDirectory.appending(path: "probe-\(UUID())")
try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let end = Date().addingTimeInterval(seconds)
let lock = NSLock()
var suites = 0, writes = 0, stale = 0, shown = 0, badSuites = 0
func disk(_ url: URL, _ key: String) -> String {
  guard let d = try? Data(contentsOf: url), let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else { return "no file" }
  return p[key] as? String ?? "no key"
}
func one(_ t: Int, _ n: Int) {
  let folder = root.appending(path: UUID().uuidString)
  let path = folder.appending(path: "Settings").path
  let defaults: UserDefaults
  switch mode {
  case "exists": try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); fallthrough
  case "missing": defaults = UserDefaults(suiteName: path)!
  case "named": defaults = UserDefaults(suiteName: "com.example.probe.\(t)")!
  default: defaults = .standard
  }
  let key = "model.\(t)"
  let other = "other.\(t)"
  defaults.set(true, forKey: "a.\(t)"); defaults.set(true, forKey: "b.\(t)")
  var bad = 0
  for i in 0..<12 {
    let value = "\(n)-\(i)"
    defaults.set(nil, forKey: "refused.\(t)")
    defaults.set(value, forKey: key)
    defaults.set(nil, forKey: other)
    defaults.set(nil, forKey: "move.\(t)")
    usleep(UInt32.random(in: 0...8000))
    let got = defaults.string(forKey: key)
    if got != value {
      bad += 1
      lock.lock(); shown += 1; let show = shown <= 25; lock.unlock()
      if show {
        let again = defaults.string(forKey: key) ?? "nil"
        usleep(300_000)
        let later = defaults.string(forKey: key) ?? "nil"
        let ext = [path + ".plist", path].map { disk(URL(fileURLWithPath: $0), key) }
        print("\(Date().ISO8601Format()) stale: wrote \(value) read \(got ?? "nil") again \(again) after 0.3s \(later) disk \(ext)")
      }
    }
  }
  lock.lock(); suites += 1; writes += 12; stale += bad; if bad > 0 { badSuites += 1 }; lock.unlock()
  if mode == "missing" || mode == "exists" { try? FileManager.default.removeItem(at: folder) }
}
let group = DispatchGroup()
for t in 0..<threads {
  let th = Thread { var n = 0; while Date() < end { autoreleasepool { one(t, n) }; n += 1 }; group.leave() }
  group.enter(); th.start()
}
group.wait()
try? FileManager.default.removeItem(at: root)
print("\(mode): \(suites) suites, \(writes) writes, \(stale) stale reads in \(badSuites) suites")
