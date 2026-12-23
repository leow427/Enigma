import AppKit
import Foundation
import XCTest

final class AppBundleTests: XCTestCase {
  func testEmbeddedFrameworksResolveWithoutXcodeSearchPaths() throws {
    let app = Bundle.main.bundleURL
    let executable = try XCTUnwrap(Bundle.main.executableURL)
    let executableDirectory = executable.deletingLastPathComponent()
    let debugLibrary = executableDirectory.appendingPathComponent(executable.lastPathComponent + ".debug.dylib")
    let images = [executable, debugLibrary].filter { FileManager.default.fileExists(atPath: $0.path) }
    var searchDirectories: [URL] = []
    var dependencies = Set<String>()

    for image in images {
      let commands = try inspect(["-l", image.path]).components(separatedBy: "\n")
      var isRunpath = false
      for line in commands {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("cmd ") { isRunpath = text == "cmd LC_RPATH" }
        if isRunpath, text.hasPrefix("path "), let end = text.range(of: " (offset ") {
          let path = String(text[text.index(text.startIndex, offsetBy: 5)..<end.lowerBound])
            .replacingOccurrences(of: "@executable_path", with: executableDirectory.path)
            .replacingOccurrences(of: "@loader_path", with: image.deletingLastPathComponent().path)
          searchDirectories.append(URL(fileURLWithPath: path).standardizedFileURL)
        }
      }
      for line in try inspect(["-L", image.path]).components(separatedBy: "\n") {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("@rpath/"), text.contains(".framework/"), let end = text.range(of: " (compatibility version") {
          dependencies.insert(String(text[..<end.lowerBound].dropFirst("@rpath/".count)))
        }
      }
    }

    XCTAssertFalse(dependencies.isEmpty, "The app must link Sparkle.")
    for dependency in dependencies {
      let resolvesInsideApp = searchDirectories.contains { directory in
        let candidate = directory.appendingPathComponent(dependency).resolvingSymlinksInPath()
        return candidate.path.hasPrefix(app.resolvingSymlinksInPath().path + "/")
          && FileManager.default.isReadableFile(atPath: candidate.path)
      }
      XCTAssertTrue(resolvesInsideApp,
        "The packaged app cannot resolve \(dependency) using its own runpaths. XCTest's DYLD_FRAMEWORK_PATH must not hide a launch failure.")
    }
  }

  func testBuiltAppHasTheCharacterAppIcon() throws {
    let info = try XCTUnwrap(Bundle.main.infoDictionary)
    XCTAssertEqual(info["CFBundleIconName"] as? String, "AppIcon",
                   "The asset catalog compiler names the icon, so Finder and System Settings show it.")
    let iconFile = try XCTUnwrap(info["CFBundleIconFile"] as? String)
    let icns = try XCTUnwrap(Bundle.main.url(forResource: iconFile, withExtension: iconFile.hasSuffix(".icns") ? nil : "icns"))
    let fromFile = try XCTUnwrap(NSImage(contentsOf: icns))
    XCTAssertTrue(fromFile.representations.contains { $0.pixelsWide == 16 }, "The .icns has the 16 pt image.")
    // Assets.car holds the full set, by name, which current macOS reads.
    let fromCatalog = try XCTUnwrap(NSImage(named: "AppIcon"))
    let pixelWidths = Set(fromCatalog.representations.map(\.pixelsWide))
    XCTAssertTrue(pixelWidths.isSuperset(of: [16, 32, 64, 128, 256, 512, 1024]), "\(pixelWidths.sorted())")
    XCTAssertNotNil(fromCatalog.cgImage(forProposedRect: nil, context: nil, hints: nil))
  }

  func testUpdateFeedAndKeysAreConfigured() throws {
    let info = try XCTUnwrap(Bundle.main.infoDictionary)
    let feed = try XCTUnwrap(URL(string: try XCTUnwrap(info["SUFeedURL"] as? String)))
    XCTAssertEqual(feed.scheme, "https")
    XCTAssertEqual(feed.host(), "raw.githubusercontent.com")
    XCTAssertEqual(feed.path(), "/leow427/Enigma/main/appcast.xml")
    let key = try XCTUnwrap(info["SUPublicEDKey"] as? String)
    XCTAssertEqual(Data(base64Encoded: key)?.count, 32, "An Ed25519 public key is 32 bytes.")
    XCTAssertEqual(info["SUEnableAutomaticChecks"] as? Bool, true)
    XCTAssertEqual(info["SUAutomaticallyUpdate"] as? Bool, true)
    XCTAssertEqual(info["SUScheduledCheckInterval"] as? Int, 86400)
    XCTAssertEqual(info["SUVerifyUpdateBeforeExtraction"] as? Bool, true)
    XCTAssertNotEqual(info["SUEnableSystemProfiling"] as? Bool, true)
  }

  func testVersionsComeFromBuildSettings() throws {
    let info = try XCTUnwrap(Bundle.main.infoDictionary)
    let build = try XCTUnwrap(info["CFBundleVersion"] as? String)
    XCTAssertFalse(build.isEmpty)
    XCTAssertTrue(build.allSatisfy(\.isASCII) && build.allSatisfy(\.isNumber), "Sparkle compares this integer: \(build)")
    let short = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
    XCTAssertNotNil(short.wholeMatch(of: /\d+\.\d+\.\d+/), short)
  }

  func testSparkleIsEmbeddedInTheApp() throws {
    let frameworks = try XCTUnwrap(Bundle.main.privateFrameworksURL)
    XCTAssertTrue(FileManager.default.fileExists(atPath: frameworks.appending(path: "Sparkle.framework").path))
  }

  func testLicenseAndCopyrightShipWithTheApp() throws {
    let info = try XCTUnwrap(Bundle.main.infoDictionary)
    let copyright = try XCTUnwrap(info["NSHumanReadableCopyright"] as? String)
    XCTAssertTrue(copyright.contains("All rights reserved"), copyright)
    let license = try XCTUnwrap(Bundle.main.url(forResource: "LICENSE", withExtension: nil))
    XCTAssertTrue(try String(contentsOf: license, encoding: .utf8).hasPrefix("Enigma Freeware License"))
    XCTAssertNotNil(Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"))
  }

  // Xcode copies almost any file left in Enigma/ into the app, so a stray note would ship unnoticed.
  func testNothingUnexpectedShipsInTheApp() throws {
    let expected: Set = [
      "AppIcon.icns", "Assets.car", "LICENSE", "SearchData", "ThirdPartyNotices.txt", "release-notes"
    ]
    let resources = try XCTUnwrap(Bundle.main.resourceURL)
    let bundled = try FileManager.default.contentsOfDirectory(atPath: resources.path)
    let unexpected = Set(bundled).subtracting(expected).sorted()
    XCTAssertTrue(unexpected.isEmpty, """
      The app would ship \(unexpected.joined(separator: ", ")). Move it out of Enigma/, or clear its target in \
      Xcode's File inspector, which adds it to membershipExceptions in project.pbxproj. If it belongs in the \
      app, add it to this test's list.
      """)
  }

  private func inspect(_ arguments: [String]) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/otool")
    process.arguments = arguments
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    return String(decoding: data, as: UTF8.self)
  }
}
