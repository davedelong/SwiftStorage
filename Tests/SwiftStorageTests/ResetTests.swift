//
//  ResetTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/10/26.
//

import Foundation
import SQLite3
import Testing
@testable import SwiftStorage

struct ResetThing: Identifiable, Equatable { var id: Int; var name = "thing" }

extension Store {
    fileprivate var writerFlags: Int32 { connection.openFlags }
}

@Suite(.temporaryFolder)
struct ResetTests {

    private let file: URL
    /// A table that `ResetThing` can't be migrated to: its id is text.
    private let incompatible = """
        CREATE TABLE Q_ResetThing (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL) STRICT;
        INSERT INTO Q_ResetThing VALUES ('one', 'old');
        CREATE TABLE Unrelated (x) ; INSERT INTO Unrelated VALUES (1);
        """

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func seed(_ sql: String) throws {
        let connection = try Connection(location: .file(file))
        try connection.execute("PRAGMA journal_mode = WAL")
        try connection.execute(sql)
    }

    private func exists(_ suffix: String = "") -> Bool {
        FileManager.default.fileExists(atPath: file.path(percentEncoded: false) + suffix)
    }

    private func tables() throws -> Set<String> {
        Set(try Connection(location: .file(file)).tableDefinitions.keys.map(\.value))
    }

    @Test
    func aCompatibleFileIsKept() async throws {
        do {
            let store = try Store(storing: ResetThing.self, location: .file(file))
            try await store.save(ResetThing(id: 1))
        }
        let store = try Store(storing: ResetThing.self, location: .file(file), onIncompatibleSchema: .reset)
        #expect(store.wasReset == false)
        #expect(try await store.fetchAll(ResetThing.self) == [ResetThing(id: 1)])
    }

    @Test
    func anIncompatibleFileThrowsByDefault() async throws {
        try seed(incompatible)
        let before = try Data(contentsOf: file)
        #expect { try Store(storing: ResetThing.self, location: .file(file)) } throws: { error in
            guard case .incompatibleTable("Q_ResetThing", _) = error as? StoreError else { return false }
            return true
        }
        #expect(try Data(contentsOf: file) == before)
        #expect(try tables().contains("Unrelated"))
    }

    @Test
    func anIncompatibleFileDoesNotShareChanges() throws {
        try seed(incompatible)
        #expect(throws: StoreError.self) { try Store(storing: ResetThing.self, location: .file(file)) }
        // `tables()` leaves this one out
        let query = "SELECT name FROM sqlite_schema WHERE name = 'SwiftStorage_changes'"
        #expect(try Connection(location: .file(file)).query(query).isEmpty)
    }

    @Test
    func anIncompatibleFileIsReset() async throws {
        try seed(incompatible)
        #expect(exists("-wal") || exists())
        let store = try Store(storing: ResetThing.self, location: .file(file), onIncompatibleSchema: .reset)
        #expect(store.wasReset)
        #expect(try await store.fetchAll(ResetThing.self).isEmpty)
        try await store.save(ResetThing(id: 2))
        #expect(try await store.fetchAll(ResetThing.self) == [ResetThing(id: 2)])
        // the whole file started over
        #expect(try tables().contains("Unrelated") == false)

        // and it's compatible next time
        let again = try Store(storing: ResetThing.self, location: .file(file), onIncompatibleSchema: .reset)
        #expect(again.wasReset == false)
        #expect(try await again.fetchAll(ResetThing.self) == [ResetThing(id: 2)])
    }

    @Test
    func otherFailuresStillThrow() async throws {
        try Data("This isn't a database, but it's long enough to look like one might be here.".utf8).write(to: file)
        #expect(throws: StoreError.self) {
            try Store(storing: ResetThing.self, location: .file(file), onIncompatibleSchema: .reset)
        }
        #expect(exists())

        let folder = file.deletingLastPathComponent().appending(path: "locked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false)) }
        #expect(throws: StoreError.self) {
            try Store(storing: ResetThing.self, location: .file(folder.appending(path: "store.db")), onIncompatibleSchema: .reset)
        }
    }

    @Test
    func notWhileAnotherStoreHasItOpen() async throws {
        try seed("CREATE TABLE Q_ResetThing (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL) STRICT; INSERT INTO Q_ResetThing VALUES ('one', 'old')")
        struct Other: Identifiable { var id: Int }
        let other = try Store(storing: Other.self, location: .file(file))
        #expect { try Store(storing: ResetThing.self, location: .file(file), onIncompatibleSchema: .reset) } throws: { error in
            guard case .cannotResetOpenFile(let url) = error as? StoreError else { return false }
            return url == file
        }
        // left alone
        #expect(try await other.count(of: Other.self) == 0)
        #expect(try tables().contains("Q_ResetThing"))
    }

    @Test
    func itsProtectionIsKept() async throws {
        try seed(incompatible)
        let store = try Store(storing: ResetThing.self, location: .file(file, protection: .complete), onIncompatibleSchema: .reset)
        #expect(store.wasReset)
        let flag = Store.FileProtection.complete.openFlag
        #expect(await store.writerFlags & flag == flag)
        try await store.save(ResetThing(id: 1))
    }

    @Test
    func memoryStoresIgnoreIt() async throws {
        let store = try Store(storing: ResetThing.self, location: .memory, onIncompatibleSchema: .reset)
        #expect(store.wasReset == false)
        try await store.save(ResetThing(id: 1))
    }

    @Test
    func theDefaultMigratorThrowsByDefault() async throws {
        try seed(incompatible)
        #expect(DefaultMigrator().onIncompatibleSchema == .throw)
        #expect { try Store(schema: Schema(types: [ResetThing.self]), location: .file(file)) } throws: { error in
            guard case .incompatibleTable("Q_ResetThing", _) = error as? StoreError else { return false }
            return true
        }
        #expect(try tables().contains("Unrelated"))
    }

    @Test
    func theDefaultMigratorResets() async throws {
        try seed(incompatible)
        let schema = try Schema(types: [ResetThing.self])
        let store = try Store(schema: schema, location: .file(file), migrator: DefaultMigrator(onIncompatibleSchema: .reset))
        #expect(store.wasReset)
        #expect(try tables().contains("Unrelated") == false)
        // its changes are recorded in the new file, not the one that was deleted
        try await store.save(ResetThing(id: 1))
        #expect(try await store.rows("SELECT name FROM SwiftStorage_changes").isEmpty == false)
    }

    /// Migrates only the way `DefaultMigrator` does, without any way to reset.
    private struct PlainMigrator: StoreMigrator {
        func migrate(to schema: Schema, using connection: any SQLExecutor) throws {
            try DefaultMigrator(onIncompatibleSchema: .reset).migrate(to: schema, using: connection)
        }
    }

    @Test
    func otherMigratorsDontReset() async throws {
        try seed(incompatible)
        let schema = try Schema(types: [ResetThing.self])
        #expect { try Store(schema: schema, location: .file(file), migrator: PlainMigrator()) } throws: { error in
            guard case .incompatibleTable("Q_ResetThing", _) = error as? StoreError else { return false }
            return true
        }
        #expect(try tables().contains("Unrelated"))

        try FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(atPath: file.path(percentEncoded: false) + "-wal")
        try? FileManager.default.removeItem(atPath: file.path(percentEncoded: false) + "-shm")
        let store = try Store(schema: schema, location: .file(file), migrator: PlainMigrator())
        #expect(store.wasReset == false)
        try await store.save(ResetThing(id: 1))
        #expect(try await store.fetchAll(ResetThing.self) == [ResetThing(id: 1)])
    }
}
