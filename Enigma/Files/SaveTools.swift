import Foundation

/// `save_file` (F39): a capable model saves a file the person asked for. It can only add one, where
/// Enigma decides, and never lists, reads, moves or deletes any.
struct SaveTools: AgentToolbox {
  let save: @Sendable (_ name: String, _ content: String, _ folder: String?) async -> AgentToolResult

  static let stopped = AgentToolResult(text: "Stopped.", success: false)

  var instructions: String { "" }

  var definitions: [AgentToolDefinition] {
    func text(_ description: String) -> CodexValue {
      .object(["type": .string("string"), "description": .string(description)])
    }
    return [AgentToolDefinition(name: "save_file",
      description: "Save a new file on the user's Mac, only when they ask for a file (for example \"make this a file\", \"write me a python file that…\", \"save it as a Word document\"). Use the name they asked for, or a short descriptive one, with the right extension. For a Word document use .docx and for a PDF use .pdf, and write content as Markdown. Every other type is saved exactly as written. Saving the same name again in this chat replaces your earlier file. Never call it unless the user asked for a file.",
      properties: [
        "name": text("The file name with its extension, such as random_numbers.py or Cats.docx. No folders."),
        "content": text("The whole file."),
        "folder": text("A subfolder to save in, one level deep. It is created if needed."),
      ],
      required: ["name", "content"])]
  }

  func phase(for _: String) -> AssistantActivity.Phase { .savingFile }

  /// What the model reads after a save.
  static func result(_ file: SavedFile) -> String {
    guard let note = file.typeNote else { return "Saved \(file.name) in \(file.folderName)." }
    return "Saved as \(file.name) in \(file.folderName): \(note) Tell the user it was saved as Markdown."
  }

  func execute(name: String, arguments: CodexValue) async -> AgentToolResult {
    guard name == "save_file", case .object(let fields) = arguments,
          fields.keys.allSatisfy(["name", "content", "folder"].contains),
          let file = fields["name"]?.string, let content = fields["content"]?.string,
          case .some(let folder) = PlacesAndWeatherTools.optionalText(fields["folder"]) else {
      return AgentToolResult(text: "Give save_file a name and the whole content, both as text.", success: false)
    }
    return await save(file, content, folder)
  }
}
