import Foundation

/// What the chat is doing. One value, so two of these can't be true at once.
enum ChatWork {
  case idle
  /// The last request failed or was refused. Its card shows until something else starts.
  case failed(ReplyFailure)
  case request(ActiveRequest)
  /// A picked model loads. `keeping` is the failure that was on screen, shown again once it has.
  case loadingModel(keeping: ReplyFailure?)
  /// The tour's scripted reply plays: its steps, then its words.
  case tour(Task<Void, Never>, isWriting: Bool)

  var request: ActiveRequest? { if case .request(let request) = self { request } else { nil } }

  var failure: ReplyFailure? { if case .failed(let failure) = self { failure } else { nil } }

  var isBusy: Bool {
    switch self {
    case .idle, .failed: false
    case .request, .loadingModel, .tour: true
    }
  }

  /// What the window draws.
  var state: ChatViewModel.State {
    switch self {
    case .idle: .idle
    case .failed(let failure): .failed(failure.message)
    case .loadingModel: .preparing
    case .tour(_, let isWriting): isWriting ? .streaming : .searching
    case .request(let request):
      switch request.phase {
      case .preparing: .preparing
      case .refiningSearch: .refiningSearch
      case .searching: .searching
      case .streaming: .streaming
      }
    }
  }
}
