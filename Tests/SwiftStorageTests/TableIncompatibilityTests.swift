//
//  TableIncompatibilityTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Testing
import SQLiteSyntax
@testable import SwiftStorage

struct TableIncompatibilityTests {

    private func column(_ definition: String) throws -> ColumnDefinition {
        try #require(try CreateTableStatement(parsing: "CREATE TABLE t (\(definition))").columns.first)
    }

    private func diff(from old: String, to new: String) throws -> (Array<TableIncompatibility>, Array<AlterTableStatement>) {
        try CreateTableStatement(parsing: new).diff(from: old)
    }

    // MARK: - Descriptions

    @Test
    func descriptions() throws {
        #expect(TableIncompatibility.unreadableDefinition(sql: "x y").description == "unable to parse existing definition: x y")
        #expect(TableIncompatibility.cannotAlterPrimaryKey.description == "The primary key of a table cannot be altered")
        #expect(TableIncompatibility.cannotAlterColumnNullability(try column("age INTEGER")).description == "Cannot alter nullability of age")
        #expect(TableIncompatibility.invalidColumnType("age", oldType: .integer, newType: .text).description == "Cannot change type of column 'age' from INTEGER to TEXT")
        #expect(TableIncompatibility.invalidColumnType("age", oldType: nil, newType: nil).description == "Cannot change type of column 'age' from none to none")
        #expect(TableIncompatibility.mismatchedTableConstraints(existing: [], expected: []).description == "table constraints are [], expected []")
        #expect(TableIncompatibility.mismatchedTableOptions(existing: [], expected: []).description == "table options are [], expected []")
    }

    @Test
    func requiredColumnsAreNamed() throws {
        #expect(TableIncompatibility.cannotAddRequiredColumn(try column("age INTEGER NOT NULL")).description
                == "Adding column 'age' requires it be nullable or provide a default value")
    }

    // MARK: - Untyped columns

    @Test
    func untypedColumnsMatch() throws {
        let result = try diff(from: "CREATE TABLE t (a, b)", to: "CREATE TABLE t (a, b)")
        #expect(result.0 == [])
        #expect(result.1 == [])
    }

    @Test
    func onlyBlobsCanBecomeUntyped() throws {
        #expect(try diff(from: "CREATE TABLE t (a BLOB)", to: "CREATE TABLE t (a)").0 == [])
        #expect(try diff(from: "CREATE TABLE t (a)", to: "CREATE TABLE t (a BLOB)").0 == [])
        #expect(try diff(from: "CREATE TABLE t (a TEXT)", to: "CREATE TABLE t (a)").0 == [.invalidColumnType("a", oldType: .text, newType: nil)])
    }

    // MARK: - Adding columns

    @Test
    func requiredColumnsWithADefaultCanBeAdded() throws {
        let result = try diff(from: "CREATE TABLE t (a TEXT)", to: "CREATE TABLE t (a TEXT, b INTEGER NOT NULL DEFAULT 1)")
        #expect(result.0 == [])
        #expect(result.1.count == 1)
    }

    @Test
    func requiredColumnsThatAreGeneratedCanBeAdded() throws {
        let result = try diff(from: "CREATE TABLE t (a TEXT)", to: "CREATE TABLE t (a TEXT, b TEXT NOT NULL GENERATED ALWAYS AS (a) VIRTUAL)")
        #expect(result.0 == [])
        #expect(result.1.count == 1)
    }
}
