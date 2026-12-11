//
//  SchemaError.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//


import Foundation

public enum SchemaError: Error {
    
    /// There are no types in the schema
    case emptySchema
    
    /// One of the types present in the schema is an unsupported type, like a class or actor
    case unsupportedType(any Any.Type)
    
    /// One of the types present in the schema has no fields, so there's nothing to save
    case emptyType(any Any.Type)
    
    /// The type contains a stored property with a disallowed name.
    /// For example, it has an `id` field, but the type is not `Identifiable`.
    case invalidFieldName(any Any.Type, String)
    
    /// The name of a type in the schema begins with a prefix that SwiftStorage reserves for itself, `Q_` or `QSS_`.
    /// Like SQLite, the check ignores case, so `q_` and `qss_` are reserved too.
    case reservedTypeName(any Any.Type)
    
    /// A stored property of the type has a name that begins with a prefix that SwiftStorage reserves for itself, `Q_` or `QSS_`.
    /// Like SQLite, the check ignores case, so `q_` and `qss_` are reserved too.
    case reservedFieldName(any Any.Type, String)
    
    /// An Identifiable's id must be a primitive, or a struct made only of (non-optional) primitives and structs like it
    case invalidIdentifierType(any Any.Type)
    
    /// An Identifiable's id may not be an optional value
    case identifierCannotBeOptional(any Any.Type)
    
    /// A schema type cannot hold nested optionals
    case invalidNestedOptional(any Any.Type, String)
    
    /// The type contains an optional collection, like an `Array<T>?`
    case multiValueFieldsCannotBeOptional(any Any.Type, String)
    
    /// The type contains a collection inside a collection, like an `Array<Set<T>>`
    case multiValueFieldsCannotBeNested(any Any.Type, String)
    
    /// The type contains a collection that holds optionals, like a `Dictionary<String, Int?>`
    case multiValueFieldsCannotNestOptionals(any Any.Type, String)
    
    /// The type contains a dictionary with optional keys, like a `Dictionary<String?, Int>`
    case dictionaryKeyCannotBeOptional(any Any.Type, String)
    
    /// The type contains a dictionary with non-primitive keys, like `Dictionary<Person, String>`
    case dictionaryKeyMustBePrimitive(any Any.Type, String)
}

extension SchemaError: Equatable {
    
    public static func ==(lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
            case (.emptySchema, .emptySchema):
                return true
            case (.unsupportedType(let l), .unsupportedType(let r)):
                return isEqual(l, r)
            case (.emptyType(let l), .emptyType(let r)):
                return isEqual(l, r)
                
            case (.invalidFieldName(let lT, let lN), .invalidFieldName(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
            case (.reservedTypeName(let l), .reservedTypeName(let r)):
                return isEqual(l, r)
            case (.reservedFieldName(let lT, let lN), .reservedFieldName(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
            case (.invalidIdentifierType(let l), .invalidIdentifierType(let r)):
                return isEqual(l, r)
            case (.identifierCannotBeOptional(let l), .identifierCannotBeOptional(let r)):
                return isEqual(l, r)
            case (.invalidNestedOptional(let lT, let lN), .invalidNestedOptional(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
                
            case (.multiValueFieldsCannotBeOptional(let lT, let lN), .multiValueFieldsCannotBeOptional(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
            case (.multiValueFieldsCannotBeNested(let lT, let lN), .multiValueFieldsCannotBeNested(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
            case (.multiValueFieldsCannotNestOptionals(let lT, let lN), .multiValueFieldsCannotNestOptionals(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
            case (.dictionaryKeyCannotBeOptional(let lT, let lN), .dictionaryKeyCannotBeOptional(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
            case (.dictionaryKeyMustBePrimitive(let lT, let lN), .dictionaryKeyMustBePrimitive(let rT, let rN)):
                return isEqual(lT, rT) && lN == rN
                
            default:
                return false
        }
    }
    
}
