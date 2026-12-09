//
//  FetchByIDTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization
import Testing
@testable import SwiftStorage

enum ByIDCode: String { case one, two }

struct ByIDUUID: Identifiable, Equatable { let id: UUID; var name: String }
struct ByIDCoded: Identifiable, Equatable { let id: ByIDCode; var name: String }
struct ByIDUnsigned: Identifiable, Equatable { let id: UInt64 }

@MainActor
struct ByIDIsolated: @MainActor Identifiable { let id: Int }

struct FetchByIDTests {

    private let ada = SavePerson(id: "ada", name: "Ada", nickname: nil)
    private let bob = SavePerson(id: "bob", name: "Bob", nickname: "B")
    private let cat = SavePerson(id: "cat", name: "Cat", nickname: nil)

    private func store() async throws -> Store {
        let store = try Store(storing: SavePerson.self, location: .memory)
        try await store.save(ada, bob, cat)
        return store
    }

    // MARK: - One id

    @Test
    func fetchesTheValueWithAnID() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, id: "bob") == bob)
    }

    @Test
    func missingIDsAreNil() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, id: "dee") == nil)
        try await store.delete(bob)
        #expect(try await store.fetch(SavePerson.self, id: "bob") == nil)
    }

    @Test
    func typeCanBeInferred() async throws {
        let store = try await store()
        let person: SavePerson? = try await store.fetch(id: "ada")
        let people: Array<SavePerson> = try await store.fetch(ids: ["cat", "ada"])
        #expect(person == ada)
        #expect(people == [cat, ada])
    }

    @Test
    func idsAreCaseSensitive() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, id: "ADA") == nil)
    }

    @Test
    func everythingTheValueHoldsIsFetched() async throws {
        let author = Author(id: "ada", name: "Ada")
        let book = Book(id: 7, title: "Engines", author: author, editor: nil, tags: ["math"], chapters: [Chapter(title: "One")],
                        ratings: ["ada": 5], reviewers: [author])
        let store = try Store(storing: Book.self, location: .memory)
        try await store.save(book)
        let fetched = try #require(try await store.fetch(Book.self, id: 7))
        #expect(fetched.title == "Engines")
        #expect(fetched.author.name == "Ada")
        #expect(fetched.tags == ["math"])
        #expect(fetched.chapters.map(\.title) == ["One"])
        // values that were only saved as part of another one can be fetched too
        #expect(try await store.fetch(Author.self, id: "ada")?.name == "Ada")
    }

    @Test
    func idsOfOtherTypes() async throws {
        let store = try Store(storing: ByIDUUID.self, ByIDCoded.self, ByIDUnsigned.self, location: .memory)
        let uuid = ByIDUUID(id: UUID(), name: "u")
        let coded = ByIDCoded(id: .two, name: "c")
        let unsigned = ByIDUnsigned(id: .max)
        try await store.save(uuid, coded, unsigned)
        #expect(try await store.fetch(ByIDUUID.self, id: uuid.id) == uuid)
        #expect(try await store.fetch(ByIDUUID.self, id: UUID()) == nil)
        #expect(try await store.fetch(ByIDCoded.self, id: .two) == coded)
        #expect(try await store.fetch(ByIDCoded.self, id: .one) == nil)
        #expect(try await store.fetch(ByIDUnsigned.self, id: .max) == unsigned)
    }

    @MainActor @Test
    func isolatedConformances() async throws {
        let store = try Store(storing: ByIDIsolated.self, location: .memory)
        try await store.save(ByIDIsolated(id: 3))
        #expect(try await store.fetch(ByIDIsolated.self, id: 3)?.id == 3)
        #expect(try await store.fetch(ByIDIsolated.self, ids: [1, 3]).map(\.id) == [3])
    }

    // MARK: - Several ids

    @Test
    func valuesAreInTheOrderOfTheirIDs() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, ids: ["cat", "ada", "bob"]) == [cat, ada, bob])
    }

    @Test
    func missingIDsAreSkipped() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, ids: ["x", "cat", "y", "ada"]) == [cat, ada])
        #expect(try await store.fetch(SavePerson.self, ids: ["x"]).isEmpty)
    }

    @Test
    func repeatedIDsAreFetchedOnce() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, ids: ["bob", "ada", "bob", "ada"]) == [bob, ada])
    }

    @Test
    func noIDs() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, ids: []).isEmpty)
    }

    @Test
    func anySequenceOfIDs() async throws {
        let store = try await store()
        #expect(try await store.fetch(SavePerson.self, ids: ["cat": 1].keys) == [cat])
        #expect(Set(try await store.fetch(SavePerson.self, ids: Set(["cat", "ada"])).map(\.id)) == ["cat", "ada"])
    }

    @Test
    func valuesThatHoldEachOther() async throws {
        let leaf = SaveNode(id: 2, children: [], links: [:])
        let root = SaveNode(id: 1, children: [leaf], links: ["x": leaf])
        let store = try Store(storing: SaveNode.self, location: .memory)
        try await store.save(root)
        #expect(try await store.fetch(SaveNode.self, ids: [2, 1, 3]) == [leaf, root])
        // only asked for the one, even though its child was read too
        #expect(try await store.fetch(SaveNode.self, ids: [1]) == [root])
    }

    @Test
    func moreIDsThanParameters() async throws {
        let store = try Store(storing: ByIDUnsigned.self, location: .memory)
        try await store.save(ByIDUnsigned(id: 5), ByIDUnsigned(id: 69_999))
        #expect(try await store.fetch(ByIDUnsigned.self, ids: (0 ..< 70_000).reversed()).map(\.id) == [69_999, 5])
    }

    // MARK: - How they're found

    @Test
    func rowsAreFoundByPrimaryKey() async throws {
        let store = try await store()
        let statements = Mutex(Array<String>())
        let tracer = await store.register { sql in statements.withLock { $0.append(sql) } }
        _ = try await store.fetch(SavePerson.self, id: "ada")
        await store.unregister(tracer)

        let selects = statements.withLock { $0 }.filter { $0.hasPrefix("SELECT") }
        #expect(selects.count == 1)
        for select in selects {
            let plan = try await store.rows("EXPLAIN QUERY PLAN " + select)
            #expect(plan.contains { $0.last?.string?.hasPrefix("SEARCH Q_SavePerson") == true })
        }
    }

    // MARK: - Errors

    @Test
    func typesOutsideTheSchema() async throws {
        let store = try await store()
        func isRightError(_ error: any Error) -> Bool {
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SaveShelf.self) }
            return false
        }
        await #expect { try await store.fetch(SaveShelf.self, id: 1) } throws: { isRightError($0) }
        await #expect { try await store.fetch(SaveShelf.self, ids: [1]) } throws: { isRightError($0) }
        await #expect { try await store.fetch(SaveShelf.self, ids: []) } throws: { isRightError($0) }
    }

    @Test
    func idsThatAreNotStored() async throws {
        let store = try Store(storing: DeleteComputedID.self, location: .memory)
        try await store.save(DeleteComputedID(name: "1"))
        await #expect { try await store.fetch(DeleteComputedID.self, id: "1") } throws: { error in
            if case .unknownKeyPath(let type, _)? = error as? StoreError { return isEqual(type, DeleteComputedID.self) }
            return false
        }
    }
}
