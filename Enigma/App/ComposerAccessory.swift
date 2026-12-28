import Foundation

/// A notice or card over the composer. The panel's details open only while there is one, so they are
/// listed once and drawn from the list.
enum ComposerAccessory: Identifiable {
  case status(ChatRouteStatus)
  case failure(ReplyFailure)
  case contextNotice(String)
  case heldDraft(HeldDraft)
  case screenDecision(ScreenRoutingPolicy.Decision)
  case temporaryTag
  case accessibilityNeeded
  case screenProblem(ScreenProblem)
  case selectionNotice(String)
  case screenshot(ScreenAttachment)
  case uploadsOff
  case link(ReplyLinks.Request)
  case messagesFirstUse(CloudProviderID)
  case recipient(MessagesRecipientChoice)
  case sendApproval(MessagesSendApproval)
  case toolPermission(ToolPermissionRequest)
  case saveApproval(SaveApproval)
  case messagesIssue(MessagesIssue)
  case files
  case codexFiles(WorkspaceSelection)
  case fileConfirmation(FileQuestion)
  case fileChanges
  case crashReport(CrashReport, file: String?)

  /// A question is a new card for each request, so one never takes a click meant for the last.
  var id: AnyHashable {
    switch self {
    case .status: "status"
    case .failure: "failure"
    case .contextNotice: "contextNotice"
    case .heldDraft: "heldDraft"
    case .screenDecision: "screenDecision"
    case .temporaryTag: "temporaryTag"
    case .accessibilityNeeded: "accessibilityNeeded"
    case .screenProblem: "screenProblem"
    case .selectionNotice: "selectionNotice"
    case .screenshot: "screenshot"
    case .uploadsOff: "uploadsOff"
    case .link(let request): request.id
    case .messagesFirstUse(let provider): provider
    case .recipient(let choice): choice.id
    case .sendApproval(let approval): approval.id
    case .toolPermission(let request): request.id
    case .saveApproval(let approval): approval.id
    case .messagesIssue: "messagesIssue"
    case .files: "files"
    case .codexFiles: "codexFiles"
    case .fileConfirmation(let question): question.id
    case .fileChanges: "fileChanges"
    case .crashReport(_, let file): "crash \(file ?? "")"
    }
  }
}
