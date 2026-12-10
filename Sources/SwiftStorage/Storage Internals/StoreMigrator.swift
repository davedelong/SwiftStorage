//
//  StoreMigrator.swift
//  ORM
//
//  Created by Dave DeLong on 11/28/26.
//

import SQLite3
import SQLiteSyntax

internal protocol StoreMigrator: Sendable {
    /// Makes the database's tables the ones that `schema` needs. If it can't, it doesn't change anything.
    func migrate(to schema: Schema, using connection: any SQLExecutor) throws

    /// Connects to the database at `location` for a store, and migrates it to `schema`.
    ///
    /// `wasReset` is whether its database had to be deleted and started over.
    func connect(to location: Store.Location, migrating schema: Schema, hooks: StatementHooks) throws -> sending (connection: Connection, wasReset: Bool)
}

extension StoreMigrator {

    func connect(to location: Store.Location, migrating schema: Schema, hooks: StatementHooks) throws -> sending (connection: Connection, wasReset: Bool) {
        let connection = try OpenFile.connect(to: location, hooks: hooks)
        try migrate(to: schema, using: connection)
        return (connection, false)
    }
}

struct DefaultMigrator: StoreMigrator {

    /// What to do with a database file that has tables it can't migrate.
    var onIncompatibleSchema: Store.IncompatibleSchemaAction = .throw

    func connect(to location: Store.Location, migrating schema: Schema, hooks: StatementHooks) throws -> sending (connection: Connection, wasReset: Bool) {
        let connection = try OpenFile.connect(to: location, hooks: hooks)
        do {
            try migrate(to: schema, using: connection)
            return (connection, false)
        } catch StoreError.incompatibleTable(let table, let problems) {
            // an in-memory database is always new, so there's nothing it could start over from
            guard onIncompatibleSchema == .reset, case .file(let url, _) = location else {
                throw StoreError.incompatibleTable(table, problems)
            }
            try OpenFile.reset(connection, at: url)
            let connection = try OpenFile.connect(to: location, hooks: hooks)
            try migrate(to: schema, using: connection)
            return (connection, true)
        }
    }

    func migrate(to schema: Schema, using connection: any SQLExecutor) throws {
        // Rebuilding a table drops the original, which mustn't delete everything that refers to it, or have to leave
        // triggers that still make sense. These can't be changed during a transaction.
        try connection.pragma("foreign_keys", set: .off)
        try connection.pragma("legacy_alter_table", set: .on)
        defer {
            try? connection.pragma("foreign_keys", set: .on)
            try? connection.pragma("legacy_alter_table", set: .off)
        }
        
        // all of it, so that nothing can change between being checked and being migrated
        try connection.transaction { _ in
            let existingTables = try connection.tableDefinitions
            let migrations = try schema.storedTables.map {
                try TableMigration(of: $0, from: existingTables, schema: schema, using: connection)
            }
            
            // convert the changes to SQL before attempting to execute any
            // this will catch any version requirement mismatches
            var statements = try migrations.flatMap { try $0.statements() }
            statements += try schema.storedTables.compactMap(\.index).map { try SQL($0) }
            // after every table, since a trigger can name any of them
            statements += try schema.storedTables.compactMap(\.cleanup).map { try SQL($0) }
            try statements.forEach { try connection.execute($0) }
            
            for migration in migrations where migration.needsRebuild {
                let name = migration.table.tableName
                guard try connection.pragma("foreign_key_check", .name(Name(value: name.value))).isEmpty else {
                    throw SQLiteError(code: SQLITE_CONSTRAINT, message: "\(name.value) refers to values that aren't stored", handle: nil)
                }
            }
        }
    }
}

/// What has to be done to a table.
private struct TableMigration {
    
    let table: StoredTable
    /// `nil` if it's a new table.
    private let existing: CreateTableStatement?
    private let alterations: Array<AlterTableStatement>
    /// SQLite can't change a column, so some changes need a new table that everything's copied to.
    private(set) var needsRebuild = false
    
    /// Throws if it can't be done, which can depend on what's stored.
    init(of table: StoredTable, from existingTables: Dictionary<Name<Table>, String>, schema: Schema, using executor: any SQLExecutor) throws {
        self.table = table
        let contents = TableContents(table: table, schema: schema, existingTables: existingTables, executor: executor)
        
        guard let existingSQL = existingTables[table.tableName] else {
            self.existing = nil
            self.alterations = []
            // everything that's already stored would be without one
            if let field = table.requiredRelationship, try contents.isMissingRelationships() {
                throw StoreError.incompatibleTable(table.tableName.value, [.cannotAddRequiredRelationship(field)])
            }
            return
        }
        
        let (problems, alterations) = table.create.diff(from: existingSQL)
        let remaining = try problems.filter { try contents.allow($0) == false }
        if remaining.isEmpty == false { throw StoreError.incompatibleTable(table.tableName.value, remaining) }
        
        self.existing = try CreateTableStatement(parsing: existingSQL)
        self.alterations = alterations
        // an alteration that isn't adding or dropping a column would need a newer SQLite
        self.needsRebuild = problems.isEmpty == false || alterations.contains { alteration in
            if case .alter = alteration.action { return true }
            return false
        }
    }
    
    func statements() throws -> Array<SQL> {
        guard let existing else { return [try SQL(table.create)] }
        guard needsRebuild else { return try alterations.map { try SQL($0) } }
        
        let temporary = Name<Table>("SwiftStorage_rebuilding")
        var create = table.create
        create.tableName = temporary
        
        let kept = Set(existing.columns.map(\.name))
        var columns = table.create.columns.filter { kept.contains($0.name) }.map(\.name)
        // values are fetched in this order. It's the same as an integer primary key
        if table.hasIntegerKey == false { columns.insert("rowid", at: 0) }
        
        let copy = InsertStatement(action: .insert(), tableName: temporary, columnNameList: ColumnNameList(columnNames: List(columns)),
                                   source: .rows(values: .selectStatement(Select.columns(columns, from: table.tableName))))
        return [
            try SQL(create),
            try SQL(copy),
            // along with its index and trigger, which are created again after this
            try SQL(DropTableStatement(tableName: table.tableName)),
            try SQL(AlterTableStatement(tableName: temporary, action: .rename(.table(table.tableName)))),
        ]
    }
}

/// Decides whether what's in a table can be kept in spite of what's different about it.
private struct TableContents {
    
    let table: StoredTable
    let schema: Schema
    let existingTables: Dictionary<Name<Table>, String>
    let executor: any SQLExecutor
    
    private func exists(_ name: Name<Table>, where condition: Expression? = nil) throws -> Bool {
        try executor.query(Select.anyRow(of: name, where: condition)).isEmpty == false
    }
    
    func allow(_ problem: TableIncompatibility) throws -> Bool {
        switch problem {
            case .cannotAddRequiredColumn:
                return try exists(table.tableName) == false
                
            case .cannotAlterColumnNullability(let column):
                if try exists(table.tableName, where: .isNull(.column(column.name))) { return false }
                return try table.requiredRelationship == nil || isMissingRelationships() == false
                
            case .invalidColumnType(let name, let old, let new):
                // ids have to match what refers to them
                guard let type = table.primitiveType(of: name) else { return false }
                if try exists(table.tableName) == false { return true }
                guard old == .integer, new == .real else { return false }
                // not every number that's stored this way, such as a date
                guard let floatingPointType = FloatingPointType(type) else { return false }
                // every value of a small enough integer type is exact
                let integerType = existingColumn(name)?.recordedIntegerType
                if let integerType, integerType.isExact(in: floatingPointType) { return true }
                let limit: Int64 = floatingPointType == .double ? 1 << 53 : 1 << 24
                // a negative bit pattern is a number larger than Int64.max
                let lower = integerType?.isStoredAsBitPattern == true ? 0 : -limit
                // larger than this, there are integers that can't be represented
                return try exists(table.tableName, where: .between(.column(name), negated: true, lower: .literalValue(.integer(lower)),
                                                                upper: .literalValue(.integer(limit)))) == false
                
            case .invalidIntegerType(let name, let old, let new):
                guard let old = IntegerType(rawValue: old), let new = IntegerType(rawValue: new) else { return false }
                // rebuilding the table records the new type, and it's stored the same way as the old one if it fits
                guard let condition = old.valuesNotFitting(in: new, column: name) else { return true }
                return try exists(table.tableName, where: condition) == false
                
            case .invalidFloatingPointType(let name, let old, let new):
                guard let old = FloatingPointType(rawValue: old), let new = FloatingPointType(rawValue: new) else { return false }
                // SQLite can't tell which doubles are exactly floats
                return try old.fits(in: new) || exists(table.tableName, where: .notNull(.column(name))) == false
                
            case .mismatchedTableConstraints(let existing, let expected):
                // a relationship that's becoming optional, or that isn't anymore, does something else when its value is deleted
                let old = Set(existing.map(\.withoutActions))
                let new = Set(expected.map(\.withoutActions))
                if old == new { return true }
                // otherwise, it can only be ids that start or stop referring to what they identify
                let values = Set(table.columns.compactMap { column -> Name<Column>? in
                    if case .direct(let name, _, _, _) = column { return name }
                    return nil
                })
                for constraint in old.symmetricDifference(new) {
                    guard let column = constraint.referenceColumn, values.contains(column) else { return false }
                }
                // an id that starts to has to identify something that's stored
                for constraint in new.subtracting(old) {
                    guard let column = constraint.referenceColumn, let target = table.references.first(where: { $0.column == column })?.target,
                          let targetTable = schema.directTable(for: target.id) else { return false }
                    let missing: Expression = existingTables[targetTable.tableName] == nil
                        ? .notNull(.column(column))
                        : .columns([column], notIn: Select.columns(["id"], from: targetTable.tableName))
                    if try exists(table.tableName, where: missing) { return false }
                }
                return true
                
            case .unreadableDefinition, .cannotAlterPrimaryKey, .cannotAddRequiredRelationship, .mismatchedTableOptions:
                return false
        }
    }
    
    /// The column as it is in the database.
    private func existingColumn(_ name: Name<Column>) -> ColumnDefinition? {
        guard let sql = existingTables[table.tableName], let existing = try? CreateTableStatement(parsing: sql) else { return nil }
        return existing.columns.first { $0.name == name }
    }
    
    /// Whether there's anything stored without a row in this relationship's table, which might not exist.
    func isMissingRelationships() throws -> Bool {
        guard case .multiValue(let type, _) = table.kind, let owner = schema.directTable(for: type.id),
              existingTables[owner.tableName] != nil else { return false }
        guard existingTables[table.tableName] != nil else { return try exists(owner.tableName) }
        
        let owners = Select.columns(table.sqlNames("owner"), from: table.tableName)
        return try exists(owner.tableName, where: .columns(owner.sqlNames("id"), notIn: owners))
    }
}

extension StoredTable {
    
    /// The name of the to-one relationship this is for, if it can't be nil.
    fileprivate var requiredRelationship: String? {
        guard case .multiValue(let type, let name) = kind, let field = type.fields?.first(where: { $0.name == name }),
              field.type.isComposite, field.type.isOptional == false else { return nil }
        return name
    }
    
    fileprivate var hasIntegerKey: Bool {
        for case .primaryKey(_, let type, _) in columns where type.storageType == .integer { return true }
        return false
    }
    
    /// The type of the primitives in a column, if it isn't (part of) an id.
    fileprivate func primitiveType(of column: Name<SQLiteSyntax.Column>) -> (any PrimitiveType.Type)? {
        for case .direct(column, _, _, _) in columns {
            switch kind {
                case .direct(let type):
                    return type.fields?.first { $0.name == column.value }?.type.primitiveSingleValueType
                case .multiValue(let type, let name):
                    switch type.fields?.first(where: { $0.name == name })?.type.kind {
                        case .array(let element), .set(let element): return element.primitiveSingleValueType
                        case .dictionary(let key, let value): return (column == "key" ? key : value).primitiveSingleValueType
                        default: return nil
                    }
            }
        }
        return nil
    }
}

extension TableConstraint {
    /// Without what a foreign key does when what it refers to changes, or when that's checked.
    fileprivate var withoutActions: TableConstraint {
        guard case .foreignKey(let columns, var foreignKey) = constraint else { return self }
        foreignKey.actions = []
        foreignKey.deferrable = nil
        return TableConstraint(name: name, constraint: .foreignKey(columnNameList: columns, foreignKey: foreignKey))
    }

    /// The column, if this is a foreign key from a single column.
    fileprivate var referenceColumn: Name<Column>? {
        guard case .foreignKey(let columns, _) = constraint, columns.columnNames.count == 1 else { return nil }
        return columns.columnNames.first
    }
}
