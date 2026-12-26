import AppKit
import SwiftUI

// The subscription connections, shared by setup and Settings. In Settings each is a line that opens,
// with the account's model inside; setup shows a row with its notes under it.

/// ChatGPT through the Codex sign-in on this Mac. When no Codex is found, Sign in
/// first downloads Enigma's pinned copy from OpenAI.
struct ChatGPTConnectionControls: View {
  @ObservedObject var settings: CloudSettingsModel
  @Environment(\.enigmaSettingsStyle) private var isInSettings

  static let downloadNote = "Signing in the first time downloads Codex from OpenAI · \(CodexRuntime.downloadSize)"
  /// The longer explanation, behind the row's ⓘ.
  static let info = "Uses your ChatGPT plan's Codex allowance, not API billing. Plan limits and model availability apply. This is a Codex-powered chat, not the ChatGPT website. Codex securely stores your sign-in on this Mac."
  static let downloadCheckText = "Not signed in · Sign in downloads Codex from OpenAI (\(CodexRuntime.downloadSize))"

  static func status(isConnected: Bool, isSelected: Bool = false, isSigningIn: Bool, isDownloading: Bool = false,
                     isInstalling: Bool = false) -> (EnigmaStatusLine.Status, String) {
    if isConnected { return (.on, isSelected ? "connected · selected for cloud" : "connected") }
    if isInstalling { return (.busy, "installing Codex") }
    if isDownloading { return (.busy, "downloading Codex") }
    if isSigningIn { return (.busy, "signing in") }
    return (.off, "not connected")
  }

  var body: some View {
    // The download reports 100% before the package is checked and installed.
    let isInstalling = settings.isDownloadingCodex && settings.codexDownloadProgress >= 1
    let isConnected = settings.hasCloudAccess(for: .chatGPT)
    let status = Self.status(isConnected: isConnected,
                             isSelected: settings.preferredProvider == .chatGPT, isSigningIn: settings.isSigningIn,
                             isDownloading: settings.isDownloadingCodex, isInstalling: isInstalling)
    Group {
      if isInSettings { line(isConnected: isConnected, isInstalling: isInstalling, status: status) }
      else { row(isConnected: isConnected, isInstalling: isInstalling, status: status) }
    }
    .task { await settings.refreshChatGPTAccount() }
    .onChange(of: settings.chatGPTCheck) { _, check in
      if let check { SignInCheckResult.announce(check, product: "Codex") }
    }
  }

  // MARK: In Settings

  private func line(isConnected: Bool, isInstalling: Bool, status: (EnigmaStatusLine.Status, String)) -> some View {
    let isInUse = isConnected && settings.preferredProvider == .chatGPT
    return SettingsOpenRow("ChatGPT", id: .chatGPT, subtitle: "Your ChatGPT plan", problem: problem(isInUse: isInUse)) {
      if isInUse {
        SettingsInUse()
      } else {
        HStack(spacing: 10) {
          if status.0 == .busy { EnigmaStatusLine(status.0, status.1) }
          action
        }
      }
    } content: {
      if isInUse { CloudModelRows(settings: settings, provider: .chatGPT) }
      if !isConnected { SettingsCardLines { progress(isInstalling: isInstalling) } }
      EnigmaRow(isConnected ? "Signed in" : "Already signed in?",
                subtitle: isConnected ? settings.chatGPTAccount?.email ?? "With ChatGPT" : "Checks for the sign-in Codex keeps on this Mac.") {
        checkResult.padding(.top, 4)
      } trailing: {
        HStack(spacing: 2) {
          checkButton
          if isConnected { signOutButton }
        }
        .settingsTrailingText()
      }
      SettingsNote(Self.info)
    }
  }

  private func problem(isInUse: Bool) -> (status: EnigmaStatusLine.Status, text: String)? {
    if let check = settings.chatGPTCheck, check.isProblem { return SignInCheckResult.message(check, product: "Codex") }
    if settings.chatGPTCheck == nil, let error = settings.accountError { return (.problem, error) }
    return isInUse ? CloudModelRows.problem(in: settings) : nil
  }

  // MARK: In setup

  private func row(isConnected: Bool, isInstalling: Bool, status: (EnigmaStatusLine.Status, String)) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow("ChatGPT", subtitle: "Through your ChatGPT plan, using Codex", info: Self.info) {
        HStack(spacing: 12) {
          EnigmaStatusLine(status.0, status.1)
          action
        }
      }
      EnigmaConnectionDetails {
        // A remembered sign-in counts before, or without, an answer about its account.
        if isConnected {
          HStack(spacing: 6) {
            EnigmaConnectionNote(settings.chatGPTAccount?.email ?? "Signed in with ChatGPT")
            signOutButton
          }
        } else {
          progress(isInstalling: isInstalling)
        }
        EnigmaDisclosure(EnigmaConnectionDetails<EmptyView>.troubleTitle,
                         opensWhen: settings.chatGPTCheck?.isProblem == true || settings.accountError != nil) {
          VStack(alignment: .leading, spacing: 6) {
            checkButton.padding(.leading, -8)
            checkResult
            if settings.chatGPTCheck == nil, let accountError = settings.accountError {
              EnigmaStatusLine(.problem, accountError)
            }
          }
        }
      }
    }
  }

  // MARK: Parts

  /// Where the download and the sign-in are, or what the first sign-in downloads.
  @ViewBuilder private func progress(isInstalling: Bool) -> some View {
    if isInstalling {
      EnigmaConnectionNote("Installing Codex… Sign-in continues in your browser when it finishes.")
    } else if settings.isDownloadingCodex {
      EnigmaProgressBar(fraction: settings.codexDownloadProgress, width: nil, label: "Codex download progress")
      EnigmaConnectionNote("Downloading Codex from OpenAI. Sign-in continues in your browser when it finishes.")
    } else if settings.isSigningIn {
      EnigmaConnectionNote("Finish signing in in your browser…")
    } else if !settings.isCodexAvailable {
      EnigmaConnectionNote(Self.downloadNote)
    }
  }

  private var signOutButton: some View {
    Button("Sign out") { Task { await settings.signOutOfChatGPT() } }
      .enigmaButtonStyle(.text)
      .accessibilityLabel("Sign out of ChatGPT")
      .enigmaTestMarker("Sign out of ChatGPT")
  }

  private var checkButton: some View {
    Button(settings.isCheckingChatGPT ? "Checking…" : isInSettings ? "Check" : "Check sign-in status") {
      Task { await settings.checkChatGPTSignIn() }
    }
    .enigmaButtonStyle(.text)
    .disabled(settings.isSigningIn || settings.isCheckingChatGPT)
    .accessibilityLabel("Check the ChatGPT sign-in status")
  }

  @ViewBuilder private var checkResult: some View {
    if let check = settings.chatGPTCheck {
      SignInCheckResult(check, product: "Codex", signInHint: "Choose Sign in to connect your ChatGPT plan.")
    }
  }

  @ViewBuilder private var action: some View {
    if settings.hasCloudAccess(for: .chatGPT) {
      Button(isInSettings ? "Use" : "Use ChatGPT") {
        settings.preferredProvider = .chatGPT
        Task { await settings.discoverModels() }
      }
      .enigmaButtonStyle(.secondary)
      .disabled(settings.preferredProvider == .chatGPT)
      .accessibilityLabel("Use ChatGPT")
      .enigmaTestMarker("Use ChatGPT")
    } else if settings.isSigningIn {
      Button("Cancel") { settings.cancelSignIn() }
        .enigmaButtonStyle(.secondary)
        .accessibilityLabel(settings.isDownloadingCodex ? "Cancel Codex download and sign-in" : "Cancel ChatGPT sign-in")
    } else {
      Button("Sign in") {
        settings.signInWithChatGPT { url in
          await MainActor.run { NSWorkspace.shared.open(url) }
        }
      }
      .enigmaButtonStyle(.secondary)
      .disabled(settings.isCheckingChatGPT)
      .accessibilityLabel(settings.isCodexAvailable ? "Sign in with ChatGPT"
        : "Sign in with ChatGPT, downloading Codex from OpenAI first (\(CodexRuntime.downloadSize))")
    }
  }
}

/// Free models (F34): Gemini's free tier on the user's own key, and Apple's cloud model once
/// it ships. The key goes in with one paste: saved, selected and tested.
struct FreeModelsConnectionControls: View {
  @ObservedObject var settings: CloudSettingsModel
  @State private var key = ""
  /// Why the key couldn't be saved or removed. A failed check is the settings' own (`failure`), since
  /// the API keys line tests and replaces the same key.
  @State private var error: String?
  @Environment(\.enigmaSettingsStyle) private var isInSettings
  @Environment(\.settingsOpenRow) private var openRow

  static let getKeyTitle = "Get a free Gemini key"
  static let keyPageURL = URL(string: "https://aistudio.google.com/apikey")!
  static let autoToggleTitle = "Auto may use free Gemini models"
  static let freeTierNote = "On Google's free tier, prompts may be used to improve Google's products."
  static let billingNote = "If billing is on for this key, Google charges for these requests."
  static let macOS26Note = "Update to macOS 27 to get Apple's free cloud model."
  /// The longer explanation, behind the row's ⓘ.
  static let info = "Free models use Gemini's free tier on your own Google key. When one reaches its free limit, Enigma moves to the next one and says so. \(freeTierNote)"

  static func status(hasAccess: Bool, isSelected: Bool, testFailed: Bool = false) -> (EnigmaStatusLine.Status, String) {
    guard hasAccess else { return (.off, "not set up") }
    if testFailed { return (.problem, "last check failed") }
    return (.on, isSelected ? "ready · selected for cloud" : "ready")
  }

  /// Saves a pasted key and selects Free models, or keeps the text and returns the error's message.
  static func save(_ key: inout String, in settings: CloudSettingsModel) -> String? {
    if let error = CloudSettingsForm.saveAPIKey(&key, for: .gemini, in: settings) { return error }
    settings.preferredProvider = .free
    return nil
  }

  /// Lists the free models and tests the saved key, returning the error's message on failure.
  /// The key stays either way, since the network may be at fault.
  @discardableResult
  static func check(in settings: CloudSettingsModel) async -> String? {
    if settings.preferredProvider == .free { await settings.discoverModels() }
    await settings.testConnection(to: .gemini)
    return failure(in: settings)
  }

  static func failure(in settings: CloudSettingsModel) -> String? {
    if case .failed(let message) = settings.connectionState(for: .gemini) { message } else { nil }
  }

  var body: some View {
    let hasKey = settings.hasAPIKey(for: .gemini)
    let status = Self.status(hasAccess: settings.hasCloudAccess(for: .free), isSelected: settings.preferredProvider == .free,
                             testFailed: Self.failure(in: settings) != nil)
    Group {
      if isInSettings { line(hasKey: hasKey) } else { row(hasKey: hasKey, status: status) }
    }
    .onChange(of: settings.connectionState(for: .gemini)) { error = nil }
  }

  // MARK: In Settings

  private func line(hasKey: Bool) -> some View {
    let isInUse = settings.hasCloudAccess(for: .free) && settings.preferredProvider == .free
    let failure = Self.failure(in: settings)
    return SettingsOpenRow("Free models", id: .freeModels, subtitle: "Gemini’s free tier, with your own Google key",
                           problem: failure.map { (.problem, $0) } ?? (isInUse ? CloudModelRows.problem(in: settings) : nil)) {
      if isInUse { SettingsInUse() } else { action(hasKey: hasKey) }
    } content: {
      if isInUse { CloudModelRows(settings: settings, provider: .free) }
      if hasKey {
        EnigmaRow(Self.autoToggleTitle, subtitle: "Off, Auto keeps questions on this Mac.") {
          EnigmaSwitch(Self.autoToggleTitle, isOn: $settings.autoMayUseFreeGemini)
        }
        EnigmaRow("Your Gemini key", subtitle: "Saved in your Mac’s Keychain.") {
          if let error { EnigmaStatusLine(.problem, error).padding(.top, 4) }
        } trailing: {
          keyButtons
        }
      } else {
        SettingsCardLines {
          keyField
          if let error { EnigmaStatusLine(.problem, error) }
        }
      }
      if let note = Self.appleNote(in: settings) { SettingsNote(note) }
      SettingsNote("\(Self.info) \(Self.billingNote)")
    }
  }

  // MARK: In setup

  private func row(hasKey: Bool, status: (EnigmaStatusLine.Status, String)) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow("Free models", subtitle: "Gemini's free tier on your own Google key", info: Self.info) {
        HStack(spacing: 12) {
          EnigmaStatusLine(status.0, status.1)
          action(hasKey: hasKey)
        }
      }
      EnigmaConnectionDetails {
        if !hasKey {
          keyField
          EnigmaConnectionNote(Self.freeTierNote)
        } else {
          EnigmaRow(Self.autoToggleTitle, subtitle: Self.freeTierNote) {
            EnigmaSwitch(Self.autoToggleTitle, isOn: $settings.autoMayUseFreeGemini)
          }
          keyButtons.padding(.leading, -8)
        }
        EnigmaConnectionNote(Self.billingNote)
        if let note = Self.appleNote(in: settings) { EnigmaConnectionNote(note) }
        if let problem = error ?? Self.failure(in: settings) { EnigmaStatusLine(.problem, problem) }
      }
    }
  }

  // MARK: Parts

  private var keyField: some View {
    HStack(spacing: 8) {
      EnigmaTextField("Paste your Gemini key", text: $key, isSecure: true,
                      accessibilityLabel: "Gemini key for free models", onSubmit: save)
      Button("Save", action: save)
        .enigmaButtonStyle(.secondary)
        .disabled(!CloudSettingsForm.canSave(key))
        .accessibilityLabel("Save Gemini key and use free models")
    }
  }

  private var keyButtons: some View {
    HStack(spacing: 8) {
      RemoveKeyButton("Remove key", key: "Gemini key") { error = CloudSettingsForm.removeAPIKey(for: .gemini, in: settings) }
      if Self.failure(in: settings) != nil {
        Button("Check again") { Task { await Self.check(in: settings) } }
          .enigmaButtonStyle(.text)
          .accessibilityLabel("Check the Gemini key again")
      }
    }
  }

  private static func appleNote(in settings: CloudSettingsModel) -> String? {
    guard FreeModelCatalog.showsApple else { return nil }
    if #available(macOS 27, *) {
      return settings.isApplePCCAvailable ? "Apple's cloud model: ready" : "Apple's cloud model needs Apple Intelligence."
    }
    return macOS26Note
  }

  @ViewBuilder private func action(hasKey: Bool) -> some View {
    if !hasKey {
      // Opens the line too, where the key goes.
      Button(isInSettings ? "Get a key…" : Self.getKeyTitle) {
        openRow.wrappedValue = .freeModels
        NSWorkspace.shared.open(Self.keyPageURL)
      }
        .enigmaButtonStyle(.secondary)
        .accessibilityLabel("Get a free Gemini key from Google AI Studio")
    } else if settings.preferredProvider != .free {
      Button(isInSettings ? "Use" : "Use Free models") {
        settings.preferredProvider = .free
        Task { await settings.discoverModels() }
      }
      .enigmaButtonStyle(.secondary)
      .accessibilityLabel("Use Free models")
    }
  }

  private func save() {
    guard CloudSettingsForm.canSave(key) else { return }
    error = Self.save(&key, in: settings)
    guard error == nil else { return }
    Task { await Self.check(in: settings) }
  }
}

/// Claude through the Claude Code sign-in on this Mac, which Claude Code owns.
/// Claude Code is never bundled: when it is missing, Install runs Anthropic's
/// official installer in Terminal.
struct ClaudeCodeConnectionControls: View {
  @ObservedObject var settings: CloudSettingsModel
  /// Settings shows the API-key note; welcome setup, short on room, leaves it out.
  var showsAPIKeyNote = true
  @Environment(\.enigmaSettingsStyle) private var isInSettings

  static let installSteps = [
    "1. Open Terminal (Applications → Utilities → Terminal).",
    "2. Paste the command below and press Return.",
    "3. Come back and choose Check again, then Sign in.",
  ]
  /// The longer explanation, behind the row's ⓘ.
  static let info = "Uses your Claude Pro or Max plan through Claude Code, not API billing. Plan usage limits apply. Claude Code tools, MCP servers, hooks, plugins, and CLAUDE.md files are turned off, and sessions are not saved. Enigma shares the Claude Code sign-in on this Mac: to sign out everywhere, run claude auth logout in Terminal."
  static let apiKeyNote = "Anthropic's supported way to use Claude in other apps is an Anthropic API key: add one under API keys."

  /// Once the installed Claude Code is found, the wait is for sign-in.
  static func status(isConnected: Bool, isSelected: Bool, isWaiting: Bool, isInstalling: Bool = false,
                     isFound: Bool = false) -> (EnigmaStatusLine.Status, String) {
    if isConnected { return (.on, isSelected ? "connected · selected for cloud" : "connected") }
    if isWaiting { return (.busy, isInstalling && !isFound ? "installing" : "signing in") }
    return (.off, "not connected")
  }

  var body: some View {
    let isSelected = settings.preferredProvider == .claudeCode
    let isConnected = settings.hasCloudAccess(for: .claudeCode)
    let status = Self.status(isConnected: isConnected, isSelected: isSelected,
                             isWaiting: settings.isWaitingForClaudeCodeSignIn,
                             isInstalling: settings.isInstallingClaudeCode, isFound: settings.isClaudeCodeAvailable)
    let isMissing = !settings.isClaudeCodeAvailable && !isConnected
    Group {
      if isInSettings { line(isInUse: isConnected && isSelected, isMissing: isMissing, status: status) }
      else { row(isSelected: isSelected, isMissing: isMissing, status: status) }
    }
    .task { await settings.refreshClaudeCodeAccount() }
    .onChange(of: settings.claudeCodeCheck) { _, check in
      if let check {
        SignInCheckResult.announce(check, product: "Claude Code", lookedIn: settings.claudeCodeLookedIn)
      }
    }
  }

  // MARK: In Settings

  private func line(isInUse: Bool, isMissing: Bool, status: (EnigmaStatusLine.Status, String)) -> some View {
    SettingsOpenRow("Claude", id: .claude, subtitle: "Your Claude plan", problem: problem(isInUse: isInUse)) {
      if isInUse {
        SettingsInUse()
      } else {
        HStack(spacing: 10) {
          if status.0 == .busy { EnigmaStatusLine(status.0, status.1) }
          action(isSelected: false)
        }
      }
    } content: {
      if isInUse { CloudModelRows(settings: settings, provider: .claudeCode) }
      SettingsCardLines {
        progress(isMissing: isMissing)
        help(isMissing: isMissing)
      }
      SettingsNote(Self.info)
    }
  }

  private func problem(isInUse: Bool) -> (status: EnigmaStatusLine.Status, text: String)? {
    if let check = settings.claudeCodeCheck, check.isProblem {
      return SignInCheckResult.message(check, product: "Claude Code", lookedIn: settings.claudeCodeLookedIn)
    }
    if settings.claudeCodeCheck == nil, let error = settings.claudeCodeError { return (.problem, error) }
    return isInUse ? CloudModelRows.problem(in: settings) : nil
  }

  // MARK: In setup

  private func row(isSelected: Bool, isMissing: Bool, status: (EnigmaStatusLine.Status, String)) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow("Claude", subtitle: "Through your Claude plan, using Claude Code", info: Self.info) {
        HStack(spacing: 12) {
          EnigmaStatusLine(status.0, status.1)
          action(isSelected: isSelected)
        }
      }
      EnigmaConnectionDetails {
        progress(isMissing: isMissing)
        EnigmaDisclosure(EnigmaConnectionDetails<EmptyView>.troubleTitle,
                         opensWhen: settings.claudeCodeCheck?.isProblem == true || settings.claudeCodeError != nil) {
          help(isMissing: isMissing)
        }
      }
    }
  }

  // MARK: Parts

  /// Who is signed in, or where the install and the sign-in are.
  @ViewBuilder private func progress(isMissing: Bool) -> some View {
    if let account = settings.claudeCodeAccount {
      EnigmaConnectionNote(account.email ?? "Signed in to Claude Code")
      if let plan = account.plan, !plan.isEmpty {
        EnigmaConnectionNote("Claude \(plan.capitalized) plan")
      }
    } else if settings.isInstallingClaudeCode && !settings.isClaudeCodeAvailable {
      EnigmaConnectionNote("Finish installing in Terminal, then sign in from your browser…")
    } else if settings.isWaitingForClaudeCodeSignIn {
      EnigmaConnectionNote("Finish signing in from Terminal and your browser…")
    }
    if isMissing && !settings.isWaitingForClaudeCodeSignIn {
      EnigmaConnectionNote("Install Claude Code runs Anthropic's installer in Terminal, then signs in.")
    }
  }

  /// What to try when the row's button wasn't enough.
  private func help(isMissing: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if isMissing && !settings.isWaitingForClaudeCodeSignIn {
        EnigmaConnectionNote("To install it yourself:")
        ForEach(Self.installSteps, id: \.self) { EnigmaConnectionNote($0) }
        InstallCommandLine(command: ClaudeCodeRuntime.installCommand)
        if showsAPIKeyNote { EnigmaConnectionNote(Self.apiKeyNote).enigmaTestMarker("Anthropic API key note") }
      }
      HStack(spacing: 2) {
        Button(settings.isCheckingClaudeCode ? "Checking…" : isMissing ? "Check again" : "Check sign-in status") {
          Task { await settings.checkClaudeCodeSignIn() }
        }
        .enigmaButtonStyle(.text)
        .disabled(settings.isWaitingForClaudeCodeSignIn || settings.isCheckingClaudeCode)
        .accessibilityLabel(isMissing ? "Check again for Claude Code" : "Check sign-in status")
        if isMissing || settings.hasChosenClaudeCode || settings.claudeCodeError != nil {
          Button("Choose Claude Code…", action: chooseClaudeCode)
            .enigmaButtonStyle(.text)
            .disabled(settings.isWaitingForClaudeCodeSignIn || settings.isCheckingClaudeCode)
            .accessibilityLabel("Choose the Claude Code program")
        }
        if isInSettings, settings.canStopUsingClaude {
          Button("Stop using Claude") { settings.stopUsingClaude() }
            .enigmaButtonStyle(.text)
            .enigmaTestMarker("Stop using Claude")
        }
      }
      .padding(.leading, -8)
      if let check = settings.claudeCodeCheck {
        SignInCheckResult(check, product: "Claude Code",
                          signInHint: "Choose Sign in to connect your Claude plan.",
                          lookedIn: settings.claudeCodeLookedIn,
                          installHint: "Choose Install Claude Code, or Choose Claude Code… if it is installed somewhere else.")
      } else if !isInSettings, let error = settings.claudeCodeError {
        EnigmaStatusLine(.problem, error)
      }
    }
  }

  @ViewBuilder private func action(isSelected: Bool) -> some View {
    if settings.hasCloudAccess(for: .claudeCode) {
      Button(isInSettings ? "Use" : "Use Claude") {
        settings.preferredProvider = .claudeCode
        Task { await settings.discoverModels() }
      }
      .enigmaButtonStyle(.secondary)
      .disabled(isSelected)
      .accessibilityLabel("Use Claude")
    } else if settings.isWaitingForClaudeCodeSignIn {
      Button("Cancel") { settings.cancelClaudeCodeSignIn() }
        .enigmaButtonStyle(.secondary)
        .accessibilityLabel(settings.isInstallingClaudeCode ? "Cancel Claude Code install" : "Cancel Claude Code sign-in")
    } else if !settings.isClaudeCodeAvailable {
      Button("Install Claude Code") {
        settings.installClaudeCode { NSWorkspace.shared.open($0) }
      }
      .enigmaButtonStyle(.secondary)
      .disabled(settings.isCheckingClaudeCode)
      .accessibilityLabel("Install Claude Code in Terminal, then sign in")
    } else {
      Button("Sign in") {
        settings.signInToClaudeCode { NSWorkspace.shared.open($0) }
      }
      .enigmaButtonStyle(.secondary)
      .disabled(settings.isCheckingClaudeCode)
      .accessibilityLabel("Sign in to Claude Code")
    }
  }

  private func chooseClaudeCode() {
    let panel = NSOpenPanel()
    panel.title = "Choose Claude Code"
    panel.message = "Choose the claude program from your Claude Code install."
    panel.prompt = "Choose"
    // Keep the path as picked: an npm `bin/claude` link must not become its `cli.js`.
    panel.resolvesAliases = false
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.showsHiddenFiles = true
    panel.treatsFilePackagesAsDirectories = true
    guard panel.runModal() == .OK, let url = panel.url else { return }
    Task { await settings.chooseClaudeCode(at: url) }
  }
}

/// A command to paste into Terminal, with Copy.
struct InstallCommandLine: View {
  let command: String
  @State private var didCopy = false
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    HStack(spacing: 8) {
      Text(command)
        .font(EnigmaTypography.mono(12))
        .foregroundStyle(palette.accentText.color)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Install command: \(command)")
      Button(didCopy ? "Copied" : "Copy") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        didCopy = true
        AccessibilityNotification.Announcement("Install command copied").post()
        Task {
          try? await Task.sleep(for: .seconds(2))
          didCopy = false
        }
      }
      .enigmaButtonStyle(.text)
      .accessibilityLabel(didCopy ? "Install command copied" : "Copy the install command")
    }
  }
}

extension CloudSettingsModel.SignInCheck {
  /// Not "not signed in": the row's own button is the next step then.
  var isProblem: Bool {
    switch self {
    case .failed, .notInstalled: true
    case .signedIn, .notSignedIn, .notSignedInNeedsCodexDownload: false
    }
  }
}

/// What "Check sign-in status" found, with the next step.
struct SignInCheckResult: View {
  let check: CloudSettingsModel.SignInCheck
  let product: String
  let signInHint: String
  let lookedIn: String
  let installHint: String
  /// There the account's own line names a problem, so only what to do about it is here.
  @Environment(\.enigmaSettingsStyle) private var isInSettings

  init(_ check: CloudSettingsModel.SignInCheck, product: String, signInHint: String,
       lookedIn: String = "", installHint: String = "") {
    self.check = check
    self.product = product
    self.signInHint = signInHint
    self.lookedIn = lookedIn
    self.installHint = installHint
  }

  static func message(_ check: CloudSettingsModel.SignInCheck, product: String,
                      lookedIn: String = "") -> (EnigmaStatusLine.Status, String) {
    switch check {
    case .signedIn(let who): (.on, who.map { "Signed in as \($0)" } ?? "Signed in")
    case .notSignedIn: (.off, "Not signed in")
    case .notSignedInNeedsCodexDownload: (.off, ChatGPTConnectionControls.downloadCheckText)
    case .notInstalled:
      (.problem, "\(product) not found on this Mac" + (lookedIn.isEmpty ? "" : " (looked in \(lookedIn))"))
    case .failed(let message): (.problem, message)
    }
  }

  static func announce(_ check: CloudSettingsModel.SignInCheck, product: String, lookedIn: String = "") {
    AccessibilityNotification.Announcement(message(check, product: product, lookedIn: lookedIn).1).post()
  }

  var body: some View {
    let line = Self.message(check, product: product, lookedIn: lookedIn)
    VStack(alignment: .leading, spacing: 4) {
      if !(isInSettings && check.isProblem) { EnigmaStatusLine(line.0, line.1) }
      switch check {
      case .signedIn: EmptyView()
      case .notInstalled: if !installHint.isEmpty { EnigmaConnectionNote(installHint) }
      case .notSignedIn: EnigmaConnectionNote(signInHint)
      case .notSignedInNeedsCodexDownload: EmptyView()
      case .failed: EnigmaConnectionNote("Try again in a moment. If it keeps failing, update \(product) and restart Enigma.")
      }
    }
  }
}

/// The notes and actions under a connection's row.
struct EnigmaConnectionDetails<Content: View>: View {
  /// Everything but the row's one button, until it's needed.
  static var troubleTitle: String { "Having trouble?" }
  @ViewBuilder var content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 6) { content() }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.bottom, 12)
  }
}

/// Supporting text under a connection, in `textSecondary` because people read it.
struct EnigmaConnectionNote: View {
  let text: String
  @Environment(\.enigmaPalette) private var palette

  @Environment(\.enigmaSettingsStyle) private var isInSettings

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(EnigmaTypography.ui(isInSettings ? 13 : 12))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
  }
}
