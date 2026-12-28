import Foundation

/// A `NamespacedMemoryManager` that keeps everything in memory. Safe to call from several threads.
///
/// An entry whose id is already in the namespace replaces it. A search scores an entry by how many
/// different query words it has, drops those with none, and orders by score, then newest timestamp,
/// then latest added. A query with no words
/// (empty, or only spaces and punctuation) returns the newest entries first.
public actor InMemoryMemoryManager: NamespacedMemoryManager {
    private static let defaultNamespace = "default"
    private static let defaultLimit = 10

    /// Each namespace in the order its entries were added.
    private var namespaces: [String: [MemoryEntry]] = [:]

    public init() {}

    public func add(_ entry: MemoryEntry) async throws {
        try await addToNamespace(entry: entry, namespace: Self.defaultNamespace)
    }

    public func retrieve(query: String, limit: Int) async throws -> [MemoryEntry] {
        try await retrieveFromNamespace(query: query, namespace: Self.defaultNamespace, limit: limit)
    }

    public func clear() async throws {
        try await clearNamespace(namespace: Self.defaultNamespace)
    }

    public func addToNamespace(entry: MemoryEntry, namespace: String) async throws {
        namespaces[namespace, default: []].removeAll { $0.id == entry.id }
        namespaces[namespace, default: []].append(entry)
    }

    /// - Parameter limit: `nil` means 10; 0 or less returns nothing.
    public func retrieveFromNamespace(query: String, namespace: String, limit: Int?) async throws -> [MemoryEntry] {
        let limit = limit ?? Self.defaultLimit
        guard limit > 0 else { return [] }
        let wanted = searchWords(query)
        let isBlank = wanted.isEmpty
        let scored = (namespaces[namespace] ?? []).enumerated().compactMap { order, entry in
            let score = isBlank ? 0 : wanted.intersection(searchWords(entry.content)).count
            return isBlank || score > 0 ? (entry: entry, score: score, order: order) : nil
        }
        return scored
            .sorted {
                ($0.score, $0.entry.timestamp.millisecondsSinceEpoch, $0.order)
                    > ($1.score, $1.entry.timestamp.millisecondsSinceEpoch, $1.order)
            }
            .prefix(limit)
            .map(\.entry)
    }

    public func deleteEntry(id: String, namespace: String) async throws {
        namespaces[namespace]?.removeAll { $0.id == id }
    }

    public func clearNamespace(namespace: String) async throws {
        namespaces[namespace] = nil
    }
}
