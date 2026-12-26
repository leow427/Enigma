import SwiftUI

/// The cloud half of Settings → Models: an account or a kind of key on each line, each opening into
/// its sign-in and, for the one in use, its model.
struct CloudAccountsSection: View {
  @ObservedObject var settings: CloudSettingsModel

  static let keysNote = "Keys are kept in your Mac’s Keychain. A ChatGPT or Claude plan doesn’t include API use."
  /// The providers that bill a key of your own.
  static let keyProviders: [CloudProviderID] = [.openAI, .anthropic, .gemini]

  var body: some View {
    let keyInUse = Self.keyProviders.contains(settings.preferredProvider) && settings.hasCloudAccess(for: settings.preferredProvider)
    VStack(alignment: .leading, spacing: 0) {
      SettingsHeading("In the cloud", staysHere: false)
      ChatGPTConnectionControls(settings: settings)
      ClaudeCodeConnectionControls(settings: settings)
      FreeModelsConnectionControls(settings: settings)
      SettingsOpenRow("API keys", id: .apiKeys, subtitle: "Pay as you go, billed by each provider.",
                      problem: keyInUse ? CloudModelRows.problem(in: settings) : nil) {
        if keyInUse { SettingsInUse() }
      } content: {
        ForEach(Self.keyProviders) { provider in
          APIKeyRow(settings: settings, provider: provider)
          if keyInUse, settings.preferredProvider == provider { CloudModelRows(settings: settings, provider: provider) }
        }
        SettingsNote(Self.keysNote)
      }
    }
    .task { await CloudSettingsForm.load(settings) }
    .onChange(of: settings.preferredProvider) { _, provider in
      Task { await CloudSettingsForm.preferredProviderChanged(to: provider, in: settings) }
    }
  }
}

/// The model of the account in use, and how long it thinks.
struct CloudModelRows: View {
  @ObservedObject var settings: CloudSettingsModel
  /// The account these lines are in. They can still be closing once another is in use.
  let provider: CloudProviderID
  @State private var typedModelID = ""
  @State private var isTyping = false

  /// Whether the account in use lets people choose how long its models think.
  static func hasThinking(_ settings: CloudSettingsModel) -> Bool { settings.preferredProvider.isPlan }

  /// The thinking levels to offer: the model's own when Codex lists them.
  static func thinkingOptions(for model: CloudModel?) -> [EnigmaOption<CodexThinkingCapacity?>] {
    let own = model?.defaultThinkingLevel.map { "Model Default (\($0.displayName))" } ?? "Model Default"
    return [EnigmaOption(nil, own)] + (model?.thinkingLevels ?? CodexThinkingCapacity.allCases).map { EnigmaOption($0, $0.displayName) }
  }

  /// Why the account in use has no models to list, for its line.
  static func problem(in settings: CloudSettingsModel) -> (status: EnigmaStatusLine.Status, text: String)? {
    settings.discoveryError.map { (.problem, "Couldn’t list its models: \($0)") }
  }

  /// Unsupported models are a limit; a compatible one reads as on.
  static func compatibilityStatus(_ compatibility: CloudModelCompatibility) -> EnigmaStatusLine.Status {
    switch compatibility {
    case .compatible: .on
    case .unsupported: .attention
    case .unselected, .unverified: .off
    }
  }

  /// What the Model ID field holds once the model in use is `new`. A model changed elsewhere, as by a daily
  /// refresh, doesn't take the place of an ID being typed.
  static func fieldText(_ text: String, isTyping: Bool, from old: String, to new: String) -> String {
    isTyping && text != old ? text : new
  }

  private func useTypedModel() {
    settings.useTypedModel(typedModelID, for: provider)
    typedModelID = settings.preferredModelID
  }

  var body: some View {
    let compatibility = settings.selectedModelCompatibility
    EnigmaRow("Model", subtitle: settings.models.isEmpty ? CloudSettingsForm.emptyModelsNotice(in: settings) : nil) {
      if !settings.models.isEmpty {
        EnigmaMenu("Cloud model", selection: Binding { settings.preferredModelID } set: { settings.chooseModel($0); typedModelID = $0 },
                   options: CloudSettingsForm.modelChoices(models: settings.models, preferredModelID: settings.preferredModelID)
                     .map { EnigmaOption($0.id, $0.title) })
      }
    }
    if settings.preferredProvider == .chatGPT {
      let model = settings.models.first { $0.id == settings.preferredModelID }
      EnigmaRow("Thinking", subtitle: "More takes longer and uses more of your plan.") {
        EnigmaMenu("Thinking capacity", selection: Binding {
          CodexThinkingCapacity.level(saved: settings.codexThinkingCapacity, isThinking: false, model: model)
        } set: { settings.codexThinkingCapacity = $0 }, options: Self.thinkingOptions(for: model))
      }
    }
    if settings.preferredProvider == .claudeCode {
      EnigmaRow("Thinking", subtitle: "More takes longer and uses more of your plan.") {
        EnigmaMenu("Effort", selection: $settings.claudeCodeEffort,
                   options: ClaudeCodeEffort.allCases.map { EnigmaOption($0, $0.displayName) })
      }
    }
    EnigmaRow("Model ID", subtitle: "For a model the list doesn’t have.") {
      EnigmaStatusLine(Self.compatibilityStatus(compatibility), compatibility.message).padding(.top, 4)
    } trailing: {
      // Kept on Return or when the field is left, so half an ID is never used.
      EnigmaTextField("Manual model ID", text: $typedModelID,
                      onFocusChange: { isTyping = $0; if !$0 { useTypedModel() } }, onSubmit: useTypedModel)
        .frame(width: 200)
        .onChange(of: settings.preferredModelID, initial: true) { old, new in
          typedModelID = Self.fieldText(typedModelID, isTyping: isTyping, from: old, to: new)
        }
        // Two providers can share an ID, such as none; one's half-typed text isn't the other's.
        .onChange(of: settings.preferredProvider) { typedModelID = settings.preferredModelID }
        .onDisappear(perform: useTypedModel)
    }
    EnigmaRow("Model list", subtitle: "Looks up the models you can use now.") {
      HStack(spacing: 10) {
        if settings.isDiscovering { EnigmaStatusLine(.busy, "refreshing") }
        Button("Refresh") { Task { await settings.discoverModels(forceRefresh: true) } }
          .enigmaButtonStyle(.secondary)
          .disabled(!CloudSettingsForm.canRefreshModels(in: settings))
          .accessibilityLabel("Refresh the model list")
          .enigmaTestMarker("Refresh Models")
      }
    }
  }
}

/// One provider's API key: whether there is one, the connection's status and errors, and the field to
/// add or replace it.
struct APIKeyRow: View {
  @ObservedObject var settings: CloudSettingsModel
  let provider: CloudProviderID
  @State private var isAddingKey = false
  @State private var error: String?

  static func status(_ status: CloudSettingsForm.ConnectionStatus) -> EnigmaStatusLine.Status {
    switch status.kind {
    case .stored, .connected: .on
    case .testing: .busy
    case .failed: .problem
    }
  }

  var body: some View {
    let name = provider.displayName
    let hasKey = settings.hasAPIKey(for: provider)
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow(name) {
        VStack(alignment: .leading, spacing: 4) {
          if let status = CloudSettingsForm.connectionStatus(for: provider, in: settings) {
            EnigmaStatusLine(Self.status(status), status.text)
            if let detail = status.detail { EnigmaNote(detail) }
          }
          if let error { EnigmaStatusLine(.problem, error) }
          if hasKey { keyButtons(name) }
        }
      } trailing: {
        if !hasKey {
          if !isAddingKey {
            Button("Add key…") { isAddingKey = true }
              .enigmaButtonStyle(.secondary)
              .accessibilityLabel("Add \(provider.anAPIKey)")
              .enigmaTestMarker("Add \(name) API key")
          }
        } else if settings.preferredProvider == provider {
          SettingsInUse()
        } else {
          Button("Use") { settings.preferredProvider = provider }
            .enigmaButtonStyle(.secondary)
            .accessibilityLabel("Use \(name)")
            .enigmaTestMarker("Use \(name)")
        }
      }
      if isAddingKey {
        SettingsKeyField(label: "\(name) API key", save: { CloudSettingsForm.saveAPIKey(&$0, for: provider, in: settings) }) {
          isAddingKey = false
        }
      }
    }
  }

  private func keyButtons(_ name: String) -> some View {
    HStack(spacing: 2) {
      Button("Test") { Task { await settings.testConnection(to: provider) } }
        .enigmaButtonStyle(.text)
        .disabled(!CloudSettingsForm.canTestConnection(to: provider, in: settings))
        .accessibilityLabel("Test \(name) API connection")
        .enigmaTestMarker("Test \(name) API connection")
      Button("Replace…") { isAddingKey = true }
        .enigmaButtonStyle(.text)
        .disabled(isAddingKey)
        .accessibilityLabel("Replace the \(name) API key")
        .enigmaTestMarker("Add \(name) API key")
      RemoveKeyButton("Remove", key: "\(name) API key") {
        error = CloudSettingsForm.removeAPIKey(for: provider, in: settings)
      }
    }
    .padding(.leading, -8)
  }
}

/// Removes a saved key. It asks first, in place, because the key can't be read back.
struct RemoveKeyButton: View {
  let title: String
  /// What VoiceOver calls the key, as "Gemini key".
  let key: String
  let isDisabled: Bool
  let remove: () -> Void
  @State private var isAsking = false

  init(_ title: String, key: String, isDisabled: Bool = false, remove: @escaping () -> Void) {
    self.title = title
    self.key = key
    self.isDisabled = isDisabled
    self.remove = remove
  }

  var body: some View {
    if isAsking, !isDisabled {
      HStack(spacing: 2) {
        // First, where "Remove" was: a second click there keeps the key.
        Button("Keep") { isAsking = false }
          .accessibilityLabel("Keep \(key)")
          .enigmaTestMarker("Keep \(key)")
        Button("Remove for good") { isAsking = false; remove() }
          .accessibilityLabel("Remove \(key) for good")
          .enigmaTestMarker("Remove \(key) for good")
      }
      .enigmaButtonStyle(.text)
    } else {
      Button(title) { isAsking = true }
        .enigmaButtonStyle(.text)
        .disabled(isDisabled)
        .accessibilityLabel("Remove \(key)")
        .enigmaTestMarker("Remove \(key)")
    }
  }
}
