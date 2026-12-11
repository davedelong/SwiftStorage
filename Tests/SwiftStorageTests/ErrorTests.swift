//
//  ErrorTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import Testing
@testable import SwiftStorage

struct ErrorTests {

    // MARK: - SchemaError

    @Test
    func schemaErrorsAreEqualWhenTheyHaveTheSameDetails() {
        let errors: Array<SchemaError> = [
            .emptySchema, .unsupportedType(Int.self), .unsupportedType(String.self), .emptyType(Int.self), .invalidFieldName(Int.self, "a"), .invalidFieldName(Int.self, "b"),
            .invalidFieldName(String.self, "a"), .reservedTypeName(Int.self), .reservedTypeName(String.self), .reservedFieldName(Int.self, "a"), .reservedFieldName(Int.self, "b"), .reservedFieldName(String.self, "a"),
            .invalidIdentifierType(Int.self), .identifierCannotBeOptional(Int.self), .invalidNestedOptional(Int.self, "a"),
            .multiValueFieldsCannotBeOptional(Int.self, "a"), .multiValueFieldsCannotBeNested(Int.self, "a"), .multiValueFieldsCannotNestOptionals(Int.self, "a"),
            .dictionaryKeyCannotBeOptional(Int.self, "a"), .dictionaryKeyMustBePrimitive(Int.self, "a"),
        ]
        for (i, l) in errors.enumerated() {
            for (j, r) in errors.enumerated() { #expect((l == r) == (i == j), "\(l) and \(r)") }
        }
    }

    // MARK: - SQLiteError

    @Test
    func sqliteErrorsDescribeThemselves() {
        #expect(SQLiteError(code: 14, message: "no", handle: nil).description == "SQLite error 14: no")
        #expect(SQLiteError(code: SQLITE_BUSY, message: nil, handle: nil).description == "SQLite error 5: database is locked")
        #expect(SQLiteError(code: nil, message: nil, handle: nil).code == SQLITE_ERROR)
    }

    @Test
    func sqliteErrorsComeFromTheHandle() throws {
        let connection = try Connection(location: .memory)
        try connection.withHandle { handle in
            sqlite3_exec(handle, "SELECT * FROM missing", nil, nil, nil)
            let error = SQLiteError(code: nil, message: nil, handle: handle)
            #expect(error.code == SQLITE_ERROR)
            #expect(error.message == "no such table: missing")
        }
    }

    @Test
    func otherErrorsFromAHandleAreSQLiteErrors() throws {
        let connection = try Connection(location: .memory)
        #expect { try connection.withHandle { _ in throw CancellationError() } } throws: { error in
            (error as? SQLiteError)?.code == SQLITE_ERROR && "\(error)".contains("CancellationError")
        }
    }

    // MARK: - StoreError

    @Test
    func storeErrorsWrapOtherErrors() {
        if case .schema(.emptySchema) = StoreError(SchemaError.emptySchema) { } else { Issue.record("not a schema error") }
        if case .sqlite(let error) = StoreError(SQLiteError(code: 1, message: "x", handle: nil)), error.message == "x" { } else { Issue.record("not a SQLite error") }
        if case .fileProtected = StoreError(StoreError.fileProtected(URL(filePath: "/x"))) { } else { Issue.record("wrapped again") }
        if case .unknown(let error) = StoreError(CancellationError()), error is CancellationError { } else { Issue.record("not unknown") }
    }

    @Test
    func storesOfUnsupportedTypes() {
        #expect { try Store(storing: Int.self, location: .memory) } throws: { error in
            if case .schema(.emptySchema)? = error as? StoreError { return true }
            return false
        }
    }

    /// Runs `body` with a store whose only table is gone.
    private func withoutTable(_ body: (Store) async throws -> Void) async throws {
        let store = try Store(schema: try Schema(FilterPet.self), location: .memory)
        try await store.save(FilterPet(name: "Rex"))
        _ = try await store.rows("DROP TABLE Q_FilterPet")
        await #expect {
            try await body(store)
        } throws: { error in
            if case .sqlite(let error)? = error as? StoreError { return error.message.contains("no such table") }
            return false
        }
    }

    @Test
    func readingWithoutATable() async throws {
        try await withoutTable { _ = try await $0.fetchAll(FilterPet.self) }
        // without await, it's a different overload
        func fetchAll(_ store: isolated Store) async throws { _ = try await store.fetchAll(FilterPet.self) as Array<FilterPet> }
        try await withoutTable { try await fetchAll($0) }
        try await withoutTable { _ = try await $0.fetch(FilterPet.self) { $0.name == "Rex" } }
        try await withoutTable { _ = try await $0.count(of: FilterPet.self) }
        try await withoutTable { _ = try await $0.exists(FilterPet.self) }
    }

    @Test
    func writingWithoutATable() async throws {
        try await withoutTable { try await $0.save(FilterPet(name: "Tom")) }
    }

    // MARK: - Values that don't match their types

    @Test
    func insertingTheWrongType() throws {
        let schema = try Schema(SchemaPerson.self)
        var inserter = ValueInserter(schema: schema, executor: try Connection(location: .memory))
        #expect { try inserter.add(FilterPet(name: "Rex"), as: .for(FilterPet.self)) } throws: { isNotInSchema($0, FilterPet.self) }
        #expect { try inserter.add(FilterPet(name: "Rex"), as: .for(SchemaPerson.self)) } throws: { isNotInSchema($0, FilterPet.self) }
    }

    @Test
    func deletingTheWrongType() throws {
        var deleter = ValueDeleter(schema: try Schema(SchemaPerson.self))
        #expect { try deleter.add(FilterPet(name: "Rex"), as: .for(SchemaPerson.self)) } throws: { isNotInSchema($0, SchemaPerson.self) }
    }

    @Test
    func buildingAValueWithoutARow() throws {
        var builder = ValueBuilder(schema: try Schema(SchemaPerson.self), rows: StoredRows())
        #expect { try builder.construct(.for(SchemaPerson.self), id: .integer(1)) } throws: { error in
            if case .cannotConstruct(let type, let reason)? = error as? StoreError { return isEqual(type, SchemaPerson.self) && reason.contains("no row") }
            return false
        }
    }

    private func isNotInSchema(_ error: any Error, _ expected: any Any.Type) -> Bool {
        if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, expected) }
        return false
    }
}
