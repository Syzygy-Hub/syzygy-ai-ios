import Foundation

/// A `RAGProvider` that searches documents kept in memory. Safe to call from several threads.
///
/// A document scores the share of the query's words it has (0 to 1). Those scoring 0, under the
/// score threshold or missing any asked-for metadata pair are left out. Best first; equal scores
/// keep the order the documents were added.
public actor InMemoryRAGProvider: RAGProvider {
    private struct Document {
        let id: String
        let text: String
        let metadata: [String: String]
    }

    private var documents: [Document] = []

    public init() {}

    /// Adds a document; one with the same id is replaced.
    public func add(id: String, text: String, metadata: [String: String] = [:]) {
        documents.removeAll { $0.id == id }
        documents.append(Document(id: id, text: text, metadata: metadata))
    }

    public func retrieve(_ query: String, options: RAGOptions) async throws -> [RAGChunk] {
        let wanted = searchWords(query)
        guard !wanted.isEmpty else { return [] }
        let matches = documents.enumerated().compactMap { order, document -> (RAGChunk, Int)? in
            let score = Double(wanted.intersection(searchWords(document.text)).count) / Double(wanted.count)
            guard score > 0,
                  score >= options.scoreThreshold ?? 0,
                  options.metadata.allSatisfy({ document.metadata[$0.key] == $0.value }) else { return nil }
            let chunk = RAGChunk(
                id: document.id,
                content: document.text,
                score: score,
                documentId: document.id,
                metadata: document.metadata
            )
            return (chunk, order)
        }
        return matches
            .sorted { $0.0.score != $1.0.score ? $0.0.score > $1.0.score : $0.1 < $1.1 }
            .prefix(options.maxResults)
            .map(\.0)
    }
}
