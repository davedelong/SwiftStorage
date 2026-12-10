//
//  OpenFilesTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/10/26.
//

import Foundation
import SQLite3
import Synchronization
import Testing
@testable import SwiftStorage

/// Stops SQLite part of the way through closing a connection.
private final class CloseGate: Sendable {
    private let closing = Atomic(false)
    private let semaphore = DispatchSemaphore(value: 0)

    var isClosing: Bool { closing.load(ordering: .sequentiallyConsistent) }
    func open() { semaphore.signal() }

    func wait() {
        closing.store(true, ordering: .sequentiallyConsistent)
        semaphore.wait()
    }
}

extension Store {
    /// Stops at `gate`, which has to outlive this, when the store's connection starts closing.
    fileprivate func block(_ gate: CloseGate) throws {
        try connection.withHandle { handle in
            _ = sqlite3_trace_v2(handle, UInt32(SQLITE_TRACE_CLOSE), { _, gate, _, _ in
                if let gate { Unmanaged<CloseGate>.fromOpaque(gate).takeUnretainedValue().wait() }
                return 0
            }, Unmanaged.passUnretained(gate).toOpaque())
        }
    }

    fileprivate func pinOpenThings() throws -> PinnedSnapshot? {
        try connection.transaction(deferred: true) { executor in
            _ = try executor.query("SELECT count(*) FROM Q_OpenThing")
            return try snapshots.pin(executor)
        }
    }
}

struct OpenThing: Identifiable, Equatable { var id: Int; var name = "thing" }

@Suite(.temporaryFolder)
struct OpenFilesTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private var path: String { file.path(percentEncoded: false) }
    private var exists: Bool { FileManager.default.fileExists(atPath: path) }

    /// Expects that nothing is left of a store that couldn't be opened.
    private func expectDeletable() async throws {
        let id = try #require(FileID(file))
        // destroying it would never finish otherwise
        try #require(OpenFiles.count(of: id) == 0)
        try await Store.destroy(at: .file(file))
        #expect(exists == false)
    }

    private func seedIncompatible() throws {
        try Connection(location: .file(file)).execute("CREATE TABLE Q_OpenThing (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL) STRICT")
    }

    // MARK: - Identifying files

    @Test
    func aFileIsTheSameHoweverItsPathIsWritten() throws {
        #expect(FileID(file) == nil)
        try Data().write(to: file)
        let folder = file.deletingLastPathComponent()
        let symlink = folder.appending(path: "symlink.db")
        let hardLink = folder.appending(path: "hard.db")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: file)
        try FileManager.default.linkItem(at: file, to: hardLink)

        let id = try #require(FileID(file))
        #expect(FileID(symlink) == id)
        #expect(FileID(hardLink) == id)
        #expect(FileID(URL(filePath: folder.path(percentEncoded: false) + "/./store.db")) == id)

        let other = folder.appending(path: "other.db")
        try Data().write(to: other)
        #expect(FileID(other) != id)
    }

    // MARK: - Opening

    /// Fails once it's checked that its file counts as being opened.
    private struct FailingMigrator: StoreMigrator {
        struct Failure: Error { }
        let file: URL

        func migrate(to schema: Schema, using connection: any SQLExecutor) throws {
            let id = try #require(FileID(file))
            #expect(OpenFiles.count(of: id) == 1)
            throw Failure()
        }
    }

    @Test
    func openingAStore() async throws {
        let store = try Store(storing: OpenThing.self, location: .file(file))
        let id = try #require(store.file)
        #expect(FileID(file) == id)
        #expect(OpenFiles.count(of: id) == 1)
        try await Store.destroy(at: .file(file))
        #expect(exists == false)
        await #expect(throws: StoreError.self) { try await store.fetchAll(OpenThing.self) }
    }

    @Test
    func failingToMigrate() async throws {
        let schema = try Schema(types: [OpenThing.self])
        #expect(throws: StoreError.self) {
            try Store(schema: schema, location: .file(file), migrator: FailingMigrator(file: file))
        }
        try await expectDeletable()
    }

    @Test
    func anIncompatibleFile() async throws {
        try seedIncompatible()
        #expect(throws: StoreError.self) { try Store(storing: OpenThing.self, location: .file(file)) }
        try await expectDeletable()
    }

    @Test
    func failingToShareChanges() async throws {
        // not the columns it needs
        try Connection(location: .file(file)).execute("CREATE TABLE SwiftStorage_changes (other)")
        #expect(throws: StoreError.self) { try Store(storing: OpenThing.self, location: .file(file)) }
        try await expectDeletable()
    }

    @Test
    func failingToReset() async throws {
        try seedIncompatible()
        struct Other: Identifiable { var id: Int }
        let other = try Store(storing: Other.self, location: .file(file))
        #expect(throws: StoreError.self) {
            try Store(storing: OpenThing.self, location: .file(file), onIncompatibleSchema: .reset)
        }
        #expect(try await other.count(of: Other.self) == 0)
        let id = try #require(other.file)
        #expect(OpenFiles.count(of: id) == 1)
        try await Store.destroy(at: .file(file))
        #expect(exists == false)
    }

    @Test
    func resetting() async throws {
        try seedIncompatible()
        let store = try Store(storing: OpenThing.self, location: .file(file), onIncompatibleSchema: .reset)
        #expect(store.wasReset)
        // it's a different file now
        #expect(store.file == FileID(file))
        try await Store.destroy(at: .file(file))
        #expect(exists == false)
    }

    @Test
    func notResetWhileAnotherStoreIsBeingOpened() async throws {
        try seedIncompatible()
        do {
            let connection = try OpenFiles.connect(to: .file(file))
            #expect {
                try Store(storing: OpenThing.self, location: .file(file), onIncompatibleSchema: .reset)
            } throws: { error in
                guard case .cannotResetOpenFile = error as? StoreError else { return false }
                return true
            }
            let id = try #require(FileID(file))
            #expect(OpenFiles.count(of: id) == 1)
            #expect(connection.isClosed == false)
        }
        #expect(exists)
        try await expectDeletable()
    }

    @Test
    func anUnusedConnectionIsForgotten() throws {
        var connection: Connection? = try OpenFiles.connect(to: .file(file))
        let id = try #require(FileID(file))
        #expect(OpenFiles.count(of: id) == 1)
        #expect(connection?.isClosed == false)
        connection = nil
        #expect(OpenFiles.count(of: id) == 0)
    }

    // MARK: - Deleting

    @Test
    func deletingWaitsForStoresBeingOpened() async throws {
        let isDeleted = Atomic(false)
        try await withThrowingTaskGroup(of: Void.self) { group in
            var connection: Connection? = try OpenFiles.connect(to: .file(file))
            group.addTask {
                try await Store.destroy(at: .file(file))
                isDeleted.store(true, ordering: .sequentiallyConsistent)
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(isDeleted.load(ordering: .sequentiallyConsistent) == false)
            #expect(exists)
            #expect(connection?.isClosed == false)
            connection = nil
            try await group.waitForAll()
        }
        #expect(exists == false)
    }

    @Test
    func deletingClosesStoresOpenedAnotherWay() async throws {
        let store = try Store(storing: OpenThing.self, location: .file(file))
        let symlink = file.deletingLastPathComponent().appending(path: "symlink.db")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: file)
        let other = try Store(storing: OpenThing.self, location: .file(symlink))
        #expect(store.file == other.file)
        try await Store.destroy(at: .file(file))
        for each in [store, other] {
            await #expect(throws: StoreError.self) { try await each.fetchAll(OpenThing.self) }
        }
        #expect(exists == false)
    }

    @Test(.timeLimit(.minutes(1)))
    func deletingWaitsForADeallocatedStoreToClose() async throws {
        let gate = CloseGate()
        let last = Mutex<Store?>(nil)
        weak var old: Store?
        do {
            let store = try Store(storing: OpenThing.self, location: .file(file))
            try await store.save(OpenThing(id: 1))
            try await store.block(gate)
            old = store
            last.withLock { $0 = store }
        }
        // on a thread of its own, since closing it blocks
        Thread.detachNewThread { last.withLock { $0 = nil } }
        try await until { gate.isClosing }
        // it can't be found any more, but SQLite hasn't closed the file yet
        #expect(old == nil)
        let id = try #require(FileID(file))
        #expect(OpenFiles.count(of: id) == 1)

        let isDeleted = Atomic(false)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await Store.destroy(at: .file(file))
                isDeleted.store(true, ordering: .sequentiallyConsistent)
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(isDeleted.load(ordering: .sequentiallyConsistent) == false)
            #expect(exists)
            gate.open()
            try await group.waitForAll()
        }
        #expect(exists == false)

        // the old store's connection has nothing left to do to a new one's log
        let new = try Store(storing: OpenThing.self, location: .file(file))
        try await new.save(OpenThing(id: 2))
        #expect(FileManager.default.fileExists(atPath: path + "-wal"))
        let other = try Store(storing: OpenThing.self, location: .file(file))
        #expect(try await other.fetchAll(OpenThing.self).map(\.id) == [2])
    }

    @Test(.timeLimit(.minutes(1)))
    func deletingWaitsForAReadToFinish() async throws {
        let store = try Store(storing: OpenThing.self, location: .file(file))
        try await store.save(OpenThing(id: 1))
        let isReading = Atomic(false)
        let finish = DispatchSemaphore(value: 0)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                let count = try await store.readOperations { operations in
                    isReading.store(true, ordering: .sequentiallyConsistent)
                    finish.wait()
                    return try operations.executor.query("SELECT * FROM Q_OpenThing").count
                }
                #expect(count == 1)
            }
            try await until { isReading.load(ordering: .sequentiallyConsistent) }
            group.addTask { try await store.destroy() }
            try await Task.sleep(for: .milliseconds(100))
            #expect(exists)
            finish.signal()
            try await group.waitForAll()
        }
        #expect(exists == false)
    }

    /// Whatever a live query found can still have a snapshot after its store is gone, which would keep the file open for good.
    @Test(.timeLimit(.minutes(1)))
    func deletingClosesSnapshotsThatOutliveTheirStore() async throws {
        weak var old: Store?
        let pin: PinnedSnapshot?
        do {
            let store = try Store(storing: OpenThing.self, location: .file(file))
            try await store.save(OpenThing(id: 1))
            pin = try await store.pinOpenThings()
            old = store
        }
        #expect(pin != nil)
        try await until { old == nil }
        let id = try #require(FileID(file))
        #expect(OpenFiles.count(of: id) == 1)
        try await Store.destroy(at: .file(file))
        #expect(exists == false)
        #expect(OpenFiles.count(of: id) == 0)
        withExtendedLifetime(pin) { }
    }

    /// Opening, destroying and releasing stores of the same file at once neither hangs nor leaves anything behind.
    @Test(.timeLimit(.minutes(1)))
    func openingAndDeletingAtOnce() async throws {
        await withTaskGroup(of: Void.self) { group in
            for index in 0 ..< 60 {
                group.addTask {
                    if index.isMultiple(of: 5) {
                        try? await Store.destroy(at: .file(file))
                    } else {
                        let store = try? Store(storing: OpenThing.self, location: .file(file))
                        try? await store?.save(OpenThing(id: index))
                    }
                }
            }
        }
        try await Store.destroy(at: .file(file))
        #expect(exists == false)
    }
}
