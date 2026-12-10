//
//  ChangeLogTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import struct SQLiteSyntax.Name
import enum SQLiteSyntax.Table
import struct SQLiteSyntax.SelectStatement
import Testing
@testable import SwiftStorage

struct ChangePerson: Identifiable { var id: String; var name = "name" }
struct ChangeNote { var text: String }
struct ChangeBook: Identifiable {
    var id: Int
    var title = "title"
    var author: ChangePerson
    var editor: ChangePerson? = nil
    var tags = Set<String>()
    var notes = Array<ChangeNote>()
    var ratings = Dictionary<String, Int>()
    var sequels = Array<ChangeBook>()
}
struct ChangeOther: Identifiable { var id: Int }

extension Store {
    /// The tables changed by `body`, and how many commits changed them.
    func changes(_ body: @Sendable (isolated Store) throws -> Void) rethrows -> (tables: Set<Name<Table>>, commits: Int) {
        let version = changes.version
        try body(self)
        return (changes.tables(changedSince: version), changes.version - version)
    }

    func tablesRead<T>(_ filter: Filter<T>, sort: Array<Sort<T>> = []) throws -> Set<Name<Table>> {
        try connection.tablesRead(by: idSelect(Query(matching: filter, sort: sort)).sql)
    }
}

struct ChangeLogTests {

    private let author = ChangePerson(id: "author")
    private let editor = ChangePerson(id: "editor")
    private var book: ChangeBook {
        ChangeBook(id: 1, author: author, editor: editor, tags: ["a"], notes: [ChangeNote(text: "n")], ratings: ["x": 1])
    }
    private let everyBookTable: Set<Name<Table>> = [
        "Q_ChangeBook", "Q_ChangeBook_author", "Q_ChangeBook_editor", "Q_ChangeBook_tags", "Q_ChangeBook_notes",
        "Q_ChangeBook_ratings", "Q_ChangePerson", "Q_ChangeNote",
    ]

    private func store() throws -> Store { try Store(storing: ChangeBook.self, ChangeOther.self, location: .memory) }

    // MARK: - The log

    @Test
    func versionsGoUpWithEachCommit() {
        let log = ChangeLog()
        #expect(log.version(of: ["a", "b"]) == 0)
        log.record(["a"])
        log.record(["b", "c"])
        log.record(["c"])

        #expect(log.version == 3)
        #expect(log.version(of: []) == 0)
        #expect(log.version(of: ["a"]) == 1)
        #expect(log.version(of: ["a", "b"]) == 2)
        #expect(log.version(of: ["A", "C"]) == 3)
        #expect(log.version(of: ["d"]) == 0)
        #expect(log.tables(changedSince: 0) == ["a", "b", "c"])
        #expect(log.tables(changedSince: 1) == ["b", "c"])
        #expect(log.tables(changedSince: 3) == [])
    }

    // MARK: - Connections

    private func connection() throws -> Connection {
        let connection = try Connection(location: .memory)
        try connection.execute("CREATE TABLE a (x UNIQUE); CREATE TABLE b (x)")
        return connection
    }

    @Test
    func statementsOutsideTransactionsCommitThemselves() throws {
        let connection = try connection()
        var commits = Array<Set<Name<Table>>>()
        connection.onCommit = { commits.append($0) }

        try connection.query("INSERT INTO a VALUES (1)")
        try connection.execute("UPDATE a SET x = 2; INSERT INTO b VALUES (1)")
        try connection.query("SELECT * FROM a")
        try connection.query("UPDATE a SET x = 3 WHERE x = 100")
        #expect(commits == [["a"], ["a", "b"]])
    }

    @Test
    func transactionsAreReportedOnce() throws {
        let connection = try connection()
        var commits = Array<Set<Name<Table>>>()
        connection.onCommit = { commits.append($0) }

        try connection.transaction { executor in
            try executor.query("INSERT INTO a VALUES (1)")
            try executor.query("INSERT INTO b VALUES (1)")
            try executor.query("DELETE FROM b WHERE x = 1")
            #expect(commits.isEmpty)
        }
        #expect(commits == [["a", "b"]])

        _ = try connection.transaction(deferred: true) { try $0.query("SELECT * FROM a") }
        #expect(commits.count == 1)
    }

    @Test
    func rollbacksAreNotReported() throws {
        struct Stop: Error { }
        let connection = try connection()
        var commits = Array<Set<Name<Table>>>()
        connection.onCommit = { commits.append($0) }

        #expect(throws: Stop.self) {
            try connection.transaction { executor in
                try executor.query("INSERT INTO a VALUES (1)")
                throw Stop()
            }
        }
        // nor is a statement that fails partway through
        #expect(throws: SQLiteError.self) { try connection.query("INSERT INTO a VALUES (5), (6), (5)") }
        #expect(commits.isEmpty)

        try connection.query("INSERT INTO b VALUES (1)")
        #expect(commits == [["b"]])
    }

    @Test
    func statementsBeforeAFailureAreReported() throws {
        let connection = try connection()
        var commits = Array<Set<Name<Table>>>()
        connection.onCommit = { commits.append($0) }

        #expect(throws: SQLiteError.self) { try connection.execute("INSERT INTO b VALUES (1); INSERT INTO nowhere VALUES (1)") }
        #expect(commits == [["b"]])
    }

    @Test
    func aFailedCommitIsNotReported() throws {
        let connection = try Connection(location: .memory)
        try connection.execute("CREATE TABLE a (x PRIMARY KEY); CREATE TABLE b (x REFERENCES a DEFERRABLE INITIALLY DEFERRED)")
        var commits = Array<Set<Name<Table>>>()
        connection.onCommit = { commits.append($0) }

        #expect(throws: SQLiteError.self) { try connection.transaction { try $0.query("INSERT INTO b VALUES (1)") } }
        #expect(commits.isEmpty)
    }

    @Test
    func theConnectionCanBeUsedWhenACommitIsReported() throws {
        let connection = try connection()
        var counts = Array<SQLiteValue>()
        connection.onCommit = { _ in
            guard let count = try? connection.query("SELECT count(*) FROM a").first?.first else { return }
            counts.append(count)
        }
        defer { connection.onCommit = nil }

        _ = try connection.transaction { try $0.query("INSERT INTO a VALUES (1), (2)") }
        #expect(counts == [.integer(2)])
    }

    // MARK: - Saving

    @Test
    func savingChangesEveryTableInvolved() async throws {
        let store = try store()
        let book = book
        let changes = try await store.changes { try $0.save(book) }
        #expect(changes == (everyBookTable, 1))
    }

    @Test
    func savingAgain() async throws {
        let store = try store()
        let book = book
        try await store.save(book)
        let changes = try await store.changes { try $0.save(book) }
        #expect(changes == ([], 0))
    }

    @Test
    func savingOnlyChangesTheTablesInvolved() async throws {
        let store = try store()
        try await store.save(book)
        let author = ChangePerson(id: "author", name: "new")
        #expect(try await store.changes { try $0.save(author) } == (["Q_ChangePerson"], 1))
        #expect(try await store.changes { try $0.save(ChangeOther(id: 1)) } == (["Q_ChangeOther"], 1))
        #expect(try await store.changes { try $0.save(ChangeOther(id: 2), ChangePerson(id: "new")) } == (["Q_ChangeOther", "Q_ChangePerson"], 1))
    }

    @Test
    func emptyingACollectionChangesItsTable() async throws {
        let store = try store()
        var book = ChangeBook(id: 1, author: author, tags: ["a"])
        try await store.save(book)
        book.tags = []
        let changed = book
        let tables = try await store.changes { try $0.save(changed) }.tables
        #expect(tables.contains("Q_ChangeBook_tags"))
        #expect(tables.contains("Q_ChangeBook_notes") == false)
    }

    @Test
    func failedSavesChangeNothing() async throws {
        struct Unstored { var x = 1 }
        let store = try store()
        let book = book
        let changes = await store.changes { store in
            #expect(throws: StoreError.self) { try store.save(book, Unstored()) }
        }
        #expect(changes == ([], 0))
    }

    // MARK: - Deleting

    @Test
    func deletingChangesEverythingThatGoesWithIt() async throws {
        let store = try store()
        let book = book
        try await store.save(book)
        // its author and editor exist in their own right, but not its notes
        #expect(try await store.changes { try $0.delete(book) } == (everyBookTable.subtracting(["Q_ChangePerson"]), 1))
    }

    @Test
    func deletingAnOptionalRelationshipsValueChangesTheRelationship() async throws {
        let store = try store()
        let editor = editor
        try await store.save(book)
        #expect(try await store.changes { try $0.delete(editor) } == (["Q_ChangePerson", "Q_ChangeBook_editor"], 1))
    }

    @Test
    func deletingACollectionsElementChangesTheCollection() async throws {
        let store = try store()
        let sequel = ChangeBook(id: 2, author: author)
        try await store.save(ChangeBook(id: 1, author: author, sequels: [sequel]))
        let tables = try await store.changes { try $0.delete(sequel) }.tables
        #expect(tables.contains("Q_ChangeBook_sequels"))
    }

    @Test
    func failedDeletesChangeNothing() async throws {
        let store = try store()
        let author = author
        try await store.save(book)
        let changes = await store.changes { store in
            #expect(throws: StoreError.self) { try store.delete(author) }
        }
        #expect(changes == ([], 0))
    }

    @Test
    func deletingWhatIsNotStoredChangesNothing() async throws {
        let store = try store()
        let book = book
        #expect(try await store.changes { try $0.delete(book) } == ([], 0))
        #expect(try await store.changes { try $0.deleteAll(ChangeBook.self) } == ([], 0))
    }

    @Test
    func deletingByFilter() async throws {
        let store = try store()
        try await store.save(ChangeOther(id: 1), ChangeOther(id: 2))
        let one = Filter<ChangeOther> { $0.id == 1 }
        #expect(try await store.changes { try $0.deleteAll(matching: one) } == (["Q_ChangeOther"], 1))
        #expect(try await store.changes { try $0.deleteAll(ChangeOther.self) } == (["Q_ChangeOther"], 1))
    }

    // MARK: - Reading

    @Test
    func readingChangesNothing() async throws {
        let store = try store()
        try await store.save(book)
        let filter = Filter<ChangeBook> { $0.author.name == "name" }
        let changes = try await store.changes { store in
            let all = try store.operations.fetchAll(ChangeBook.self)
            let matching = try store.operations.fetch(Query(matching: filter))
            let count = try store.operations.count(filter)
            let tables = try store.tablesRead(filter)
            #expect(all.count == 1 && matching.count == 1 && count == 1 && tables.isEmpty == false)
        }
        #expect(changes == ([], 0))
    }

    @Test
    func tablesAFilterReads() async throws {
        let store = try store()
        func tables(_ build: (Projection<ChangeBook, ChangeBook>) -> Filter<ChangeBook>) async throws -> Set<Name<Table>> {
            let filter = Filter(build)
            return try await store.tablesRead(filter)
        }

        #expect(try await store.tablesRead(Filter<ChangeBook>(and: [])) == ["Q_ChangeBook"])
        #expect(try await tables { $0.title == "a" } == ["Q_ChangeBook"])
        #expect(try await tables { $0.author.name == "a" } == ["Q_ChangeBook", "Q_ChangeBook_author", "Q_ChangePerson"])
        #expect(try await tables { $0.tags.contains("a") } == ["Q_ChangeBook", "Q_ChangeBook_tags"])
        #expect(try await tables { $0.ratings["x"] == 1 } == ["Q_ChangeBook", "Q_ChangeBook_ratings"])
        #expect(try await tables { $0.notes.isEmpty } == ["Q_ChangeBook", "Q_ChangeBook_notes"])
        #expect(try await tables { $0.notes.contains { $0.text == "a" } } == ["Q_ChangeBook", "Q_ChangeBook_notes", "Q_ChangeNote"])
        #expect(try await tables { book in Stored(ChangeOther.self).contains { $0.id == book.id } } == ["Q_ChangeBook", "Q_ChangeOther"])
        #expect(try await tables { _ in .sql { .exists(negated: false, SelectStatement.anyRow(of: "Q_ChangeOther")) } } == ["Q_ChangeBook", "Q_ChangeOther"])
    }

    @Test
    func tablesASortReads() async throws {
        let store = try store()
        let sort = Sort<ChangeBook>.sorts { [$0.author.name.ascending(), $0.notes.count.descending()] }
        #expect(try await store.tablesRead(Filter(and: []), sort: sort)
                == ["Q_ChangeBook", "Q_ChangeBook_author", "Q_ChangePerson", "Q_ChangeBook_notes"])
    }

    @Test
    func invalidSQLHasNoTables() throws {
        let connection = try Connection(location: .memory)
        #expect(throws: SQLiteError.self) { try connection.tablesRead(by: "SELECT * FROM nowhere") }
        // and the connection still works
        #expect(try connection.query("SELECT 1") == [[.integer(1)]])
    }

    @Test
    func tablesHoldingAType() throws {
        let schema = try Schema(ChangeBook.self, ChangeOther.self)
        // including its own, through `sequels`, only once
        #expect(schema.tables(holding: .for(ChangeBook.self)) == everyBookTable.union(["Q_ChangeBook_sequels"]))
        #expect(schema.tables(holding: .for(ChangeBook?.self)) == everyBookTable.union(["Q_ChangeBook_sequels"]))
        #expect(schema.tables(holding: .for(ChangePerson.self)) == ["Q_ChangePerson"])
        #expect(schema.tables(holding: .for(ChangeOther.self)) == ["Q_ChangeOther"])
        #expect(schema.tables(holding: .for(String.self)) == [])
    }
}
