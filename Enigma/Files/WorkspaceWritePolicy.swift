import Foundation

enum WorkspaceWriteClass: String, Sendable { case safeWrite = "safe-write", protectedWrite = "protected-write" }

/// One host-owned classification for every backend and every mutation. Unknown formats default
/// to protected; model arguments cannot label a file safe or claim that the app created it.
enum WorkspaceWriteClassifier {
  static let documentExtensions: Set<String> = ["md", "markdown", "txt", "text"]
  static let noteNames: Set<String> = ["note", "notes", "plan", "plans", "checklist", "checklists", "todo", "readme"]
  /// Files that coding agents read and follow.
  static let agentInstructionNames: Set<String> = ["agents.md", "agents.override.md", "claude.md", "claude.local.md", "gemini.md",
                                                  "copilot-instructions.md", ".cursorrules", ".windsurfrules", ".clinerules", ".goosehints"]
  static let sensitiveNames = agentInstructionNames

  /// Names as a case-insensitive disk compares them, where `.zſhrc` opens `.zshrc`; lowercasing alone keeps the ſ.
  private static func folded(_ path: String) -> [String] {
    path.folding(options: .caseInsensitive, locale: nil).split(separator: "/").map(String.init)
  }

  /// Creating a file changes nothing that exists, and Undo removes it, so only its name matters: a
  /// hidden, agent, secret or configuration name can change how other software behaves (F39).
  static func classifyNewFile(path: String) -> WorkspaceWriteClass {
    let components = folded(path)
    return components.isEmpty || hasProtectedName(components) ? .protectedWrite : .safeWrite
  }

  private static func hasProtectedName(_ components: [String]) -> Bool {
    let stem = ((components.last ?? "") as NSString).deletingPathExtension
    if ["config", "configuration", "settings", "manifest", "package", "project", "database"].contains(stem)
      || components.dropLast().contains(where: { ["config", "configuration", "settings"].contains($0) }) {
      return true
    }
    // Credential/configuration names remain protected even when they have a document extension.
    return components.contains { $0.hasPrefix(".") || sensitiveNames.contains($0)
      || ["secret", "credential", "password", "private-key", "private_key"].contains(where: $0.contains) }
  }

  static func classify(path: String, data: Data?, createdBySpotlight: Bool) -> WorkspaceWriteClass {
    let components = folded(path)
    guard let name = components.last, !hasProtectedName(components) else { return .protectedWrite }
    guard let data, !data.contains(0), let text = String(data: data, encoding: .utf8) else { return .protectedWrite }
    if createdBySpotlight { return .safeWrite }
    let suffix = (name as NSString).pathExtension
    guard documentExtensions.contains(suffix) || noteNames.contains(name) else { return .protectedWrite }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if WorkspaceDocument.isRTF(path: path, data: data) || trimmed.hasPrefix("#!") || trimmed.hasPrefix("<?xml")
      || ((trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) && (try? JSONSerialization.jsonObject(with: data)) != nil) {
      return .protectedWrite
    }
    return .safeWrite
  }
}

/// Why a file asks before any model changes it.
enum WorkspaceSettingsKind: Sendable {
  case runsCode, instructsAgents

  func confirmation(path: String) -> WorkspaceConfirmation {
    switch self {
    case .runsCode: .changeSettings(path: path)
    case .instructsAgents: .changeAgentInstructions(path: path)
    }
  }
}

/// A change that waits for the user's answer, whichever model asked for it.
enum WorkspaceConfirmation: Equatable, Sendable {
  case delete(path: String)
  /// A file that other software runs or trusts without asking.
  case changeSettings(path: String)
  /// A file that tells coding agents how to work.
  case changeAgentInstructions(path: String)

  var path: String {
    switch self { case .delete(let path), .changeSettings(let path), .changeAgentInstructions(let path): path }
  }
}

extension WorkspaceWriteClassifier {
  /// Shell startup files, editor, Git and agent settings that run commands, login items, SSH access,
  /// GitHub workflows and hooks, and what coding agents are told to do: a text the model read could aim for these.
  static func canRunCode(path: String) -> Bool { settingsKind(path: path) != nil }

  /// Nil for a file that changes without asking. `path` is the full path.
  static func settingsKind(path: String) -> WorkspaceSettingsKind? {
    var components = folded(path)
    let agentFolders: Set<String> = [".claude", ".cursor", ".codex", ".gemini", ".windsurf"]
    // A project checked out under an agent's `worktrees/<name>`, as in `.claude/worktrees/<name>`, isn't settings.
    if let index = components.lastIndex(of: "worktrees"), index > 0, agentFolders.contains(components[index - 1]) {
      components.removeFirst(min(index + 2, components.count))
    }
    guard let name = components.popLast() else { return nil }
    let folders = agentFolders.union([".vscode", ".idea", ".ssh", ".husky", "launchagents", "launchdaemons"])
    if components.contains(where: folders.contains) { return .runsCode }
    let pairs = zip(components, components.dropFirst())
    if pairs.contains(where: { ($0 == ".github" && ["workflows", "hooks"].contains($1)) || ($0 == "fish" && $1 == "conf.d") }) { return .runsCode }
    // Some agents read a folder of rules in place of the one file.
    if agentInstructionNames.contains(name) || components.contains(".clinerules")
      || pairs.contains(where: { $0 == ".github" && ["instructions", "prompts", "agents", "skills"].contains($1) }) { return .instructsAgents }
    let names: Set<String> = [".mcp.json", ".claude.json", ".tcshrc", ".cshrc", ".login", ".logout", ".kshrc", ".envrc", ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".bashrc", ".bash_profile",
            ".bash_login", ".bash_logout", ".profile", "config.fish", ".gitconfig", ".pre-commit-config.yaml"]
    return names.contains(name) ? .runsCode : nil
  }

  /// Files a cloud search leaves out unless asked for by name: a match would send a line of them.
  /// `relativePath` starts at the attachment, so a project called password-manager is still searched.
  static func mayHoldSecrets(path: String, relativePath: String) -> Bool {
    let components = folded(path)
    guard let name = components.last else { return false }
    return components.dropLast().contains(where: { [".ssh", ".aws", ".gnupg"].contains($0) })
      || name.hasPrefix(".env") || name.hasPrefix("id_") || name.hasSuffix(".pem") || name.hasSuffix(".key")
      || (folded(relativePath) + [name]).contains { part in ["secret", "credential", "password"].contains(where: part.contains) }
  }
}

enum FileEditingCloudAvailability: Equatable, Sendable {
  case available(modelID: String)
  case unavailable(reason: String)
}

enum ProtectedWriteNotice: Equatable, Sendable {
  case cloudRequired(paths: [String], modelID: String)
  case localFallback(paths: [String], reason: String)

  var paths: [String] {
    switch self { case .cloudRequired(let paths, _), .localFallback(let paths, _): paths }
  }
  var message: String {
    let names = paths.prefix(3).joined(separator: ", ") + (paths.count > 3 ? " and more" : "")
    switch self {
    case .cloudRequired:
      return "Protected edit: \(names). Use Codex to continue. Relevant file contents may be sent to the cloud after you approve and send the request."
    case .localFallback(_, let reason):
      return "Local fallback for \(names): \(reason) Local edits to protected files may be less reliable. Review the result; Undo is available."
    }
  }
}

actor FileEditingCloudProbe {
  private let check: WorkspaceWritePolicy.CloudCheck
  private var cached: FileEditingCloudAvailability?
  init(check: @escaping WorkspaceWritePolicy.CloudCheck) { self.check = check }
  func availability() async -> FileEditingCloudAvailability {
    if let cached { return cached }
    let value = await check()
    if !Task.isCancelled { cached = value }
    return value
  }
}

enum WorkspaceWritePolicy: Sendable {
  typealias CloudCheck = @Sendable () async -> FileEditingCloudAvailability
  case cloud
  /// The app has already decided, as for a saved answer (F39).
  case approved
  case local(cloudAvailability: CloudCheck, notice: @Sendable (ProtectedWriteNotice) async -> Void)

  func authorize(protectedPaths: [String]) async throws {
    guard !protectedPaths.isEmpty, case .local(let availability, let notify) = self else { return }
    try Task.checkCancellation()
    let cloud = await availability()
    try Task.checkCancellation()
    switch cloud {
    case .available(let modelID):
      await notify(.cloudRequired(paths: protectedPaths, modelID: modelID))
      throw FileModeError.protectedWriteRequiresCloud
    case .unavailable(let reason):
      await notify(.localFallback(paths: protectedPaths, reason: reason))
    }
    try Task.checkCancellation()
  }
}
