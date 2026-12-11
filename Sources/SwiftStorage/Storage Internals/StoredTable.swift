//
//  StoredTable.swift
//  ORM
//
//  Created by Dave DeLong on 11/27/26.
//


import SQLiteSyntax

internal struct StoredTable: Identifiable {
    
    enum Kind: Hashable {
        case direct(TypeDescriptor)
        case multiValue(TypeDescriptor, String)
    }
    
    enum Column: Hashable {
        case primaryKey(name: Name<SQLiteSyntax.Column>, type: ColumnType, autoincrement: Bool)
        /// An id that's a struct. It's really several columns.
        case compositeKey(name: Name<SQLiteSyntax.Column>, type: TypeDescriptor)
        /// `references` is the type whose ids it holds, if it holds `Tagged` ids that refer to stored values.
        case direct(name: Name<SQLiteSyntax.Column>, type: ColumnType, canBeOptional: Bool, references: TypeDescriptor? = nil)
        case foreignKey(name: Name<SQLiteSyntax.Column>, target: TypeDescriptor, canBeOptional: Bool)
        
        var name: Name<SQLiteSyntax.Column> {
            switch self {
                case .primaryKey(let name, _, _): return name
                case .direct(let name, _, _, _): return name
                case .foreignKey(let name, _, _): return name
                case .compositeKey(let name, _): return name
            }
        }
        
        /// The type whose id this holds; nil if it's not an id that could be in several columns.
        private var identified: TypeDescriptor? {
            switch self {
                case .foreignKey(_, let target, _): return target
                case .compositeKey(_, let type): return type
                case .primaryKey, .direct: return nil
            }
        }
        
        /// The columns that this is in the database.
        var sqlNames: Array<Name<SQLiteSyntax.Column>> { identified?.idColumns(name) ?? [name] }
        
        /// The value of this column, from the values of the ones it is in the database.
        func value(fromColumns values: some Collection<SQLiteValue>) -> SQLiteValue {
            identified?.id(fromColumns: values) ?? values.first ?? .null
        }
        
        /// What's bound to the columns that this is in the database.
        func bindings(for value: SQLiteValue) -> Array<SQLiteValue> {
            if value == .null { return sqlNames.map { _ in .null } }
            return value.columns
        }
    }
    
    var id: Kind { kind }
    let kind: Kind
    var directTypeDescriptor: TypeDescriptor? {
        if case .direct(let typeDescriptor) = id { return typeDescriptor }
        return nil
    }
    let columns: Array<Column>
    let primaryKey: Array<Name<SQLiteSyntax.Column>>
    
    /// The columns that the column named `name` is in the database.
    func sqlNames(_ name: Name<SQLiteSyntax.Column>) -> Array<Name<SQLiteSyntax.Column>> {
        columns.first { $0.name == name }?.sqlNames ?? [name]
    }
    
    var sqlPrimaryKey: Array<Name<SQLiteSyntax.Column>> { primaryKey.flatMap { sqlNames($0) } }
    
    var tableName: Name<Table> { Name("Q_" + (overrideTableName ?? defaultTableName)) }
    var overrideTableName: String?
    var defaultTableName: String {
        switch kind {
            case .direct(let t): return t.resolvedTypeDescriptor.name
            case .multiValue(let t, let f): return "\(t.resolvedTypeDescriptor.name)_\(f)"
        }
    }
    
    private(set) var create: CreateTableStatement = CreateTableStatement(name: "")
    
    /// Deletes the non-Identifiable value a join row pointed at, once nothing points at it.
    private(set) var cleanup: CreateTriggerStatement?
    
    /// Finds the join rows that point at a value, for deleting it and for inverse relationships; the primary key starts with the owner.
    private(set) var index: CreateIndexStatement?
    
    mutating func resolveStatements(using schema: Schema) {
        resolveCreate(using: schema)
        resolveIndex()
        resolveCleanup(using: schema)
    }
    
    private mutating func resolveIndex() {
        guard case .multiValue = kind, case .foreignKey? = columns.last(where: { $0.name.value == "value" }) else { return }
        // indexes share a namespace with tables, whose names all start with Q_
        index = CreateIndexStatement(ifNotExists: true, indexName: Name("I_" + tableName.value + "_value"), tableName: tableName,
                                     indexedColumns: List(sqlNames("value").map { IndexedColumn(target: .columnName($0)) }))
    }
    
    private mutating func resolveCleanup(using schema: Schema) {
        // A foreign key only cascades from the referenced row to the referencing one, so deleting a join row
        // can't remove the value it points at. A non-Identifiable value gets its own row for every place it appears,
        // which makes this join row its only reference: when the row goes, so does the value.
        // An Identifiable value exists in its own right, and may be referenced from elsewhere.
        guard case .multiValue = kind,
              case .foreignKey(_, let target, _)? = columns.last(where: { $0.name.value == "value" }),
              target.isIdentifiable == false,
              let targetTable = schema.directTable(for: target.id) else { return }
        
        let delete = DeleteStatement(qualifiedTableName: QualifiedTableName(tableName: targetTable.tableName),
                                     where: .columnName(nil, nil, "id") == .columnName(nil, "OLD", "value"))
        cleanup = CreateTriggerStatement(ifNotExists: true, triggerName: Name(tableName.value + "_cleanup"),
                                         timing: .after, event: .delete, tableName: tableName,
                                         condition: .forEachRow, begin: .deleteStatement(delete))
    }
    
    /// The columns an insert binds, in parameter order.
    /// This includes a generated id: saving assigns ids up front, because a multi-row insert's RETURNING rows come back in no particular order.
    var insertColumns: Array<Column> { columns }
    
    /// The columns those are in the database.
    var insertNames: Array<Name<SQLiteSyntax.Column>> { insertColumns.flatMap(\.sqlNames) }
    
    /// Inserts `rowCount` rows, binding `insertNames` for each in turn.
    func insert(rowCount: Int) -> InsertStatement {
        let names = insertNames
        let row = SQLiteSyntax.Values.ValuesElement(expressions: List(names.map { _ in Expression.bindParameter(.next) }))
        var source = InsertStatement.Source.rows(values: .values(SQLiteSyntax.Values(values: List(Array(repeating: row, count: rowCount)))))
        
        // an Identifiable's id says which row it is, so saving it again updates that row.
        // DO UPDATE rather than REPLACE: REPLACE deletes the old row first, and the delete would cascade to everything referencing it.
        if directTypeDescriptor?.isIdentifiable == true, case .rows(let values, _) = source {
            let id = sqlNames("id")
            var assignments = names.filter { id.contains($0) == false }
            // DO UPDATE needs at least one assignment
            if assignments.isEmpty { assignments = [id[0]] }
            let updates = assignments.map {
                Upsert.ClausesElement.Do.UpdateSetElement(target: .columnName($0), expression: .columnName(nil, "excluded", $0))
            }
            let conflict = Upsert.ClausesElement.OnConflict(indexedColumns: List(id.map { IndexedColumn(target: .columnName($0)) }))
            source = .rows(values: values, upsert: [Upsert.ClausesElement(onConflict: conflict, do: .updateSet(updateSet: List(updates)))])
        }
        
        return InsertStatement(action: .insert(), tableName: tableName,
                               columnNameList: ColumnNameList(columnNames: List(names)),
                               source: source)
    }
    
    /// Clears the rows of `ownerCount` owners from a multi-value table, so re-saving an owner replaces its collection instead of adding to it.
    func deleteOwned(ownerCount: Int) -> DeleteStatement? {
        guard directTypeDescriptor == nil else { return nil }
        return DeleteStatement(qualifiedTableName: QualifiedTableName(tableName: tableName),
                               where: .columns(sqlNames("owner"), areOneOf: ownerCount))
    }
    
    /// Changes `columns` of one row, binding their values and then its id.
    func update(_ columns: Array<Name<SQLiteSyntax.Column>>) -> UpdateStatement {
        let assignments = columns.map { UpdateStatement.SetElement(target: .columnName($0), expression: .bindParameter(.next)) }
        return UpdateStatement(qualifiedTableName: QualifiedTableName(tableName: tableName), set: List(assignments),
                               where: .all(sqlNames("id").map { .columnName(nil, nil, $0) == .bindParameter(.next) }))
    }
    
    /// Deletes one row, binding its primary key.
    var deleteRow: DeleteStatement {
        return DeleteStatement(qualifiedTableName: QualifiedTableName(tableName: tableName),
                               where: .all(sqlPrimaryKey.map { .columnName(nil, nil, $0) == .bindParameter(.next) }))
    }
    
    /// The type of the values that a multi-value table's rows refer to, if they're not primitive.
    var valueTarget: TypeDescriptor? {
        for case .foreignKey("value", let target, _) in columns { return target }
        return nil
    }
    
    private mutating func resolveCreate(using schema: Schema) {
        create = CreateTableStatement(name: tableName, ifNotExists: true)
        for col in columns {
            switch col {
                case .primaryKey(let name, let type, let autoincrement):
                    create.addPrimaryKey(name, type: type.storageType, autoincrement: autoincrement)
                    create.recordType(type)
                case .direct(let name, let type, let canBeOptional, let target):
                    create.addColumn(name, type: type.storageType, canBeNull: canBeOptional)
                    create.recordType(type)
                    if let target {
                        guard let table = schema.directTable(for: target.id) else { fatalError() }
                        create.constraints.append(.reference(from: name, to: table, canBeOptional: canBeOptional, inBaseTable: directTypeDescriptor != nil))
                    }
                case .foreignKey(let name, let target, let canBeOptional):
                    guard let table = schema.directTable(for: target.id) else { fatalError() }
                    let onDelete: ForeignKey.Action = canBeOptional ? .setNull : .cascade
                    if let parts = target.idParts {
                        for (column, part) in zip(col.sqlNames, parts) {
                            create.addColumn(column, type: part.type.storageType, canBeNull: canBeOptional)
                            create.recordType(part.type)
                        }
                        let reference = ForeignKey(foreignTable: table.tableName, columns: ColumnNameList(columnNames: List(table.sqlNames("id"))),
                                                   actions: [.on(on: .delete, action: onDelete)])
                        create.constraints.append(.foreignKey(columnNameList: ColumnNameList(columnNames: List(col.sqlNames)), foreignKey: reference))
                    } else {
                        create.addForeignKey(name, references: table.tableName, column: "id", type: target.idType.storageType, canBeNull: canBeOptional, onDelete: onDelete)
                        create.recordType(target.idType)
                    }
                case .compositeKey(_, let type):
                    for (column, part) in zip(col.sqlNames, type.idParts ?? []) {
                        create.addColumn(column, type: part.type.storageType, canBeNull: false)
                        create.recordType(part.type)
                    }
            }
        }
        if sqlPrimaryKey != ["id"] {
            let keyColumns = sqlPrimaryKey.map { IndexedColumn(target: .columnName($0)) }
            create.constraints.append(TableConstraint(constraint: .key(columns: .list(kind: .primaryKey, indexedColumns: List(keyColumns)))))
        }
        create.options = [.strict]
    }
    
}

extension StoredTable {
    
    static func tables(for type: TypeDescriptor) throws(SchemaError) -> Array<StoredTable> {
        guard let fields = type.fields else { return [] }
        // nothing to store
        if fields.isEmpty { throw .emptyType(type.rawType) }

        let base = try baseTable(for: type)
        var tables = [base]
        
        for field in fields {
            // it's part of the base table, whatever it is
            if field == type.idField { continue }
            // to-one relationships get a join table too, just like collections
            if field.type.isCollection || field.type.isComposite {
                tables.append(try relatedTable(for: type, field: field))
            }
        }
        
        return tables
    }
    
    private static func baseTable(for type: TypeDescriptor) throws(SchemaError) -> StoredTable {
        var columns = Array<Column>()
        
        if type.isIdentifiable == false {
            columns.append(.primaryKey(name: "id", type: ColumnType(.integer), autoincrement: true))
        }
        
        // a computed id has a column too, even though it's not a stored property
        for field in (type.fields ?? []) + [type.computedIDField].compactMap({ $0 }) {
            if field == type.computedIDField, field.type.isValid == false { throw .invalidIdentifierType(field.type.rawType) }
            guard field.type.isValid else { throw .unsupportedType(field.type.rawType) }
            guard field.type.isCollection == false || field == type.idField else { continue }
            
            if field.name == "id" {
                guard type.isIdentifiable else { throw .invalidFieldName(type.rawType, field.name) }
                guard field.type.isOptional == false else { throw .identifierCannotBeOptional(type.rawType) }
                if field.type.isSingleValue == false {
                    guard let parts = type.idParts else { throw .invalidIdentifierType(field.type.rawType) }
                    // SQLite ignores case
                    let names = Set(parts.map { "id_\($0.name)".lowercased() })
                    if let conflict = type.fields?.first(where: { names.contains($0.name.lowercased()) }) {
                        throw .invalidFieldName(type.rawType, conflict.name)
                    }
                    columns.append(.compositeKey(name: "id", type: type))
                }
            }
            if field.type.optionalNestingLevel > 1 { throw .invalidNestedOptional(type.rawType, field.name) }
            if let p = field.type.primitiveSingleValueType {
                if field.name == "id" {
                    columns.append(.primaryKey(name: Name(field.name), type: ColumnType(p), autoincrement: false))
                } else {
                    columns.append(.direct(name: Name(field.name), type: ColumnType(p), canBeOptional: field.type.isOptional,
                                           references: field.type.referencedType))
                }
            }
        }

        // move the "id" column to be first, regardless of where it's declared
        if let i = columns.firstIndex(where: { $0.name == "id" }), i > 0 {
            columns.insert(columns.remove(at: i), at: 0)
        }

        return StoredTable(kind: .direct(type), columns: columns, primaryKey: ["id"])
    }
    
    private static func relatedTable(for type: TypeDescriptor, field: TypeDescriptor.Field) throws(SchemaError) -> StoredTable {
        var columns = Array<Column>()
        var pk = Array<Name<SQLiteSyntax.Column>>()
        
        let keyType: TypeDescriptor?
        let valueType: TypeDescriptor
        let ordered: Bool

        switch field.type.kind {
            case .singleValue: fatalError()
            case .unknown: fatalError()
                
            case .composite:
                keyType = nil
                ordered = false
                valueType = field.type
            case .set(let element):
                keyType = nil
                valueType = element
                ordered = false
            case .array(let element):
                keyType = nil
                valueType = element
                ordered = true
            case .dictionary(let key, let value):
                keyType = key
                valueType = value
                ordered = false
        }

        if field.type.isCollection && field.type.isOptional { throw .multiValueFieldsCannotBeOptional(type.rawType, field.name) }
        if valueType.isCollection { throw .multiValueFieldsCannotBeNested(type.rawType, field.name) }
        if field.type.isCollection && valueType.isOptional { throw .multiValueFieldsCannotNestOptionals(type.rawType, field.name) }
        
        pk.append("owner")
        columns.append(.foreignKey(name: "owner", target: type, canBeOptional: false))

        if let keyType {
            if keyType.isOptional { throw .dictionaryKeyCannotBeOptional(type.rawType, field.name) }
            guard let primitiveType = keyType.primitiveSingleValueType else { throw .dictionaryKeyMustBePrimitive(type.rawType, field.name) }
            pk.append("key")
            columns.append(.direct(name: "key", type: ColumnType(primitiveType), canBeOptional: false, references: keyType.referencedType))
        }

        if ordered {
            pk.append("order")
            columns.append(.direct(name: "order", type: ColumnType(.integer), canBeOptional: false))
        }

        // a to-one relationship has one row per owner; only collections need the value to tell rows apart
        if pk.count == 1 && field.type.isCollection { pk.append("value") }
        if let primitiveType = valueType.primitiveSingleValueType {
            columns.append(.direct(name: "value", type: ColumnType(primitiveType), canBeOptional: false, references: valueType.referencedType))
        } else if valueType.isComposite {
            let isOptional = valueType.isOptional
            let target = valueType.resolvedTypeDescriptor
            columns.append(.foreignKey(name: "value", target: target, canBeOptional: isOptional))
        } else {
            fatalError()
        }
        
        return StoredTable(kind: .multiValue(type, field.name), columns: columns, primaryKey: pk)
    }
}

extension TypeDescriptor {
    /// The type of this type's `id` column, which foreign keys referencing it must match.
    /// Non-Identifiable types get an implicit INTEGER id.
    fileprivate var idType: ColumnType {
        guard let primitive = resolvedTypeDescriptor.idField?.type.primitiveSingleValueType else { return ColumnType(.integer) }
        return ColumnType(primitive)
    }
}

extension CreateTableStatement {
    /// Records what the column that was just added holds.
    fileprivate mutating func recordType(_ type: ColumnType) {
        guard var column = columns.last else { return }
        let constraints = type.constraints(for: column.name)
        guard constraints.isEmpty == false else { return }
        column.constraints += constraints
        columns[columns.index(before: columns.endIndex)] = column
    }
}

extension TableConstraint {
    /// A foreign key from a column of `Tagged` ids to the values they refer to.
    ///
    /// It's checked when the transaction commits, so the value can be saved after what refers to it.
    /// A collection loses an id whose value is deleted. So does an optional field of a value, but a required one keeps it,
    /// for the deleter to find and refuse.
    fileprivate static func reference(from column: Name<SQLiteSyntax.Column>, to table: StoredTable, canBeOptional: Bool, inBaseTable: Bool) -> Self {
        let onDelete: ForeignKey.Action = inBaseTable ? (canBeOptional ? .setNull : .noAction) : .cascade
        let reference = ForeignKey(foreignTable: table.tableName, columns: ColumnNameList(columnNames: List(table.sqlNames("id"))),
                                   actions: [.on(on: .delete, action: onDelete)], deferrable: Deferrable(initially: .deferred))
        return TableConstraint(constraint: .foreignKey(columnNameList: ColumnNameList(columnNames: List([column])), foreignKey: reference))
    }
}

extension StoredTable {
    /// The columns that hold ids of stored values, and the types of those values.
    var references: Array<(column: Name<SQLiteSyntax.Column>, target: TypeDescriptor, canBeOptional: Bool)> {
        columns.compactMap { column in
            guard case .direct(let name, _, let canBeOptional, let target?) = column else { return nil }
            return (name, target, canBeOptional)
        }
    }
}
