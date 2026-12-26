/// The line above a reply, such as why this Mac answered.
struct ReplyNotice: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    /// Enigma chose the route or model before anything was sent.
    case chosenHere
    /// It came with the reply, so a model may already have had the words.
    case fromReply
  }

  var text: String
  var kind: Kind
}
