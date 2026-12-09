//
//  StoreTests.swift
//  ORM
//
//  Created by Dave DeLong on 11/27/26.
//

import Foundation
import Testing
@testable import SwiftStorage
import SQLiteSyntax
import SQLite3

struct StoreTests {
    
    @Test
    func createStoreWithSingleType() throws {
        let schema = try Schema(SchemaNote.self)
        let types = schema.coreTypes.map(ObjectIdentifier.init)
        _ = try Store(schema: schema, location: .memory)
        
        #expect(types == [ObjectIdentifier(SchemaNote.self)])
    }
    
    @Test
    func createStoreWithMultipleTypes() throws {
        let schema = try Schema(SchemaPerson.self, SchemaNote.self)
        let types = Set(schema.coreTypes.map(ObjectIdentifier.init))
        _ = try Store(schema: schema, location: .memory)
        
        #expect(types == [ObjectIdentifier(SchemaPerson.self), ObjectIdentifier(SchemaNote.self)])
    }
    
    @Test
    func createStoreWithMultiValueField() throws {
        let schema = try Schema(SchemaTagged.self)
        _ = try Store(schema: schema, location: .memory)
    }
    
    @Test
    func createStoreWithRelationships() throws {
        let schema = try Schema(Book.self)
        _ = try Store(schema: schema, location: .memory)
    }

    // MARK: - Database file

    @Test
    func fileStoreCreatesDatabaseWithTables() async throws {
        try await withTemporaryDatabase { url in
            let schema = try Schema(Book.self)
            let expected = Set(schema.storedTables.map(\.tableName))
            let store = try Store(schema: schema, location: .file(url))

            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
            #expect(try await store.sqlTableNames == expected)
        }
    }

    @Test
    func fileStoreReopensExistingDatabase() async throws {
        // existing tables that already match the schema are left alone
        try await withTemporaryDatabase { url in
            _ = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            let store = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            #expect(try await store.sqlTableNames == ["Q_SchemaPerson"])
        }
    }

    @Test
    func unopenableLocationThrows() throws {
        let url = URL(filePath: "/this/directory/does/not/exist/db.sqlite")
        #expect(throws: StoreError.self) {
            _ = try Store(schema: try Schema(SchemaNote.self), location: .file(url))
        }
    }

    // MARK: - One store per file

    @Test
    func fileAlreadyOpenThrows() async throws {
        try await withTemporaryDatabase { url in
            let store = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            for _ in 1 ... 2 {
                // a failed attempt doesn't make the file available
                #expect(try isAlreadyOpen(url))
            }
            // the second store's table wasn't added
            #expect(try await store.sqlTableNames == ["Q_SchemaPerson"])
        }
    }

    @Test
    func fileAlreadyOpenAtAnotherPathThrows() throws {
        try withTemporaryDatabase { url in
            let manager = FileManager.default
            let directory = url.deletingLastPathComponent()
            let link = directory.appending(path: "link.sqlite")
            let folder = directory.appending(path: "folder", directoryHint: .isDirectory)
            let folderLink = directory.appending(path: "folderLink")

            let store = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            try manager.createSymbolicLink(at: link, withDestinationURL: url)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.createSymbolicLink(at: folderLink, withDestinationURL: directory)

            #expect(try isAlreadyOpen(link))
            #expect(try isAlreadyOpen(folder.appending(path: "../store.sqlite")))
            #expect(try isAlreadyOpen(folderLink.appending(path: "store.sqlite")))
            withExtendedLifetime(store) { }
        }
    }

    @Test
    func fileCanBeReopenedOnceItsStoreIsGone() throws {
        try withTemporaryDatabase { url in
            var store: Store? = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            #expect(try isAlreadyOpen(url))
            withExtendedLifetime(store) { }

            store = nil
            #expect(try isAlreadyOpen(url) == false)
        }
    }

    @Test
    func fileCanBeReopenedAfterAStoreFailsToOpen() throws {
        try withTemporaryDatabase { url in
            try seed(url, "CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, nickname TEXT) STRICT; INSERT INTO Q_SchemaPerson (id) VALUES (1)")
            for _ in 1 ... 2 {
                // the same failure both times, rather than the file being open
                #expect(try storeFailure(schema: try Schema(SchemaPerson.self), url: url) != nil)
            }
        }
        try withTemporaryDatabase { url in
            try Data("This isn't a database, but it's long enough to look like one might be here.".utf8).write(to: url)
            #expect(throws: StoreError.self) { try Store(schema: try Schema(SchemaPerson.self), location: .file(url)) }
            try FileManager.default.removeItem(at: url)
            #expect(try isAlreadyOpen(url) == false)
        }
    }

    @Test
    func differentFilesCanBeOpenAtOnce() throws {
        try withTemporaryDatabase { url in
            let store = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            let other = try Store(schema: try Schema(SchemaPerson.self), location: .file(url.deletingLastPathComponent().appending(path: "other.sqlite")))
            withExtendedLifetime((store, other)) { }
        }
    }

    @Test
    func replacedFileCanBeOpened() throws {
        try withTemporaryDatabase { url in
            // SQLite complains if the file itself is moved or deleted, so this changes what its path leads to
            let manager = FileManager.default
            let directory = url.deletingLastPathComponent()
            let link = directory.appending(path: "link")
            let (old, new) = (directory.appending(path: "old"), directory.appending(path: "new"))
            for folder in [old, new] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }

            try manager.createSymbolicLink(at: link, withDestinationURL: old)
            let store = try Store(schema: try Schema(SchemaPerson.self), location: .file(link.appending(path: "store.sqlite")))
            try manager.removeItem(at: link)
            try manager.createSymbolicLink(at: link, withDestinationURL: new)
            #expect(try isAlreadyOpen(link.appending(path: "store.sqlite")) == false)
            #expect(try isAlreadyOpen(old.appending(path: "store.sqlite")))
            withExtendedLifetime(store) { }
        }
    }

    @Test
    func memoryStoresAreIndependent() async throws {
        let a = try Store(schema: try Schema(SchemaPerson.self), location: .memory)
        let b = try Store(schema: try Schema(SchemaNote.self), location: .memory)
        #expect(try await a.sqlTableNames == ["Q_SchemaPerson"])
        #expect(try await b.sqlTableNames == ["Q_SchemaNote"])
    }

    @Test
    func onlyOneOfManyStoresOpensAFile() async throws {
        try await withTemporaryDatabase { url in
            let stores = await withTaskGroup(of: Result<Store, any Error>.self) { group in
                for _ in 0 ..< 20 {
                    group.addTask { Result { try Store(schema: try Schema(SchemaPerson.self), location: .file(url)) } }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            #expect(stores.count { (try? $0.get()) != nil } == 1)
            for case .failure(let error) in stores {
                guard case .alreadyOpen(url) = error as? StoreError else {
                    Issue.record(error)
                    continue
                }
            }
        }
    }

    // MARK: - Migrating existing tables
    // The decisions themselves are covered by TableDiffTests; these check that the store applies them.
    // SchemaPerson's table is `id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL, nickname TEXT`, STRICT

    @Test
    func migrationAddsNewOptionalColumn() throws {
        try withTemporaryDatabase { url in
            try seed(url, "CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL) STRICT")
            _ = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            #expect(try columnNames(of: "Q_SchemaPerson", in: url) == ["id", "name", "nickname"])
        }
    }

    @Test
    func migrationDropsUnusedColumn() throws {
        try withTemporaryDatabase { url in
            try seed(url, "CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL, nickname TEXT, age INTEGER) STRICT")
            _ = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            #expect(try columnNames(of: "Q_SchemaPerson", in: url) == ["id", "name", "nickname"])
        }
    }

    @Test
    func migrationKeepsExistingRows() async throws {
        try await withTemporaryDatabase { url in
            try seed(url, """
                CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL) STRICT;
                INSERT INTO Q_SchemaPerson (id, name) VALUES (1, 'Ada');
                """)
            let s = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            #expect(try await s.count(of: SchemaPerson.self) == 1)
        }
    }

    @Test
    func migrationCreatesMissingTables() async throws {
        try await withTemporaryDatabase { url in
            try seed(url, "CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL, nickname TEXT) STRICT")
            let store = try Store(schema: try Schema(SchemaPerson.self, SchemaNote.self), location: .file(url))
            #expect(try await store.sqlTableNames == ["Q_SchemaPerson", "Q_SchemaNote"])
        }
    }

    @Test
    func unrelatedExistingTablesAreLeftAlone() async throws {
        try await withTemporaryDatabase { url in
            try seed(url, "CREATE TABLE Other (whatever BLOB NOT NULL)")
            let store = try Store(schema: try Schema(SchemaPerson.self), location: .file(url))
            #expect(try await store.sqlTableNames == ["Other", "Q_SchemaPerson"])
        }
    }

    @Test
    func incompatibleTableThrows() throws {
        try withTemporaryDatabase { url in
            // `name` is required, so it can't be added to existing rows
            try seed(url, "CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, nickname TEXT) STRICT; INSERT INTO Q_SchemaPerson (id) VALUES (1)")
            let name = try #require(try baseTable(for: SchemaPerson.self).columnDefinition("name"))

            let failure = try #require(try storeFailure(schema: try Schema(SchemaPerson.self), url: url))
            #expect(failure.table == "Q_SchemaPerson")
            #expect(failure.problems == [.cannotAddRequiredColumn(name)])
        }
    }

    @Test
    func incompatibilityChangesNothing() throws {
        // the Person table can't be migrated, so neither its droppable column nor the Note table may be touched
        try withTemporaryDatabase { url in
            try seed(url, "CREATE TABLE Q_SchemaPerson (id INTEGER NOT NULL PRIMARY KEY, nickname TEXT, age INTEGER) STRICT; INSERT INTO Q_SchemaPerson (id) VALUES (1)")

            #expect(try storeFailure(schema: try Schema(SchemaPerson.self, SchemaNote.self), url: url) != nil)

            let connection = try Connection(location: .file(url))
            #expect(Set(try connection.tableDefinitions.keys) == ["Q_SchemaPerson"])
            #expect(try columnNames(of: "Q_SchemaPerson", in: url) == ["id", "nickname", "age"])
        }
    }

    // MARK: - Helpers

    /// Runs `sql` against the database at `url` using a separate connection.
    private func seed(_ url: URL, _ sql: String) throws {
        try Connection(location: .file(url)).execute(sql)
    }

    /// The columns of `table` in the database at `url`, in declaration order.
    private func columnNames(of table: String, in url: URL, sourceLocation: SourceLocation = #_sourceLocation) throws -> Array<String> {
        let definitions = try Connection(location: .file(url)).tableDefinitions
        let sql = try #require(definitions[Name(table)], "no table \(table)", sourceLocation: sourceLocation)
        return try CreateTableStatement(parsing: sql).columns.map(\.name.value)
    }

    /// Opens a store over the database at `url`, returning the incompatibility it threw, or `nil` if it opened.
    private func storeFailure(schema: sending SwiftStorage.Schema, url: URL) throws -> (table: String, problems: Array<TableIncompatibility>)? {
        do {
            _ = try Store(schema: schema, location: .file(url))
            return nil
        } catch .incompatibleTable(let table, let problems) {
            return (table, problems)
        }
    }

    /// Whether another store already has the database at `url` open. If not, this opens one briefly.
    private func isAlreadyOpen(_ url: URL) throws -> Bool {
        do {
            _ = try Store(schema: try Schema(SchemaPerson.self, SchemaNote.self), location: .file(url))
            return false
        } catch StoreError.alreadyOpen(let file) {
            #expect(file == url)
            return true
        }
    }

    private func withTemporaryDatabase(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appending(path: "store.sqlite"))
    }

    private func withTemporaryDatabase(_ body: (URL) async throws -> Void) async throws {
        try await withTemporaryFolder { try await body($0.appending(path: "store.sqlite")) }
    }
}
