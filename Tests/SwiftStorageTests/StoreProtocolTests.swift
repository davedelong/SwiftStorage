//
//  StoreProtocolTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct ProtocolItem: Identifiable, Equatable {
    var id: Int
    var name: String
    var isDone = false
}
struct ProtocolNote: Equatable { var text: String }

// Generic code, which only knows what the protocols offer.

private func everythingAReaderCanDo(_ reader: borrowing some StoreReader & ~Copyable) throws(StoreError) -> Array<String> {
    var results = Array<String>()
    func add(_ label: String, _ value: Any) { results.append("\(label)=\(value)") }

    add("fetchAll", try reader.fetchAll(ProtocolItem.self).map(\.id))
    add("fetchAllSorted", try reader.fetchAll(ProtocolItem.self) { $0.name.descending() }.map(\.id))
    add("fetchSorted", try reader.fetch(ProtocolItem.self, sort: { $0.name.descending() }, limit: 2, offset: 1).map(\.id))
    add("fetchWhere", try reader.fetch(ProtocolItem.self) { $0.id >= 2 }.map(\.id))
    add("fetchSortedWhere", try reader.fetch(ProtocolItem.self, sort: { $0.id.descending() }, limit: 1) { $0.id < 3 }.map(\.id))
    add("fetchBool", try reader.fetch(ProtocolItem.self) { $0.isDone }.map(\.id))
    add("fetchMatching", try reader.fetch(matching: Filter<ProtocolItem> { $0.name == "b" }).map(\.id))
    add("fetchFetch", try reader.fetch(Query(ProtocolItem.self, offset: 2)).map(\.id))
    add("fetchID", try reader.fetch(ProtocolItem.self, id: 2)?.name ?? "nil")
    add("fetchMissingID", try reader.fetch(ProtocolItem.self, id: 9)?.name ?? "nil")
    add("fetchIDs", try reader.fetch(ProtocolItem.self, ids: [3, 9, 1, 3]).map(\.id))

    add("first", try reader.first(ProtocolItem.self)?.id ?? 0)
    add("firstSorted", try reader.first(ProtocolItem.self) { $0.id.descending() }?.id ?? 0)
    add("firstWhere", try reader.first(ProtocolItem.self, where: { $0.id > 1 })?.id ?? 0)
    add("firstBool", try reader.first(ProtocolItem.self, where: { $0.isDone })?.id ?? 0)
    add("firstMatching", try reader.first(matching: Filter<ProtocolItem> { $0.name == "c" })?.id ?? 0)
    add("firstFetch", try reader.first(Query(ProtocolItem.self, sort: { $0.name.descending() }))?.id ?? 0)
    add("firstNone", try reader.first(ProtocolNote.self)?.text ?? "nil")

    add("countAll", try reader.count(of: ProtocolItem.self))
    add("countWhere", try reader.count(of: ProtocolItem.self) { $0.id > 1 })
    add("countBool", try reader.count(of: ProtocolItem.self) { $0.isDone })
    add("countMatching", try reader.count(of: ProtocolItem.self, matching: Filter { $0.name != "a" }))
    add("countFetch", try reader.count(Query(ProtocolItem.self, limit: 2, offset: 2)))

    add("existsAll", try reader.exists(ProtocolNote.self))
    add("existsWhere", try reader.exists(ProtocolItem.self) { $0.id == 3 })
    add("existsBool", try reader.exists(ProtocolItem.self) { $0.isDone })
    add("existsMatching", try reader.exists(ProtocolItem.self, matching: Filter { $0.name == "z" }))
    add("existsFetch", try reader.exists(Query(ProtocolItem.self, offset: 3)))
    return results
}

private let expectedReads = [
    "fetchAll=[1, 2, 3]", "fetchAllSorted=[3, 2, 1]", "fetchSorted=[2, 1]", "fetchWhere=[2, 3]", "fetchSortedWhere=[2]", "fetchBool=[2]",
    "fetchMatching=[2]", "fetchFetch=[3]", "fetchID=b", "fetchMissingID=nil", "fetchIDs=[3, 1]",
    "first=1", "firstSorted=3", "firstWhere=2", "firstBool=2", "firstMatching=3", "firstFetch=3", "firstNone=nil",
    "countAll=3", "countWhere=2", "countBool=1", "countMatching=2", "countFetch=1",
    "existsAll=false", "existsWhere=true", "existsBool=true", "existsMatching=false", "existsFetch=false",
]

private func everythingAWriterCanDo(_ writer: borrowing some StoreWriter & ~Copyable) throws(StoreError) -> Array<Int> {
    var counts = Array<Int>()
    try writer.save(ProtocolItem(id: 10, name: "j"), ProtocolNote(text: "one"))
    try writer.save(contentsOf: [ProtocolItem(id: 11, name: "k"), ProtocolItem(id: 12, name: "l"), ProtocolItem(id: 13, name: "m")])
    try writer.save(contentsOf: Array<ProtocolItem>())

    counts.append(try writer.update(ProtocolItem.self, where: { $0.id >= 12 }) { $0.isDone = true })
    counts.append(try writer.update(ProtocolItem.self, where: { $0.isDone }) { $0.name += "!" })
    counts.append(try writer.update(matching: Filter<ProtocolItem> { $0.id == 10 }) { $0.name = "J" })
    counts.append(try writer.update(Query(ProtocolItem.self, sort: { $0.id.descending() }, limit: 1)) { $0.name = "last" })

    try writer.delete(ProtocolItem(id: 1, name: "a"), ProtocolItem(id: 99, name: "missing"))
    counts.append(try writer.delete(ProtocolItem.self) { $0.id == 2 })
    counts.append(try writer.delete(ProtocolItem.self) { $0.isDone })
    counts.append(try writer.delete(matching: Filter<ProtocolItem> { $0.id == 3 }))
    counts.append(try writer.delete(ProtocolNote.self) { $0.text == "none" })
    counts.append(try writer.delete(ProtocolItem.self) { $0.isDone })
    counts.append(try writer.delete(matching: Filter<ProtocolItem> { $0.id == 11 }))
    counts.append(try writer.delete(Query(ProtocolNote.self, limit: 1)))
    return counts
}

/// Reads from whichever it's given; the point is that both work.
private func names(_ reader: borrowing some StoreReader & ~Copyable) throws(StoreError) -> Array<String> {
    try reader.fetchAll(ProtocolItem.self).map(\.name)
}

extension Store {
    /// A reader that isn't in a transaction of its own, for testing what it can do.
    fileprivate func withReader<R: Sendable>(_ body: (borrowing Reader) throws -> R) rethrows -> R {
        try body(Reader(operations: operations))
    }
}

struct StoreProtocolTests {

    private func store() async throws -> Store {
        let store = try Store(storing: ProtocolItem.self, ProtocolNote.self, location: .memory)
        try await store.save(ProtocolItem(id: 1, name: "a"), ProtocolItem(id: 2, name: "b", isDone: true), ProtocolItem(id: 3, name: "c"))
        return store
    }

    @Test
    func aTransactionIsAReader() async throws {
        let store = try await store()
        let results = try await store.transaction { try everythingAReaderCanDo($0) }
        #expect(results == expectedReads)
    }

    @Test
    func aTransactionIsAWriter() async throws {
        let store = try await store()
        let counts = try await store.transaction { try everythingAWriterCanDo($0) }
        #expect(counts == [2, 3, 1, 1, 1, 2, 1, 0, 0, 1, 1])
        #expect(try await store.fetchAll(ProtocolItem.self) == [ProtocolItem(id: 10, name: "J")])
        #expect(try await store.count(of: ProtocolNote.self) == 0)
    }

    @Test
    func aReaderIsAReader() async throws {
        let store = try await store()
        let results = try await store.withReader { try everythingAReaderCanDo($0) }
        #expect(results == expectedReads)
    }

    @Test
    func readerErrorsAreStoreErrors() async throws {
        let store = try await store()
        await #expect {
            try await store.withReader { reader in _ = try reader.fetchAll(SaveShelf.self) }
        } throws: { error in
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SaveShelf.self) }
            return false
        }
        await #expect(throws: StoreError.self) { try await store.withReader { try $0.count(of: SaveShelf.self) } }
        await #expect(throws: StoreError.self) { try await store.withReader { try $0.fetch(SaveShelf.self, ids: [1]).count } }
    }

    @Test
    func readersSeeWhatTheTransactionSaved() async throws {
        let store = try await store()
        let seen = try await store.transaction { transaction in
            try transaction.save(ProtocolItem(id: 4, name: "d"))
            return try names(transaction)
        }
        #expect(seen == ["a", "b", "c", "d"])
    }

    @Test
    func eachWriteIsAllOrNothing() async throws {
        let store = try await store()
        func changeAndFail(_ writer: borrowing some StoreWriter & ~Copyable) throws(StoreError) {
            try writer.update(ProtocolItem.self, where: { $0.id == 1 }) { item in
                if item.id == 1 { item.id = 5 }
            }
        }
        try await store.transaction { transaction in
            try transaction.save(ProtocolNote(text: "before"))
            #expect(throws: StoreError.self) { try changeAndFail(transaction) }
            try transaction.save(ProtocolNote(text: "after"))
        }
        #expect(try await store.fetchAll(ProtocolItem.self).map(\.id) == [1, 2, 3])
        #expect(try await store.fetchAll(ProtocolNote.self).map(\.text) == ["before", "after"])
    }

    @Test
    func updatingWhatAQueryAsksFor() async throws {
        let store = try await store()
        let updated = try await store.transaction { transaction in
            try transaction.update(Query(ProtocolItem.self, sort: { $0.name.descending() }, limit: 2)) { $0.name = $0.name.uppercased() }
        }
        #expect(updated == 2)
        #expect(try await store.fetchAll(ProtocolItem.self).map(\.name) == ["a", "B", "C"])
    }

    @Test
    func theTypeCanBeInferred() async throws {
        let store = try await store()
        try await store.transaction { transaction in
            let item: ProtocolItem? = try transaction.fetch(id: 2)
            #expect(item?.name == "b")
            let items: Array<ProtocolItem> = try transaction.fetch(ProtocolItem.self, ids: [1])
            #expect(items.map(\.id) == [1])
            let first: ProtocolItem? = try transaction.first { $0.id.descending() }
            #expect(first?.id == 3)
            let all: Array<ProtocolItem> = try transaction.fetchAll()
            #expect(all.count == 3)
        }
    }

    @Test
    func typesOutsideTheSchemaThrow() async throws {
        let store = try await store()
        try await store.transaction { transaction in
            #expect(throws: StoreError.self) { try transaction.fetchAll(SaveShelf.self) }
            #expect(throws: StoreError.self) { try transaction.count(of: SaveShelf.self) }
            #expect(throws: StoreError.self) { try transaction.deleteAll(SaveShelf.self) }
        }
    }
}
