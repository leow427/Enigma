import SwiftUI

/// Cloud in Settings: the subscriptions, and under Advanced the provider and
/// model settings and API keys, through `CloudSettingsForm`.
struct CloudSettingsPage: View {
  @ObservedObject var settings: CloudSettingsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ChatGPTConnectionControls(settings: settings)
      ClaudeCodeConnectionControls(settings: settings)
      FreeModelsConnectionControls(settings: settings)
      if let discoveryError = settings.discoveryError {
        EnigmaStatusLine(.problem, "\(settings.preferredProvider.displayName) models: \(discoveryError)")
          .padding(.bottom, 12)
      }
      EnigmaHairline()
      SettingsAdvanced { advanced }
    }
    .task { await CloudSettingsForm.load(settings) }
    .onChange(of: settings.preferredProvider) { _, provider in
      Task { await CloudSettingsForm.preferredProviderChanged(to: provider, in: settings) }
    }
  }

  private var advanced: some View {
    VStack(alignment: .leading, spacing: 0) {
      AdvancedCloudSettings(settings: settings)

      EnigmaSectionHeader("API keys")
      APIKeyRow(settings: settings, provider: .openAI, title: "OpenAI API",
                      subtitle: "Pay as you go with your own key. OpenAI API usage requires separate API billing; a ChatGPT subscription does not include API access.")
      APIKeyRow(settings: settings, provider: .anthropic, title: "Anthropic API",
                      subtitle: "Pay as you go with your own key. Separate billing.")
      APIKeyRow(settings: settings, provider: .gemini, title: "Gemini API",
                      subtitle: "Your own Gemini API key.")
      EnigmaHairline()
    }
  }
}

/// The preferred provider, model, and the provider's thinking or effort setting.
struct AdvancedCloudSettings: View {
  @ObservedObject var settings: CloudSettingsModel
  @State private var typedModelID = ""

  /// The thinking levels to offer: the model's own when Codex lists them.
  static func thinkingOptions(for model: CloudModel?) -> [EnigmaOption<CodexThinkingCapacity?>] {
    let own = model?.defaultThinkingLevel.map { "Model Default (\($0.displayName))" } ?? "Model Default"
    return [EnigmaOption(nil, own)] + (model?.thinkingLevels ?? CodexThinkingCapacity.allCases).map { EnigmaOption($0, $0.displayName) }
  }

  private func useTypedModel() {
    settings.useTypedModel(typedModelID)
    typedModelID = settings.preferredModelID
  }

  var body: some View {
    let compatibility = settings.selectedModelCompatibility
    VStack(alignment: .leading, spacing: 0) {
      EnigmaSectionHeader("Provider and model")
      EnigmaRow("Preferred provider") {
        EnigmaMenu("Preferred provider", selection: $settings.preferredProvider,
                   options: CloudProviderID.selectableProviders.map { EnigmaOption($0, $0.displayName) })
      }
      EnigmaRow("Preferred model",
                subtitle: settings.models.isEmpty ? CloudSettingsForm.emptyModelsNotice(in: settings) : nil) {
        if !settings.models.isEmpty {
          EnigmaMenu("Preferred model", selection: Binding { settings.preferredModelID } set: { settings.chooseModel($0) },
                     options: CloudSettingsForm.modelChoices(models: settings.models,
                                                             preferredModelID: settings.preferredModelID)
                       .map { EnigmaOption($0.id, $0.title) })
        }
      }
      EnigmaRow("Manual model ID") {
        EnigmaStatusLine(Self.compatibilityStatus(compatibility), compatibility.message)
          .padding(.top, 4)
      } trailing: {
        // Kept on Return or when the field is left, so half an ID is never used.
        EnigmaTextField("Manual model ID", text: $typedModelID,
                        onFocusChange: { if !$0 { useTypedModel() } }, onSubmit: useTypedModel)
          .frame(width: 220)
          .onChange(of: settings.preferredModelID, initial: true) { _, id in typedModelID = id }
          // Two providers can share an ID, such as none; one's half-typed text isn't the other's.
          .onChange(of: settings.preferredProvider) { typedModelID = settings.preferredModelID }
          .onDisappear(perform: useTypedModel)
      }
      if settings.preferredProvider == .chatGPT {
        let model = settings.models.first { $0.id == settings.preferredModelID }
        EnigmaRow("Thinking capacity") {
          EnigmaMenu("Thinking capacity", selection: Binding {
            CodexThinkingCapacity.level(saved: settings.codexThinkingCapacity, isThinking: false, model: model)
          } set: { settings.codexThinkingCapacity = $0 }, options: Self.thinkingOptions(for: model))
        }
      }
      if settings.preferredProvider == .claudeCode {
        EnigmaRow("Effort") {
          EnigmaMenu("Effort", selection: $settings.claudeCodeEffort,
                     options: ClaudeCodeEffort.allCases.map { EnigmaOption($0, $0.displayName) })
        }
      }
      EnigmaRow("Model list", subtitle: "Find the compatible chat models for the preferred provider.") {
      } trailing: {
        HStack(spacing: 10) {
          if settings.isDiscovering { EnigmaStatusLine(.busy, "refreshing") }
          Button(CloudSettingsForm.refreshTitle(isDiscovering: settings.isDiscovering)) {
            Task { await settings.discoverModels(forceRefresh: true) }
          }
          .enigmaButtonStyle(.secondary)
          .disabled(!CloudSettingsForm.canRefreshModels(in: settings))
        }
      }
      EnigmaHairline()
    }
  }

  /// Unsupported models are a problem; a compatible one reads as on.
  static func compatibilityStatus(_ compatibility: CloudModelCompatibility) -> EnigmaStatusLine.Status {
    switch compatibility {
    case .compatible: .on
    case .unsupported: .problem
    case .unselected, .unverified: .off
    }
  }
}

/// One provider's API key: the secure field, Save to Keychain, Remove, Test
/// connection, and the connection's status and errors.
struct APIKeyRow: View {
  @ObservedObject var settings: CloudSettingsModel
  let provider: CloudProviderID
  let title: String
  let subtitle: String
  @State private var apiKey = ""
  @State private var error: String?

  static func status(_ status: CloudSettingsForm.ConnectionStatus) -> EnigmaStatusLine.Status {
    switch status.kind {
    case .stored, .connected: .on
    case .testing: .busy
    case .failed: .problem
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow(title, subtitle: subtitle)
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          EnigmaTextField(settings.hasAPIKey(for: provider) ? "Replace stored API key" : "API key",
                          text: $apiKey, isSecure: true, accessibilityLabel: "\(title) key", onSubmit: save)
          Button("Save to Keychain", action: save)
          .enigmaButtonStyle(.secondary)
          .disabled(!CloudSettingsForm.canSave(apiKey))
          .enigmaTestMarker("Save \(title) key")
          RemoveKeyButton("Remove", key: "\(title) key",
                          isDisabled: !CloudSettingsForm.canRemoveAPIKey(for: provider, in: settings)) {
            error = CloudSettingsForm.removeAPIKey(for: provider, in: settings)
          }
          Button("Test connection") { Task { await settings.testConnection(to: provider) } }
            .enigmaButtonStyle(.secondary)
            .disabled(!CloudSettingsForm.canTestConnection(to: provider, in: settings))
            .accessibilityLabel("Test \(title) connection")
            .enigmaTestMarker("Test \(title) connection")
        }
        if let status = CloudSettingsForm.connectionStatus(for: provider, in: settings) {
          EnigmaStatusLine(Self.status(status), status.text)
          if let detail = status.detail { EnigmaNote(detail) }
        }
        if let error { EnigmaStatusLine(.problem, error) }
      }
      .padding(.bottom, 12)
    }
  }

  /// Return in the field saves too, as for the Brave key. Nothing typed, nothing saved.
  private func save() {
    guard CloudSettingsForm.canSave(apiKey) else { return }
    error = CloudSettingsForm.saveAPIKey(&apiKey, for: provider, in: settings)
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
