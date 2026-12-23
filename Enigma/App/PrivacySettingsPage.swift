import SwiftUI

/// Settings → Privacy: a drawing of what leaves this Mac, the macOS permissions, and what never asks.
struct PrivacySettingsPage: View {
  @ObservedObject var startPreferences: StartPreferences
  @ObservedObject var chat: LocalChatViewModel
  @ObservedObject var settings: CloudSettingsModel
  @ObservedObject var screen: ScreenSettings
  @ObservedObject var search: WebSearchSettings
  @ObservedObject var location: LocationService
  @ObservedObject var permissions: MacPermissionState
  @ObservedObject private var grants = ToolGrantStore.shared
  @ShortcutKeys(.summon) private var summonKeys
  @ShortcutKeys(.selection) private var selectionKeys

  nonisolated static let permissionsTitle = "What macOS lets Enigma do"

  private var routes: SettingsRoutes {
    SettingsRoutes(answers: SettingsAnswers(mode: startPreferences.mode, chat: chat, settings: settings),
                   picturesAllowed: screen.allowCloudScreenshots, hasAnsweredPictures: screen.hasExplainedCloudPermission,
                   locationAllowed: location.isEnabled && location.isAllowed,
                   macOSAsksForLocation: location.isEnabled && location.authorization == .notDetermined, searchesAutomatically: search.automaticallySearch,
                   usesBrave: search.hasAPIKey, hasAlwaysAllowed: !grants.alwaysGrants.isEmpty)
  }

  var body: some View {
    let routes = routes
    VStack(alignment: .leading, spacing: 0) {
      SettingsTitle("Privacy")
      SettingsHeading("What leaves this Mac", isFirst: true)
      SettingsRouteCard {
        SettingsRouteLine("Questions", routes.questions)
        SettingsRouteLine("Pictures", routes.pictures) {
          EnigmaSwitch(ScreenSettings.cloudPicturesTitle, isOn: $screen.allowCloudScreenshots)
        }
        SettingsRouteLine("Messages", routes.messages)
        SettingsRouteLine("Files", routes.files)
        SettingsRouteLine("Location", routes.location) {
          EnigmaSwitch(WebSearchSettingsSection.locationTitle, isOn: $location.isEnabled)
        }
        SettingsRouteLine("Web searches", routes.searches, isLast: true) {
          EnigmaSwitch(WebSearchSettingsSection.automaticTitle, isOn: $search.automaticallySearch)
        }
      }

      SettingsHeading(Self.permissionsTitle)
      // The one that keeps something from working comes first.
      ForEach(MacPermission.allCases.sorted { isOff($0) && !isOff($1) }, id: \.self) { permission in
        MacPermissionRow(permission, subtitle: use(permission), permissions: permissions)
      }
      LocationPermissionRow(location: location)

      SettingsHeading("What you always allow")
      MessagesSettingsSection()
    }
  }

  private func isOff(_ permission: MacPermission) -> Bool { permissions.isGranted(permission) == false }

  private func use(_ permission: MacPermission) -> String {
    switch permission {
    case .accessibility: TourPermission.shortcutList(summonKeys, selectionKeys).map { "For \($0), and putting edits back." } ?? "For putting edits back."
    case .screenRecording: "For /screen and /snapshot."
    case .fullDiskAccess: "To read your Messages chats."
    case .contacts: "To show names instead of numbers."
    case .automation: "To send a text you approve."
    }
  }
}

/// Location's state, and Turn on… while it's off: macOS's own prompt the first time, its pane after a denial.
/// macOS lists Enigma in Location Services only once it has asked.
struct LocationPermissionRow: View {
  @ObservedObject var location: LocationService

  var body: some View {
    let denied = location.authorization == .denied || location.authorization == .restricted
    EnigmaRow("Location", subtitle: denied ? "Switch on Enigma in the list, then come back." : "For nearby places and weather.") {
      if location.isAllowed {
        EnigmaStatusLine(.on, "on")
      } else {
        Button("Turn on…") { location.requestAccess() }
          .enigmaButtonStyle(.secondary)
          .accessibilityLabel("Turn on Location")
          .enigmaTestMarker("Turn on Location")
      }
    }
    .onAppear { location.refreshAuthorization() }
  }
}

// MARK: The drawing

/// The card the routes are drawn on.
private struct SettingsRouteCard<Content: View>: View {
  @ViewBuilder var content: () -> Content
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 0) { content() }
      .padding(.vertical, 3)
      .background {
        shape.fill(palette.surface.color).enigmaEdge(shape).padding(.horizontal, -SettingsMetrics.cardOutset)
      }
      .padding(.top, 4)
  }
}

/// One route: what it is, a line from this Mac that goes, stops to ask or stays, and a sentence.
struct SettingsRouteLine<Control: View>: View {
  let title: String
  let route: SettingsRoute
  var isLast = false
  @ViewBuilder var control: () -> Control
  @Environment(\.enigmaPalette) private var palette

  init(_ title: String, _ route: SettingsRoute, isLast: Bool = false, @ViewBuilder control: @escaping () -> Control) {
    self.title = title
    self.route = route
    self.isLast = isLast
    self.control = control
  }

  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      Text(title)
        .font(EnigmaTypography.ui(14, weight: .medium))
        .foregroundStyle(palette.textPrimary.color)
        .frame(width: 104, height: 20, alignment: .leading)
      VStack(alignment: .leading, spacing: 2) {
        SettingsRouteDrawing(route: route)
        Text(route.note)
          .font(EnigmaTypography.ui(13))
          .foregroundStyle(palette.textSecondary.color)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      control().frame(width: 38, alignment: .trailing)
    }
    .padding(.vertical, 13)
    .overlay(alignment: .bottom) { if !isLast { EnigmaHairline() } }
    .enigmaTestMarker("Route \(title): \(route.spoken)")
  }
}

extension SettingsRouteLine where Control == EmptyView {
  init(_ title: String, _ route: SettingsRoute, isLast: Bool = false) {
    self.init(title, route, isLast: isLast) { EmptyView() }
  }
}

/// `●────────○ ChatGPT` when it goes, a line that stops at "asks first", or only `● stays here`.
private struct SettingsRouteDrawing: View {
  let route: SettingsRoute
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 9) {
      Circle().fill(palette.statusLocal.color).frame(width: 9, height: 9)
      switch route.way {
      case .stays:
        Text(route.stop).foregroundStyle(palette.textSecondary.color)
        Spacer(minLength: 0)
      case .goes, .asks:
        line
        Circle()
          .strokeBorder((route.way == .goes ? palette.statusCloud : palette.controlEdge).color, lineWidth: 2)
          .frame(width: 12, height: 12)
        Text(route.to ?? "")
          .foregroundStyle(palette.textPrimary.color)
          .frame(width: 118, alignment: .leading)
      }
    }
    .font(EnigmaTypography.mono(12.5))
    .lineLimit(1)
    .frame(height: 20)
    .animation(reduceMotion ? nil : EnigmaMotion.pageChange.animation, value: route.way)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(route.spoken)
  }

  /// Drawn to the end when it goes, or part way to where it asks.
  private var line: some View {
    let goes = route.way == .goes
    return ZStack {
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(palette.border.color)
          Capsule().fill(palette.accent.color).frame(width: proxy.size.width * (goes ? 1 : 0.36))
        }
        .frame(height: 2)
        .frame(maxHeight: .infinity)
      }
      if !goes {
        Text(route.stop)
          .foregroundStyle(palette.textPrimary.color)
          .padding(.horizontal, 9)
          .background(palette.surface.color)
      }
    }
    .frame(maxWidth: .infinity)
  }
}
