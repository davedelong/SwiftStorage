//
//  LiveBatchTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct LiveCrowd: Identifiable {
    var id: Int
    var people: Array<LivePerson>
}

extension Store {
    fileprivate func configure(batchSize: Int, delay: Duration) {
        liveOptions.withLock { $0 = LiveOptions(batchSize: batchSize, oldResultsDelay: delay) }
    }

    fileprivate var pinCount: Int { snapshots.reader?.pinCount ?? 0 }

    /// Copies as much of the write-ahead log into the database as possible, and returns how many pages couldn't be.
    fileprivate func checkpoint(_ mode: String = "PASSIVE") throws -> Int64 {
        // some modes would wait for every snapshot to be let go of
        _ = try rows("PRAGMA busy_timeout = 0")
        defer { _ = try? rows("PRAGMA busy_timeout = 5000") }
        let row = try rows("PRAGMA wal_checkpoint(\(mode))")[0]
        guard case .integer(let total) = row[1], case .integer(let copied) = row[2] else { return -1 }
        return total - copied
    }
}

extension ObservedValues {
    fileprivate var loadedBatches: Set<Int> { results.rows.loadedBatches }
    fileprivate var isPinned: Bool { results.rows.isPinned }
}

@Suite(.temporaryFolder) @MainActor
struct LiveBatchTests {

    private let folder: URL
    private var file: URL { folder.appending(path: "store.db") }

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    private func people(_ count: Int, name: String = "old", number: Int = 0) -> Array<LivePerson> {
        (0 ..< count).map { LivePerson(id: $0, name: "\(name) \($0)", number: number) }
    }

    /// Loads 5 people at a time, and by default doesn't load the rest of old results.
    private func store(people count: Int = 12, delay: Duration = .seconds(1000), location: Store.Location? = nil) async throws -> Store {
        let store = try Store(storing: LiveBook.self, LiveOther.self, LiveCrowd.self, location: location ?? .file(file))
        await store.configure(batchSize: 5, delay: delay)
        try await save(people(count), in: store)
        return store
    }

    /// Saves them all at once.
    private func save(_ people: Array<LivePerson>, in store: Store) async throws {
        try await store.save(LiveCrowd(id: 1, people: people))
    }

    // MARK: - Batches

    @Test
    func valuesLoadInBatches() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = people.values
        #expect(values.count == 12)
        #expect(values.loadedBatches == [])

        #expect(values[7].name == "old 7")
        #expect(values.loadedBatches == [1])
        #expect(values[5].name == "old 5")
        #expect(values[9].name == "old 9")
        #expect(values.loadedBatches == [1])
        #expect(values.last?.name == "old 11")
        #expect(values.loadedBatches == [1, 2])
        #expect(values.isPinned)
        #expect(await store.pinCount == 1)

        // nothing left to load
        #expect(values[0].name == "old 0")
        #expect(values.isPinned == false)
        #expect(await store.pinCount == 0)
        #expect(values.map(\.id) == Array(0 ..< 12))
    }

    @Test(arguments: [0, 1, 4, 5, 6, 10, 11])
    func everySize(_ count: Int) async throws {
        let store = try await store(people: count)
        let people = store.observeAll(LivePerson.self) { $0.id.descending() }
        try await store.settle()
        #expect(people.values.count == count)
        #expect(people.values.isPinned == (count > 5))
        #expect(people.values.map(\.id) == (0 ..< count).reversed())
        #expect(people.values.isPinned == false)
    }

    @Test
    func referencedValuesAreLoaded() async throws {
        let store = try await store(people: 1)
        for id in 0 ..< 12 { try await store.save(LiveBook(id: id, author: LivePerson(id: id % 3, name: "author"), tags: ["\(id)"])) }
        let books = store.observeAll(LiveBook.self)
        try await store.settle()
        #expect(books.values.loadedBatches == [])
        #expect(books.values[6].author.id == 0)
        #expect(books.values[7].author.id == 1)
        #expect(books.values[8].tags == ["8"])
    }

    @Test
    func inMemoryStoresLoadEverything() async throws {
        let store = try await store(location: .memory)
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = people.values
        #expect(values.isPinned == false)

        try await store.deleteAll(LivePerson.self)
        try await store.settle()
        #expect(values.map(\.id) == Array(0 ..< 12))
    }

    @Test
    func storesThatHaveNotWrittenAnything() async throws {
        do {
            let store = try await store()
            try await store.execute("PRAGMA user_version = 42")
        }
        var reopened: Store?
        try await until {
            reopened = try? Store(storing: LiveBook.self, LiveOther.self, LiveCrowd.self, location: .file(file))
            return reopened != nil
        }
        let store = try #require(reopened)
        await store.configure(batchSize: 5, delay: .seconds(1000))

        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        #expect(people.values.isPinned)
        #expect(people.values.map(\.id) == Array(0 ..< 12))
        #expect(try await store.rows("PRAGMA user_version") == [[.integer(42)]])
    }

    // MARK: - Snapshots

    @Test
    func rowsChangedOrDeletedBeforeTheyLoad() async throws {
        let store = try await store()
        let query = store.observeAll(LivePerson.self)
        try await store.settle()
        let old = query.values
        // what nobody's seen doesn't count as a difference
        #expect(old[0].name == "old 0")

        try await save(people(6, name: "new"), in: store)
        try await store.deleteAll(LivePerson.self) { $0.id >= 6 }
        try await store.settle()
        #expect(query.values.map(\.name) == (0 ..< 6).map { "new \($0)" })
        #expect(old.loadedBatches == [0])
        #expect(old.map(\.name) == (0 ..< 12).map { "old \($0)" })
    }

    @Test(arguments: ["PASSIVE", "FULL", "RESTART", "TRUNCATE"])
    func checkpoints(_ mode: String) async throws {
        let store = try await store()
        let query = store.observeAll(LivePerson.self)
        try await store.settle()
        // whatever's in the log so far can be checkpointed
        _ = try? await store.checkpoint(mode)
        let old = query.values
        #expect(old[0].name == "old 0")

        for number in 1 ... 3 {
            try await save(people(12, name: "new \(number)"), in: store)
            _ = try? await store.checkpoint(mode)
            try await store.settle()
            _ = query.values[0]
        }
        #expect(query.values[6].name == "new 3 6")
        #expect(old.map(\.name) == (0 ..< 12).map { "old \($0)" })
    }

    @Test
    func severalOldResults() async throws {
        let store = try await store()
        let query = store.observeAll(LivePerson.self)
        try await store.settle()
        _ = query.values[0]
        var old = [query.values]
        for number in 1 ... 4 {
            try await save(people(12, name: "\(number)"), in: store)
            try await store.settle()
            _ = query.values[0]
            old.append(query.values)
            _ = try await store.checkpoint()
        }
        #expect(await store.pinCount == 5)

        // let go of the oldest, one in the middle, and the newest
        old.remove(at: 4)
        old.remove(at: 2)
        old.remove(at: 0)
        #expect(await store.pinCount == 3)
        for _ in 0 ..< 2 {
            try await store.save(LiveOther(id: 1))
            _ = try await store.checkpoint()
        }
        #expect(old[0].map(\.name) == (0 ..< 12).map { "1 \($0)" })
        _ = try await store.checkpoint()
        #expect(old[1].map(\.name) == (0 ..< 12).map { "3 \($0)" })
        #expect(query.values.map(\.name) == (0 ..< 12).map { "4 \($0)" })
        #expect(await store.pinCount == 0)
    }

    @Test
    func unrelatedChangesDoNotHoldBackTheLog() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = people.values
        for id in 0 ..< 20 { try await store.save(LiveOther(id: id)) }
        #expect(await store.pinCount == 1)
        #expect(try await store.checkpoint() == 0)

        #expect(people.values.isCurrent && values.isCurrent)
        #expect(values.map(\.id) == Array(0 ..< 12))
    }

    @Test
    func oldResultsStayAtTheirSnapshot() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        var old: ObservedValues<LivePerson>? = people.values
        try await store.deleteAll(LivePerson.self)
        try await store.settle()

        for id in 0 ..< 20 { try await store.save(LiveOther(id: id)) }
        #expect(try await store.checkpoint() > 0)
        #expect(old?.isPinned == true)

        old = nil
        #expect(await store.pinCount == 0)
        #expect(try await store.checkpoint() == 0)
    }

    @Test
    func changesByOtherProcesses() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()

        let old = people.values

        // another connection is just like another process
        let other = try Connection(location: .file(file))
        try other.execute("DELETE FROM Q_LivePerson WHERE id > 3")
        try await store.save(LiveOther(id: 1))
        try other.execute("DELETE FROM Q_LivePerson WHERE id > 2")
        try await store.save(LiveOther(id: 2))
        _ = try await store.checkpoint()

        // it can still load what it found, whatever happens to it
        #expect(old.map(\.id) == Array(0 ..< 12))
        try await until { people.values.map(\.id) == [0, 1, 2] }
    }

    // MARK: - Old results

    @Test
    func replacedResultsLetGoOfTheirSnapshot() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        for number in 1 ... 5 {
            try await store.settle()
            #expect(people.values.isPinned)
            #expect(await store.pinCount == 1)
            try await save(self.people(12, number: number), in: store)
        }
    }

    @Test
    func deallocatedQueriesLetGoOfTheirSnapshot() async throws {
        let store = try await store()
        var people: ObservedQuery<LivePerson>? = store.observeAll(LivePerson.self)
        try await store.settle()
        #expect(people?.values.isPinned == true)
        people = nil
        #expect(await store.pinCount == 0)
    }

    @Test
    func keptResultsAreLoadedEventually() async throws {
        let store = try await store(delay: .milliseconds(50))
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        let old = people.values
        #expect(old[6].name == "old 6")
        try await save(self.people(12, name: "new"), in: store)
        try await store.settle()

        try await until { old.isPinned == false }
        #expect(old.loadedBatches == [0, 1, 2])
        // the new results aren't, except to compare them
        #expect(await store.pinCount == 1)
        #expect(people.values.loadedBatches == [1])
        _ = try await store.checkpoint("TRUNCATE")
        #expect(old.map(\.name) == (0 ..< 12).map { "old \($0)" })
    }

    @Test
    func keptResultsOfADeallocatedQueryAreLoadedEventually() async throws {
        let store = try await store(delay: .milliseconds(50))
        var people: ObservedQuery<LivePerson>? = store.observeAll(LivePerson.self)
        try await store.settle()
        let old = try #require(people?.values)
        people = nil
        try await store.deleteAll(LivePerson.self)

        try await until { old.isPinned == false }
        #expect(await store.pinCount == 0)
        #expect(old.map(\.name) == (0 ..< 12).map { "old \($0)" })
    }

    @Test
    func keptResultsOutliveTheStore() async throws {
        var store: Store? = try await store()
        weak let weakStore = store
        var people: ObservedQuery<LivePerson>? = store?.observeAll(LivePerson.self)
        try await store?.settle()
        let old = try #require(people?.values)
        people = nil
        store = nil
        try await until { weakStore == nil }

        #expect(old.isCurrent == false)
        #expect(old.loadedBatches == [])
        #expect(old.map(\.name) == (0 ..< 12).map { "old \($0)" })
    }

    // MARK: - Identical results

    @Test
    func onlyLoadedBatchesAreCompared() async throws {
        let store = try await store()
        let query = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = query.values
        #expect(values[0].name == "old 0")

        // in a batch that isn't loaded
        try await store.save(LivePerson(id: 7, name: "new 7"))
        try await store.settle()
        #expect(values.isCurrent)
        #expect(values.loadedBatches == [0])
        #expect(values[7].name == "new 7")

        try await store.save(LivePerson(id: 11, name: "new 11"))
        try await store.settle()
        #expect(values.isCurrent)
        try await store.save(LivePerson(id: 8, name: "new 8"))
        try await store.settle()
        #expect(values.isCurrent == false)
        #expect(query.values[8].name == "new 8")
    }

    @Test
    func identicalResultsMoveToTheLatestSnapshot() async throws {
        let store = try await store()
        let query = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = query.values
        _ = values[0]

        for id in 0 ..< 10 {
            try await store.save(LivePerson(id: 11, name: "new \(id)"))
            try await store.settle()
            // which the snapshot should keep up with too
            try await store.save(LiveOther(id: id))
        }
        #expect(values.isCurrent)
        #expect(await store.pinCount == 1)
        #expect(try await store.checkpoint() == 0)
        #expect(values[11].name == "new 9")
    }

    @Test
    func identicalResultsThatAreAllLoaded() async throws {
        let store = try await store()
        let query = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = query.values
        #expect(values.map(\.name) == (0 ..< 12).map { "old \($0)" })
        #expect(values.isPinned == false)

        try await save(people(12), in: store)
        try await store.settle()
        #expect(values.isCurrent)
        #expect(await store.pinCount == 0)

        try await store.delete(LivePerson.self) { $0.id == 11 }
        try await store.settle()
        #expect(values.isCurrent == false)
        #expect(query.values.count == 11)
    }

    // MARK: - All at once

    @Test
    func loadingDuringSaves() async throws {
        let store = try await store(people: 40, delay: .milliseconds(5))
        _ = try await store.rows("PRAGMA wal_autocheckpoint = 4")
        let queries = [store.observeAll(LivePerson.self), store.observeAll(LivePerson.self, limit: 30), store.observe(LivePerson.self) { $0.id > 3 }]
        try await store.settle(3)

        let everyone = (1 ... 60).map { people(40, number: $0) }
        let saving = Task.detached {
            for (number, people) in everyone.enumerated() {
                try await store.save(LiveCrowd(id: 1, people: people))
                for id in 0 ..< 3 { try await store.save(LiveOther(id: number * 3 + id)) }
            }
        }
        var isDone = false
        Task { _ = await saving.result; isDone = true }

        var kept = Array<ObservedValues<LivePerson>>()
        while isDone == false {
            for query in queries {
                let values = query.values
                // everyone is saved together, so they all have the same number if they're from the same version
                #expect(Set(values.shuffled().map(\.number)).count == 1)
                kept.append(values)
                _ = query.values.randomElement()
                try await Task.sleep(for: .microseconds(300))
            }
            if kept.count > 20 { kept.removeFirst(10) }
        }
        try await saving.value
        try await store.settle(3)
        for query in queries { #expect(Set(query.values.map(\.number)) == [60]) }
        for values in kept { #expect(Set(values.map(\.number)).count == 1) }
        #expect(queries.map(\.values.count) == [40, 30, 36])
    }
}
