import Combine
import Foundation
@testable import Enigma

/// What tests wait on. Each fires as `work` changes, and once per value: a request changes many times.
extension ChatViewModel {
  var states: AnyPublisher<State, Never> { $work.map(\.state).removeDuplicates().eraseToAnyPublisher() }
  var requestIDs: AnyPublisher<UUID?, Never> { $work.map { $0.request?.id }.removeDuplicates().eraseToAnyPublisher() }
  var responseStarts: AnyPublisher<Bool, Never> {
    $work.map { $0.request?.phase == .streaming }.removeDuplicates().eraseToAnyPublisher()
  }
  var activities: AnyPublisher<AssistantActivity?, Never> {
    $work.map { $0.request?.activity }.removeDuplicates().eraseToAnyPublisher()
  }
  var modelOperations: AnyPublisher<ModelOperation?, Never> { $modelWork.map { $0?.operation }.eraseToAnyPublisher() }

  var hasReceivedResponse: Bool { activeRequest?.phase == .streaming }
  var isWaitingForResponse: Bool { activeRequest != nil && !hasReceivedResponse }
}
