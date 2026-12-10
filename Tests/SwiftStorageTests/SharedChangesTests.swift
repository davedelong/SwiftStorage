//
//  SharedChangesTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLiteSyntax
import Synchronization
import Testing
@testable import SwiftStorage

struct SharedPerson: Identifiable, Equatable { var id: Int; var name = "name"; var tags = Array<String>() }
struct SharedNote: Identifiable, Equatable { var id: Int }

/// What a store in another process would do to a file.
///
/// SQLite treats another connection just like another process, but there can't be another `Store`.
@MainActor
private final class OtherProcess {

    let schema: SwiftStorage.Schema
    let connection: Connection
    let notice: ChangeNotice

    init(_ url: URL, like store: Store) async throws {
        self.schema = await store.schema
        self.connection = try Connection(location: .file(url))
        try connection.setOwner(store)
        self.notice = ChangeNotice(try #require(await store.noticeName))
        notice.listen { }
    }

    func save(_ values: Any..., posting: Bool = true) throws {
        try connection.transaction { _ in try StoreOperations(schema: schema, executor: connection).save(values) }
        if posting { notice.post() }
    }

    func execute(_ sql: String) throws {
        try connection.execute(sql)
        notice.post()
    }
}

extension Store {
    fileprivate var noticeName: String? { connection.file?.noticeName }
    fileprivate var version: Int { notifier.version }
    fileprivate func tables(changedSince version: Int) -> Set<Name<Table>> { notifier.tables(changedSince: version) }
}

@Suite(.temporaryFolder) @MainActor
struct SharedChangesTests {

    private let folder: URL
    private var file: URL { folder.appending(path: "store.db") }

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    private func store() async throws -> Store {
        let store = try Store(storing: SharedPerson.self, SharedNote.self, location: .file(file))
        try await store.save(SharedPerson(id: 1))
        return store
    }

    /// Long enough for a notice to have arrived.
    private func wait() async throws { try await Task.sleep(for: .milliseconds(200)) }

    // MARK: - Other processes' changes

    @Test
    func queriesAreUpdated() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let people = store.observeAll(SharedPerson.self)
        try await until { people.values.count == 1 }

        try other.save(SharedPerson(id: 2, tags: ["a"]))
        try await until { people.values.map(\.id) == [1, 2] }
        try other.save(SharedPerson(id: 2, name: "new", tags: ["a"]))
        try await until { people.values.last?.name == "new" }
        try other.execute("DELETE FROM Q_SharedPerson WHERE id = 1")
        try await until { people.values.map(\.id) == [2] }
        #expect(people.error == nil)
    }

    @Test
    func onlyTheTablesThatChanged() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let before = await store.version
        try other.save(SharedNote(id: 1))
        try await until { await store.version > before }
        #expect(await store.tables(changedSince: before) == ["Q_SharedNote"])

        let next = await store.version
        try other.save(SharedPerson(id: 1, tags: ["new"]))
        try await until { await store.version > next }
        #expect(await store.tables(changedSince: next) == ["Q_SharedPerson_tags"])
    }

    @Test
    func unrecordedChangesCouldBeToAnything() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let before = await store.version
        try other.execute("INSERT INTO Q_SharedNote VALUES (4)")
        try await until { await store.version > before }
        #expect(await store.tables(changedSince: before) == ["Q_SharedNote", "Q_SharedPerson", "Q_SharedPerson_tags"])
    }

    @Test
    func unrecordedChangesCouldBeToAnyTableThereIsNow() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let people = store.observeAll(SharedPerson.self)
        try await until { people.values.count == 1 }
        // `ANALYZE` makes one of SQLite's own tables
        try other.connection.execute("CREATE TABLE added (x); ANALYZE")
        #expect(try await store.rows("SELECT count(*) FROM sqlite_schema WHERE name = 'sqlite_stat1'") == [[.integer(1)]])
        await store.findOtherChanges()

        let before = await store.version
        try other.execute("INSERT INTO Q_SharedPerson VALUES (2, 'other')")
        try await until { people.values.map(\.name) == ["name", "other"] }
        #expect(await store.tables(changedSince: before) == ["Q_SharedNote", "Q_SharedPerson", "Q_SharedPerson_tags", "added"])
        #expect(people.error == nil)
    }

    @Test
    func changesAreFoundWithoutANotice() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let before = await store.version
        try other.save(SharedPerson(id: 2), posting: false)
        try await store.save(SharedNote(id: 1))
        #expect(await store.version == before + 1)
        #expect(await store.tables(changedSince: before) == ["Q_SharedPerson", "Q_SharedNote"])
    }

    @Test
    func rolledBackChangesAreNotRecorded() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let rows = try await store.rows("SELECT * FROM SwiftStorage_changes")
        let before = await store.version

        struct Failure: Error { }
        await #expect(throws: StoreError.self) {
            try await store.transaction { transaction in
                try transaction.save(SharedNote(id: 1))
                throw Failure()
            }
        }
        #expect(try await store.rows("SELECT * FROM SwiftStorage_changes") == rows)

        // it didn't lose track of anything either
        try other.save(SharedPerson(id: 2), posting: false)
        await #expect(throws: StoreError.self) {
            try await store.transaction { transaction in
                try transaction.save(SharedNote(id: 1))
                throw Failure()
            }
        }
        #expect(await store.version == before)
        await store.findOtherChanges()
        #expect(await store.tables(changedSince: before) == ["Q_SharedPerson"])
    }

    @Test
    func bothAtOnce() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        let people = store.observeAll(SharedPerson.self)
        for id in 100 ..< 150 {
            try other.save(SharedPerson(id: id))
            try await store.save(SharedPerson(id: id + 1000))
        }
        try await until { people.values.count == 101 }
        #expect(people.error == nil)
    }

    @Test
    func waitingForAnotherProcessToFinishWriting() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        try other.connection.execute("BEGIN IMMEDIATE")
        let save = Task { try await store.save(SharedPerson(id: 5)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await store.count(of: SharedPerson.self) == 1)
        try other.connection.execute("COMMIT")
        try await save.value
        #expect(try await store.count(of: SharedPerson.self) == 2)
    }

    @Test
    func valuesThatAreNotLoadedYet() async throws {
        let store = try await store()
        let other = try await OtherProcess(file, like: store)
        try await store.transaction { transaction in
            for id in 0 ..< 200 { try transaction.save(SharedPerson(id: id, name: "old")) }
        }
        let people = store.observeAll(SharedPerson.self) { $0.id.ascending() }
        try await until { people.values.count == 200 }

        // these don't affect it, so it keeps moving to newer snapshots
        let values = people.values
        for id in 0 ..< 5 {
            let before = await store.version
            try other.save(SharedNote(id: id))
            try await until { await store.version > before }
        }
        #expect(try await store.rows("PRAGMA wal_checkpoint(PASSIVE)").first.map { $0[1] == $0[2] } == true)
        #expect(values[150].name == "old")

        try other.save(SharedPerson(id: 199, name: "new"))
        try await until { people.values[199].name == "new" }
        #expect(people.values.count == 200)
    }

    /// Uses SQLite's command-line tool.
    @Test
    func aRealProcess() async throws {
        let store = try await store()
        let people = store.observeAll(SharedPerson.self)
        try await until { people.values.count == 1 }
        func run(_ path: String, _ arguments: String...) throws {
            let process = try Process.run(URL(filePath: path), arguments: arguments)
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
        let name = try #require(await store.noticeName)
        try run("/usr/bin/sqlite3", file.path(percentEncoded: false), "INSERT INTO Q_SharedPerson VALUES (2, 'other')")
        try run("/usr/bin/notifyutil", "-s", name, "1", "-p", name)
        try await until { people.values.map(\.name) == ["name", "other"] }
    }

    // MARK: - This process's changes

    @Test
    func changesAreOnlyReportedOnce() async throws {
        let store = try await store()
        let before = await store.version
        for id in 2 ..< 12 { try await store.save(SharedPerson(id: id)) }
        try await wait()
        #expect(await store.version == before + 10)
    }

    @Test
    func noticesArePosted() async throws {
        let store = try await store()
        let count = Mutex(0)
        let notice = ChangeNotice(try #require(await store.noticeName))
        notice.listen { count.withLock { $0 += 1 } }
        try await store.save(SharedNote(id: 1))
        try await until { count.withLock { $0 } > 0 }

        // not for something that doesn't change anything, or a notice of its own
        try await wait()
        let before = count.withLock { $0 }
        try await store.save(SharedNote(id: 1))
        _ = try await store.fetchAll(SharedNote.self)
        notice.post()
        try await wait()
        #expect(count.withLock { $0 } == before)
    }

    @Test
    func changesAreRecorded() async throws {
        let store = try await store()
        func recorded() async throws -> Array<Array<SQLiteValue>> {
            try await store.rows("SELECT name, version FROM SwiftStorage_changes ORDER BY name")
        }
        #expect(try await recorded() == [[.text("Q_SharedPerson"), .integer(1)]])
        try await store.save(SharedNote(id: 1), SharedPerson(id: 1, name: "new"))
        try await store.save(SharedNote(id: 2))
        #expect(try await recorded() == [[.text("Q_SharedNote"), .integer(3)], [.text("Q_SharedPerson"), .integer(2)]])
    }

    @Test
    func reopeningRightAway() async throws {
        for id in 0 ..< 50 {
            let store = try Store(storing: SharedNote.self, location: .file(file))
            try await store.save(SharedNote(id: id))
            let before = await store.version
            await store.findOtherChanges()
            #expect(await store.version == before)
        }
    }

    @Test
    func onlyConnectionsThatWriteToFilesShareChanges() throws {
        let store = try Store(storing: SharedNote.self, location: .memory)
        let memory = try Connection(location: .memory)
        try memory.setOwner(store)
        #expect(memory.sharedChanges == nil)

        let writer = try Connection(location: .file(file))
        #expect(writer.sharedChanges == nil)
        try writer.setOwner(store)
        #expect(writer.sharedChanges != nil)

        let reader = try Connection(location: .file(file), readOnly: true)
        try reader.setOwner(store)
        #expect(reader.sharedChanges == nil)
    }

    @Test
    func openingThrowsIfChangesCannotBeShared() async throws {
        // not the columns it needs
        try Connection(location: .file(file)).execute("CREATE TABLE SwiftStorage_changes (other)")
        #expect(throws: StoreError.self) { try Store(storing: SharedNote.self, location: .file(file)) }

        // and it doesn't still have the file open
        try await Store.destroy(at: .file(file))
        _ = try await store()
    }

    @Test
    func inMemoryStoresDoNothing() async throws {
        let store = try Store(storing: SharedNote.self, location: .memory)
        try await store.save(SharedNote(id: 1))
        await store.findOtherChanges()
        #expect(store.notifier.isShared == false)
        #expect(try await store.rows("SELECT * FROM sqlite_schema WHERE name = 'SwiftStorage_changes'").isEmpty)
    }
}
