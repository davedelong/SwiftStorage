//
//  TableCompatibility.swift
//  ORM
//
//  Created by Dave DeLong on 11/28/26.
//

import SQLiteSyntax

/// A reason a table already in the database can't be used to store what the schema describes.
public enum TableIncompatibility: Equatable, Sendable, CustomStringConvertible {
    /// The existing table's `CREATE TABLE` statement couldn't be parsed.
    case unreadableDefinition(sql: String)
    
    case cannotAlterPrimaryKey
    
    /// The schema has a field that can't be nil, and there are already stored values that wouldn't have one.
    case cannotAddRequiredColumn(ColumnDefinition)
    
    /// The schema has a relationship that can't be nil, and there are already stored values that wouldn't have one.
    case cannotAddRequiredRelationship(_ field: String)
    
    case invalidColumnType(Name<Column>, oldType: TypeName?, newType: TypeName?)
    
    /// The column holds a different integer type, such as `Int8` instead of `Int`, and there are stored values that it can't hold.
    case invalidIntegerType(Name<Column>, oldType: String, newType: String)
    
    /// The column holds a `Float` instead of a `Double`, and there are stored values, which might not be exact.
    case invalidFloatingPointType(Name<Column>, oldType: String, newType: String)
    
    case cannotAlterColumnNullability(ColumnDefinition)
    
    /// The table-level constraints (such as a composite primary key) differ.
    case mismatchedTableConstraints(existing: Array<TableConstraint>, expected: Array<TableConstraint>)
    
    /// The table options (such as `STRICT`) differ.
    case mismatchedTableOptions(existing: Array<TableOptions.OptionsElement>, expected: Array<TableOptions.OptionsElement>)

    public var description: String {
        switch self {
            case .unreadableDefinition(let sql):
                return "unable to parse existing definition: \(sql)"
            case .cannotAlterPrimaryKey:
                return "The primary key of a table cannot be altered"
            case .cannotAddRequiredColumn(let col):
                return "Adding column '\(col.name.value)' requires it be nullable or provide a default value"
            case .cannotAddRequiredRelationship(let field):
                return "Adding '\(field)' requires it be optional"
            case .invalidColumnType(let name, oldType: let old, newType: let new):
                return "Cannot change type of column '\(name.value)' from \(old?.sqlDescription ?? "none") to \(new?.sqlDescription ?? "none")"
            case .invalidIntegerType(let name, oldType: let old, newType: let new):
                return "Cannot change column '\(name.value)' from \(old) to \(new), because it has values that don't fit"
            case .invalidFloatingPointType(let name, oldType: let old, newType: let new):
                return "Cannot change column '\(name.value)' from \(old) to \(new), because it has values that might not fit"
            case .cannotAlterColumnNullability(let col):
                return "Cannot alter nullability of \(col.name.value)"
            case .mismatchedTableConstraints(let existing, let expected):
                return "table constraints are \(existing), expected \(expected)"
            case .mismatchedTableOptions(let existing, let expected):
                return "table options are \(existing), expected \(expected)"
        }
    }
}

extension CreateTableStatement {
    
    /// What's different about a table in the database. The problems might not be, depending on what's in it.
    func diff(from existingSQL: String) -> (Array<TableIncompatibility>, Array<AlterTableStatement>) {
        guard let existing = try? CreateTableStatement(parsing: existingSQL) else {
            return ([.unreadableDefinition(sql: existingSQL)], [])
        }
        
        var problems = Array<TableIncompatibility>()
        var alterations = Array<AlterTableStatement>()
        
        let oldColumns = existing.columns.keyed(by: \.name)
        let newColumns = self.columns.keyed(by: \.name)
        
        // columns that aren't needed anymore can be safely dropped, mostly
        let columnsToDrop = Set(oldColumns.keys).subtracting(newColumns.keys)
        for drop in columnsToDrop {
            let oldCol = oldColumns[drop]!
            
            // the primary key cannot be removed
            if oldCol.isPrimaryKey {
                problems.append(.cannotAlterPrimaryKey)
                continue
            }
            
            let alter = AlterTableStatement(tableName: self.tableName, action: .drop(column: drop))
            alterations.append(alter)
        }
        
        let columnsToAdd = Set(newColumns.keys).subtracting(oldColumns.keys)
        for add in columnsToAdd {
            let def = newColumns[add]!
            
            // a primary key cannot be added
            if def.isPrimaryKey {
                problems.append(.cannotAlterPrimaryKey)
                continue
            }
            
            // columns can be added if they are nullable, have a default value, or are generated
            guard def.isNullable || def.hasDefaultValue || def.isGenerated else {
                problems.append(.cannotAddRequiredColumn(def))
                continue
            }
            
            let alter = AlterTableStatement(tableName: self.tableName, action: .add(column: def))
            alterations.append(alter)
        }
        
        let columnsToCheck = Set(newColumns.keys).intersection(oldColumns.keys)
        for col in columnsToCheck {
            let oldCol = oldColumns[col]!
            let newCol = newColumns[col]!
            
            // make sure types match
            var columnTypeIsOK = true
            switch (oldCol.typeName, newCol.typeName) {
                case (.none, .none):
                    // this is ok
                    break
                case (.none, .some(let newType)):
                    // missing column type has blob affinity,
                    // so *adding* a type to an un-typed column must match affinity
                    if newType != .blob {
                        columnTypeIsOK = false
                        problems.append(.invalidColumnType(col, oldType: nil, newType: newType))
                    }
                case (.some(let oldType), .some(let newType)):
                    if oldType != newType {
                        columnTypeIsOK = false
                        problems.append(.invalidColumnType(col, oldType: oldType, newType: newType))
                    }
                case (.some(let oldType), .none):
                    if oldType != .blob {
                        columnTypeIsOK = false
                        problems.append(.invalidColumnType(col, oldType: oldType, newType: nil))
                    }
            }
            guard columnTypeIsOK else { continue }
            
            // a column made before integer types were recorded could hold any of them
            if let oldType = oldCol.recordedIntegerType, let newType = newCol.recordedIntegerType, oldType != newType {
                problems.append(.invalidIntegerType(col, oldType: oldType.rawValue, newType: newType.rawValue))
            }
            if let oldType = oldCol.recordedFloatingPointType, let newType = newCol.recordedFloatingPointType, oldType != newType {
                problems.append(.invalidFloatingPointType(col, oldType: oldType.rawValue, newType: newType.rawValue))
            }
            
            // can add nullability but not remove it
            switch (oldCol.isNullable, newCol.isNullable) {
                case (false, false):
                    break
                case (false, true):
                    // a column may become nullable
                    alterations.append(AlterTableStatement(tableName: self.tableName, action: .alter(column: col, change: .dropNotNull)))
                    break
                case (true, true):
                    break
                case (true, false):
                    // this is ok if all existing values are non-null
                    problems.append(.cannotAlterColumnNullability(newCol))
                    continue
            }
        }
        
        if Set(existing.constraints) != Set(self.constraints) {
            problems.append(.mismatchedTableConstraints(existing: existing.constraints, expected: self.constraints))
        }
        
        if Set(existing.options) != Set(self.options) {
            problems.append(.mismatchedTableOptions(existing: existing.options, expected: self.options))
        }
        
        return (problems, alterations)
        
    }
}

extension ColumnDefinition {
    
    private func hasAnyConstraint(where matches: (ColumnConstraint.Constraint) -> Bool) -> Bool {
        constraints.lazy.compactMap(\.constraint).contains(where: matches)
    }
    
    /// A column is nullable unless it has a `NOT NULL` constraint.
    fileprivate var isNullable: Bool { hasAnyConstraint(where: \.isNotNull) == false }
    fileprivate var hasDefaultValue: Bool { hasAnyConstraint(where: \.isDefaultValue) }
    fileprivate var isPrimaryKey: Bool { hasAnyConstraint(where: \.isPrimaryKey) }
    fileprivate var isGenerated: Bool { hasAnyConstraint(where: \.isGenerated) }
}

extension ColumnConstraint.Constraint {
    var isNotNull: Bool {
        if case .notNull = self { return true }
        return false
    }
    
    var isPrimaryKey: Bool {
        if case .primaryKey = self { return true }
        return false
    }
    
    var isGenerated: Bool {
        if case .generated = self { return true }
        return false
    }
    
    var isDefaultValue: Bool {
        if case .default = self { return true }
        return false
    }
}

extension Syntax {
    fileprivate var sqlDescription: String { (try? sql()) ?? String(describing: self) }
}
