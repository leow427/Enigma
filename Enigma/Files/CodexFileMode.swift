import Foundation

typealias CodexServerRequestHandler = @Sendable (String, CodexValue) async -> CodexValue

/// Uses the native app-server DynamicToolSpec / item/tool/call contract. Disabling environment
/// access leaves Codex's own patch and shell tools nothing to work on, so no write can bypass the
/// shared journal.
///
/// Codex isn't told where the attachments are: it reads the settings in a thread's folder itself, without
/// Enigma's permission for that folder. It gets an empty folder; the instructions name the attachments and
/// say what may be done with them, in place of Codex's own words about that empty folder.
enum CodexFileMode {
  /// What Codex calls Enigma's `apply_patch`. Current ChatGPT models ask for Codex's code mode, whatever
  /// `features.code_mode` says, and there its own `apply_patch` hides a tool of the same name.
  static let patchTool = "edit_file"

  private static var definitions: [AgentToolDefinition] {
    AgentFileTools.definitions(access: .readWrite, pageLimit: AgentFileTools.cloudPageLimit).map {
      $0.name != "apply_patch" ? $0 : AgentToolDefinition(name: patchTool, description: $0.description,
                                                          properties: $0.properties, required: $0.required)
    }
  }

  private static func instructions(for selection: WorkspaceSelection) -> String {
    AgentFileTools.instructions(for: selection).replacing("apply_patch", with: patchTool)
      + "\nCodex's own apply_patch can't reach these files."
  }

  static func threadParameters(model: String, selection: WorkspaceSelection) -> CodexValue {
    .object([
      "model": .string(model), "modelProvider": .string("openai"), "ephemeral": .bool(true),
      "cwd": .string(CodexToolMode.workspace.path), "sandbox": .string("workspace-write"),
      "approvalPolicy": .string("untrusted"), "approvalsReviewer": .string("user"),
      "environments": .array([]),
      "runtimeWorkspaceRoots": .array([]),
      "dynamicTools": .array(definitions.map(\.codex)),
      "baseInstructions": .string(EnigmaPrompt.base),
      "developerInstructions": .string(instructions(for: selection) + "\nAccess: Read & Edit\n" + selection.context),
      "config": .object(["project_doc_max_bytes": .number(0), "include_permissions_instructions": .bool(false),
        "features.skip_host_skill_discovery": .bool(true), "features.shell_tool": .bool(false), "features.unified_exec": .bool(false),
        "features.workspace_dependencies": .bool(false), "features.code_mode": .bool(false),
        "features.code_mode_host": .bool(true), "features.artifact": .bool(false), "features.memories": .bool(false)]),
    ])
  }

  static var sandboxPolicy: CodexValue {
    // environments=[] leaves all file access with AgentFileTools. A Codex that still describes its
    // sandbox would say it's read-only without a writable root.
    // Do not send the retired workspaceWrite.readOnlyAccess field. Read restrictions
    // are enforced by WorkspaceAccess, independently of native sandbox schema versions.
    .object(["type": .string("workspaceWrite"),
      "writableRoots": .array([.string(CodexToolMode.workspace.path)]),
      "networkAccess": .bool(false), "excludeSlashTmp": .bool(true), "excludeTmpdirEnvVar": .bool(true)])
  }

  static func handle(method: String, params: CodexValue, tools: AgentFileTools) async -> CodexValue {
    switch method {
    case "item/tool/call":
      guard params["namespace"] == .null,
            let name = params["tool"].string, params["turnId"].string?.isEmpty == false,
            params["callId"].string?.isEmpty == false else {
        return AgentToolResult(text: "Invalid File Mode tool call.", success: false).codex
      }
      var tools = tools
      tools.pageLimit = AgentFileTools.cloudPageLimit
      tools.patchTool = patchTool
      return await tools.execute(name: name == patchTool ? "apply_patch" : name, arguments: params["arguments"]).codex
    case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
      // Never approve direct execution or unjournaled native edits, including outside-root grants.
      return .object(["decision": .string("decline")])
    case "item/permissions/requestApproval":
      return .object(["permissions": .object([:]), "scope": .string("turn")])
    case "item/tool/requestUserInput":
      return .object(["answers": .object([:])])
    default:
      return AgentToolResult(text: "Only the attached workspace file tools are available.", success: false).codex
    }
  }
}

/// Runtime contract verification prevents older app servers from silently ignoring environments=[]
/// and exposing built-in filesystem tools. No model generation or credentials are used in this probe.
enum CodexFileModeSupport {
  static func validateSchema(at directory: URL) throws {
    let thread = directory.appendingPathComponent("v2/ThreadStartParams.json")
    // Server-initiated requests are emitted at the schema root by current CLIs.
    // Older bundles can place them under v2; validate the contract in either layout.
    let call = ["DynamicToolCallParams.json", "v2/DynamicToolCallParams.json"]
      .map { directory.appendingPathComponent($0) }
      .first { FileManager.default.fileExists(atPath: $0.path) }
    let callSchema = try call.map { try JSONDecoder().decode(CodexValue.self, from: Data(contentsOf: $0)) }
    let required = Set(callSchema?["required"].array?.compactMap(\.string) ?? [])
    let schema = try JSONDecoder().decode(CodexValue.self, from: Data(contentsOf: thread))
    guard schema["properties"]["environments"]["description"].string?.contains("Empty disables environment access") == true,
          schema["properties"]["dynamicTools"] != .null,
          schema["definitions"]["DynamicToolSpec"] != .null,
          Set(["arguments", "callId", "threadId", "tool", "turnId"]).isSubset(of: required),
          ["callId", "threadId", "tool", "turnId"].allSatisfy({ callSchema?["properties"][$0]["type"].string == "string" }) else {
      throw FileModeError.operation("This Codex version does not expose the isolated file tools Enigma needs. Ordinary chat is still available.")
    }
  }
}
