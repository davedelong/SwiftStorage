//
//  StoreQueryTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct QueryOwner: Identifiable, Equatable {
    let id: Int
    var name: String
    /// Can't be deleted while its owner is stored.
    var car: QueryCar
    var spare: QueryCar? = nil
    var rentals = Array<QueryCar>()
    var address = FixAddress()
}

struct QueryCar: Identifiable, Equatable {
    let id: String
    var wheels = 4
}

/// Its id can only be read on the main actor, as in a module whose code is on the main actor by default.
struct QueryNote: @MainActor Identifiable, Equatable {
    @MainActor var id: Int { number }
    var number: Int
    var text: String
}

struct QueryEntry: Equatable {
    var text: String
    var isDone = false
    var note: String? = nil
    var place: FixAddress? = nil
}

struct QueryLog: Identifiable, Equatable {
    let id: Int
    var pinned: QueryEntry? = nil
    var entries = Array<QueryEntry>()
    var byName = Dictionary<String, QueryEntry>()
}

/// Counting, finding one, and deleting what a filter matches.
struct StoreQueryTests {

    private func code(_ error: StoreError) -> String { String("\(error)".prefix { $0 != "(" }) }

    private func expectNotInSchema(_ body: () async throws(StoreError) -> Void, sourceLocation: SourceLocation = #_sourceLocation) async {
        do throws(StoreError) {
            try await body()
            Issue.record("expected an error", sourceLocation: sourceLocation)
        } catch {
            #expect(code(error) == "typeNotPartOfSchema", sourceLocation: sourceLocation)
        }
    }

    // MARK: - Count

    @Test
    func count() async throws {
        let store = try await Fix.store()
        #expect(try await store.count(of: FixPerson.self) == 4)
        #expect(try await store.count(of: FixPerson.self) { $0.age >= 18 } == 3)
        #expect(try await store.count(of: FixPerson.self) { $0.isActive } == 2)
        #expect(try await store.count(of: FixPerson.self) { $0.age > 1000 } == 0)
        let p = Projection<FixPerson, FixPerson>()
        #expect(try await store.count(matching: p.age == 17 || p.age == 18) == 2)
        // a type that's only stored as part of another
        #expect(try await store.count(of: FixPet.self) == 3)
    }

    @Test
    func joinsDoNotRepeatValues() async throws {
        let store = try await Fix.store()
        #expect(try await store.count(of: FixPerson.self) { $0.address.city != "" && $0.pet.name != "x" && $0.scores["math"] != 1 && $0.pets.last.age != 0 } == 4)
        #expect(try await store.count(of: FixPerson.self) { $0.pets.contains { $0.age > 1 } } == 2)
    }

    @Test
    func countOfAnEmptyStore() async throws {
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        #expect(try await store.count(of: FixPerson.self) == 0)
        #expect(try await store.count(of: FixPerson.self) { $0.age > 0 } == 0)
    }

    // MARK: - Exists

    @Test
    func exists() async throws {
        let store = try await Fix.store()
        #expect(try await store.exists(FixPerson.self))
        #expect(try await store.exists(FixPerson.self) { $0.name == "Ann" })
        #expect(try await store.exists(FixPerson.self) { $0.name == "Zed" } == false)
        #expect(try await store.exists(FixPerson.self) { $0.isActive })
        let p = Projection<FixPerson, FixPerson>()
        #expect(try await store.exists(matching: p.age == 1) == false)
    }

    @Test
    func existsInAnEmptyStore() async throws {
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        #expect(try await store.exists(FixPerson.self) == false)
        #expect(try await store.exists(FixPerson.self) { _ in Filter(and: []) } == false)
    }

    // MARK: - First

    @Test
    func first() async throws {
        let store = try await Fix.store()
        #expect(try await store.first(FixPerson.self) == Fix.ann)
        #expect(try await store.first(FixPerson.self) { $0.age.descending() } == Fix.josé)
        #expect(try await store.first(FixPerson.self, where: { $0.age < 20 }) == Fix.ben)
        #expect(try await store.first(FixPerson.self, where: { $0.isActive }) == Fix.ann)
        #expect(try await store.first(FixPerson.self, sort: { $0.age.descending() }, where: { $0.age < 20 }) == Fix.family)
        #expect(try await store.first(FixPerson.self, sort: { $0.age.descending() }, where: { $0.isActive }) == Fix.josé)
        #expect(try await store.first(FixPerson.self, where: { $0.age > 1000 }) == nil)
        let p = Projection<FixPerson, FixPerson>()
        #expect(try await store.first(matching: p.age < 20, sort: [p.age.descending()]) == Fix.family)
    }

    @Test
    func aTrailingClosureIsTheFilterOrTheSort() async throws {
        // whichever it returns
        let store = try await Fix.store()
        #expect(try await store.first(FixPerson.self) { $0.name == "ben" } == Fix.ben)
        #expect(try await store.first(FixPerson.self) { $0.name.descending() } == Fix.family)
    }

    @Test
    func firstOfAnEmptyStore() async throws {
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        #expect(try await store.first(FixPerson.self) == nil)
    }

    // MARK: - Delete

    private func owners() async throws -> Store {
        let store = try Store(schema: try Schema(QueryOwner.self), location: .memory)
        let cars = ["a", "b", "c", "d"].map { QueryCar(id: $0) }
        try await store.save(QueryOwner(id: 1, name: "Al", car: cars[0], spare: cars[3], rentals: [cars[2], cars[3]], address: FixAddress(city: "Rome")),
                             QueryOwner(id: 2, name: "Bo", car: cars[1], address: FixAddress(city: "Oslo")),
                             QueryCar(id: "bike", wheels: 2))
        return store
    }

    @Test
    func deletesWhatMatches() async throws {
        let store = try await Fix.store()
        #expect(try await store.delete(FixPerson.self) { $0.age < 20 } == 2)
        #expect(try await store.fetchAll(FixPerson.self).map(\.name) == ["Ann", "José"])
        #expect(try await store.delete(FixPerson.self) { $0.age < 20 } == 0)
        #expect(try await store.count(of: FixPerson.self) == 2)
    }

    @Test
    func deletesByProperty() async throws {
        let store = try await Fix.store()
        #expect(try await store.delete(FixPerson.self) { $0.isActive } == 2)
        #expect(try await store.fetchAll(FixPerson.self).map(\.name) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func deletesWithAFilterBuiltAheadOfTime() async throws {
        let store = try await Fix.store()
        let p = Projection<FixPerson, FixPerson>()
        #expect(try await store.delete(matching: p.name == "Ann") == 1)
        #expect(try await store.delete(FixPerson.self, matching: Filter(and: [])) == 3)
        #expect(try await store.exists(FixPerson.self) == false)
    }

    @Test
    func theCountCanBeIgnored() async throws {
        let store = try await Fix.store()
        try await store.delete(FixPerson.self) { $0.name == "Ann" }
        #expect(try await store.count(of: FixPerson.self) == 3)
    }

    @Test
    func anythingAFilterCanDo() async throws {
        let store = try await Fix.store()
        #expect(try await store.delete(FixPerson.self) { $0.address.city == "Boston" || $0.pets.contains { $0.name == "Tom" } } == 2)
        #expect(try await store.fetchAll(FixPerson.self).map(\.name) == ["ben", "👨‍👩‍👧"])
        // nothing has these pets anymore
        #expect(try await store.delete(FixPet.self) { $0.referrers(\FixPerson.pets).isEmpty } == 3)
    }

    @Test
    func collectionsLoseDeletedValues() async throws {
        let store = try await Fix.store()
        try await store.delete(FixPerson.self) { $0.name == "Ann" }
        #expect(try await store.first(FixPerson.self, where: { $0.name == "José" })?.friends.map(\.name) == ["ben"])

        let owners = try await owners()
        #expect(try await owners.delete(QueryCar.self) { $0.id == "d" } == 1)
        let al = try await owners.first(QueryOwner.self, where: { $0.name == "Al" })
        #expect(al?.spare == nil)
        #expect(al?.rentals.map(\.id) == ["c"])
    }

    @Test
    func valuesItHoldsAreDeleted() async throws {
        let store = try await owners()
        #expect(try await store.count(of: FixAddress.self) == 2)
        try await store.delete(QueryOwner.self) { $0.name == "Al" }
        #expect(try await store.fetchAll(FixAddress.self).map(\.city) == ["Oslo"])
        // but not Identifiable ones
        #expect(try await store.count(of: QueryCar.self) == 5)
    }

    @Test
    func aRequiredValueIsNotDeleted() async throws {
        let store = try await owners()
        do {
            try await store.delete(QueryCar.self) { $0.wheels > 0 }
            Issue.record("expected an error")
        } catch {
            #expect(code(error) == "cannotDelete")
        }
        // not even the ones that could have been
        #expect(try await store.count(of: QueryCar.self) == 5)
        #expect(try await store.count(of: QueryOwner.self) == 2)

        #expect(try await store.delete(QueryCar.self) { $0.wheels == 2 } == 1)
        try await store.delete(QueryOwner.self) { $0.name == "Al" }
        #expect(try await store.delete(QueryCar.self) { $0.id != "b" } == 3)
    }

    @Test
    func manyValues() async throws {
        // more than fit in one statement's parameters
        let store = try Store(schema: try Schema(QueryCar.self), location: .memory)
        for start in stride(from: 0, to: 35_000, by: 5_000) {
            _ = try await store.rows("INSERT INTO Q_QueryCar (id, wheels) WITH RECURSIVE n(i) AS (SELECT \(start) UNION ALL SELECT i + 1 FROM n WHERE i < \(start + 4_999)) SELECT 'car' || i, i FROM n")
        }
        #expect(try await store.delete(QueryCar.self) { $0.wheels >= 10 } == 34_990)
        #expect(try await store.count(of: QueryCar.self) == 10)
    }

    @Test
    func aBadFilterDeletesNothing() async throws {
        let store = try await Fix.store()
        do {
            try await store.delete(FixPerson.self) { $0.hashName == "x" || $0.age > 0 }
            Issue.record("expected an error")
        } catch {
            #expect(code(error) == "unknownKeyPath")
        }
        #expect(try await store.count(of: FixPerson.self) == 4)
    }

    // MARK: - Delete all

    private func entries() async throws -> Store {
        let store = try Store(schema: try Schema(QueryEntry.self), location: .memory)
        try await store.save(QueryEntry(text: "a"), QueryEntry(text: "b", isDone: true), QueryEntry(text: "b", note: "x", place: FixAddress(city: "Rome")))
        return store
    }

    @Test
    func deletesEveryValue() async throws {
        let store = try await entries()
        #expect(try await store.deleteAll(QueryEntry.self) == 3)
        #expect(try await store.fetchAll(QueryEntry.self).isEmpty)
        // along with what they held
        #expect(try await store.exists(FixAddress.self) == false)
        #expect(try await store.deleteAll(QueryEntry.self) == 0)
        // and the store still works
        try await store.save(QueryEntry(text: "c"))
        #expect(try await store.fetchAll(QueryEntry.self) == [QueryEntry(text: "c")])
    }

    @Test
    func deletesEveryValueThatMatches() async throws {
        let store = try await entries()
        #expect(try await store.deleteAll(QueryEntry.self) { $0.text == "b" && $0.note == nil } == 1)
        #expect(try await store.deleteAll(QueryEntry.self) { $0.place.city == "Rome" } == 1)
        #expect(try await store.deleteAll(QueryEntry.self) { $0.text == "z" } == 0)
        #expect(try await store.fetchAll(QueryEntry.self) == [QueryEntry(text: "a")])
    }

    @Test
    func deletesAllByPropertyOrWithAFilter() async throws {
        let store = try await entries()
        #expect(try await store.deleteAll(QueryEntry.self) { $0.isDone } == 1)
        let entry = Projection<QueryEntry, QueryEntry>()
        #expect(try await store.deleteAll(matching: entry.text == "a") == 1)
        try await store.deleteAll(QueryEntry.self, matching: entry.text == "b")
        #expect(try await store.count(of: QueryEntry.self) == 0)
    }

    @Test
    func deletesEveryCopyOfAValue() async throws {
        let store = try Store(schema: try Schema(QueryEntry.self), location: .memory)
        let full = QueryEntry(text: "a", note: "x", place: FixAddress(city: "Rome"))
        try await store.save(QueryEntry(text: "a"), full, QueryEntry(text: "a"))
        #expect(try await store.deleteAll(QueryEntry.self) { $0 == QueryEntry(text: "a") } == 2)
        #expect(try await store.fetchAll(QueryEntry.self) == [full])
        #expect(try await store.deleteAll(QueryEntry.self) { $0 == full } == 1)
        #expect(try await store.count(of: QueryEntry.self) == 0)
    }

    @Test
    func ownersLoseDeletedValues() async throws {
        let store = try Store(schema: try Schema(QueryLog.self), location: .memory)
        let (a, b, c) = (QueryEntry(text: "a"), QueryEntry(text: "b"), QueryEntry(text: "c"))
        try await store.save(QueryLog(id: 1, pinned: b, entries: [a, b, c], byName: ["x": a, "y": b]), QueryLog(id: 2, pinned: a))
        #expect(try await store.deleteAll(QueryEntry.self) { $0.text == "b" } == 3)
        #expect(try await store.fetchAll(QueryLog.self) == [QueryLog(id: 1, entries: [a, c], byName: ["x": a]), QueryLog(id: 2, pinned: a)])
        #expect(try await store.deleteAll(QueryEntry.self) == 4)
        #expect(try await store.fetchAll(QueryLog.self) == [QueryLog(id: 1), QueryLog(id: 2)])
    }

    @Test
    func aRequiredValueIsNotDeletedWithTheRest() async throws {
        let store = try await owners()
        do {
            try await store.deleteAll(FixAddress.self)
            Issue.record("expected an error")
        } catch {
            #expect(code(error) == "cannotDelete")
        }
        #expect(try await store.fetchAll(QueryOwner.self).map(\.address.city) == ["Rome", "Oslo"])

        // one that's stored on its own can be
        try await store.save(FixAddress(city: "Bern"))
        #expect(try await store.deleteAll(FixAddress.self) { $0.referrers(\QueryOwner.address).isEmpty } == 1)
        #expect(try await store.count(of: FixAddress.self) == 2)
    }

    @Test
    func identifiableValuesCanBeDeletedToo() async throws {
        let store = try await owners()
        #expect(try await store.deleteAll(QueryOwner.self) == 2)
        #expect(try await store.deleteAll(QueryCar.self) { $0.wheels == 4 } == 4)
        #expect(try await store.fetchAll(QueryCar.self).map(\.id) == ["bike"])
    }

    // MARK: - All of them

    @Test
    func typesMustBeStored() async throws {
        let store = try await Fix.store()
        await expectNotInSchema { () throws(StoreError) in _ = try await store.count(of: QueryCar.self) }
        await expectNotInSchema { () throws(StoreError) in _ = try await store.exists(QueryCar.self) { $0.wheels == 4 } }
        await expectNotInSchema { () throws(StoreError) in _ = try await store.first(QueryCar.self) }
        await expectNotInSchema { () throws(StoreError) in _ = try await store.delete(QueryCar.self) { $0.wheels == 4 } }
        await expectNotInSchema { () throws(StoreError) in _ = try await store.deleteAll(QueryEntry.self) }
        await expectNotInSchema { () throws(StoreError) in _ = try await store.deleteAll(QueryEntry.self) { $0.isDone } }
        await expectNotInSchema { () throws(StoreError) in _ = try await store.deleteAll(Int.self) }
    }

    @MainActor
    private final class Model {
        var name = "Ann"
        func count(_ store: Store) async throws -> Array<Int> {
            let first = try await store.first(FixPerson.self, where: { $0.name == name })
            let count = try await store.count(of: FixPerson.self) { $0.name == name }
            let exists = try await store.exists(FixPerson.self) { $0.name == name }
            let deleted = try await store.delete(FixPerson.self) { $0.name == name }
            let deletedAll = try await store.deleteAll(FixPerson.self) { $0.name == name }
            return [first?.id ?? 0, count, exists ? 1 : 0, deleted, deletedAll]
        }
    }

    @MainActor
    @Test
    func closuresCanUseMainActorState() async throws {
        #expect(try await Model().count(try await Fix.store()) == [1, 1, 1, 1, 0])
    }

    @MainActor
    @Test
    func conformancesCanBeIsolatedToTheMainActor() async throws {
        let store = try Store(schema: try Schema(QueryNote.self), location: .memory)
        try await store.save(QueryNote(number: 1, text: "a"), QueryNote(number: 2, text: "b"), QueryNote(number: 3, text: "c"))
        let note = Projection<QueryNote, QueryNote>()
        #expect(try await store.delete(QueryNote.self) { $0.text == "a" } == 1)
        #expect(try await store.delete(matching: note.text == "b") == 1)
        #expect(try await store.fetchAll(QueryNote.self).map(\.text) == ["c"])
    }
}

extension FixPerson {
    fileprivate var hashName: String { name }
}
