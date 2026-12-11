//
//  ValueInserter.swift
//  ORM
//
//  Created by Dave DeLong on 11/30/26.
//

import SQLiteSyntax

/// Writes values, and everything they reference, as rows. What's already stored is only changed where it's different.
///
/// `add` values, then `write` them, in a transaction.
internal struct ValueInserter {

    /// What a value will be stored as.
    private struct Gathered {
        let table: StoredTable
        /// Every column but the id.
        let columns: Array<SQLiteValue>
        /// Its relationships and collections, in the schema's order.
        let fields: Array<GatheredField>
    }

    private struct GatheredField {
        let table: StoredTable
        let name: String
        let entries: Array<Entry>
    }

    /// A row of a relationship or collection. The key and order are only present for the table shapes that have those columns.
    private struct Entry {
        let key: SQLiteValue?
        let order: Int64?
        let element: Element
    }

    private enum Element {
        /// A primitive, or the id of an Identifiable value, or null.
        case stored(SQLiteValue)
        /// A non-Identifiable value, which gets a row of its own.
        case owned(Gathered)
    }

    private struct Item {
        let type: TypeDescriptor
        /// `nil` if it's not Identifiable.
        let id: SQLiteValue?
        /// `nil` while it's being gathered.
        var value: Gathered?
    }

    private struct WrittenKey: Hashable {
        let type: ObjectIdentifier
        let id: SQLiteValue
    }

    private struct StatementKey: Hashable {
        enum Operation: Hashable {
            case insert(rowCount: Int)
            case update(columns: Array<Name<Column>>)
            case clear(ownerCount: Int)
            case deleteRow
        }
        let table: StoredTable.Kind
        let operation: Operation
    }

    private struct PendingRows {
        let table: StoredTable
        var rows = Array<Array<SQLiteValue>>()
        /// The new values of the columns that changed, followed by the row's id, by which columns those are.
        var updates = Dictionary<Array<Name<Column>>, Array<Array<SQLiteValue>>>()
        /// Owners whose existing rows must go before `rows` are written.
        var ownersToClear = Array<SQLiteValue>()
        /// The primary keys of individual rows that must go too.
        var rowsToDelete = Array<Array<SQLiteValue>>()
    }

    private let schema: Schema
    private let executor: any SQLExecutor

    /// The values to write: the ones that were added, and the Identifiable ones they reference.
    private var items = Array<Item>()
    /// Identifiable values already gathered by this save, so one referenced from several places gets a single row.
    private var written = Set<WrittenKey>()
    private var nextID = Dictionary<StoredTable.Kind, Int64>()
    private var pending = Dictionary<StoredTable.Kind, PendingRows>()
    /// Tables in the order they were first reached, so the writes are deterministic.
    private var tableOrder = Array<StoredTable.Kind>()
    private var sql = Dictionary<StatementKey, SQL>()
    private var multiValueTables = Dictionary<ObjectIdentifier, Array<StoredTable>>()

    init(schema: Schema, executor: any SQLExecutor) {
        self.schema = schema
        self.executor = executor
    }

    // MARK: - Gathering values

    /// Gathers `value`, whose resolved type is `type`, and everything it references.
    mutating func add(_ value: Any, as type: TypeDescriptor) throws {
        if type.isIdentifiable {
            _ = try addIdentifiable(value, as: type)
        } else {
            try addItem(value, as: type, id: nil)
        }
    }

    /// Returns the id that other rows use to refer to it.
    private mutating func addIdentifiable(_ value: Any, as type: TypeDescriptor) throws -> SQLiteValue {
        guard let id = type.storedID(of: value) else { throw StoreError.typeNotPartOfSchema(Swift.type(of: value)) }
        if written.insert(WrittenKey(type: type.id, id: id)).inserted {
            try addItem(value, as: type, id: id)
        }
        return id
    }

    private mutating func addItem(_ value: Any, as type: TypeDescriptor, id: SQLiteValue?) throws {
        // its place comes before those of the values it references
        let index = items.count
        items.append(Item(type: type, id: id))
        items[index].value = try gather(value, as: type)
    }

    private mutating func gather(_ value: Any, as type: TypeDescriptor) throws -> Gathered {
        guard let table = schema.directTable(for: type.id), let fields = type.fields else {
            throw StoreError.typeNotPartOfSchema(type.rawType)
        }

        let fieldsByName = fields.keyed(by: \.name)
        var columns = Array<SQLiteValue>()
        for column in table.insertColumns {
            switch column {
                case .primaryKey, .compositeKey:
                    continue
                case .direct(let name, _, _, _):
                    guard let field = fieldsByName[name.value] else { throw StoreError.typeNotPartOfSchema(type.rawType) }
                    columns.append(try primitive(try self.field(field, of: value)))
                case .foreignKey:
                    // base tables are written before join tables, but in no particular order among themselves
                    preconditionFailure("relationships are stored in join tables, not on \(table.tableName.value)")
            }
        }

        var related = Array<GatheredField>()
        for table in relatedTables(of: type) {
            guard case .multiValue(_, let name) = table.kind, let field = fieldsByName[name] else {
                throw StoreError.typeNotPartOfSchema(type.rawType)
            }
            related.append(GatheredField(table: table, name: name, entries: try gatherEntries(of: field, of: value, in: table)))
        }
        return Gathered(table: table, columns: columns, fields: related)
    }

    private mutating func gatherEntries(of field: TypeDescriptor.Field, of value: Any, in table: StoredTable) throws -> Array<Entry> {
        let collection = try self.field(field, of: value)

        let entries: Array<(key: Any?, order: Int?, element: Any)>
        switch collection {
            // a to-one relationship is a single row, whose value may be nil
            case _ where field.type.isComposite:
                entries = [(nil, nil, collection)]
            case let array as any ArrayType:
                entries = array.anyElements.enumerated().map { (nil, $0.offset, $0.element) }
            case let set as any SetType:
                entries = set.anyElements.map { (nil, nil, $0) }
            case let dictionary as any DictionaryType:
                entries = dictionary.anyPairs.map { ($0.key, nil, $0.value) }
            default:
                throw StoreError.typeNotPartOfSchema(Swift.type(of: collection))
        }

        let target = table.valueTarget
        var gathered = Array<Entry>()
        for entry in entries {
            let element: Element
            if let target {
                if let value = unwrap(entry.element) {
                    if target.isIdentifiable {
                        element = .stored(try addIdentifiable(value, as: target))
                    } else {
                        element = .owned(try gather(value, as: target))
                    }
                } else {
                    element = .stored(.null)
                }
            } else {
                element = .stored(try primitive(entry.element))
            }
            gathered.append(Entry(key: try entry.key.map { try primitive($0) }, order: entry.order.map { Int64($0) }, element: element))
        }
        return gathered
    }

    // MARK: - Comparing them to what's stored

    /// Writes everything gathered so far.
    mutating func write() throws {
        let items = self.items
        self.items.removeAll()

        let existing = try existingRows(of: items)
        for item in items {
            guard let value = item.value else { continue }
            guard let id = item.id else {
                try insert(value, id: try allocateID(in: value.table))
                continue
            }
            if let record = existing.records[StoredRows.Key(type: item.type.id, id: id)] {
                try update(value, id: id, from: record, existing)
            } else {
                try insert(value, id: id)
            }
        }

        try writePending()
    }

    /// The rows of the Identifiable `items`, including those of the non-Identifiable values they hold.
    private func existingRows(of items: Array<Item>) throws -> StoredRows {
        var ids = Dictionary<TypeDescriptor, Array<SQLiteValue>>()
        for item in items {
            if let id = item.id { ids[item.type, default: []].append(id) }
        }

        var rows = StoredRows()
        for (type, ids) in ids {
            // each type needs its own, or it would skip what's already read without reading what that holds
            var fetcher = ValueFetcher(schema: schema, executor: executor)
            try fetcher.load(type, ids: ids, includingIdentifiable: false)
            rows.records.merge(fetcher.rows.records) { old, _ in old }
        }
        return rows
    }

    private mutating func insert(_ value: Gathered, id: SQLiteValue) throws {
        // the id is always the first column
        pend(value.table) { $0.rows.append(id.columns + value.columns) }
        for field in value.fields {
            for entry in field.entries { try insert(entry, into: field.table, owner: id) }
        }
    }

    private mutating func insert(_ entry: Entry, into table: StoredTable, owner: SQLiteValue) throws {
        let value: SQLiteValue
        switch entry.element {
            case .stored(let stored):
                value = stored
            case .owned(let owned):
                value = try allocateID(in: owned.table)
                try insert(owned, id: value)
        }

        let row = table.insertColumns.flatMap { column in
            switch column.name.value {
                case "owner": return owner.columns
                case "key": return [entry.key ?? .null]
                case "order": return [.integer(entry.order ?? 0)]
                default: return column.bindings(for: value)
            }
        }
        pend(table) { $0.rows.append(row) }
    }

    private mutating func update(_ value: Gathered, id: SQLiteValue, from record: StoredRows.Record, _ existing: StoredRows) throws {
        var names = Array<Name<Column>>()
        var bindings = Array<SQLiteValue>()
        for (column, new) in zip(value.table.insertColumns.dropFirst(), value.columns) {
            if let old = record.columns[column.name.value], StoredForm(old) == StoredForm(new) { continue }
            names.append(column.name)
            bindings.append(new)
        }
        if names.isEmpty == false {
            pend(value.table) { $0.updates[names, default: []].append(bindings + id.columns) }
        }

        for field in value.fields {
            let stored = record.related[field.name] ?? []
            if let target = field.table.valueTarget, target.isIdentifiable == false {
                try updateOwned(field, of: target, owner: id, from: stored, existing)
            } else if contents(field.entries) != contents(stored, of: nil, existing) {
                if stored.isEmpty == false { pend(field.table) { $0.ownersToClear.append(id) } }
                for entry in field.entries { try insert(entry, into: field.table, owner: id) }
            }
        }
    }

    /// Updates a relationship or collection of values that each have a row only it refers to.
    ///
    /// Deleting one of its rows deletes the value too, so the values that stay have to keep theirs.
    private mutating func updateOwned(_ field: GatheredField, of target: TypeDescriptor, owner: SQLiteValue,
                                      from stored: Array<StoredRows.JoinRow>, _ existing: StoredRows) throws {
        var unused: Array<StoredRows.JoinRow>

        if field.table.primaryKey.contains("value") {
            // a set's elements can only be told apart by what's in them
            var identical = Dictionary<Content, Array<StoredRows.JoinRow>>()
            for row in stored {
                guard let content = contents([row], of: target, existing).keys.first else { continue }
                identical[content, default: []].append(row)
            }
            for entry in field.entries {
                if let content = contents([entry]).keys.first, identical[content]?.popLast() != nil { continue }
                try insert(entry, into: field.table, owner: owner)
            }
            unused = identical.values.flatMap { $0 }

        } else {
            unused = []
            var byPosition = Dictionary<Position, StoredRows.JoinRow>()
            for row in stored { byPosition[Position(key: row.key, order: row.order)] = row }

            for entry in field.entries {
                guard let row = byPosition.removeValue(forKey: Position(key: entry.key, order: entry.order)) else {
                    try insert(entry, into: field.table, owner: owner)
                    continue
                }
                if case .owned(let value) = entry.element, let record = existing.records[StoredRows.Key(type: target.id, id: row.value)] {
                    try update(value, id: row.value, from: record, existing)
                } else if case .stored(.null) = entry.element, row.value == .null {
                    continue
                } else {
                    unused.append(row)
                    try insert(entry, into: field.table, owner: owner)
                }
            }
            unused += byPosition.values
        }

        let keys = unused.map { row in
            field.table.primaryKey.flatMap { column in
                switch column.value {
                    case "owner": return owner.columns
                    case "key": return [row.key ?? .null]
                    case "order": return [.integer(row.order ?? 0)]
                    default: return row.value.columns
                }
            }
        }
        if keys.isEmpty == false { pend(field.table) { $0.rowsToDelete += keys } }
    }

    // MARK: - Contents

    private struct Position: Hashable {
        let key: StoredForm?
        let order: Int64?

        init(key: SQLiteValue?, order: Int64?) {
            self.key = key.map { StoredForm($0) }
            self.order = order
        }
    }

    /// Everything about an element of a collection, other than the ids of rows that aren't Identifiable.
    private struct Content: Hashable {
        enum Element: Hashable {
            case stored(StoredForm)
            case owned(columns: Array<StoredForm>, fields: Array<Dictionary<Content, Int>>)
        }
        let position: Position
        let element: Element
    }

    /// How many of each there are.
    private func contents(_ entries: Array<Entry>) -> Dictionary<Content, Int> {
        var counts = Dictionary<Content, Int>()
        for entry in entries {
            let element: Content.Element
            switch entry.element {
                case .stored(let value):
                    element = .stored(StoredForm(value))
                case .owned(let value):
                    element = .owned(columns: value.columns.map { StoredForm($0) }, fields: value.fields.map { contents($0.entries) })
            }
            counts[Content(position: Position(key: entry.key, order: entry.order), element: element), default: 0] += 1
        }
        return counts
    }

    /// - Parameter target: The type of the rows' values, if it's not Identifiable.
    private func contents(_ rows: Array<StoredRows.JoinRow>, of target: TypeDescriptor?, _ existing: StoredRows) -> Dictionary<Content, Int> {
        var counts = Dictionary<Content, Int>()
        for row in rows {
            var element = Content.Element.stored(StoredForm(row.value))
            if let target, let table = schema.directTable(for: target.id),
               let record = existing.records[StoredRows.Key(type: target.id, id: row.value)] {
                let fields = schema.multiValueTables(for: target.id).map { related -> Dictionary<Content, Int> in
                    guard case .multiValue(_, let name) = related.kind else { return [:] }
                    let nested = related.valueTarget.flatMap { $0.isIdentifiable ? nil : $0 }
                    return contents(record.related[name] ?? [], of: nested, existing)
                }
                element = .owned(columns: table.insertColumns.dropFirst().map { StoredForm(record.columns[$0.name.value] ?? .null) }, fields: fields)
            }
            counts[Content(position: Position(key: row.key, order: row.order), element: element), default: 0] += 1
        }
        return counts
    }

    // MARK: - Writing rows

    private mutating func pend(_ table: StoredTable, _ change: (inout PendingRows) -> Void) {
        if pending[table.kind] == nil { tableOrder.append(table.kind) }
        change(&pending[table.kind, default: PendingRows(table: table)])
    }

    private mutating func writePending() throws {
        let limit = executor.maximumParameterCount
        // join rows reference both their owner and their value, so every base row has to exist first
        let direct = tableOrder.filter { pending[$0]?.table.directTypeDescriptor != nil }
        let related = pending.keys.filter { pending[$0]?.table.directTypeDescriptor == nil }
            .sorted { $0.orderingName < $1.orderingName }

        for kind in direct + related {
            guard let batch = pending[kind] else { continue }

            if batch.rowsToDelete.isEmpty == false {
                let sql = try statement(StatementKey(table: kind, operation: .deleteRow), batch.table.deleteRow)
                try executor.query(sql, each: batch.rowsToDelete)
            }
            for owners in batch.ownersToClear.chunks(of: max(1, limit / batch.table.sqlNames("owner").count)) {
                guard let delete = batch.table.deleteOwned(ownerCount: owners.count) else { continue }
                try executor.query(try statement(StatementKey(table: kind, operation: .clear(ownerCount: owners.count)), delete), owners.flatMap(\.columns))
            }

            let rowsPerStatement = max(1, limit / max(1, batch.table.insertNames.count))
            for rows in batch.rows.chunks(of: rowsPerStatement) {
                let insert = batch.table.insert(rowCount: rows.count)
                try executor.query(try statement(StatementKey(table: kind, operation: .insert(rowCount: rows.count)), insert), rows.flatMap { $0 })
            }
            for (columns, rows) in batch.updates {
                let sql = try statement(StatementKey(table: kind, operation: .update(columns: columns)), batch.table.update(columns))
                try executor.query(sql, each: rows)
            }
        }
        pending.removeAll()
        tableOrder.removeAll()
    }

    // it's asked for once per value
    private mutating func relatedTables(of type: TypeDescriptor) -> Array<StoredTable> {
        if let cached = multiValueTables[type.id] { return cached }
        let tables = schema.multiValueTables(for: type.id)
        multiValueTables[type.id] = tables
        return tables
    }

    /// The next id for a non-Identifiable row of `table`.
    private mutating func allocateID(in table: StoredTable) throws -> SQLiteValue {
        let id: Int64
        if let next = nextID[table.kind] {
            id = next
        } else {
            // AUTOINCREMENT never reuses an id, even a deleted one, so start past both the highest row and the highest ever issued.
            // The save's transaction is IMMEDIATE, so no other connection can claim these before they're written.
            var highest = Select.results([.maximum(.column("id"))], from: table.tableName)
            let issued = Select.results([.column("seq")], from: "sqlite_sequence", where: Expression.column("name") == .boundValue)
            highest.compounds = [SelectStatement.CompoundsElement(compoundOperator: .union(all: true), selectCore: issued.selectCore)]
            let last = try executor.query(highest, [.text(table.tableName.value)]).compactMap { row -> Int64? in
                guard case .integer(let value)? = row.first else { return nil }
                return value
            }.max()
            id = last.map { $0 + 1 } ?? 1
        }
        nextID[table.kind] = id + 1
        return .integer(id)
    }

    private func field(_ field: TypeDescriptor.Field, of value: Any) throws -> Any {
        guard let fieldValue = value[keyPath: field.keyPath] else {
            throw StoreError.typeNotPartOfSchema(Swift.type(of: value))
        }
        return fieldValue
    }

    private func primitive(_ value: Any) throws -> SQLiteValue {
        guard let converted = SQLiteValue(primitive: value) else {
            throw StoreError.typeNotPartOfSchema(Swift.type(of: value))
        }
        return converted
    }

    private mutating func statement(_ key: StatementKey, _ syntax: @autoclosure () -> some Syntax) throws -> SQL {
        if let cached = sql[key] { return cached }
        let built = try SQL(syntax())
        sql[key] = built
        return built
    }
}

/// A value as it's stored. Two of these are only equal if writing one over the other would make no difference.
private struct StoredForm: Hashable {

    private let value: SQLiteValue

    init(_ value: SQLiteValue) {
        // which is how SQLite stores NaN
        if case .real(let number) = value, number.isNaN {
            self.value = .null
        } else {
            self.value = value
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        // text that's equal in Swift can be made of different characters
        if case .text(let left) = lhs.value, case .text(let right) = rhs.value { return left.utf8.elementsEqual(right.utf8) }
        if case .tuple(let left) = lhs.value, case .tuple(let right) = rhs.value {
            return left.elementsEqual(right) { StoredForm($0) == StoredForm($1) }
        }
        return lhs.value == rhs.value
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
    }
}

extension StoredTable.Kind {
    fileprivate var orderingName: String {
        switch self {
            case .direct(let t): return t.name
            case .multiValue(let t, let f): return "\(t.name).\(f)"
        }
    }
}

extension Array {
    fileprivate func chunks(of size: Int) -> Array<ArraySlice<Element>> {
        stride(from: 0, to: count, by: size).map { self[$0 ..< Swift.min($0 + size, count)] }
    }
}
