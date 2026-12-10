//
//  QueryTests.swift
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

struct QueryTests {

    private let ann = Player(id: 1, name: "Ann")
    private let bob = Player(id: 2, name: "Bob", isActive: false)
    private let cat = Player(id: 3, name: "Cat")

    private func store() async throws -> Store {
        let store = try Store(storing: Player.self, Entry.self, location: .memory)
        try await store.save(ann, bob, cat)
        return store
    }

    private func ids(_ query: Query<Player>, in store: Store) async throws -> Array<Int> {
        try await store.fetch(query).map(\.id)
    }

    @Test
    func initializers() async throws {
        let store = try await store()
        #expect(try await ids(Query(), in: store) == [1, 2, 3])
        #expect(try await ids(Query(Player.self), in: store) == [1, 2, 3])
        #expect(try await ids(Query { $0.name.descending() }, in: store) == [3, 2, 1])
        #expect(try await ids(Query { $0.isActive }, in: store) == [1, 3])
        #expect(try await ids(Query { $0.id > 1 }, in: store) == [2, 3])
        #expect(try await ids(Query(limit: 1, offset: 1), in: store) == [2])
        #expect(try await ids(Query(sort: { $0.isActive.ascending(); $0.name.descending() }, limit: 2) { $0.id > 0 }, in: store) == [2, 3])
        #expect(try await ids(Query(sort: { $0.name.descending() }, offset: 1, where: { $0.isActive }), in: store) == [1])
        #expect(try await ids(Query(matching: Filter { $0.id < 3 }, sort: Sort.sorts { [$0.id.descending()] }, limit: 1), in: store) == [2])
    }

    @Test
    func defaults() {
        let query = Query(Player.self)
        #expect(query.sort.isEmpty)
        #expect(query.limit == nil)
        #expect(query.offset == 0)
    }

    @Test
    func limitsMustBePositive() async {
        await #expect(processExitsWith: .failure) { _ = Query(Player.self, limit: 0) }
        await #expect(processExitsWith: .failure) { _ = Query(Player.self, limit: -1) }
        await #expect(processExitsWith: .failure) {
            var query = Query(Player.self, limit: 1)
            query.limit = 0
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
            var query = Query(Player.self, limit: 1)
            query.limit = nil
            query.limit = 2
        }
    }

    @Test
    func offsetsCannotBeNegative() async {
        await #expect(processExitsWith: .failure) { _ = Query(Player.self, offset: -1) }
        await #expect(processExitsWith: .failure) {
            var query = Query(Player.self)
            query.offset = -1
        }
    }

    @Test
    func changes() async throws {
        let store = try await store()
        let original = Query<Player> { $0.id > 1 }
        var query = original
        query.setSort { $0.name.descending() }
        #expect(try await ids(query, in: store) == [3, 2])
        query.limit = 1
        #expect(try await ids(query, in: store) == [3])
        query.offset = 1
        #expect(try await ids(query, in: store) == [2])
        query.limit = nil
        query.offset = 0
        query.setFilter { $0.isActive }
        #expect(try await ids(query, in: store) == [3, 1])
        query.setFilter { $0.name == "Bob" }
        #expect(try await ids(query, in: store) == [2])
        query.filter = Filter(and: [])
        query.sort = []
        #expect(try await ids(query, in: store) == [1, 2, 3])
        #expect(try await ids(original, in: store) == [2, 3])
    }

    @Test
    func first() async throws {
        let store = try await store()
        #expect(try await store.first(Query(Player.self)) == ann)
        #expect(try await store.first(Query(Player.self, sort: { $0.name.descending() }, limit: 2)) == cat)
        #expect(try await store.first(Query(Player.self, offset: 1) { $0.isActive }) == cat)
        #expect(try await store.first(Query(Player.self, offset: 3)) == nil)
    }

    @Test(arguments: [nil, 1, 2, 3, 10], [0, 1, 2, 3, 10])
    func countAndExists(limit: Int?, offset: Int) async throws {
        let store = try await store()
        let queries = [
            Query<Player>(sort: { $0.name.ascending() }, limit: limit, offset: offset),
            Query<Player>(limit: limit, offset: offset) { $0.isActive },
            Query<Player>(limit: limit, offset: offset) { $0.id > 5 },
        ]
        for query in queries {
            let count = try await store.fetch(query).count
            #expect(try await store.count(query) == count)
            #expect(try await store.exists(query) == (count > 0))
        }
    }

    @Test
    func deleting() async throws {
        let store = try await store()
        #expect(try await store.deleteAll(Query(Player.self, sort: { $0.name.descending() }, limit: 1)) == 1)
        #expect(try await store.fetchAll(Player.self) == [ann, bob])
        #expect(try await store.deleteAll(Query(Player.self, offset: 1)) == 1)
        #expect(try await store.fetchAll(Player.self) == [ann])

        for number in 1 ... 4 { try await store.save(Entry(number: number)) }
        #expect(try await store.deleteAll(Query(Entry.self, sort: { $0.number.descending() }, limit: 2)) == 2)
        #expect(try await store.fetchAll(Entry.self).map(\.number) == [1, 2])
    }

    @Test
    func typesOutsideTheSchema() async throws {
        struct Unstored { var x = 1 }
        let store = try await store()
        await #expect(throws: StoreError.self) { try await store.fetch(Query(Unstored.self)).count }
        await #expect(throws: StoreError.self) { try await store.count(Query(Unstored.self)) }
        await #expect(throws: StoreError.self) { try await store.deleteAll(Query(Unstored.self)) }
    }
}
