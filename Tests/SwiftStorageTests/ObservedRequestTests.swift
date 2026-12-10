//
//  ObservedRequestTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Observation
import Synchronization
import Testing
@testable import SwiftStorage

/// Something a request builds, which can't be compared.
struct RequestNames { var names: Array<String> }

private struct RequestFailure: Error, Equatable { var number = 0 }

/// What merging can use: state that isn't Sendable, and belongs to the main actor.
@MainActor
private final class MergeLog {
    var count = 0
}

@MainActor
struct ObservedRequestTests {

    private let ann = LivePerson(id: 1, name: "Ann")
    private let bob = LivePerson(id: 2, name: "Bob", isActive: false)
    private let cat = LivePerson(id: 3, name: "Cat")

    private func store() async throws -> Store {
        let store = try Store(storing: LiveBook.self, LiveOther.self, location: .memory)
        try await store.save(cat, ann, bob)
        return store
    }

    // MARK: - Values

    @Test
    func valuesArriveLater() async throws {
        let store = try await store()
        let names = store.observe { reader in RequestNames(names: try reader.fetchAll(LivePerson.self).map(\.name)) }
        #expect(names.value == nil)
        #expect(names.isLoaded == false)
        #expect(names.error == nil)

        try await store.settle()
        #expect(names.value?.names == ["Ann", "Bob", "Cat"])
        #expect(names.isLoaded)
        #expect(names.error == nil)
    }

    @Test
    func severalFetchesAtOnce() async throws {
        let store = try await store()
        try await store.save(LiveBook(id: 1, author: ann), LiveOther(id: 9))
        let summary = store.observe { reader in
            "\(try reader.count(of: LivePerson.self)) \(try reader.fetchAll(LiveBook.self).map(\.author.name)) \(try reader.exists(LiveOther.self))"
        }
        try await store.settle()
        #expect(summary.value == "3 [\"Ann\"] true")
    }

    @Test
    func updatesAfterChanges() async throws {
        let store = try await store()
        let active = store.observe { reader in try reader.fetch(LivePerson.self) { $0.isActive }.map(\.name) }
        try await store.settle()
        #expect(active.value == ["Ann", "Cat"])

        try await store.save(LivePerson(id: 2, name: "Bob"))
        try await store.settle()
        #expect(active.value == ["Ann", "Bob", "Cat"])

        try await store.delete(ann)
        try await store.settle()
        #expect(active.value == ["Bob", "Cat"])
    }

    @Test
    func optionalValues() async throws {
        let store = try await store()
        let person = store.observe { try $0.fetch(LivePerson.self, id: 4) }
        try await store.settle()
        #expect(person.isLoaded)
        #expect(person.value == .some(nil))

        try await store.save(LivePerson(id: 4, name: "Dee"))
        try await store.settle()
        #expect(person.value??.name == "Dee")
    }

    // MARK: - What it waits for

    @Test
    func onlyChangesToWhatItFetchedRunItAgain() async throws {
        let store = try await store()
        let count = store.observe { try $0.count(of: LivePerson.self) }
        try await store.settle()
        #expect(try await store.wakesQueries(saving: LiveOther(id: 1)) == false)
        #expect(try await store.wakesQueries(saving: LivePerson(id: 4, name: "Dee")))
        try await store.settle()
        #expect(count.value == 4)
    }

    @Test
    func whatItFetchesCanDependOnWhatItFound() async throws {
        let store = try await store()
        let others = store.observe { reader -> Int in
            // it only reads LiveOther once there's a Zed
            guard try reader.exists(LivePerson.self, where: { $0.name == "Zed" }) else { return -1 }
            return try reader.count(of: LiveOther.self)
        }
        try await store.settle()
        #expect(others.value == -1)
        #expect(try await store.wakesQueries(saving: LiveOther(id: 1)) == false)

        try await store.save(LivePerson(id: 9, name: "Zed"))
        try await store.settle()
        #expect(others.value == 1)
        #expect(try await store.wakesQueries(saving: LiveOther(id: 2)))
        try await store.settle()
        #expect(others.value == 2)

        try await store.delete(LivePerson(id: 9, name: "Zed"))
        try await store.settle()
        #expect(others.value == -1)
        #expect(try await store.wakesQueries(saving: LiveOther(id: 3)) == false)
    }

    @Test
    func valuesItHoldsAreWatchedToo() async throws {
        let store = try await store()
        try await store.save(LiveBook(id: 1, author: ann, tags: ["a"]))
        let tags = store.observe { try $0.fetchAll(LiveBook.self).flatMap(\.tags) }
        try await store.settle()
        #expect(tags.value == ["a"])

        try await store.save(LiveBook(id: 1, author: ann, tags: ["a", "b"]))
        try await store.settle()
        #expect(tags.value == ["a", "b"])
    }

    // MARK: - Publishing

    @Test
    func equalValuesAreNotPublished() async throws {
        let store = try await store()
        let count = store.observe { try $0.count(of: LivePerson.self) { $0.isActive } }
        try await store.settle()
        #expect(count.value == 2)

        let changes = ChangeCounter()
        changes.track { _ = count.value }
        // it runs again, but finds the same number
        #expect(try await store.wakesQueries(saving: LivePerson(id: 4, name: "Dee", isActive: false)))
        try await store.settle()
        #expect(changes.count == 0)

        try await store.save(LivePerson(id: 5, name: "Eve"))
        try await store.settle()
        #expect(changes.count == 1)
        #expect(count.value == 3)
    }

    @Test
    func valuesThatCannotBeComparedArePublished() async throws {
        let store = try await store()
        let names = store.observe { RequestNames(names: try $0.fetch(LivePerson.self) { $0.isActive }.map(\.name)) }
        try await store.settle()

        let changes = ChangeCounter()
        changes.track { _ = names.value }
        try await store.save(LivePerson(id: 4, name: "Dee", isActive: false))
        try await until { changes.count == 1 }
        #expect(names.value?.names == ["Ann", "Cat"])
    }

    // MARK: - Fetches and merging

    @Test
    func mergingFetches() async throws {
        let store = try await store()
        try await store.save(LiveBook(id: 1, author: ann), LiveOther(id: 7))
        let merged = store.observe(Fetch(LivePerson.self) { $0.isActive }, Fetch(LiveBook.self), Fetch(LiveOther.self)) { people, books, others in
            "\(people.map(\.name)) \(books.map(\.id)) \(others.map(\.id))"
        }
        try await store.settle()
        #expect(merged.value == "[\"Ann\", \"Cat\"] [1] [7]")

        try await store.save(LiveOther(id: 8))
        try await store.settle()
        #expect(merged.value == "[\"Ann\", \"Cat\"] [1] [7, 8]")
    }

    @Test
    func oneFetch() async throws {
        let store = try await store()
        let names = store.observe(Fetch(LivePerson.self, sort: { $0.name.descending() })) { $0.map(\.name) }
        try await store.settle()
        #expect(names.value == ["Cat", "Bob", "Ann"])
    }

    @Test
    func mergingIsOnTheOwnersActor() async throws {
        let store = try await store()
        let log = MergeLog()
        let merged = store.observe(Fetch(LivePerson.self), Fetch(LiveOther.self)) { people, others in
            MainActor.assertIsolated()
            log.count += 1
            return people.count + others.count
        }
        try await store.settle()
        #expect(merged.value == 3)
        #expect(log.count == 1)
    }

    @Test
    func unchangedRowsAreNotMerged() async throws {
        let store = try await store()
        let log = MergeLog()
        let merged = store.observe(Fetch(LivePerson.self) { $0.isActive }, Fetch(LiveOther.self)) { people, _ in
            log.count += 1
            return RequestNames(names: people.map(\.name))
        }
        try await store.settle()
        #expect(log.count == 1)

        let changes = ChangeCounter()
        changes.track { _ = merged.value }
        // runs again, but finds the same rows
        #expect(try await store.wakesQueries(saving: LivePerson(id: 2, name: "Bo", isActive: false)))
        try await store.settle()
        #expect(try await store.wakesQueries(saving: LivePerson(id: 4, name: "Dee", isActive: false)))
        try await store.settle()
        #expect(log.count == 1)
        #expect(changes.count == 0)

        // a change to any of them merges them again
        try await store.save(LiveOther(id: 1))
        try await store.settle()
        #expect(log.count == 2)
        #expect(changes.count == 1)
    }

    @Test
    func fetchesOnlyWaitForWhatTheyRead() async throws {
        let store = try await store()
        let count = store.observe(Fetch(LiveOther.self), Fetch(LiveOther.self) { $0.id > 3 }) { $0.count + $1.count }
        try await store.settle()
        #expect(count.value == 0)
        #expect(try await store.wakesQueries(saving: LivePerson(id: 4, name: "Dee")) == false)
        #expect(try await store.wakesQueries(saving: LiveOther(id: 4)))
    }

    @Test
    func mergingValuesThatAreNotSendable() async throws {
        let store = try Store(storing: LiveUnsendable.self, LiveOther.self, location: .memory)
        try await store.save(LiveUnsendable(id: 1))
        let merged = store.observe(Fetch(LiveUnsendable.self), Fetch(LiveOther.self)) { values, _ in values }
        try await store.settle()
        #expect(merged.value?.map(\.id) == [1])
        let built = store.observe { try $0.fetchAll(LiveUnsendable.self) }
        try await store.settle(2)
        #expect(built.value?.map(\.id) == [1])
    }

    // MARK: - Changing the request

    @Test
    func changingTheRequest() async throws {
        let store = try await store()
        let names = store.observe { try $0.fetch(LivePerson.self) { $0.isActive }.map(\.name) }
        try await store.settle()
        #expect(names.value == ["Ann", "Cat"])

        names.setRequest { try $0.fetch(LivePerson.self) { $0.isActive == false }.map(\.name) }
        // the old value stays until there's a new one
        #expect(names.value == ["Ann", "Cat"])
        try await store.settle()
        #expect(names.value == ["Bob"])

        // and it waits for what the new request reads
        names.setRequest { reader in try reader.fetchAll(LiveOther.self).map { "\($0.id)" } }
        try await store.settle()
        #expect(names.value == [])
        #expect(try await store.wakesQueries(saving: LivePerson(id: 4, name: "Dee")) == false)
        try await store.save(LiveOther(id: 5))
        try await store.settle()
        #expect(names.value == ["5"])
    }

    @Test
    func changingToFetches() async throws {
        let store = try await store()
        let count = store.observe { try $0.count(of: LivePerson.self) }
        try await store.settle()
        #expect(count.value == 3)

        count.setRequest(Fetch(LivePerson.self) { $0.isActive }, Fetch(LiveOther.self)) { $0.count + $1.count }
        try await store.settle()
        #expect(count.value == 2)
        try await store.save(LiveOther(id: 1))
        try await store.settle()
        #expect(count.value == 3)
    }

    @Test
    func onlyTheLastRequestMatters() async throws {
        let store = try await store()
        let value = store.observe { _ in 0 }
        for n in 1 ... 20 { value.setRequest { try $0.count(of: LivePerson.self) + n } }
        try await store.settle()
        #expect(value.value == 23)
    }

    // MARK: - Errors

    @Test
    func errorsKeepTheOldValue() async throws {
        let store = try await store()
        let names = store.observe { reader -> Array<String> in
            let people = try reader.fetchAll(LivePerson.self)
            if people.contains(where: { $0.name == "Bad" }) { throw RequestFailure(number: 4) }
            return people.map(\.name)
        }
        try await store.settle()
        #expect(names.value == ["Ann", "Bob", "Cat"])

        try await store.save(LivePerson(id: 4, name: "Bad"))
        try await until { names.error != nil }
        guard case .unknown(let error)? = names.error else { Issue.record("It didn't fail"); return }
        #expect(error as? RequestFailure == RequestFailure(number: 4))
        #expect(names.value == ["Ann", "Bob", "Cat"])

        // it still waits for what it read before it failed
        try await store.delete(LivePerson(id: 4, name: "Bad"))
        try await store.settle()
        #expect(names.error == nil)
        #expect(names.value == ["Ann", "Bob", "Cat"])
    }

    @Test
    func errorsBeforeTheFirstValue() async throws {
        let store = try await store()
        let shelves = store.observe { try $0.fetchAll(SaveShelf.self).count }
        try await until { shelves.error != nil }
        #expect(shelves.isLoaded == false)
        #expect(shelves.value == nil)
        guard case .typeNotPartOfSchema? = shelves.error else { Issue.record("It's the wrong error"); return }
    }

    @Test
    func failingBeforeFetchingAnythingStops() async throws {
        let store = try await store()
        let failing = store.observe { _ -> Int in throw RequestFailure() }
        try await until { failing.error != nil }
        // nothing that changes could make it work
        try await store.settle(0)
    }

    @Test
    func fetchErrors() async throws {
        let store = try await store()
        let merged = store.observe(Fetch(LivePerson.self), Fetch(SaveShelf.self)) { $0.count + $1.count }
        try await until { merged.error != nil }
        #expect(merged.isLoaded == false)
    }

    // MARK: - Lifetime

    @Test
    func stopsWhenDeallocated() async throws {
        let store = try await store()
        var count: ObservedRequest<Int>? = store.observe { try $0.count(of: LivePerson.self) }
        var merged: ObservedRequest<Int>? = store.observe(Fetch(LivePerson.self)) { $0.count }
        weak let weakCount = count
        weak let weakMerged = merged
        try await store.settle(2)

        count = nil
        merged = nil
        #expect(weakCount == nil)
        #expect(weakMerged == nil)
        try await store.settle(0)
    }

    @Test
    func canBeDeallocatedBeforeItLoads() async throws {
        let store = try await store()
        for _ in 0 ..< 100 { _ = store.observe { try $0.count(of: LivePerson.self) } }
        try await store.settle(0)
    }

    private actor Owner {
        private var names: ObservedRequest<Array<String>>?
        private var unsendable: ObservedRequest<Array<LiveUnsendable>>?

        func start(_ store: Store) {
            names = store.observe { try $0.fetchAll(LivePerson.self).map(\.name) }
            unsendable = store.observe(Fetch(LiveUnsendable.self)) { $0 }
        }

        var latest: Array<String> { names?.value ?? [] }
        var unsendableIDs: Array<Int> { unsendable?.value?.map(\.id) ?? [] }
    }

    @Test
    func otherActors() async throws {
        let store = try Store(storing: LivePerson.self, LiveUnsendable.self, location: .memory)
        try await store.save(ann, LiveUnsendable(id: 3))
        let owner = Owner()
        await owner.start(store)
        try await store.settle(2)
        #expect(await owner.latest == ["Ann"])
        #expect(await owner.unsendableIDs == [3])

        try await store.save(bob)
        try await store.settle(2)
        #expect(await owner.latest == ["Ann", "Bob"])
    }

    @Test
    func doesNotKeepItsActorAlive() async throws {
        let store = try Store(storing: LivePerson.self, LiveUnsendable.self, location: .memory)
        var owner: Owner? = Owner()
        await owner?.start(store)
        weak let weakOwner = owner
        try await store.settle(2)
        owner = nil
        try await until { weakOwner == nil }
        try await store.settle(0)
    }
}

// MARK: - Other processes

/// What a store in another process would do to a file, as in `SharedChangesTests`.
@MainActor
private final class OtherProcess {

    let schema: SwiftStorage.Schema
    let connection: Connection
    let notice: ChangeNotice

    init(_ url: URL, like store: Store) async throws {
        self.schema = await store.schema
        self.connection = try Connection(location: .file(url))
        connection.sharedChanges = try SharedChanges(tables: Set(schema.storedTables.map(\.tableName)), executor: connection)
        self.notice = ChangeNotice(try #require(await store.requestNoticeName))
        notice.listen { }
    }

    func save(_ values: Any...) throws {
        try connection.transaction { _ in try StoreOperations(schema: schema, executor: connection).save(values) }
        notice.post()
    }

    func execute(_ sql: String) throws {
        try connection.execute(sql)
        notice.post()
    }
}

extension Store {
    fileprivate var requestNoticeName: String? { connection.file?.noticeName }
}

@Suite(.temporaryFolder) @MainActor
struct ObservedRequestSharingTests {

    private let folder: URL
    private var file: URL { folder.appending(path: "store.db") }

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    @Test
    func otherProcessesChanges() async throws {
        let store = try Store(storing: SharedPerson.self, SharedNote.self, location: .file(file))
        try await store.save(SharedPerson(id: 1))
        let other = try await OtherProcess(file, like: store)
        let names = store.observe { try $0.fetchAll(SharedPerson.self).map(\.name) }
        let merged = store.observe(Fetch(SharedPerson.self), Fetch(SharedNote.self)) { "\($0.count) \($1.count)" }
        try await until { names.value == ["name"] && merged.value == "1 0" }

        try other.save(SharedPerson(id: 2, name: "two"))
        try await until { names.value == ["name", "two"] && merged.value == "2 0" }
        try other.save(SharedNote(id: 1))
        try await until { merged.value == "2 1" }
        try other.execute("DELETE FROM Q_SharedPerson WHERE id = 1")
        try await until { names.value == ["two"] && merged.value == "1 1" }
        #expect(names.error == nil)
        #expect(merged.error == nil)
    }

    @Test
    func readersOfTheFile() async throws {
        let store = try Store(storing: SharedPerson.self, SharedNote.self, location: .file(file))
        #expect(store.readers != nil)
        let count = store.observe { try $0.count(of: SharedPerson.self) }
        try await store.settle()
        #expect(count.value == 0)
        try await store.save(SharedPerson(id: 1))
        try await store.settle()
        #expect(count.value == 1)
    }
}
