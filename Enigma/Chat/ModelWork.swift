import Foundation

/// The running install, delete or performance check, until it acknowledges cancellation.
struct ModelWork {
  var operation: ChatViewModel.ModelOperation
  let task: Task<Void, Never>
}

/// Why the last model install, delete, import or switch failed.
struct ModelFailure: Equatable {
  let text: String
  /// The list of installed models can't be read, which `startNewModelList` ends.
  let isUnreadableList: Bool
}

extension ChatViewModel {
  /// Installing, deleting or measuring a local model, separate from chat.
  enum ModelOperation: Equatable {
    case downloading(ModelDownloadProgress)
    case waitingToInstall
    case installing
    case deleting
    case benchmarking

    /// A download runs beside chat. Committing an install, deleting and the
    /// performance check change or measure the engines, so chat waits for them.
    var blocksChat: Bool {
      switch self {
      case .downloading, .waitingToInstall: false
      case .installing, .deleting, .benchmarking: true
      }
    }
  }
}
