import Foundation

enum CloudModelCompatibility: Equatable, Sendable {
  case unselected
  case compatible
  case unsupported
  case unverified

  var allowsSending: Bool {
    self == .compatible || self == .unverified
  }

  var message: String {
    switch self {
    case .unselected:
      "Choose a compatible model or enter a model ID."
    case .compatible:
      "Compatible with text chat. Account access and billing are checked when you send."
    case .unsupported:
      "This model cannot be used for text chat in Enigma. Choose a compatible model."
    case .unverified:
      "Unverified model. You can try this ID, but text-chat support and account access are not confirmed."
    }
  }
}

/// A model without its version, such as Luna, Opus or Flash-Lite, so a choice can follow its newest
/// version. Nil for anything else: previews, dated snapshots, and names without a plain version.
struct CloudModelLine {
  let name: String
  let version: [Int]

  init?(_ id: String, provider: CloudProviderID) {
    let match: (name: Substring, version: Substring)?
    switch provider {
    case .openAI, .chatGPT:
      match = id.wholeMatch(of: /gpt-([0-9]+(?:\.[0-9]+)*)-([a-z]+)/).map { ($0.2, $0.1) }
    case .anthropic:
      match = id.wholeMatch(of: /claude-([a-z]+)-([0-9]{1,2}(?:-[0-9]{1,2})?)/).map { ($0.1, $0.2) }
    case .gemini, .free:
      match = id.wholeMatch(of: /gemini-([0-9]+(?:\.[0-9]+)*)-(flash-lite|flash|pro)/).map { ($0.2, $0.1) }
    case .claudeCode:
      // Its aliases already follow the newest model.
      match = nil
    }
    guard let match, !["preview", "latest", "experimental"].contains(match.name) else { return nil }
    let numbers = match.version.split { $0 == "." || $0 == "-" }.map { Int($0) }
    guard !numbers.contains(nil) else { return nil }
    name = String(match.name)
    version = numbers.compactMap(\.self)
  }

  /// The newest of `ids` in `id`'s line, when it is newer than `id`.
  static func newest(of id: String, provider: CloudProviderID, in ids: [String]) -> String? {
    guard let line = Self(id, provider: provider) else { return nil }
    return ids.compactMap { other in Self(other, provider: provider).map { (id: other, line: $0) } }
      .filter { $0.line.name == line.name && line.version.lexicographicallyPrecedes($0.line.version) }
      .max { $0.line.version.lexicographicallyPrecedes($1.line.version) }?.id
  }

  /// The second newest of `ids` in `id`'s line, or nil when there is only one version.
  static func beforeNewest(of id: String, provider: CloudProviderID, in ids: [String]) -> String? {
    let newest = newest(of: id, provider: provider, in: ids) ?? id
    let older = ids.filter { self.newest(of: $0, provider: provider, in: [newest]) != nil }
    return older.max { self.newest(of: $0, provider: provider, in: [$1]) != nil }
  }
}

/// Endpoint compatibility and provider limits share exact, reviewed model IDs.
/// Model-list membership alone does not establish Responses API compatibility; Codex is
/// the exception, because it lists only the models the account can run through Codex.
/// Sources, review date, and fallback ordering: docs/Cloud-Model-Selection.md.
enum CloudModelCapabilities {
  struct Metadata: Sendable {
    let ids: [String]
    let contextWindow: Int
    let maximumOutputTokens: Int
    var supportsCodex: Bool = false
    var takesImages: Bool = false
    /// False for a model that doesn't reason, which may refuse a reasoning setting (`/think`).
    var reasons: Bool = true
  }

  /// Limits for a model Codex lists that has no reviewed entry below.
  static let codexListedContextWindow = 128_000
  static let codexListedOutputTokens = 32_000

  // Prefer Luna, then smaller general-purpose models, before larger alternatives.
  // Aliases precede reviewed snapshots. Never infer support from a "gpt-" prefix.
  private static let openAITextModels: [Metadata] = [
    Metadata(ids: ["gpt-5.6-luna"], contextWindow: 1_050_000, maximumOutputTokens: 128_000, supportsCodex: true, takesImages: true),
    Metadata(ids: ["gpt-6-luna"], contextWindow: 1_050_000, maximumOutputTokens: 128_000, takesImages: true),
    Metadata(ids: ["gpt-5.4-mini", "gpt-5.4-mini-2026-03-17"], contextWindow: 400_000, maximumOutputTokens: 128_000, takesImages: true),
    Metadata(ids: ["gpt-4.1-mini", "gpt-4.1-mini-2025-04-14"], contextWindow: 1_047_576, maximumOutputTokens: 32_768,
             takesImages: true, reasons: false),
    Metadata(ids: ["gpt-4o-mini", "gpt-4o-mini-2024-07-18"], contextWindow: 128_000, maximumOutputTokens: 16_384,
             takesImages: true, reasons: false),
    Metadata(ids: ["gpt-5.6-terra"], contextWindow: 1_050_000, maximumOutputTokens: 128_000, supportsCodex: true, takesImages: true),
    Metadata(ids: ["gpt-6.2-sol"], contextWindow: 1_050_000, maximumOutputTokens: 128_000, takesImages: true),
    Metadata(ids: ["gpt-5.6-sol", "gpt-5.6"], contextWindow: 1_050_000, maximumOutputTokens: 128_000, supportsCodex: true, takesImages: true),
    Metadata(ids: ["gpt-6.3-astra"], contextWindow: 1_050_000, maximumOutputTokens: 128_000, takesImages: true),
    Metadata(ids: ["gpt-4.1", "gpt-4.1-2025-04-14"], contextWindow: 1_047_576, maximumOutputTokens: 32_768,
             takesImages: true, reasons: false),
    Metadata(ids: ["gpt-4o", "gpt-4o-2024-11-20", "gpt-4o-2024-08-06"], contextWindow: 128_000, maximumOutputTokens: 16_384,
             takesImages: true, reasons: false),
  ]

  // Limits only: images and tools go by family (`takesImages`, `supportsNativeTools`).
  private static let anthropicTextModels: [Metadata] = [
    Metadata(ids: ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-fable-5-2",
                   "claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-1", "claude-opus-5", "claude-sonnet-5", "claude-fable-5",
                   "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "claude-sonnet-4-6"],
             contextWindow: 1_000_000, maximumOutputTokens: 128_000),
    Metadata(ids: ["claude-haiku-4-5", "claude-haiku-4-5-20251001", "claude-opus-4-5", "claude-opus-4-5-20251101"],
             contextWindow: 200_000, maximumOutputTokens: 64_000),
  ]

  private static let geminiTextModels = Metadata(
    ids: ["gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite"],
    contextWindow: 1_048_576, maximumOutputTokens: 65_536)

  // These specialized families require other endpoints/modalities. This is only
  // a negative classification; unrecognized names remain unverified and usable.
  private static let nonChatFamilies = [
    "dall-e", "gpt-image", "chatgpt-image", "text-embedding", "sora",
    "tts", "whisper", "gpt-audio", "gpt-realtime", "gpt-transcribe",
    "gpt-live-transcribe", "gpt-4o-audio", "gpt-4o-mini-audio",
    "gpt-4o-realtime", "gpt-4o-mini-realtime", "gpt-4o-transcribe",
    "gpt-4o-mini-transcribe", "gpt-4o-mini-tts", "omni-moderation", "text-moderation",
  ]

  static func metadata(provider: CloudProviderID, modelID: String) -> Metadata? {
    let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    switch provider {
    case .openAI:
      return openAITextModels.first { $0.ids.contains(id) } ?? inherited(id, provider: provider, from: openAITextModels)
    case .chatGPT:
      // The API alias is not a verified Codex model identifier.
      if let reviewed = openAITextModels.first(where: { $0.supportsCodex && $0.ids.first == id }) { return reviewed }
      // Codex lists only the models this account can use, so a listed model is compatible.
      // Its limits are unreviewed, so they stay conservative.
      return CodexListedModels.shared.model(id: id) != nil
        ? Metadata(ids: [id], contextWindow: codexListedContextWindow, maximumOutputTokens: codexListedOutputTokens)
        : nil
    case .claudeCode:
      // Aliases resolve to the plan's newest model; full model names stay unverified.
      return ClaudeCodeSubscriptionClient.models.contains { $0.id == id }
        ? Metadata(ids: [id], contextWindow: 200_000, maximumOutputTokens: 32_000) : nil
    case .gemini:
      return geminiTextModels.ids.contains(id) ? geminiTextModels
        : inherited(id, provider: provider, from: [geminiTextModels])
    case .anthropic:
      return anthropicTextModels.first { $0.ids.contains(id) }
        ?? inherited(id, provider: provider, from: anthropicTextModels)
    case .free:
      guard FreeModelCatalog.ranked.contains(id) else { return nil }
      return FreeModelCatalog.underlyingProvider(id) == nil
        ? Metadata(ids: [id], contextWindow: 32_768, maximumOutputTokens: 4_096)
        : metadata(provider: .gemini, modelID: id)
    }
  }

  /// What a version newer than every reviewed one in its line starts with: the newest reviewed one's
  /// entry (owner, 2026-12-21). An older or unknown name gets nothing.
  private static func inherited(_ id: String, provider: CloudProviderID, from entries: [Metadata]) -> Metadata? {
    guard let line = CloudModelLine(id, provider: provider) else { return nil }
    let reviewed = entries.flatMap { entry in
      entry.ids.compactMap { id in CloudModelLine(id, provider: provider).map { (line: $0, entry: entry) } }
    }.filter { $0.line.name == line.name }
    guard let newest = reviewed.max(by: { $0.line.version.lexicographicallyPrecedes($1.line.version) }),
          newest.line.version.lexicographicallyPrecedes(line.version) else { return nil }
    return newest.entry
  }

  /// Reviewed models whose provider documents no function calling (F32 CP0). They
  /// keep today's chips and rules, like a model nobody reviewed.
  static let modelsWithoutFunctionCalling: [CloudProviderID: Set<String>] = [:]

  /// Every model with a reviewed entry. Mirrors the per-provider rules in
  /// `metadata(provider:modelID:)`; keep the two in step.
  static func reviewedModelIDs(for provider: CloudProviderID) -> [String] {
    switch provider {
    case .openAI: openAITextModels.flatMap(\.ids)
    case .chatGPT: openAITextModels.filter(\.supportsCodex).compactMap(\.ids.first)
      + CodexListedModels.shared.models.map(\.id)
    case .claudeCode: ClaudeCodeSubscriptionClient.models.map(\.id)
    case .anthropic: anthropicTextModels.flatMap(\.ids)
    case .gemini: geminiTextModels.ids
    case .free: FreeModelCatalog.ranked
    }
  }

  // Gemini variants for images and speech, which take no function declarations, and the
  // aliases Gemini keeps pointed at its current text models.
  private static let geminiWithoutTools = ["-image", "-tts", "-audio", "-live"]
  private static let geminiLatestAliases: Set = ["gemini-flash-latest", "gemini-flash-lite-latest", "gemini-pro-latest"]

  /// True when the model calls tools natively (F32). OpenAI, Codex and Claude Code need a
  /// reviewed entry; Anthropic and Gemini go by family (owner, 2026-10-28), so the models
  /// each provider lists first are covered: every Claude model, and Gemini text models
  /// since 2.5. Gemma and other open models on the Gemini API stay on today's path.
  static func supportsNativeTools(provider: CloudProviderID, modelID: String,
                                  lacking: [CloudProviderID: Set<String>] = modelsWithoutFunctionCalling) -> Bool {
    let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty, lacking[provider]?.contains(id) != true else { return false }
    switch provider {
    case .openAI, .chatGPT, .claudeCode:
      return metadata(provider: provider, modelID: id) != nil
    case .anthropic, .gemini:
      return isCurrentFamily(provider: provider, id: id)
    case .free:
      return FreeModelCatalog.ranked.contains(id)
        && (FreeModelCatalog.underlyingProvider(id) == nil || supportsNativeTools(provider: .gemini, modelID: id, lacking: lacking))
    }
  }

  /// Every Claude model since Claude 3, and Gemini text models since 2.5. All of them call tools
  /// and take images, so a new one in these families works the day it ships.
  private static func isCurrentFamily(provider: CloudProviderID, id: String) -> Bool {
    switch provider {
    case .anthropic:
      id.hasPrefix("claude-") && !id.hasPrefix("claude-2") && !id.hasPrefix("claude-instant")
    case .gemini:
      geminiLatestAliases.contains(id)
        || (id.hasPrefix("gemini-helium") || geminiVersion(id).map { $0 >= 2.5 } ?? false) && !geminiWithoutTools.contains { id.contains($0) }
    default: false
    }
  }

  /// The version a Gemini model's ID starts with, such as 3.8 for `gemini-3.8-flash-preview`.
  static func geminiVersion(_ id: String) -> Double? {
    id.prefixMatch(of: /gemini-([0-9]+(?:\.[0-9])?)/).flatMap { Double($0.1) }
  }

  /// Whether a model takes images. Anthropic and Gemini go by family (owner, 2026-12-21), as their
  /// tools do. OpenAI and Free models need a reviewed ID; the subscriptions follow their own lists.
  static func takesImages(provider: CloudProviderID, modelID: String) -> Bool {
    let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    switch provider {
    case .openAI:
      return metadata(provider: .openAI, modelID: id)?.takesImages == true
    case .anthropic, .gemini:
      return isCurrentFamily(provider: provider, id: id)
    case .chatGPT:
      // Codex's own list says which models take images; caches written before it was
      // recorded count as text-only until the next refresh.
      return CodexListedModels.shared.model(id: id)?.inputModalities?.contains("image") == true
    case .claudeCode:
      // Each alias resolves to the plan's newest model of its tier, all of which take images.
      return ClaudeCodeSubscriptionClient.models.contains { $0.id == id }
    case .free:
      // Apple's cloud model stays text-only until image input is confirmed live (F34).
      return FreeModelCatalog.ranked.contains(id) && FreeModelCatalog.underlyingProvider(id) == .gemini
        && takesImages(provider: .gemini, modelID: id)
    }
  }

  /// Whether `/think` may send a reasoning setting: every OpenAI model but the reviewed ones that don't reason.
  static func reasons(openAIModel id: String) -> Bool {
    metadata(provider: .openAI, modelID: id)?.reasons != false
  }

  static func compatibility(provider: CloudProviderID, modelID: String) -> CloudModelCompatibility {
    let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty else { return .unselected }
    if metadata(provider: provider, modelID: id) != nil { return .compatible }
    if provider == .openAI,
       nonChatFamilies.contains(where: { id == $0 || id.hasPrefix($0 + "-") }) {
      return .unsupported
    }
    return .unverified
  }

  static func chatModels(_ models: [CloudModel], for provider: CloudProviderID) -> [CloudModel] {
    var seen = Set<String>()
    let unique = models.filter {
      $0.provider == provider && !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && seen.insert($0.id).inserted
    }
    // Gemini's list also has models for images and speech, which can't hold a text chat.
    if provider == .gemini { return unique.filter { model in !geminiWithoutTools.contains { model.id.contains($0) } } }
    guard provider == .openAI else {
      // Anthropic Messages and Codex advertise their own chat models. Keep the
      // provider's order; OpenAI's general-purpose Models API needs our allowlist.
      return unique
    }
    let byID = Dictionary(uniqueKeysWithValues: unique.map { ($0.id, $0) })
    let reviewed = openAITextModels.flatMap(\.ids)
    // A newer version of a reviewed line comes before the versions it follows.
    var newer = unique.filter { !reviewed.contains($0.id) && metadata(provider: .openAI, modelID: $0.id) != nil }
    var models: [CloudModel] = []
    for id in reviewed {
      let line = CloudModelLine(id, provider: .openAI)?.name
      models += newer.filter { CloudModelLine($0.id, provider: .openAI)?.name == line }
        .sorted { CloudModelLine.newest(of: $1.id, provider: .openAI, in: [$0.id]) != nil }
      newer.removeAll { CloudModelLine($0.id, provider: .openAI)?.name == line }
      if let model = byID[id] { models.append(model) }
    }
    return models
  }
}
