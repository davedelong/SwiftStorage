//
//  SchemaTests.swift
//  ORM
//
//  Created by Dave DeLong on 11/22/26.
//

import Foundation
import Testing
@testable import SwiftStorage
import SQLiteSyntax

// Declared at file scope (and not fileprivate) so that `String(reflecting:)`,
// and therefore the generated table names, is stable and readable.
struct SchemaPerson: Identifiable {
    let id: Int
    let name: String
    let nickname: String?
}

struct SchemaNote {
    let text: String
    let pinned: Bool
}

struct SchemaTagged {
    let title: String
    let tags: Set<Int>
}

struct SchemaLabeled {
    let title: String
    let labels: Set<String>
}

struct SchemaTests {
    
    // MARK: - Core types
    
    @Test
    func singleCoreType() throws {
        struct A {
            let a: String
        }
        
        let s = try Schema(A.self)
        #expect(s.coreTypes.count == 1)
    }
    
    @Test
    func multipleCoreType() throws {
        struct A {
            let a: String
        }
        struct B {
            let b: String
        }
        
        let s = try Schema(A.self, B.self)
        #expect(s.coreTypes.count == 2)
    }
    
    @Test
    func transitiveCoreType() throws {
        struct A {
            let a: String
            let b: B
        }
        struct B {
            let b: String
        }
        
        let s = try Schema(A.self)
        #expect(s.coreTypes.count == 2)
    }
    
    @Test func emptySchema() {
        #expect(throws: SchemaError.emptySchema, performing: { try Schema(String.self) })
    }
    
    @Test func invalidSchema() {
        class C { }
        #expect(throws: SchemaError.unsupportedType(C.self), performing: { try Schema(C.self) })
    }
    
    // MARK: - Field validation
    
    @Test func emptyType() {
        struct S { }
        #expect(throws: SchemaError.emptyType(S.self), performing: { try Schema(S.self) })
    }
    
    @Test func invalidIDType() {
        struct S: Identifiable {
            let id: ID
        }
        struct ID: Hashable { }
        // the error carries the offending id type, not the type that declares it
        #expect(throws: SchemaError.invalidIdentifierType(ID.self), performing: { try Schema(S.self) })
    }
    
    @Test func optionalIDType() {
        struct S: Identifiable {
            let id: String?
        }
        #expect(throws: SchemaError.identifierCannotBeOptional(S.self), performing: { try Schema(S.self) })
    }
    
    @Test func nestedOptional() {
        struct S {
            let name: String??
        }
        #expect(throws: SchemaError.invalidNestedOptional(S.self, "name"), performing: { try Schema(S.self) })
    }
    
    @Test func optionalSet() {
        struct S {
            var names: Set<String>?
        }
        #expect(throws: SchemaError.multiValueFieldsCannotBeOptional(S.self, "names"), performing: { try Schema(S.self) })
    }
    
    @Test func nestedSet() {
        struct S {
            var names: Set<Set<String>>
        }
        #expect(throws: SchemaError.multiValueFieldsCannotBeNested(S.self, "names"), performing: { try Schema(S.self) })
    }
    
    @Test func nestedOptionalsSet() {
        struct S {
            var names: Set<String?>
        }
        #expect(throws: SchemaError.multiValueFieldsCannotNestOptionals(S.self, "names"), performing: { try Schema(S.self) })
    }
    
    @Test func optionalKeys() {
        struct S {
            var names: Dictionary<String?, String>
        }
        #expect(throws: SchemaError.dictionaryKeyCannotBeOptional(S.self, "names"), performing: { try Schema(S.self) })
    }
    
    @Test func primitiveKeys() {
        struct S {
            var names: Dictionary<A, String>
        }
        struct A: Hashable {
            let a: String
        }
        #expect(throws: SchemaError.dictionaryKeyMustBePrimitive(S.self, "names"), performing: { try Schema(S.self) })
    }
    
    @Test func invalidTransitiveTypeFailsSchema() {
        // validation covers types pulled in transitively, not just the ones passed in
        struct Outer {
            let inner: Inner
        }
        struct Inner {
            let name: String??
        }
        #expect(throws: SchemaError.invalidNestedOptional(Inner.self, "name"), performing: { try Schema(Outer.self) })
    }
    
    // MARK: - Reserved names
    
    @Test func reservedTypeNames() {
        struct Q_Thing { let a: String }
        struct QSS_Thing { let a: String }
        #expect(throws: SchemaError.reservedTypeName(Q_Thing.self), performing: { try Schema(Q_Thing.self) })
        #expect(throws: SchemaError.reservedTypeName(QSS_Thing.self), performing: { try Schema(QSS_Thing.self) })
    }
    
    @Test func reservedTypeNamesIgnoreCase() {
        // SQLite ignores case in names
        struct q_thing { let a: String }
        struct Qss_Thing { let a: String }
        #expect(throws: SchemaError.reservedTypeName(q_thing.self), performing: { try Schema(q_thing.self) })
        #expect(throws: SchemaError.reservedTypeName(Qss_Thing.self), performing: { try Schema(Qss_Thing.self) })
    }
    
    @Test func reservedIdentifiableTypeName() {
        struct Q_Thing: Identifiable { let id: Int }
        #expect(throws: SchemaError.reservedTypeName(Q_Thing.self), performing: { try Schema(Q_Thing.self) })
    }
    
    @Test func reservedFieldNames() {
        struct A { let Q_a: String }
        struct B { let name: String; let QSS_b: Int? }
        struct C { let QSS_c: Set<String> }
        #expect(throws: SchemaError.reservedFieldName(A.self, "Q_a"), performing: { try Schema(A.self) })
        #expect(throws: SchemaError.reservedFieldName(B.self, "QSS_b"), performing: { try Schema(B.self) })
        #expect(throws: SchemaError.reservedFieldName(C.self, "QSS_c"), performing: { try Schema(C.self) })
    }
    
    @Test func reservedFieldNamesIgnoreCase() {
        struct A { let q_a: String }
        struct B { let qss_b: String }
        #expect(throws: SchemaError.reservedFieldName(A.self, "q_a"), performing: { try Schema(A.self) })
        #expect(throws: SchemaError.reservedFieldName(B.self, "qss_b"), performing: { try Schema(B.self) })
    }
    
    @Test func reservedNamesInTransitiveTypes() {
        // types reached through fields, collections, and references are checked too
        struct Q_Inner { let a: String }
        struct HasInner { let inner: Q_Inner }
        struct Element { let QSS_e: String }
        struct HasElements { let elements: Array<Element> }
        struct Value { let q_v: String }
        struct HasValues { let values: Dictionary<String, Value> }
        #expect(throws: SchemaError.reservedTypeName(Q_Inner.self), performing: { try Schema(HasInner.self) })
        #expect(throws: SchemaError.reservedFieldName(Element.self, "QSS_e"), performing: { try Schema(HasElements.self) })
        #expect(throws: SchemaError.reservedFieldName(Value.self, "q_v"), performing: { try Schema(HasValues.self) })
    }
    
    @Test func reservedNameOfANestedType() throws {
        // only a type's own name counts, not the names of the types it's nested in
        enum Q_Namespace { struct Thing { let a: String } }
        enum Namespace { struct Q_Thing { let a: String } }
        _ = try Schema(Q_Namespace.Thing.self)
        #expect(throws: SchemaError.reservedTypeName(Namespace.Q_Thing.self), performing: { try Schema(Namespace.Q_Thing.self) })
    }
    
    @Test func namesThatOnlyLookReserved() throws {
        struct Q { let Q: String; let QSS: String; let QS_a: String; let Qa_b: String; let SQ_a: String; let a_Q_b: String; let quantity: Int }
        struct QSSThing { let qss: String }
        struct Quote { let QSSa_: String }
        _ = try Schema(Q.self, QSSThing.self, Quote.self)
    }
    
    @Test func reservedPrefixesCoverInternalTables() throws {
        // the names SwiftStorage gives its own tables use the reserved prefixes
        #expect(Schema.isReserved(SharedChanges.tableName))
        let tables = try Schema(SchemaTagged.self).storedTables
        #expect(tables.isEmpty == false)
        #expect(tables.allSatisfy { Schema.isReserved($0.tableName.value) })
    }
    
    // MARK: - Stored tables
    
    @Test
    func schemaHasTablesForEveryCoreType() throws {
        let schema = try Schema(SchemaPerson.self, SchemaNote.self)
        #expect(Set(schema.storedTables.map(\.kind)) == [
            .direct(TypeDescriptor.for(SchemaPerson.self)),
            .direct(TypeDescriptor.for(SchemaNote.self)),
        ])
    }
    
    @Test
    func schemaHasTablesForTransitiveTypes() throws {
        let schema = try Schema(Book.self)
        let names = Set(schema.storedTables.map(\.tableName.value))
        #expect(names.isSuperset(of: [
            "Q_Book",
            "Q_Author",       // via a single relationship
            "Q_Chapter",      // only via `chapters: Array<Chapter>`
            "Q_Book_tags",
        ]))
    }
    
    @Test
    func schemaHasNoDuplicateTables() throws {
        // Author is reached as `Author`, `Author?`, and `Set<Author>`
        let schema = try Schema(Book.self)
        let names = schema.storedTables.map(\.tableName.value)
        #expect(names.count == Set(names).count, "\(names)")
    }
    
    @Test
    func schemaWithMultiValueFieldHasRelationshipTable() throws {
        let schema = try Schema(SchemaTagged.self)
        #expect(schema.storedTables.map(\.kind) == [
            .direct(TypeDescriptor.for(SchemaTagged.self)),
            .multiValue(TypeDescriptor.for(SchemaTagged.self), "tags"),
        ])
    }
    
    @Test
    func stringSetIsNotANestedMultiValue() throws {
        // `String` is a `Sequence`, but must not be treated as a nested multi-value
        let schema = try Schema(SchemaLabeled.self)
        #expect(schema.storedTables.count == 2)
    }
    
    // MARK: - Table generation
    
    @Test
    func typeWithoutCollectionsProducesOnlyABaseTable() throws {
        let tables = try Schema(SchemaPerson.self).storedTables
        #expect(tables.map(\.kind) == [.direct(TypeDescriptor.for(SchemaPerson.self))])
    }
    
    @Test
    func identifiableTypeTable() throws {
        let table = try baseTable(for: SchemaPerson.self)
        
        #expect(table.tableName.value == "Q_SchemaPerson")
        #expect(table.columns == [
            .primaryKey(name: "id", type: ColumnType(Int.self), autoincrement: false),
            .direct(name: "name", type: .text, canBeOptional: false),
            .direct(name: "nickname", type: .text, canBeOptional: true),
        ])
        #expect(table.primaryKeyNames == ["id"])
    }
    
    @Test
    func unidentifiedTypeGetsImplicitID() throws {
        let table = try baseTable(for: SchemaNote.self)
        
        #expect(table.columns == [
            .primaryKey(name: "id", type: .integer, autoincrement: true),
            .direct(name: "text", type: .text, canBeOptional: false),
            .direct(name: "pinned", type: .integer, canBeOptional: false),
        ])
        #expect(table.primaryKeyNames == ["id"])
    }
    
    @Test
    func idColumnIsFirst() throws {
        struct Late: Identifiable {
            let name: String
            let id: String
        }
        let table = try baseTable(for: Late.self)
        #expect(table.columnNames.first == "id")
    }
    
    @Test
    func createTableSQL() throws {
        let table = try baseTable(for: SchemaPerson.self)
        let sql = try table.create.sql()
        
        #expect(sql.hasPrefix("CREATE TABLE IF NOT EXISTS"))
        #expect(sql.contains("Q_SchemaPerson"))
        #expect(sql.contains("PRIMARY KEY"))
        #expect(sql.contains("NOT NULL"))
        #expect(sql.hasSuffix("STRICT"))
    }
    
    @Test
    func baseTableHasNoCompositePrimaryKeyConstraint() throws {
        // the single "id" primary key is declared on the column itself
        let table = try baseTable(for: SchemaPerson.self)
        #expect(table.primaryKeyConstraintColumns == nil)
    }
    
}
