//
//  ReadTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct ReadAuthor: Identifiable, Equatable {
    var id: Int
    var name: String
}
struct ReadPost: Identifiable, Equatable {
    var id: Int
    var author: ReadAuthor
    var title: String
}

private struct ReadFailure: Error, Equatable { var number = 0 }

/// Fetches an author's posts from whichever it's given.
private func posts(by author: Int, _ reader: borrowing some StoreReader & ~Copyable) throws(StoreError) -> Array<String> {
    try reader.fetch(ReadPost.self, sort: { $0.title.ascending() }) { $0.author.id == author }.map(\.title)
}

/// Waits on another thread, so that a task doesn't block one of the cooperative ones.
private func wait(for semaphore: DispatchSemaphore) async {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            semaphore.wait()
            continuation.resume()
        }
    }
}

@Suite(.temporaryFolder)
struct ReadTests {

    private let ann = ReadAuthor(id: 1, name: "Ann")
    private let bob = ReadAuthor(id: 2, name: "Bob")

    private let folder: URL

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    private func store(_ location: Store.Location? = nil) async throws -> Store {
        let store = try Store(storing: ReadPost.self, location: location ?? .file(folder.appending(path: "store.db")))
        try await store.save(ReadPost(id: 1, author: ann, title: "b"), ReadPost(id: 2, author: bob, title: "c"), ReadPost(id: 3, author: ann, title: "a"))
        return store
    }

    // MARK: - Reading

    @Test
    func severalFetches() async throws {
        let store = try await store()
        let (author, titles, count) = try await store.read { reader in
            (try reader.fetch(ReadAuthor.self, id: 1), try posts(by: 1, reader), try reader.count(of: ReadPost.self))
        }
        #expect(author == ann)
        #expect(titles == ["a", "b"])
        #expect(count == 3)
    }

    @Test
    func resultsDoNotHaveToBeSendable() async throws {
        let store = try Store(storing: LiveUnsendable.self, location: .file(folder.appending(path: "unsendable.db")))
        try await store.save(LiveUnsendable(id: 4), LiveUnsendable(id: 5))
        let values = try await store.read { try $0.fetchAll(LiveUnsendable.self) }
        #expect(values.map(\.id) == [4, 5])
        let value = try await store.read { try $0.fetch(LiveUnsendable.self, id: 5) }
        #expect(value?.id == 5)
    }

    @Test
    func inMemory() async throws {
        let store = try await store(.memory)
        #expect(store.readers == nil)
        let (titles, exists) = try await store.read { reader in
            (try posts(by: 2, reader), try reader.exists(ReadAuthor.self) { $0.name == "Ann" })
        }
        #expect(titles == ["c"])
        #expect(exists)
        await #expect(throws: StoreError.self) { try await store.read { try $0.fetchAll(SaveShelf.self) } }
    }

    @MainActor @Test
    func fromTheMainActor() async throws {
        let store = try await store()
        let titles = try await store.read { reader in
            #expect(Thread.isMainThread == false)
            return try posts(by: 1, reader)
        }
        #expect(titles == ["a", "b"])
    }

    // MARK: - One moment

    @Test
    func laterFetchesDoNotSeeNewSaves() async throws {
        let store = try await store()
        let fetchedOnce = DispatchSemaphore(value: 0)
        let saved = DispatchSemaphore(value: 0)

        async let read = store.read { reader in
            let before = try reader.count(of: ReadPost.self)
            fetchedOnce.signal()
            saved.wait()
            return (before, try reader.count(of: ReadPost.self), try reader.fetchAll(ReadAuthor.self).map(\.name))
        }
        await wait(for: fetchedOnce)
        try await store.save(ReadPost(id: 4, author: ReadAuthor(id: 3, name: "Cat"), title: "d"))
        saved.signal()

        let (before, after, names) = try await read
        #expect(before == 3)
        #expect(after == 3)
        #expect(names == ["Ann", "Bob"])
        // but the next read does
        #expect(try await store.read { try $0.count(of: ReadPost.self) } == 4)
    }

    @Test
    func doesNotWaitForATransaction() async throws {
        let store = try await store()
        let started = DispatchSemaphore(value: 0)
        let finish = DispatchSemaphore(value: 0)

        async let transaction: Void = store.transaction { transaction in
            try transaction.save(ReadPost(id: 4, author: bob, title: "d"))
            started.signal()
            finish.wait()
        }
        await wait(for: started)
        // the transaction hasn't finished, so its save isn't seen
        #expect(try await store.read { try posts(by: 2, $0) } == ["c"])
        finish.signal()
        try await transaction
        #expect(try await store.read { try posts(by: 2, $0) } == ["c", "d"])
    }

    // MARK: - Sharing with transactions

    @Test
    func theSameCodeReadsAndTransacts() async throws {
        let store = try await store()
        let fromTransaction = try await store.transaction { transaction in
            try transaction.save(ReadPost(id: 4, author: ann, title: "0"))
            // sees what it hasn't committed yet
            return try posts(by: 1, transaction)
        }
        #expect(fromTransaction == ["0", "a", "b"])
        #expect(try await store.read { try posts(by: 1, $0) } == ["0", "a", "b"])
    }

    @Test
    func readsDoNotSeeAnUnfinishedTransaction() async throws {
        let store = try await store()
        await #expect(throws: StoreError.self) {
            try await store.transaction { transaction in
                try transaction.save(ReadPost(id: 4, author: ann, title: "0"))
                throw ReadFailure()
            }
        }
        #expect(try await store.read { try posts(by: 1, $0) } == ["a", "b"])
    }

    // MARK: - Errors

    @Test
    func errorsAreStoreErrors() async throws {
        let store = try await store()
        await #expect {
            try await store.read { _ in throw ReadFailure(number: 7) }
        } throws: { error in
            if case .unknown(let error)? = error as? StoreError { return error as? ReadFailure == ReadFailure(number: 7) }
            return false
        }
        await #expect {
            try await store.read { try $0.fetchAll(SaveShelf.self) }
        } throws: { error in
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SaveShelf.self) }
            return false
        }
        // and the store still reads
        #expect(try await store.read { try $0.count(of: ReadAuthor.self) } == 2)
    }

    @Test
    func caughtErrorsDoNotEndTheRead() async throws {
        let store = try await store()
        let count = try await store.read { reader in
            #expect(throws: StoreError.self) { try reader.fetchAll(SaveShelf.self) }
            return try reader.count(of: ReadPost.self)
        }
        #expect(count == 3)
    }

    @Test
    func destroyedStores() async throws {
        let store = try await store()
        try await store.destroy()
        await #expect {
            try await store.read { try $0.count(of: ReadPost.self) }
        } throws: { error in
            if case .destroyed? = error as? StoreError { return true }
            return false
        }
    }

    // MARK: - Cancellation

    @Test
    func cancellationIsUpToTheBody() async throws {
        let store = try await store()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.read { reader in
                // it still reads, unless it decides not to
                let count = try reader.count(of: ReadPost.self)
                #expect(Task.isCancelled)
                return count
            }
        }
        #expect(try await task.value == 3)

        let checked = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.read { reader in
                try Task.checkCancellation()
                return try reader.count(of: ReadPost.self)
            }
        }
        await #expect {
            try await checked.value
        } throws: { error in
            if case .unknown(let error)? = error as? StoreError { return error is CancellationError }
            return false
        }
    }
}
