//
//  TableRecordingTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import struct SQLiteSyntax.Name
import enum SQLiteSyntax.Table
import Testing
@testable import SwiftStorage

struct RecordAuthor: Identifiable, Equatable { var id: Int; var name: String }
struct RecordBook: Identifiable, Equatable {
    var id: Int
    var author: RecordAuthor
    var tags = Array<String>()
}
struct RecordNote: Equatable { var text: String }

private typealias Tables = Set<Name<Table>>

struct TableRecordingTests {

    private let ann = RecordAuthor(id: 1, name: "Ann")

    private func store(_ location: Store.Location = .memory) async throws -> Store {
        let store = try Store(storing: RecordBook.self, RecordNote.self, location: location)
        try await store.save(RecordBook(id: 1, author: ann, tags: ["a"]), RecordNote(text: "x"))
        return store
    }

    private func tables(_ store: Store, _ body: @Sendable (borrowing Store.Reader) throws -> sending Void) async -> Tables {
        await store.readRecordingTables(body).tables
    }

    private func holding<T>(_ type: T.Type, in store: Store) async -> Tables {
        await store.schema.tables(holding: TypeDescriptor.for(type))
    }

    // MARK: - What's recorded

    @Test
    func fetchingRecordsTheTablesHoldingTheValues() async throws {
        let store = try await store()
        let books = await holding(RecordBook.self, in: store)
        #expect(books.isSuperset(of: ["Q_RecordBook", "Q_RecordBook_tags", "Q_RecordAuthor"]))
        #expect(books.contains("Q_RecordNote") == false)

        #expect(await tables(store) { _ = try $0.fetchAll(RecordBook.self) } == books)
        #expect(await tables(store) { _ = try $0.first(RecordBook.self) } == books)
        #expect(await tables(store) { _ = try $0.fetch(RecordBook.self, id: 9) } == books)
        #expect(await tables(store) { _ = try $0.fetchAll(RecordAuthor.self) } == ["Q_RecordAuthor"])
        #expect(await tables(store) { _ = try $0.fetchAll(RecordNote.self) } == ["Q_RecordNote"])
    }

    @Test
    func valuesThatAreNotFoundStillRecordTheirTables() async throws {
        let store = try await store()
        let books = await holding(RecordBook.self, in: store)
        // none match, but saving one that does would change the results
        #expect(await tables(store) { _ = try $0.fetch(RecordBook.self) { $0.id > 100 } } == books)
        #expect(await tables(store) { _ = try $0.fetch(RecordBook.self, ids: Array<Int>()) } == books)
    }

    @Test
    func countingRecordsWhatTheFilterReads() async throws {
        let store = try await store()
        #expect(await tables(store) { _ = try $0.count(of: RecordBook.self) } == ["Q_RecordBook"])
        #expect(await tables(store) { _ = try $0.exists(RecordNote.self) } == ["Q_RecordNote"])

        let byAuthor = await tables(store) { _ = try $0.count(of: RecordBook.self) { $0.author.name == "Ann" } }
        #expect(byAuthor.isSuperset(of: ["Q_RecordBook", "Q_RecordAuthor"]))
        #expect(byAuthor.contains("Q_RecordBook_tags") == false)

        let byTag = await tables(store) { _ = try $0.exists(RecordBook.self) { $0.tags.contains("a") } }
        #expect(byTag.isSuperset(of: ["Q_RecordBook", "Q_RecordBook_tags"]))
        #expect(byTag.contains("Q_RecordAuthor") == false)
    }

    @Test
    func sortingRecordsWhatItReads() async throws {
        let store = try await store()
        let sorted = await tables(store) { _ = try $0.count(Fetch(RecordBook.self, sort: { $0.author.name.ascending() })) }
        // counting doesn't sort
        #expect(sorted == ["Q_RecordBook"])
        let fetched = await tables(store) { _ = try $0.fetchAll(RecordBook.self, sort: { $0.author.name.ascending() }) }
        #expect(fetched.isSuperset(of: ["Q_RecordBook", "Q_RecordAuthor"]))
    }

    @Test
    func everyFetchIsRecorded() async throws {
        let store = try await store()
        let both = await tables(store) { reader in
            _ = try reader.fetchAll(RecordAuthor.self)
            _ = try reader.count(of: RecordNote.self)
        }
        #expect(both == ["Q_RecordAuthor", "Q_RecordNote"])
        #expect(await tables(store) { _ in } == [])
    }

    @Test
    func whatItFetchedDecidesWhatItReads() async throws {
        let store = try await store()
        @Sendable func dependent(_ reader: borrowing Store.Reader) throws -> sending Void {
            if try reader.exists(RecordNote.self) { _ = try reader.fetchAll(RecordAuthor.self) }
        }
        #expect(await tables(store, dependent) == ["Q_RecordNote", "Q_RecordAuthor"])
        try await store.deleteAll(RecordNote.self)
        #expect(await tables(store, dependent) == ["Q_RecordNote"])
    }

    // MARK: - Results and errors

    @Test
    func resultsAreReturned() async throws {
        let store = try await store()
        let recorded = await store.readRecordingTables { try $0.fetchAll(RecordAuthor.self) }
        #expect(try recorded.result.get() == [ann])
    }

    @Test
    func failuresKeepWhatWasRecordedBeforeThem() async throws {
        let store = try await store()
        let recorded = await store.readRecordingTables { reader in
            _ = try reader.count(of: RecordNote.self)
            throw CancellationError()
        }
        #expect(recorded.tables == ["Q_RecordNote"])
        guard case .failure(.unknown(let error)) = recorded.result else { Issue.record("It didn't fail"); return }
        #expect(error is CancellationError)

        let outside = await store.readRecordingTables { try $0.fetchAll(SaveShelf.self) }
        #expect(outside.tables == [])
        guard case .failure(.typeNotPartOfSchema) = outside.result else { Issue.record("It didn't fail"); return }
    }

    @Test
    func destroyedStores() async throws {
        try await withTemporaryFolder { folder in
            let store = try await store(.file(folder.appending(path: "store.db")))
            try await store.destroy()
            let recorded = await store.readRecordingTables { try $0.count(of: RecordNote.self) }
            guard case .failure(.destroyed) = recorded.result else { Issue.record("It didn't fail"); return }
        }
    }

    @Test
    func ordinaryReadsDoNotRecord() async throws {
        let store = try await store()
        _ = try await store.read { try $0.fetchAll(RecordBook.self) }
        #expect(store.tablesReadCache.count == 0)
    }

    // MARK: - The cache

    @Test
    func eachStatementIsOnlyPreparedOnce() async throws {
        let store = try await store()
        _ = await tables(store) { _ = try $0.fetchAll(RecordBook.self) }
        #expect(store.tablesReadCache.count == 1)
        _ = await tables(store) { _ = try $0.fetchAll(RecordBook.self) }
        // the first value reads what all of them do
        _ = await tables(store) { _ = try $0.first(RecordBook.self) }
        #expect(store.tablesReadCache.count == 1)
        _ = await tables(store) { _ = try $0.count(of: RecordBook.self) { $0.id > 3 } }
        _ = await tables(store) { _ = try $0.count(of: RecordBook.self) { $0.id > 4 } }
        // the values are bound, so it's the same statement
        #expect(store.tablesReadCache.count == 2)
    }

    @Test
    func theCacheIsLimited() async throws {
        let store = try await store()
        for count in 1 ... 300 {
            let ids = Array(0 ..< count)
            _ = await tables(store) { _ = try $0.count(of: RecordBook.self) { ids.contains($0.id) } }
        }
        #expect(store.tablesReadCache.count <= 256)
        #expect(store.tablesReadCache.count > 0)
    }

    @Test
    func cachedTablesAreTheSame() async throws {
        let store = try await store()
        let cache = TablesReadCache()
        let sql = try await store.schema.idSelect(Fetch(RecordBook.self) { $0.author.name == "Ann" }).sql
        let first = try await store.readOperations { try cache.tables(readBy: sql, using: $0.executor) }
        let second = try await store.readOperations { try cache.tables(readBy: sql, using: $0.executor) }
        #expect(first == second)
        #expect(first == (try await store.readOperations { try $0.executor.tablesRead(by: sql) }))
    }
}
