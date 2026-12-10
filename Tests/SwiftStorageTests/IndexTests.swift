//
//  IndexTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct IndexPlace: Hashable { var city: String }
struct IndexTag: Identifiable, Hashable { var id: String }

/// Has an integer id, so its to-one relationships' owners are rowids.
struct IndexPerson: Identifiable {
    var id: Int
    var home: IndexPlace
    var work: IndexPlace?
    var tag: IndexTag
    var tags: Set<IndexTag>
    var places: Array<IndexPlace>
    var named: Dictionary<String, IndexTag>
    var words: Array<String>
    var ratings: Dictionary<String, Int>
    var friends: Array<IndexPerson>
}

/// Has a text id.
struct IndexTeam: Identifiable {
    var id: String
    var captain: IndexPerson
    var mascot: IndexTag?
    var words: Set<String>
}

/// Has a generated id.
struct IndexLog {
    var person: IndexPerson
    var tags: Set<IndexTag>
}

struct IndexTests {

    private func store(_ location: Store.Location = .memory) throws -> Store {
        try Store(storing: IndexTeam.self, IndexLog.self, location: location)
    }

    /// The columns that refer to other tables' rows, but that can't be used to find the rows that do.
    private func unindexedReferences(in store: Store) async throws -> Array<String> {
        var unindexed = Array<String>()
        for row in try await store.rows("SELECT name FROM sqlite_schema WHERE type = 'table' AND name LIKE 'Q~_%' ESCAPE '~'") {
            let table = try #require(row[0].string)
            let indexed = try await store.rows("""
                SELECT c.name FROM pragma_index_list(?1) i JOIN pragma_index_info(i.name) c WHERE c.seqno = 0 AND i.partial = 0
                """, [.text(table)]).map { $0[0] }
            // a table's only INTEGER primary key is its rowid, which doesn't need an index
            let keys = try await store.rows("SELECT name, type FROM pragma_table_info(?1) WHERE pk > 0", [.text(table)])
            let rowids = keys.count == 1 && keys[0][1] == .text("INTEGER") ? [keys[0][0]] : []

            for reference in try await store.rows(#"SELECT "from" FROM pragma_foreign_key_list(?1)"#, [.text(table)]) {
                if indexed.contains(reference[0]) == false, rowids.contains(reference[0]) == false {
                    unindexed.append("\(table).\(reference[0].string ?? "?")")
                }
            }
        }
        return unindexed
    }

    @Test
    func everyReferenceIsIndexed() async throws {
        let store = try store()
        #expect(try await store.rows("SELECT count(*) FROM sqlite_schema, pragma_foreign_key_list(name) WHERE type = 'table'") != [[.integer(0)]])
        #expect(try await unindexedReferences(in: store) == [])
    }

    @Test
    func indexNamesComeFromTheirTables() async throws {
        let store = try store()
        let names = try await store.rows("SELECT name, tbl_name FROM sqlite_schema WHERE type = 'index' AND sql IS NOT NULL")
        #expect(names.count == 11)
        #expect(names.allSatisfy { $0[0].string == "I_" + ($0[1].string ?? "") + "_value" })
    }

    @Test
    func missingIndexesAreAddedToFiles() async throws {
        try await withTemporaryFolder { folder in
            let url = folder.appending(path: "store.db")
            do {
                let store = try store(.file(url))
                for row in try await store.rows("SELECT name FROM sqlite_schema WHERE type = 'index' AND sql IS NOT NULL") {
                    try await store.execute("DROP INDEX \"\(row[0].string ?? "")\"")
                }
                #expect(try await unindexedReferences(in: store).count == 11)
            }
            // once for the missing ones, and again to see that having them isn't a problem
            for _ in 0 ..< 2 {
                let store = try store(.file(url))
                #expect(try await unindexedReferences(in: store) == [])
            }
        }
    }

    private func plan<T>(_ filter: SwiftStorage.Filter<T>, in store: Store) async throws -> Array<String> {
        let select = try store.idSelect(Query(matching: filter))
        return try await store.rows("EXPLAIN QUERY PLAN " + select.sql.description, select.bindings).compactMap { $0.last?.string }
    }

    /// Whether only the table being fetched from is read all the way through.
    private func scansOnce(_ plan: Array<String>) -> Bool {
        plan.filter { $0.hasPrefix("SCAN") }.count <= 1 && plan.contains { $0.hasPrefix("SEARCH") }
    }

    @Test
    func relationshipFiltersUseIndexes() async throws {
        let store = try store()
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.home.city == "Oslo" }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.work.city == "Oslo" }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.tag.id == "x" }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexTeam> { $0.captain.home.city == "Oslo" }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexTeam> { $0.mascot.id == "x" }, in: store)))
    }

    @Test
    func collectionFiltersUseIndexes() async throws {
        let store = try store()
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.tags.contains { $0.id == "x" } }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.places.contains { $0.city == "Oslo" } }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.friends.contains { $0.home.city == "Oslo" } }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexPerson> { $0.words.contains("x") }, in: store)))
        #expect(scansOnce(try await plan(Filter<IndexTeam> { $0.words.contains("x") }, in: store)))
    }

    @Test
    func deletingUsesIndexes() async throws {
        // SQLite looks for rows that refer to a deleted one, which would mean reading all of them
        let store = try store()
        for table in ["Q_IndexPerson_tag", "Q_IndexPerson_tags", "Q_IndexPerson_places", "Q_IndexPerson_friends", "Q_IndexTeam_mascot"] {
            for column in ["owner", "value"] {
                let plan = try await store.rows("EXPLAIN QUERY PLAN SELECT 1 FROM \(table) WHERE \(column) = ?")
                #expect(plan.allSatisfy { $0.last?.string?.hasPrefix("SEARCH") == true }, "\(table).\(column)")
            }
        }
    }
}
