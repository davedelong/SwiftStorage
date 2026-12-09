//
//  SchemaError.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//


import Foundation

public enum SchemaError: Error, Equatable {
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
    
    case emptySchema
    
    // One of the types present in the schema is an unsupported type,
    // like a class or actor
    case unsupportedType(any Any.Type)
    
    // one of the types present in the schema has no fields,
    // so there's nothing to save
    case emptyType(any Any.Type)
    
    case invalidFieldName(any Any.Type, String)
    
    // an Identifiable's id must be a primitive, or a struct made only of (non-optional) primitives and structs like it
    case invalidIdentifierType(any Any.Type)
    
    // an Identifiable's id may not be an optional value
    case identifierCannotBeOptional(any Any.Type)
    
    // A schema type cannot hold nested optionals
    case invalidNestedOptional(any Any.Type, String)
    
    case multiValueFieldsCannotBeOptional(any Any.Type, String)
    case multiValueFieldsCannotBeNested(any Any.Type, String)
    case multiValueFieldsCannotNestOptionals(any Any.Type, String)
    
    case dictionaryKeyCannotBeOptional(any Any.Type, String)
    case dictionaryKeyMustBePrimitive(any Any.Type, String)
}
