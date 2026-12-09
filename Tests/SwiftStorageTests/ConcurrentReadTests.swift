//
//  ConcurrentReadTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct ReadPair: Identifiable, Equatable {
    var id: Int
    var number: Int
    var tags = Array<String>()
}

@Suite(.temporaryFolder)
struct ConcurrentReadTests {

    private let folder: URL

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    private func store(_ count: Int = 10) async throws -> Store {
        let store = try Store(storing: ReadPair.self, location: .file(folder.appending(path: "store.db")))
        try await save(0, count: count, in: store)
        return store
    }

    /// Saves them all in one transaction, with the same number.
    private func save(_ number: Int, count: Int = 10, in store: Store) async throws {
        try await store.transaction { transaction in
            for id in 0 ..< count { try transaction.save(ReadPair(id: id, number: number, tags: ["\(number)"])) }
        }
    }

    /// Runs `body` while a transaction that has saved something, but isn't finished, keeps the store busy.
    nonisolated(nonsending) private func whileWriting(to store: Store, _ body: nonisolated(nonsending) () async throws -> Void) async throws {
        let started = DispatchSemaphore(value: 0)
        let finish = DispatchSemaphore(value: 0)
        let task = Task {
            try await store.transaction { transaction in
                try transaction.save(ReadPair(id: 0, number: 99), ReadPair(id: 100, number: 99))
                started.signal()
                // not forever, so that if reading does wait for it, the test fails instead of hanging
                #expect(finish.wait(timeout: .now() + 10) == .success)
                #expect(try transaction.fetch(ReadPair.self, id: 0)?.number == 99)
                #expect(try transaction.count(of: ReadPair.self) == 11)
            }
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                started.wait()
                continuation.resume()
            }
        }
        let result: Result<Void, any Error>
        do { result = .success(try await body()) } catch { result = .failure(error) }
        finish.signal()
        try await task.value
        try result.get()
    }

    @Test
    func readingWhileWriting() async throws {
        let store = try await store()
        try await whileWriting(to: store) {
            #expect(try await store.fetchAll(ReadPair.self).map(\.number) == Array(repeating: 0, count: 10))
            #expect(try await store.fetch(ReadPair.self) { $0.number == 99 }.isEmpty)
            #expect(try await store.fetch(ReadPair.self, id: 0)?.number == 0)
            #expect(try await store.fetch(ReadPair.self, id: 100) == nil)
            #expect(try await store.first(ReadPair.self)?.number == 0)
            #expect(try await store.count(of: ReadPair.self) == 10)
            #expect(try await store.exists(ReadPair.self) { $0.number == 99 } == false)
            var count = 0
            for try await _ in store.values(ReadPair.self) { count += 1 }
            #expect(count == 10)
        }
        #expect(try await store.count(of: ReadPair.self) == 11)
    }

    @Test @MainActor
    func observingWhileWriting() async throws {
        let store = try await store()
        var query: ObservedQuery<ReadPair>?
        try await whileWriting(to: store) {
            let pairs = store.observeAll(ReadPair.self)
            try await until { pairs.values.count == 10 }
            #expect(pairs.values.allSatisfy { $0.number == 0 })
            query = pairs
        }
        try await until { query?.values.count == 11 }
    }

    @Test
    func swiftFunctionsInFilters() async throws {
        let store = try await store()
        #expect(try await store.count(of: ReadPair.self) { $0.tags.contains { $0.count == 1 } } == 10)
        #expect(try await store.count(of: ReadPair.self) { $0.tags.contains { $0.lowercased() == "0" } } == 10)
    }

    @Test
    func savedValuesCanBeReadRightAway() async throws {
        let store = try await store()
        for number in 1 ... 200 {
            try await store.save(ReadPair(id: 0, number: number))
            #expect(try await store.fetch(ReadPair.self, id: 0)?.number == number)
        }
    }

    @Test
    func everyReadIsOfOneVersion() async throws {
        let store = try await store()
        try await withThrowingTaskGroup { group in
            group.addTask {
                for number in 1 ... 50 { try await save(number, in: store) }
            }
            for _ in 0 ..< 12 {
                group.addTask {
                    var last = 0
                    for _ in 0 ..< 40 {
                        let pairs = try await store.fetchAll(ReadPair.self)
                        let number = try #require(pairs.first).number
                        #expect(pairs.count == 10)
                        #expect(pairs.allSatisfy { $0.number == number && $0.tags == ["\(number)"] })
                        #expect(number >= last)
                        last = number
                    }
                }
            }
            try await group.waitForAll()
        }
        let readers = try #require(store.readers)
        #expect(readers.count <= 4)
        #expect(try await store.first(ReadPair.self)?.number == 50)
    }

    @Test @MainActor
    func observingUnderLoad() async throws {
        let store = try await store(200)
        // enough values that these use snapshots
        let queries = (0 ..< 5).map { _ in store.observeAll(ReadPair.self) }
        for number in 1 ... 40 {
            try await save(number, count: 200, in: store)
            for query in queries {
                let values = Array(query.values)
                #expect(Set(values.map(\.number)).count <= 1)
                #expect(query.error == nil)
            }
        }
        for query in queries { try await until { query.values.first?.number == 40 } }
    }

    // MARK: - The pool

    @Test
    func thePoolIsLimited() async throws {
        let store = try await store()
        let pool = ReaderPool(folder.appending(path: "store.db"), limit: 2)
        #expect(pool.count == 0)
        try await withThrowingTaskGroup { group in
            for _ in 0 ..< 20 {
                group.addTask {
                    try await pool.read { connection in _ = try connection.query("SELECT count(*) FROM Q_ReadPair") }
                }
            }
            try await group.waitForAll()
        }
        #expect((1 ... 2).contains(pool.count))
        withExtendedLifetime(store) { }
    }

    @Test
    func errorsDoNotUseUpThePool() async throws {
        let store = try await store()
        let pool = ReaderPool(folder.appending(path: "store.db"), limit: 1)
        for _ in 0 ..< 3 {
            await #expect(throws: SQLiteError.self) { try await pool.read { _ = try $0.query("nonsense") } }
        }
        #expect(try await pool.read { try $0.query("SELECT 1").count } == 1)
        #expect(pool.count == 1)

        let missing = ReaderPool(folder.appending(path: "missing.db"), limit: 1)
        await withTaskGroup { group in
            for _ in 0 ..< 5 {
                group.addTask { await #expect(throws: SQLiteError.self) { try await missing.read { _ in } } }
            }
        }
        #expect(missing.count == 0)
        withExtendedLifetime(store) { }
    }

    @Test
    func readersCannotWrite() async throws {
        let store = try await store()
        let readers = try #require(store.readers)
        await #expect(throws: SQLiteError.self) { try await readers.read { try $0.execute("DELETE FROM Q_ReadPair") } }
        #expect(try await store.count(of: ReadPair.self) == 10)
    }

    @Test
    func inMemoryStoresHaveOneConnection() async throws {
        let store = try Store(storing: ReadPair.self, location: .memory)
        #expect(store.readers == nil)
        try await store.save(ReadPair(id: 1, number: 1))
        #expect(try await store.count(of: ReadPair.self) == 1)
    }
}
