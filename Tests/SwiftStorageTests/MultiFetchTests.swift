//
//  MultiFetchTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct MultiPerson: Identifiable, Equatable {
    var id: Int
    var name: String
}
struct MultiPost: Identifiable, Equatable {
    var id: Int
    var author: MultiPerson
    var title: String
}
struct MultiTag: Equatable { var name: String }
struct MultiNote: Equatable { var text: String }

private struct MultiFailure: Error, Equatable { var number = 0 }

/// What merging can build: something that isn't Sendable, and belongs to the main actor.
@MainActor
private final class Feed {
    var posts = Array<String>()
    var people = Array<String>()
    var merges = 0
}

@Suite(.temporaryFolder)
struct MultiFetchTests {

    private let folder: URL

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    private let ann = MultiPerson(id: 1, name: "Ann")
    private let bob = MultiPerson(id: 2, name: "Bob")

    private func store(_ location: Store.Location = .memory) async throws -> Store {
        let store = try Store(storing: MultiPost.self, MultiTag.self, MultiNote.self, location: location)
        try await store.save(MultiPost(id: 1, author: ann, title: "one"), MultiPost(id: 2, author: bob, title: "two"), MultiTag(name: "swift"))
        return store
    }

    // MARK: - Without merging

    @Test
    func oneFetchIsAnOrdinaryFetch() async throws {
        let store = try await store()
        let people: Array<MultiPerson> = try await store.fetch(Fetch(MultiPerson.self))
        #expect(people == [ann, bob])
    }

    @Test
    func twoFetches() async throws {
        let store = try await store()
        let (people, posts) = try await store.fetch(Fetch(MultiPerson.self, sort: { $0.name.descending() }), Fetch(MultiPost.self) { $0.author.id == 1 })
        #expect(people == [bob, ann])
        #expect(posts.map(\.title) == ["one"])
    }

    @Test
    func threeAndFourFetches() async throws {
        let store = try await store()
        let (people, posts, tags) = try await store.fetch(Fetch(MultiPerson.self), Fetch(MultiPost.self, limit: 1), Fetch(MultiTag.self))
        #expect(people.count == 2)
        #expect(posts.map(\.id) == [1])
        #expect(tags == [MultiTag(name: "swift")])

        let (a, b, c, d) = try await store.fetch(Fetch(MultiPerson.self), Fetch(MultiPost.self), Fetch(MultiTag.self), Fetch(MultiNote.self))
        #expect(a.count == 2)
        #expect(b.count == 2)
        #expect(c.count == 1)
        #expect(d.isEmpty)
    }

    @Test
    func theSameTypeMoreThanOnce() async throws {
        let store = try await store()
        let (first, second) = try await store.fetch(Fetch(MultiPerson.self) { $0.id == 1 }, Fetch(MultiPerson.self) { $0.id == 2 })
        #expect(first == [ann])
        #expect(second == [bob])
    }

    // MARK: - Merging

    @Test
    func mergingOneFetch() async throws {
        let store = try await store()
        let names = try await store.fetch(Fetch(MultiPerson.self)) { people in people.map(\.name).joined(separator: ",") }
        #expect(names == "Ann,Bob")
    }

    @Test
    func mergingSeveralFetches() async throws {
        let store = try await store(.file(folder.appending(path: "store.db")))
        let byAuthor = try await store.fetch(Fetch(MultiPerson.self), Fetch(MultiPost.self), Fetch(MultiTag.self)) { people, posts, tags in
            Dictionary(uniqueKeysWithValues: people.map { person in
                (person.name, posts.filter { $0.author.id == person.id }.map(\.title) + tags.map(\.name))
            })
        }
        #expect(byAuthor == ["Ann": ["one", "swift"], "Bob": ["two", "swift"]])
    }

    @MainActor @Test
    func mergingIsOnTheCallersActor() async throws {
        let store = try await store()
        let feed = Feed()
        let merged = try await store.fetch(Fetch(MultiPost.self), Fetch(MultiPerson.self)) { posts, people in
            MainActor.assertIsolated()
            // it can use the caller's state, which isn't Sendable
            feed.posts = posts.map(\.title)
            feed.people = people.map(\.name)
            feed.merges += 1
            return feed
        }
        #expect(merged === feed)
        #expect(feed.posts == ["one", "two"])
        #expect(feed.people == ["Ann", "Bob"])
        #expect(feed.merges == 1)
    }

    @Test
    func mergingValuesThatAreNotSendable() async throws {
        let store = try Store(storing: LiveUnsendable.self, MultiTag.self, location: .memory)
        try await store.save(LiveUnsendable(id: 3), MultiTag(name: "x"))
        let (values, tags) = try await store.fetch(Fetch(LiveUnsendable.self), Fetch(MultiTag.self))
        #expect(values.map(\.id) == [3])
        #expect(tags.count == 1)
        let merged = try await store.fetch(Fetch(LiveUnsendable.self), Fetch(MultiTag.self)) { values, _ in values }
        #expect(merged.map(\.id) == [3])
    }

    // MARK: - Errors

    @Test
    func mergeErrorsAreStoreErrors() async throws {
        let store = try await store()
        await #expect {
            try await store.fetch(Fetch(MultiPerson.self), Fetch(MultiTag.self)) { _, _ in throw MultiFailure(number: 2) }
        } throws: { error in
            if case .unknown(let error)? = error as? StoreError { return error as? MultiFailure == MultiFailure(number: 2) }
            return false
        }
        await #expect {
            try await store.fetch(Fetch(MultiPerson.self)) { _ in throw StoreError.destroyed }
        } throws: { error in
            if case .destroyed? = error as? StoreError { return true }
            return false
        }
    }

    @Test
    func aFailedFetchIsNotMerged() async throws {
        let store = try await store()
        var merged = false
        await #expect {
            try await store.fetch(Fetch(MultiPerson.self), Fetch(SaveShelf.self)) { _, _ in merged = true }
        } throws: { error in
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SaveShelf.self) }
            return false
        }
        #expect(merged == false)
        await #expect(throws: StoreError.self) { try await store.fetch(Fetch(MultiPerson.self), Fetch(SaveShelf.self)) }
    }
}
