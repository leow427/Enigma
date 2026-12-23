import Foundation

/// Makes a document from Markdown (spec §4). A declaration only: see `SaveFileType`.
struct SaveDocumentRenderer: Sendable {
  var word: @Sendable (_ markdown: String) throws -> Data = { _ in throw SaveNotBuilt() }
  var pdf: @Sendable (_ markdown: String) throws -> Data = { _ in throw SaveNotBuilt() }
}
