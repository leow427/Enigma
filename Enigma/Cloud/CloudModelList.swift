import Foundation

/// The model list of the provider in use. Choosing another provider starts it again, so a load that ends
/// later finds that it's no longer wanted.
enum CloudModelList: Equatable {
  case notLoaded
  /// The list on screen, if there is one, stays while it's read again.
  case loading(UUID, showing: [CloudModel]?)
  case loaded([CloudModel])
  /// Loading failed. The last known models stay on screen.
  case failed(String, showing: [CloudModel])

  var models: [CloudModel] {
    switch self {
    case .notLoaded: []
    case .loading(_, let models): models ?? []
    case .loaded(let models), .failed(_, let models): models
    }
  }

  /// Whether there is a list, which can be empty.
  var hasLoaded: Bool {
    switch self {
    case .notLoaded: false
    case .loading(_, let models): models != nil
    case .loaded: true
    case .failed(_, let models): !models.isEmpty
    }
  }

  var error: String? { if case .failed(let message, _) = self { message } else { nil } }
  var load: UUID? { if case .loading(let id, _) = self { id } else { nil } }

  mutating func startLoading(_ id: UUID) { self = .loading(id, showing: hasLoaded ? models : nil) }

  /// A list fetched meanwhile, as by the daily refresh. A running load goes on.
  mutating func refresh(with models: [CloudModel]) {
    self = load.map { .loading($0, showing: models) } ?? .loaded(models)
  }

  /// The list saved on this Mac. It doesn't end a load, or say that a failed one worked.
  mutating func fill(from saved: [CloudModel]) {
    if case .failed(let message, _) = self { self = .failed(message, showing: saved) } else { refresh(with: saved) }
  }
}
