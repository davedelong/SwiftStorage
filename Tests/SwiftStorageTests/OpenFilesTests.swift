//
//  OpenFilesTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/10/26.
//

import Foundation
import Synchronization
import Testing
@testable import SwiftStorage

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
        try #require(OpenFiles.openingCount(of: id) == 0)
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
            #expect(OpenFiles.openingCount(of: id) == 1)
            throw Failure()
        }
    }

    @Test
    func openingAStore() async throws {
        let store = try Store(storing: OpenThing.self, location: .file(file))
        let id = try #require(store.file)
        #expect(FileID(file) == id)
        #expect(OpenFiles.openingCount(of: id) == 0)
        try await expectDeletable()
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
        try await expectDeletable()
    }

    @Test
    func resetting() async throws {
        try seedIncompatible()
        let store = try Store(storing: OpenThing.self, location: .file(file), onIncompatibleSchema: .reset)
        #expect(store.wasReset)
        // it's a different file now
        #expect(store.file == FileID(file))
        try await expectDeletable()
    }

    @Test
    func notResetWhileAnotherStoreIsBeingOpened() async throws {
        try seedIncompatible()
        do {
            let opening = try OpenFiles.connect(to: .file(file))
            #expect {
                try Store(storing: OpenThing.self, location: .file(file), onIncompatibleSchema: .reset)
            } throws: { error in
                guard case .cannotResetOpenFile = error as? StoreError else { return false }
                return true
            }
            let id = try #require(FileID(file))
            #expect(OpenFiles.openingCount(of: id) == 1)
            let connection = opening.connection
            #expect(connection.isClosed == false)
        }
        #expect(exists)
        try await expectDeletable()
    }

    @Test
    func anUnusedConnectionIsClosed() throws {
        let opening = try OpenFiles.connect(to: .file(file))
        let connection = opening.connection
        let id = try #require(FileID(file))
        #expect(OpenFiles.openingCount(of: id) == 1)
        _ = consume opening
        #expect(connection.isClosed)
        #expect(OpenFiles.openingCount(of: id) == 0)
    }

    // MARK: - Deleting

    @Test
    func deletingWaitsForStoresBeingOpened() async throws {
        let isDeleted = Atomic(false)
        try await withThrowingTaskGroup(of: Void.self) { group in
            let opening = try OpenFiles.connect(to: .file(file))
            group.addTask {
                try await Store.destroy(at: .file(file))
                isDeleted.store(true, ordering: .sequentiallyConsistent)
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(isDeleted.load(ordering: .sequentiallyConsistent) == false)
            #expect(exists)
            _ = consume opening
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
