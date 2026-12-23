import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// The controls the guided tour's stops point at, read from the real main
/// window's layout the way the tour's overlay reads them. The window is never shown.
@MainActor
final class GuidedTourTargetTests: XCTestCase {
  private typealias Fixture = EnigmaMainWindowTests.Fixture

  /// The tour's own window, and the smallest one it can be resized to.
  private static let sizes = [CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860),
                              CGSize(width: 640, height: 420)]
  private static let stops = GuidedTour.Stop.allCases.filter { $0.target != nil }

  func testEveryStopFindsItsTargetWithTheSidebarShown() async throws {
    try await assertEveryStopFindsItsTarget(sidebar: true)
  }

  func testEveryStopFindsItsTargetWithTheSidebarHidden() async throws {
    try await assertEveryStopFindsItsTarget(sidebar: false)
  }

  /// The ring goes around the New chat row alone, not the whole list under it.
  func testNewChatStopPointsAtTheSidebarsNewChatRow() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Lisbon")])
    let host = TargetHost(fixture, size: Self.sizes[0], test: self)
    GuidedTour.shared.show(.newChat)
    try await waitForUI("the New chat target", in: host.view) { host.targets.rects[.newChat] != nil }
    let target = try XCTUnwrap(host.targets.rects[.newChat])
    let row = try XCTUnwrap(EnigmaMainWindowTests.Host.marker("New chat", in: host.view))
    let frame = host.view.convert(row.bounds, from: row)
    XCTAssertEqual(target.midY, frame.midY, accuracy: 1)
    XCTAssertEqual(target.height, frame.height, accuracy: 1)
  }

  /// Saves the "Start fresh anytime" stop with the sidebar shown, in Paper and Ink.
  func testSaveNewChatStopScreenshots() async throws {
    let folder = try EnigmaSnapshot.directory()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, size) in zip(["guided-newChat", "guided-newChat-minimum"], Self.sizes) {
      let fixture = try await Fixture(test: self, sessions: ["Lisbon", "Bread", "Swift actors"].map(Fixture.savedSession))
      let host = TargetHost(fixture, size: size, test: self)
      GuidedTour.shared.show(.newChat)
      try await waitForUI("the New chat target", in: host.view) { host.targets.rects[.newChat] != nil }
      // Already on its perch: a window that's never shown doesn't play the flight there.
      fixture.character.move(to: GuidedTourPerch.slot, .instant)
      for appearance in [EnigmaAppearance.paper, .ink] {
        fixture.appearance.appearance = appearance
        // Let the card's height, the character and the colors settle.
        for _ in 0..<40 {
          try await Task.sleep(for: .milliseconds(30))
          host.view.layoutSubtreeIfNeeded()
          host.window.displayIfNeeded()
        }
        let png = try XCTUnwrap(EnigmaSnapshot.capture(host.view).representation(using: .png, properties: [:]))
        try png.write(to: folder.appending(path: "\(name)-\(appearance.rawValue).png"))
      }
      GuidedTour.shared.end()
    }
  }

  private func assertEveryStopFindsItsTarget(sidebar: Bool) async throws {
    for size in Self.sizes {
      let fixture = try await Fixture(test: self)
      fixture.start.showsSidebar = sidebar
      let host = TargetHost(fixture, size: size, test: self)
      for stop in Self.stops {
        let target = try XCTUnwrap(stop.target)
        GuidedTour.shared.show(stop)
        for _ in 0..<5 {
          try await Task.sleep(for: .milliseconds(20))
          host.view.layoutSubtreeIfNeeded()
        }
        let label = "\(stop) at \(Int(size.width)) × \(Int(size.height)), sidebar \(sidebar ? "shown" : "hidden")"
        guard let rect = host.targets.rects[target] else {
          XCTFail("No .\(target) target for \(label); found \(host.targets.rects.keys.map { "\($0)" }.sorted())")
          continue
        }
        XCTAssertGreaterThan(rect.width, 1, label)
        XCTAssertGreaterThan(rect.height, 1, label)
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(rect), "\(label): \(rect)")
      }
      GuidedTour.shared.end()
    }
  }

  /// The main window's view in a window that stays off screen, recording the tour's targets.
  @MainActor
  private final class TargetHost {
    let targets = RecordedTargets()
    let view: NSView
    let window: NSWindow

    init(_ fixture: Fixture, size: CGSize, test: XCTestCase) {
      let targets = targets
      view = NSHostingView(rootView: fixture.shell().overlayPreferenceValue(TourTargetAnchors.self) { anchors in
        GeometryReader { geometry in RecordTargets(targets: targets, rects: anchors.mapValues { geometry[$0] }) }
          .allowsHitTesting(false)
      })
      window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.colorSpace = .sRGB
      window.contentView = view
      view.frame = NSRect(origin: .zero, size: size)
      view.layoutSubtreeIfNeeded()
      test.addTeardownBlock { @MainActor [window] in
        GuidedTour.shared.end()
        window.contentView = nil
      }
    }
  }

  private final class RecordedTargets {
    var rects: [TourTarget: CGRect] = [:]
  }

  private struct RecordTargets: View {
    let targets: RecordedTargets
    let rects: [TourTarget: CGRect]

    var body: some View {
      targets.rects = rects
      return Color.clear
    }
  }
}
