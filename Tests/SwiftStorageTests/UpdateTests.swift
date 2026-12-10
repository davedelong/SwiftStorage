//
//  UpdateTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization
import Testing
@testable import SwiftStorage

struct UpdateNote: Equatable { var text: String }

struct UpdatePerson: Identifiable, Equatable {
    var id: Int
    var name: String
    var age = 0
    var isActive = false
    var tags: Set<String> = []
    var notes: Array<UpdateNote> = []
}

struct UpdateBook: Identifiable, Equatable {
    var id: Int
    var title: String
    var author: UpdatePerson
}

struct UpdateNode: Identifiable, Equatable {
    var id: Int
    var count = 0
    var children = Array<UpdateNode>()
}

struct UpdateComputedID: Identifiable {
    var name: String
    var id: String { name }
}

@MainActor
struct UpdateIsolated: @MainActor Identifiable { let id: Int; var count = 0 }

extension Store {
    /// How many commits have changed something.
    var changeVersion: Int { notifier.version }
}

private struct UpdateFailure: Error { }

struct UpdateTests {

    private let people = [UpdatePerson(id: 1, name: "Ann", age: 10), UpdatePerson(id: 2, name: "Bob", age: 20, isActive: true),
                          UpdatePerson(id: 3, name: "Cat", age: 30, isActive: true)]

    private func store() async throws -> Store {
        let store = try Store(storing: UpdateBook.self, UpdateNode.self, location: .memory)
        for person in people { try await store.save(person) }
        return store
    }

    // MARK: - Which values

    @Test
    func updatesMatchingValues() async throws {
        let store = try await store()
        #expect(try await store.update(UpdatePerson.self, where: { $0.age >= 20 }) { $0.name += "!" } == 2)
        #expect(try await store.fetchAll(UpdatePerson.self).map(\.name) == ["Ann", "Bob!", "Cat!"])
    }

    @Test
    func updatesValuesWhoseBoolIsTrue() async throws {
        let store = try await store()
        #expect(try await store.update(UpdatePerson.self, where: { $0.isActive }) { $0.isActive = false } == 2)
        #expect(try await store.exists(UpdatePerson.self) { $0.isActive } == false)
    }

    @Test
    func updatesValuesMatchingAFilter() async throws {
        let store = try await store()
        let filter = Filter<UpdatePerson> { $0.name == "Bob" }
        #expect(try await store.update(matching: filter) { $0.age = 99 } == 1)
        #expect(try await store.fetchAll(UpdatePerson.self).map(\.age) == [10, 99, 30])
    }

    @Test
    func noMatches() async throws {
        let store = try await store()
        #expect(try await store.update(UpdatePerson.self, where: { $0.age > 100 }) { $0.name = "?" } == 0)
        #expect(try await store.fetchAll(UpdatePerson.self) == people)
    }

    @Test
    func valuesThatStartToMatchAreNotUpdated() async throws {
        let store = try await store()
        // each change makes the next value match, if it were to look again
        #expect(try await store.update(UpdatePerson.self, where: { $0.age < 15 }) { $0.age += 1 } == 1)
        #expect(try await store.fetchAll(UpdatePerson.self).map(\.age) == [11, 20, 30])
    }

    @Test
    func manyValues() async throws {
        let store = try Store(storing: UpdatePerson.self, location: .memory)
        let many = (0 ..< 1234).map { UpdatePerson(id: $0, name: "\($0)") }
        for person in many { try await store.save(person) }
        #expect(try await store.update(UpdatePerson.self, where: { $0.id >= 0 }) { $0.age = $0.id * 2 } == 1234)
        #expect(try await store.fetchAll(UpdatePerson.self).allSatisfy { $0.age == $0.id * 2 })
    }

    // MARK: - What changes

    @Test
    func collectionsAndNestedValues() async throws {
        let store = try await store()
        try await store.update(UpdatePerson.self, where: { $0.id == 1 }) {
            $0.tags = ["a", "b"]
            $0.notes = [UpdateNote(text: "x"), UpdateNote(text: "y")]
        }
        try await store.update(UpdatePerson.self, where: { $0.tags.contains("a") }) {
            $0.tags.remove("a")
            $0.notes.removeFirst()
        }
        let ann = try #require(try await store.fetch(UpdatePerson.self, id: 1))
        #expect(ann.tags == ["b"])
        #expect(ann.notes == [UpdateNote(text: "y")])
        #expect(try await store.count(of: UpdateNote.self) == 1)
    }

    @Test
    func heldValuesAreSavedToo() async throws {
        let store = try await store()
        try await store.save(UpdateBook(id: 1, title: "A", author: people[0]))
        try await store.update(UpdateBook.self, where: { $0.title == "A" }) { $0.author.name = "Anne" }
        #expect(try await store.fetch(UpdatePerson.self, id: 1)?.name == "Anne")
    }

    @Test
    func changesToSharedValuesAreAllKept() async throws {
        let store = try await store()
        for id in 1 ... 3 { try await store.save(UpdateBook(id: id, title: "\(id)", author: people[0])) }
        // only one of the books changes their author
        try await store.update(UpdateBook.self, where: { $0.id > 0 }) {
            $0.title += "!"
            if $0.id == 2 { $0.author.name = "Anne" }
        }
        #expect(try await store.fetchAll(UpdateBook.self).map(\.title) == ["1!", "2!", "3!"])
        #expect(try await store.fetch(UpdatePerson.self, id: 1)?.name == "Anne")

        // and they all add to the same value
        try await store.update(UpdateBook.self, where: { $0.id > 0 }) { $0.author.age += 1 }
        #expect(try await store.fetch(UpdatePerson.self, id: 1)?.age == 13)
    }

    @Test(arguments: [false, true])
    func matchingValuesThatHoldEachOther(_ parentFirst: Bool) async throws {
        let store = try await store()
        let (parent, child) = parentFirst ? (1, 2) : (2, 1)
        try await store.save(UpdateNode(id: parent, children: [UpdateNode(id: child)]))
        #expect(try await store.update(UpdateNode.self, where: { $0.id > 0 }) { $0.count += 1 } == 2)
        #expect(try await store.fetchAll(UpdateNode.self).map(\.count) == [1, 1])
    }

    // MARK: - Failing

    @Test
    func errorsUndoEverything() async throws {
        let store = try await store()
        await #expect {
            try await store.update(UpdatePerson.self, where: { $0.id > 0 }) {
                if $0.id == 3 { throw UpdateFailure() }
                $0.name = "?"
            }
        } throws: { error in
            if case .unknown(let error)? = error as? StoreError { return error is UpdateFailure }
            return false
        }
        #expect(try await store.fetchAll(UpdatePerson.self) == people)
    }

    @Test
    func errorsUndoValuesUpdatedInTurn() async throws {
        let store = try await store()
        try await store.save(UpdateNode(id: 1, children: [UpdateNode(id: 2)]))
        await #expect(throws: StoreError.self) {
            try await store.update(UpdateNode.self, where: { $0.id > 0 }) {
                if $0.id == 2 { throw UpdateFailure() }
                $0.count = 5
            }
        }
        #expect(try await store.fetchAll(UpdateNode.self).map(\.count) == [0, 0])
    }

    @Test
    func idsCannotChange() async throws {
        let store = try await store()
        await #expect { try await store.update(UpdatePerson.self, where: { $0.id > 0 }) { $0.id = $0.id == 2 ? 50 : $0.id; $0.name = "?" } } throws: { error in
            if case .cannotUpdate(let type, _)? = error as? StoreError { return isEqual(type, UpdatePerson.self) }
            return false
        }
        #expect(try await store.fetchAll(UpdatePerson.self) == people)
    }

    @Test
    func computedIDsCantChange() async throws {
        let store = try Store(storing: UpdateComputedID.self, location: .memory)
        try await store.save(UpdateComputedID(name: "a"))
        await #expect { try await store.update(UpdateComputedID.self, where: { $0.name == "a" }) { $0.name = "b" } } throws: { error in
            if case .cannotUpdate(let type, _)? = error as? StoreError { return isEqual(type, UpdateComputedID.self) }
            return false
        }
    }

    @Test
    func typesOutsideTheSchema() async throws {
        let store = try await store()
        await #expect { try await store.update(SavePerson.self, where: { $0.id == "a" }) { _ in } } throws: { error in
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SavePerson.self) }
            return false
        }
    }

    // MARK: - Isolation

    @MainActor @Test
    func fromAnActor() async throws {
        let store = try Store(storing: UpdateIsolated.self, UpdatePerson.self, location: .memory)
        try await store.save(UpdateIsolated(id: 1), UpdatePerson(id: 1, name: "Ann"))
        let name = "Anne"
        try await store.update(UpdatePerson.self, where: { $0.id == 1 }) { $0.name = name }
        #expect(try await store.fetch(UpdatePerson.self, id: 1)?.name == "Anne")

        try await store.update(UpdateIsolated.self, where: { $0.id == 1 }) { $0.count = 4 }
        #expect(try await store.fetch(UpdateIsolated.self, id: 1)?.count == 4)
    }

    @Test
    func queriesUpdateOnce() async throws {
        let store = try await store()
        let before = await store.changeVersion
        try await store.update(UpdatePerson.self, where: { $0.id > 0 }) { $0.age += 1 }
        #expect(await store.changeVersion == before + 1)
    }
}
