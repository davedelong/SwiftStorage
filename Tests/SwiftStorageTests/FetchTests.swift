//
//  FetchTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Testing
@testable import SwiftStorage

private struct Player: Identifiable, Equatable {
    var id: Int
    var name: String
    var isActive = true
}
private struct Entry { var number: Int }

struct FetchTests {

    private let ann = Player(id: 1, name: "Ann")
    private let bob = Player(id: 2, name: "Bob", isActive: false)
    private let cat = Player(id: 3, name: "Cat")

    private func store() async throws -> Store {
        let store = try Store(storing: Player.self, Entry.self, location: .memory)
        try await store.save(ann, bob, cat)
        return store
    }

    private func ids(_ fetch: Fetch<Player>, in store: Store) async throws -> Array<Int> {
        try await store.fetch(fetch).map(\.id)
    }

    @Test
    func initializers() async throws {
        let store = try await store()
        #expect(try await ids(Fetch(), in: store) == [1, 2, 3])
        #expect(try await ids(Fetch(Player.self), in: store) == [1, 2, 3])
        #expect(try await ids(Fetch { $0.name.descending() }, in: store) == [3, 2, 1])
        #expect(try await ids(Fetch { $0.isActive }, in: store) == [1, 3])
        #expect(try await ids(Fetch { $0.id > 1 }, in: store) == [2, 3])
        #expect(try await ids(Fetch(limit: 1, offset: 1), in: store) == [2])
        #expect(try await ids(Fetch(sort: { $0.isActive.ascending(); $0.name.descending() }, limit: 2) { $0.id > 0 }, in: store) == [2, 3])
        #expect(try await ids(Fetch(sort: { $0.name.descending() }, offset: 1, where: { $0.isActive }), in: store) == [1])
        #expect(try await ids(Fetch(matching: Filter { $0.id < 3 }, sort: Sort.sorts { [$0.id.descending()] }, limit: 1), in: store) == [2])
    }

    @Test
    func defaults() {
        let fetch = Fetch(Player.self)
        #expect(fetch.sort.isEmpty)
        #expect(fetch.limit == nil)
        #expect(fetch.offset == 0)
    }

    @Test
    func limitsMustBePositive() async {
        await #expect(processExitsWith: .failure) { _ = Fetch(Player.self, limit: 0) }
        await #expect(processExitsWith: .failure) { _ = Fetch(Player.self, limit: -1) }
        await #expect(processExitsWith: .failure) {
            var fetch = Fetch(Player.self, limit: 1)
            fetch.limit = 0
        }
        await #expect(processExitsWith: .failure) {
            let store = try Store(storing: Player.self, location: .memory)
            _ = try await store.fetchAll(Player.self, limit: 0)
        }
        await #expect(processExitsWith: .failure) { @MainActor in
            let store = try Store(storing: Player.self, location: .memory)
            let players = store.observeAll(Player.self)
            players.limit = 0
        }
        // and these are fine
        await #expect(processExitsWith: .success) {
            var fetch = Fetch(Player.self, limit: 1)
            fetch.limit = nil
            fetch.limit = 2
        }
    }

    @Test
    func offsetsCannotBeNegative() async {
        await #expect(processExitsWith: .failure) { _ = Fetch(Player.self, offset: -1) }
        await #expect(processExitsWith: .failure) {
            var fetch = Fetch(Player.self)
            fetch.offset = -1
        }
    }

    @Test
    func changes() async throws {
        let store = try await store()
        let original = Fetch<Player> { $0.id > 1 }
        var fetch = original
        fetch.setSort { $0.name.descending() }
        #expect(try await ids(fetch, in: store) == [3, 2])
        fetch.limit = 1
        #expect(try await ids(fetch, in: store) == [3])
        fetch.offset = 1
        #expect(try await ids(fetch, in: store) == [2])
        fetch.limit = nil
        fetch.offset = 0
        fetch.setFilter { $0.isActive }
        #expect(try await ids(fetch, in: store) == [3, 1])
        fetch.setFilter { $0.name == "Bob" }
        #expect(try await ids(fetch, in: store) == [2])
        fetch.filter = Filter(and: [])
        fetch.sort = []
        #expect(try await ids(fetch, in: store) == [1, 2, 3])
        #expect(try await ids(original, in: store) == [2, 3])
    }

    @Test
    func first() async throws {
        let store = try await store()
        #expect(try await store.first(Fetch(Player.self)) == ann)
        #expect(try await store.first(Fetch(Player.self, sort: { $0.name.descending() }, limit: 2)) == cat)
        #expect(try await store.first(Fetch(Player.self, offset: 1) { $0.isActive }) == cat)
        #expect(try await store.first(Fetch(Player.self, offset: 3)) == nil)
    }

    @Test(arguments: [nil, 1, 2, 3, 10], [0, 1, 2, 3, 10])
    func countAndExists(limit: Int?, offset: Int) async throws {
        let store = try await store()
        let fetches = [
            Fetch<Player>(sort: { $0.name.ascending() }, limit: limit, offset: offset),
            Fetch<Player>(limit: limit, offset: offset) { $0.isActive },
            Fetch<Player>(limit: limit, offset: offset) { $0.id > 5 },
        ]
        for fetch in fetches {
            let count = try await store.fetch(fetch).count
            #expect(try await store.count(fetch) == count)
            #expect(try await store.exists(fetch) == (count > 0))
        }
    }

    @Test
    func deleting() async throws {
        let store = try await store()
        #expect(try await store.deleteAll(Fetch(Player.self, sort: { $0.name.descending() }, limit: 1)) == 1)
        #expect(try await store.fetchAll(Player.self) == [ann, bob])
        #expect(try await store.deleteAll(Fetch(Player.self, offset: 1)) == 1)
        #expect(try await store.fetchAll(Player.self) == [ann])

        for number in 1 ... 4 { try await store.save(Entry(number: number)) }
        #expect(try await store.deleteAll(Fetch(Entry.self, sort: { $0.number.descending() }, limit: 2)) == 2)
        #expect(try await store.fetchAll(Entry.self).map(\.number) == [1, 2])
    }

    @Test
    func typesOutsideTheSchema() async throws {
        struct Unstored { var x = 1 }
        let store = try await store()
        await #expect(throws: StoreError.self) { try await store.fetch(Fetch(Unstored.self)).count }
        await #expect(throws: StoreError.self) { try await store.count(Fetch(Unstored.self)) }
        await #expect(throws: StoreError.self) { try await store.deleteAll(Fetch(Unstored.self)) }
    }
}
