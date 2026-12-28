import SwiftUI

/// Report a Bug (F12): a short form sent straight from Enigma, anonymously unless the user adds their
/// email. If sending fails it can become an email in the user's mail app instead. Opened from the
/// ladybug, Help, Settings → About, and the menu-bar menu. After a crash it shows all of that report,
/// and nothing to switch on (R5).
struct BugReportView: View {
  @ObservedObject var chat: ChatViewModel
  let diagnostics: BugReport.Diagnostics
  let recipient: String?
  let endpoint: URL?
  let transport: CloudNetworkTransport
  let close: () -> Void
  /// The email is open: the form stops floating over the mail app.
  let composed: () -> Void
  /// What to start with next time, as the form changes; nil once the report has gone.
  let keepDraft: (BugReport?) -> Void
  @State private var report: BugReport
  @State private var notice: String?
  @State private var logText = ""
  @State private var sending: Task<Void, Never>?
  /// What arrived. Changed since, the form holds a new report.
  @State private var sentReport: BugReport?
  @State private var sendFailed = false
  @Environment(\.enigmaPalette) private var palette

  static let size = CGSize(width: 520, height: 580)
  static let noChatsNote = "No saved chats to include. Temporary chats are never saved."
  static func composedNote(recipient: String) -> String {
    "The email is open in your mail app. If none opened, send the text under What will be sent to \(recipient)."
  }
  static let subtitle = "A report is anonymous unless you add your email."
  /// Who gets the report and what is in it, as the switches stand.
  /// `byEmail` is from the person's own address, which the developer sees.
  static func place(_ report: BugReport, hasChat: Bool, byEmail: Bool = false) -> String {
    if report.crash != nil { return crashPlace(report, byEmail: byEmail) }
    let sendsChat = report.includesConversation && hasChat
    let extra = switch (report.includesLogs, sendsChat) {
    case (false, false): "Logs and this chat are off."
    case (true, false): "Logs are in it. This chat is off."
    case (false, true): "The chat is in it. Logs are off."
    case (true, true): "Logs and the chat are in it."
    }
    let isAnonymous = report.replyTo == nil && !byEmail
    let words = isAnonymous ? "your words" : "your words, your email address"
    return "Goes to Enigma's developer: \(words), and which Mac, version and models you use. \(extra)"
      + (isAnonymous ? " It's anonymous unless you add your email." : "")
  }
  private static func crashPlace(_ report: BugReport, byEmail: Bool) -> String {
    let isAnonymous = report.replyTo == nil && !byEmail
    let hasWords = !report.whatHappened.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return "Goes to Enigma's developer: \(hasWords ? "your words, " : "")\(isAnonymous ? "" : "your email address, ")"
      + "where Enigma's code stopped, its version, and your Mac's model and macOS version."
      + (isAnonymous ? " It's anonymous unless you add your email." : "")
  }
  static let sentNote = "Sent. Thank you for the report."
  static let sendFailedNote = "Couldn’t send the report. Try again later, or email it instead, which shows your email address."

  /// `draft` starts the form filled in, as after closing it by mistake.
  init(chat: ChatViewModel, diagnostics: BugReport.Diagnostics, recipient: String?, endpoint: URL?,
       transport: CloudNetworkTransport = BugReportSender.transport, draft: BugReport = BugReport(),
       close: @escaping () -> Void, composed: @escaping () -> Void = {},
       keepDraft: @escaping (BugReport?) -> Void = { _ in }) {
    self.chat = chat
    self.diagnostics = diagnostics
    self.recipient = recipient
    self.endpoint = endpoint
    self.transport = transport
    self.close = close
    self.composed = composed
    self.keepDraft = keepDraft
    var report = draft
    report.chatID = report.chatID ?? BugReport.defaultChatID(in: chat)
    _report = State(initialValue: report)
  }

  private var chats: [ChatSession] { BugReport.chats(in: chat) }
  private var chosenChat: ChatSession? { chats.first { $0.id == report.chatID } }
  private var isSending: Bool { sending != nil }
  private var isSent: Bool { report == sentReport }
  /// Without a form to send to, email is the only way.
  private var onlyEmails: Bool { endpoint == nil }
  /// Not while it's sent again, or the report could arrive twice.
  private var offersEmail: Bool { onlyEmails || sendFailed && !isSending }
  private var message: String { report.body(diagnostics: diagnostics, chat: chosenChat, logs: logText) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(report.crash == nil ? "Report a bug" : "Report a crash")
        .font(EnigmaTypography.ui(20, weight: .semibold))
        .tracking(-0.3)
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 28)
        .padding(.top, 24)
      EnigmaPlaceLine(staysHere: false, text: Self.place(report, hasChat: chosenChat != nil, byEmail: onlyEmails))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 12)
      ScrollView {
        Group { if report.crash == nil { form } else { crashForm } }
          .padding(.horizontal, 28)
          .padding(.bottom, 16)
      }
      .scrollBounceBehavior(.basedOnSize)
      EnigmaHairline()
      footer
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
    }
    .frame(width: Self.size.width, height: Self.size.height)
    .background(palette.background.color)
    .tint(palette.accent.color)
    .enigmaMenuHost()
    .onExitCommand(perform: dismiss)
    .onDisappear { sending?.cancel() }
    .onChange(of: report) { _, report in
      if sentReport != nil { notice = isSent ? Self.sentNote : nil }
      keepDraft(isSent ? nil : report.kept)
    }
    .onChange(of: report.includesLogs) { _, includes in logText = includes ? EnigmaLog.shared.text() : "" }
  }

  private var form: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 8) {
        EnigmaTextField("What happened?", text: $report.whatHappened, accessibilityLabel: "What happened", minHeight: 54)
        EnigmaTextField("Steps to reproduce (optional)", text: $report.steps, accessibilityLabel: "Steps to reproduce",
                        minHeight: 36)
        EnigmaTextField("Your email, if you’d like a reply (optional)", text: $report.contactEmail,
                        accessibilityLabel: "Contact email")
      }
      .padding(.bottom, 12)
      EnigmaHairline()
      EnigmaRow("Include logs", info: BugReport.logsNote) {
        EnigmaSwitch("Include logs", isOn: $report.includesLogs)
      }
      EnigmaHairline()
      EnigmaRow("Include this conversation") {
        EnigmaSwitch("Include this conversation", isOn: $report.includesConversation)
      }
      .disabled(chats.isEmpty)
      EnigmaNote(chats.isEmpty ? Self.noChatsNote : BugReport.sensitiveNote)
        .padding(.bottom, 10)
      if report.includesConversation, !chats.isEmpty {
        EnigmaRow("Chat") {
          EnigmaMenu("Chat", selection: $report.chatID,
                     options: chats.map { EnigmaOption(Optional($0.id), $0.title) }, placeholder: "Choose a chat")
        }
        EnigmaNote(BugReport.textOnlyNote).padding(.bottom, 10)
      }
      EnigmaHairline()
      EnigmaDisclosure("What will be sent") {
        previewBox
      }
      .padding(.top, 10)
    }
  }

  /// Everything that goes is always in view, as the person didn't write it.
  private var crashForm: some View {
    VStack(alignment: .leading, spacing: 8) {
      EnigmaTextField("What were you doing? (optional)", text: $report.whatHappened, accessibilityLabel: "What were you doing",
                      minHeight: 54)
      EnigmaTextField("Your email, if you’d like a reply (optional)", text: $report.contactEmail,
                      accessibilityLabel: "Contact email")
      Text("What will be sent")
        .font(EnigmaTypography.ui(13, weight: .medium))
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
        .padding(.top, 8)
      previewBox
        // All of it is one plain text to VoiceOver.
        .accessibilityRepresentation { Text(verbatim: preview) }
    }
  }

  private var previewBox: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return Text(verbatim: preview)
      .font(EnigmaTypography.mono(11.5))
      .foregroundStyle(palette.textSecondary.color)
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(10)
      .background(palette.surface.color, in: shape)
      .enigmaEdge(shape)
  }

  private var preview: String {
    let replyTo = report.replyTo.map { "\nReply to: \($0)" } ?? ""
    return "To: \(recipient ?? "")\(onlyEmails ? "" : ", via Formspree")\(replyTo)\nSubject: \(BugReport.subject)\n\n" + message
  }

  private var footer: some View {
    VStack(alignment: .trailing, spacing: 10) {
      if let notice {
        Text(notice)
          .font(EnigmaTypography.ui(12))
          .foregroundStyle(palette.textSecondary.color)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      HStack(spacing: 10) {
        Spacer()
        Button(notice == nil ? "Cancel" : "Close", action: dismiss)
          .enigmaButtonStyle(.secondary)
          .keyboardShortcut(.cancelAction)
        if offersEmail {
          Button("Email Instead", action: createEmail)
            .enigmaButtonStyle(.secondary)
            .disabled(recipient == nil)
            .enigmaTestMarker("Email Instead")
        }
        Button(isSending ? "Sending…" : "Send Report", action: send)
          .enigmaButtonStyle(.primary)
          .enigmaTestMarker("Send Report")
          .disabled(!report.canSend || endpoint == nil || isSending || isSent)
      }
    }
  }

  /// Cancel stops a report still on its way; one that already reached Formspree still arrives.
  private func dismiss() {
    sending?.cancel()
    close()
  }

  private func send() {
    guard let endpoint, !isSending, !isSent else { return }
    let request = BugReportSender.request(endpoint: endpoint, body: message, replyTo: report.replyTo)
    notice = nil
    sentReport = nil
    sending = Task { [report] in
      let delivered = await BugReportSender.send(request, transport: transport)
      guard !Task.isCancelled else { return }
      EnigmaLog.event(delivered ? "Bug report sent" : "Bug report failed to send")
      sending = nil
      sentReport = delivered ? report : nil
      sendFailed = !delivered
      // Words typed since it left are a new report, still to send.
      if isSent { keepDraft(nil) }
      show(delivered ? Self.sentNote : Self.sendFailedNote)
    }
  }

  private func createEmail() {
    guard let recipient else { return }
    EnigmaLog.event("Bug report created")
    // The form stays open with its draft: a mail app still being set up may show no email.
    guard BugReportMailer.send(to: recipient, body: message) else {
      return show("No mail app could open the report. Email it to \(recipient).")
    }
    show(Self.composedNote(recipient: recipient))
    keepDraft(nil)
    composed()
  }

  private func show(_ text: String) {
    notice = text
    AccessibilityNotification.Announcement(text).post()
  }
}
