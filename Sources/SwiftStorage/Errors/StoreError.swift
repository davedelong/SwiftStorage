//
//  StoreError.swift
//  ORM
//
//  Created by Dave DeLong on 11/28/26.
//

import Foundation

public enum StoreError: Error {
    
    case schema(SchemaError)
    
    case sqlite(SQLiteError)
    
    /// The database file can't be used right now, because of its `FileProtection`. It can be once the device is unlocked.
    case fileProtected(URL)
    
    /// The store was destroyed, so it can't be used any more.
    case destroyed
    
    /// A table the schema needs already exists in the database, but with an incompatible definition.
    case incompatibleTable(String, Array<TableIncompatibility>)
    
    /// The database file is incompatible with the schema, but it can't be reset because another store in this process has it open.
    case cannotResetOpenFile(URL)
    
    case cannotSaveNilValue(_ type: any Any.Type)
    case typeNotPartOfSchema(_ type: any Any.Type)
    
    /// A stored value can't be turned back into the field it was saved from, e.g. after the database was edited by hand.
    case unreadableValue(_ type: any Any.Type, field: String)
    /// A stored value couldn't be assembled from its fields.
    case cannotConstruct(_ type: any Any.Type, reason: String)
    /// A value can't be deleted, e.g. because another stored value requires it.
    case cannotDelete(_ type: any Any.Type, reason: String)
    /// A value can't be updated, e.g. because its id would change.
    case cannotUpdate(_ type: any Any.Type, reason: String)
    
    /// A filter names a property that isn't one of the type's stored fields, such as a computed property.
    case unknownKeyPath(_ type: any Any.Type, AnyKeyPath)
    /// A filter names a stored field that can't be filtered on, such as a collection or relationship.
    case unsupportedKeyPath(_ type: any Any.Type, field: String, reason: String)
    /// A filter compares against a value that has no stored form.
    case unsupportedValue(_ type: any Any.Type)
    /// The text of a `Filter.sql(_:)` isn't a complete SQL expression.
    case invalidSQL(String, reason: String)
    
    case unknown(any Error)
    
    internal init(_ error: any Error) {
        if let store = error as? StoreError {
            self = store
        } else if let schema = error as? SchemaError {
            self = .schema(schema)
        } else if let sqlite = error as? SQLiteError {
            if sqlite.isClosed {
                self = .destroyed
            } else {
                self = sqlite.protectedFile.map { .fileProtected($0) } ?? .sqlite(sqlite)
            }
        } else {
            self = .unknown(error)
        }
    }
    
}
