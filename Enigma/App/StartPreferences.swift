import Combine
import Foundation

@MainActor
final class StartPreferences: ObservableObject {
  static let shared = StartPreferences()
  static let modeKey = "startup.preferredMode"
  static let sidebarKey = "startup.showSidebar"
  static let summonOpensKey = "startup.summonOpens"
  private let defaults: UserDefaults

  /// What the summon shortcut opens when there's no chat to come back to.
  enum SummonTarget: String, CaseIterable {
    case panel, window
    var title: String { self == .panel ? "Panel" : "Window" }
  }

  @Published var mode: ChatMode {
    didSet { defaults.set(mode.rawValue, forKey: Self.modeKey) }
  }
  @Published var showsSidebar: Bool {
    didSet { defaults.set(showsSidebar, forKey: Self.sidebarKey) }
  }
  @Published var summonOpens: SummonTarget {
    didSet { defaults.set(summonOpens.rawValue, forKey: Self.summonOpensKey) }
  }

  init(defaults: UserDefaults = EnigmaStorage.defaults) {
    self.defaults = defaults
    mode = defaults.string(forKey: Self.modeKey).flatMap(ChatMode.init(rawValue:)) ?? .auto
    showsSidebar = defaults.object(forKey: Self.sidebarKey) as? Bool ?? false
    summonOpens = defaults.string(forKey: Self.summonOpensKey).flatMap(SummonTarget.init(rawValue:)) ?? .panel
  }
}
