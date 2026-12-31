import SyzygyFoundation
import Testing
@testable import SyzygyAI

private func entry(_ id: String, _ content: String, at time: Int64 = 0) -> MemoryEntry {
    MemoryEntry(id: id, content: content, timestamp: SyzygyTimestamp(millisecondsSinceEpoch: time), type: "fact")
}

@Suite("In-memory memory and search")
struct MemorySearchTests {
    @Test func ordersByScoreThenTimeThenLatestAdded() async throws {
        let memory = InMemoryMemoryManager()
        try await memory.add(entry("two", "Red, apple!", at: 1))
        try await memory.add(entry("new", "apple apple apple", at: 9))
        try await memory.add(entry("first", "apple", at: 5))
        try await memory.add(entry("second", "apple", at: 5))
        try await memory.add(entry("none", "pear", at: 99))
        let found = try await memory.retrieve(query: "RED apple apple", limit: 10).map(\.id)
        #expect(found == ["two", "new", "second", "first"])
        let newest = try await memory.retrieve(query: "", limit: 3).map(\.id)
        #expect(newest == ["none", "new", "second"])
        let punctuation = try await memory.retrieve(query: " ?! ", limit: 3).map(\.id)
        #expect(punctuation == newest)
        let none = try await memory.retrieve(query: "apple", limit: 0)
        let negative = try await memory.retrieve(query: "apple", limit: -1)
        #expect(none.isEmpty && negative.isEmpty)
    }

    @Test func replacesByIdAndSeparatesNamespaces() async throws {
        let memory = InMemoryMemoryManager()
        try await memory.add(entry("a", "old"))
        try await memory.add(entry("a", "new"))
        try await memory.addToNamespace(entry: entry("a", "other"), namespace: "n")
        let contents = try await memory.retrieve(query: "", limit: 9).map(\.content)
        #expect(contents == ["new"])
        let inDefault = try await memory.retrieveFromNamespace(query: "", namespace: "default", limit: nil)
        #expect(inDefault.count == 1)
        try await memory.deleteEntry(id: "a", namespace: "n")
        let deleted = try await memory.retrieveFromNamespace(query: "", namespace: "n", limit: nil)
        #expect(deleted.isEmpty)
        try await memory.clear()
        let cleared = try await memory.retrieve(query: "", limit: 9)
        #expect(cleared.isEmpty)
    }

    @Test func isSafeFromSeveralTasks() async throws {
        let memory = InMemoryMemoryManager()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for number in 0..<200 {
                group.addTask { try await memory.add(entry("\(number)", "word")) }
            }
            try await group.waitForAll()
        }
        let all = try await memory.retrieve(query: "word", limit: 500)
        #expect(all.count == 200)
    }

    @Test func ragScoresFiltersAndCuts() async throws {
        let rag = InMemoryRAGProvider()
        await rag.add(id: "half", text: "solar power")
        await rag.add(id: "full", text: "Solar eclipse, today", metadata: ["lang": "en", "kind": "news"])
        await rag.add(id: "half2", text: "eclipse", metadata: ["lang": "en"])
        await rag.add(id: "zero", text: "lunar")
        func ids(_ query: String, _ options: RAGOptions = RAGOptions()) async throws -> [String?] {
            try await rag.retrieve(query, options: options).map(\.id)
        }
        let all = try await rag.retrieve("solar eclipse")
        #expect(all.map(\.id) == ["full", "half", "half2"])
        #expect(all.map(\.score) == [1, 0.5, 0.5])
        let strict = try await ids("solar eclipse", RAGOptions(scoreThreshold: 0.6))
        #expect(strict == ["full"])
        let english = try await ids("solar eclipse", RAGOptions(metadata: ["lang": "en"]))
        #expect(english == ["full", "half2"])
        let both = try await ids("eclipse", RAGOptions(metadata: ["lang": "en", "kind": "news"]))
        #expect(both == ["full"])
        let one = try await ids("solar eclipse", RAGOptions(maxResults: 1))
        #expect(one == ["full"])
        let empty = try await ids("")
        let punctuation = try await ids("?!")
        #expect(empty.isEmpty && punctuation.isEmpty)
        await rag.add(id: "full", text: "nothing")
        let replaced = try await ids("today")
        #expect(replaced.isEmpty)
    }
}
