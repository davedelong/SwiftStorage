//
//  Schema.swift
//  ORM
//
//  Created by Dave DeLong on 11/22/26.
//

import Foundation

internal struct Schema: Sendable {
    
    private let types: Array<TypeDescriptor>
    
    internal private(set) var storedTables: Array<StoredTable>
    
    private var directTables: Dictionary<ObjectIdentifier, StoredTable>
    
    internal init(_ first: any Any.Type, _ others: any Any.Type...) throws(SchemaError) {
        let types = [first] + others
        try self.init(types: types)
    }
    
    internal init(types: Array<any Any.Type>) throws(SchemaError) {
        var unprocessed = types.map { TypeDescriptor.for($0) }
        var seen = Set<TypeDescriptor.ID>()
        
        var types = Array<TypeDescriptor>()
        
        while unprocessed.isEmpty == false {
            let next = unprocessed.removeFirst()
            // an id refers to a value that has to be stored too
            if let referenced = next.referencedType { unprocessed.append(referenced) }
            // resolve away optionality, so that `T` and `T?` are the same core type
            let type = next.resolvedTypeDescriptor
            
            guard seen.insert(type.id).inserted == true else { continue }
            if type.isValid == false { throw .unsupportedType(type.rawType) }
            
            // queue transitive types first, so that collections' element types are reached too
            unprocessed.append(contentsOf: type.storedTypes)
            
            guard type.isComposite else { continue }
            
            if Schema.isReserved(String(describing: type.rawType)) { throw .reservedTypeName(type.rawType) }
            if let field = type.fields?.first(where: { Schema.isReserved($0.name) }) { throw .reservedFieldName(type.rawType, field.name) }

            types.append(type)
        }
        
        if types.isEmpty { throw .emptySchema }
        
        var tables = Array<StoredTable>()
        for type in types {
            tables.append(contentsOf: try StoredTable.tables(for: type))
        }
        
        let tableNames = tables.map(\.defaultTableName)
        if let prefix = tableNames.longestCommonPrefix(), let lastPeriod = prefix.lastIndex(of: ".") {
            let charsToDrop = prefix.distance(from: prefix.startIndex, to: lastPeriod) + 1
            for i in tables.indices {
                let newName = String(tables[i].defaultTableName.dropFirst(charsToDrop))
                tables[i].overrideTableName = newName
            }
        }
        
        self.types = types
        self.storedTables = tables
        self.directTables = tables.keyed(by: \.directTypeDescriptor?.id)
        
        for i in storedTables.indices {
            storedTables[i].resolveStatements(using: self)
        }
        
        self.directTables = self.storedTables.keyed(by: \.directTypeDescriptor?.id)
    }
    
    internal func directTable(for type: ObjectIdentifier) -> StoredTable? { directTables[type] }
    
    /// The tables holding the multi-value fields of the type identified by `type`.
    internal func multiValueTables(for type: ObjectIdentifier) -> Array<StoredTable> {
        storedTables.filter {
            if case .multiValue(let owner, _) = $0.kind { return owner.id == type }
            return false
        }
    }
    
    /// SwiftStorage names its own tables, indexes, and triggers with these prefixes, so stored types and fields can't use them.
    internal static let reservedPrefixes = ["Q_", "QSS_"]
    
    /// Whether `name` begins with a reserved prefix. SQLite ignores case in names, so this does too.
    internal static func isReserved(_ name: String) -> Bool {
        let name = name.uppercased()
        return reservedPrefixes.contains { name.hasPrefix($0) }
    }
    
    internal var coreTypes: Array<any Any.Type> { types.map(\.rawType) }
    
}
