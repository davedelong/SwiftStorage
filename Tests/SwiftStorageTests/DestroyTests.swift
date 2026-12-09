//
//  DestroyTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct DoomedThing: Identifiable, Equatable, Sendable {
    var id: Int
    var name: String
    var tags = Array<String>()
}

extension Store {
    fileprivate func pinSnapshot() throws -> PinnedSnapshot? {
        try connection.transaction(deferred: true) { executor in
            _ = try executor.query("SELECT count(*) FROM Q_DoomedThing")
            return try snapshots.pin(executor)
        }
    }
}

@Suite(.temporaryFolder)
struct DestroyTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private var location: Store.Location { .file(file) }

    private func exists(_ suffix: String = "") -> Bool {
        FileManager.default.fileExists(atPath: file.path(percentEncoded: false) + suffix)
    }

    /// Everything in the folder, other than the database's files.
    private func others() throws -> Array<String> {
        try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path(percentEncoded: false))
            .filter { $0.hasPrefix("store.db") == false }
    }

    private func isDestroyed(_ body: () async throws -> Void) async {
        do {
            try await body()
            Issue.record("It should have been destroyed")
        } catch StoreError.destroyed {
        } catch {
            Issue.record("\(error)")
        }
    }

    /// A store that's saved something, so that all of its files exist.
    private func open(_ location: Store.Location? = nil) async throws -> Store {
        let store = try Store(storing: DoomedThing.self, location: location ?? self.location)
        try await store.save(DoomedThing(id: 1, name: "one", tags: ["a"]))
        // reading too, which opens other connections
        #expect(try await store.count(of: DoomedThing.self) == 1)
        return store
    }

    // MARK: - Any store at a location

    @Test
    func destroyingAFile() async throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent().appending(path: "unrelated"), withIntermediateDirectories: true)
        do {
            let store = try await open()
            withExtendedLifetime(store) { }
        }
        // a journal from some other time
        try Data([1]).write(to: URL(filePath: file.path(percentEncoded: false) + "-journal"))
        #expect(exists())
        try await Store.destroy(at: location)
        for suffix in ["", "-wal", "-shm", "-journal"] { #expect(exists(suffix) == false) }
        #expect(try others() == ["unrelated"])
    }

    @Test
    func destroyingWhileTheLogIsThere() async throws {
        let store = try await open()
        #expect(exists("-wal"))
        #expect(exists("-shm"))
        try await store.destroy()
        #expect(exists("-wal") == false)
        #expect(exists("-shm") == false)
        #expect(exists() == false)
    }

    @Test
    func destroyingNothing() async throws {
        try await Store.destroy(at: location)
        try await Store.destroy(at: location)
        try await Store.destroy(at: .memory)
        try await Store.destroy(at: .file(file.appending(path: "no/such/folder.db")))
        #expect(exists() == false)
    }

    @Test
    func destroyingAFileThatIsOpen() async throws {
        let store = try await open()
        // however it's named
        let other = URL(filePath: file.deletingLastPathComponent().path(percentEncoded: false) + "/./store.db")
        try await Store.destroy(at: .file(other))
        for suffix in ["", "-wal", "-shm"] { #expect(exists(suffix) == false) }
        await #expect(throws: StoreError.self) { try await store.fetchAll(DoomedThing.self) }
        // a new one starts out empty
        let new = try Store(storing: DoomedThing.self, location: location)
        #expect(try await new.fetchAll(DoomedThing.self).isEmpty)
    }

    @Test
    @MainActor func destroyingOneOfSeveralStores() async throws {
        let store = try await open()
        let other = try Store(storing: DoomedThing.self, location: location)
        let third = try Store(storing: DoomedThing.self, location: location)
        let things = other.observeAll(DoomedThing.self)
        try await until { things.values.count == 1 }

        try await store.destroy()
        #expect(exists() == false)
        for each in [store, other, third] {
            await #expect {
                try await each.save(DoomedThing(id: 2, name: "two", tags: []))
            } throws: { error in
                guard case .destroyed = error as? StoreError else { return false }
                return true
            }
        }
        // destroying the others does nothing more
        try await other.destroy()
        #expect(things.values.count == 1)
        #expect(exists() == false)
    }

    @Test
    func theDefaultLocation() async throws {
        try await Store.Location.$applicationSupport.withValue(file.deletingLastPathComponent()) {
            let url = Store.Location.defaultURL
            do {
                let store = try await open(.default)
                withExtendedLifetime(store) { }
            }
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
            try await Store.destroy(at: .default)
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) == false)
            // its folder is left
            #expect(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path(percentEncoded: false)))
        }
    }

    @Test
    func filesThatCannotBeDeleted() async throws {
        do { _ = try await open() }
        let folder = file.deletingLastPathComponent().path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        await #expect(throws: StoreError.self) { try await Store.destroy(at: location) }
        #expect(exists())
    }

    // MARK: - A store destroying itself

    @Test
    func usingItAfterwards() async throws {
        let store = try await open()
        try await store.destroy()
        let thing = DoomedThing(id: 2, name: "two")
        await isDestroyed { try await store.save(thing) }
        await isDestroyed { _ = try await store.fetchAll(DoomedThing.self) }
        await isDestroyed { _ = try await store.fetch(DoomedThing.self, id: 1) }
        await isDestroyed { _ = try await store.count(of: DoomedThing.self) { $0.name == "one" } }
        await isDestroyed { try await store.delete(thing) }
        await isDestroyed { try await store.deleteAll(DoomedThing.self) }
        await isDestroyed { try await store.update(DoomedThing.self, where: { $0.id == 1 }) { $0.name = "" } }
        await isDestroyed { try await store.transaction { try $0.save(thing) } }
        await isDestroyed { for try await _ in store.values(DoomedThing.self) { } }
        #expect(exists() == false)
        // again
        try await store.destroy()
        #expect(exists() == false)
    }

    @Test
    func openingItAgain() async throws {
        do {
            let store = try await open()
            try await store.destroy()
            // while the old one still exists
            let new = try Store(storing: DoomedThing.self, location: location)
            #expect(try await new.count(of: DoomedThing.self) == 0)
            try await new.save(DoomedThing(id: 5, name: "five"))
            // destroying the old one again doesn't touch the new one's file
            try await store.destroy()
            #expect(try await new.fetchAll(DoomedThing.self) == [DoomedThing(id: 5, name: "five")])
        }
        let store = try Store(storing: DoomedThing.self, location: location)
        #expect(try await store.fetchAll(DoomedThing.self).map(\.id) == [5])
    }

    @Test
    func inMemory() async throws {
        let store = try await open(.memory)
        try await store.destroy()
        await isDestroyed { _ = try await store.fetchAll(DoomedThing.self) }
        await isDestroyed { try await store.save(DoomedThing(id: 2, name: "two")) }
        try await store.destroy()
        #expect(try others().isEmpty)
    }

    @Test(arguments: Store.FileProtection.allCases)
    func protectedFiles(_ protection: Store.FileProtection) async throws {
        let store = try await open(.file(file, protection: protection))
        try await store.destroy()
        #expect(exists() == false)
        #expect(try await open(.file(file, protection: protection)).count(of: DoomedThing.self) == 1)
    }

    @Test
    func readingWhileItIsDestroyed() async throws {
        let store = try await open()
        try await store.save(DoomedThing(id: 2, name: "two"), DoomedThing(id: 3, name: "three"))
        let reads = (0 ..< 20).map { _ in
            Task { try await store.fetchAll(DoomedThing.self).count }
        }
        try await store.destroy()
        for read in reads {
            switch await read.result {
                case .success(let count): #expect(count == 3)
                case .failure(let error):
                    guard case StoreError.destroyed = error else {
                        Issue.record("\(error)")
                        continue
                    }
            }
        }
        #expect(exists() == false)
        #expect(try others().isEmpty)
    }

    @Test
    func iteratingWhileItIsDestroyed() async throws {
        let store = try await open()
        for id in 2 ... 250 { try await store.save(DoomedThing(id: id, name: "\(id)")) }
        var seen = 0
        await isDestroyed {
            for try await _ in store.values(DoomedThing.self) {
                seen += 1
                if seen == 1 { try await store.destroy() }
            }
        }
        // the rest of the first page
        #expect(seen == 100)
    }

    @Test @MainActor
    func observedQueriesStop() async throws {
        let store = try await open()
        let query = store.observeAll(DoomedThing.self)
        let other = store.observe(DoomedThing.self) { $0.tags.contains("a") }
        try await until { query.values.count == 1 && other.values.count == 1 }
        // a snapshot that's still in use
        let pin = try await store.pinSnapshot()
        let reader = try #require(store.snapshots.reader)
        try await store.destroy()
        #expect(reader.isClosed)
        withExtendedLifetime(pin) { }
        // they keep what they had
        try await Task.sleep(for: .milliseconds(100))
        #expect(query.values.map(\.id) == [1])
        #expect(other.values.map(\.id) == [1])

        // a new one finds out
        #expect(store.snapshots.reader == nil)
        let late = store.observeAll(DoomedThing.self)
        try await until { late.error != nil }
        guard case .destroyed? = late.error else {
            Issue.record("\(String(describing: late.error))")
            return
        }
        // and another store at the same place doesn't affect them
        let new = try Store(storing: DoomedThing.self, location: location)
        try await new.save(DoomedThing(id: 9, name: "nine", tags: ["a"]))
        try await Task.sleep(for: .milliseconds(100))
        #expect(query.values.map(\.id) == [1])
    }
}
