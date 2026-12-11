//
//  ValueFetcher.swift
//  ORM
//
//  Created by Dave DeLong on 12/1/26.
//

import SQLiteSyntax

/// Reads rows back out of the database, to construct the values they were saved from.
///
/// Fetching happens in two passes. The first reads every row the requested values need, following join tables
/// to the values they reference, with one query per table (per batch of ids). In the second, a `ValueBuilder`
/// assembles values from those rows.
internal struct ValueFetcher {

    private let schema: Schema
    private let executor: any SQLExecutor

    /// Everything read so far.
    private(set) var rows = StoredRows()

    init(schema: Schema, executor: any SQLExecutor) {
        self.schema = schema
        self.executor = executor
    }

    /// Every stored value of `type`, in rowid order.
    mutating func fetchAll(_ type: TypeDescriptor) throws -> Array<Any> {
        let ids = try load(type, ids: nil)
        return try build(type, ids: ids)
    }

    /// The stored values of `type` with these ids, in the order given.
    mutating func fetch(_ type: TypeDescriptor, ids: Array<SQLiteValue>) throws -> Array<Any> {
        try load(type, ids: ids)
        return try build(type, ids: ids)
    }

    /// The stored values of `type` with these ids, in the order given, except for ids that aren't stored.
    mutating func fetchExisting(_ type: TypeDescriptor, ids: Array<SQLiteValue>) throws -> Array<Any> {
        try load(type, ids: ids)
        return try build(type, ids: ids.filter { rows.records[StoredRows.Key(type: type.id, id: $0)] != nil })
    }

    private func build(_ type: TypeDescriptor, ids: Array<SQLiteValue>) throws -> Array<Any> {
        var builder = ValueBuilder(schema: schema, rows: rows)
        return try ids.map { try builder.construct(type, id: $0) }
    }

    // MARK: - Reading rows

    /// Reads the rows of `type` (all of them, or just `ids`), plus everything they reference that isn't read yet.
    /// Returns the ids of the rows read, in save order.
    ///
    /// - Parameter includingIdentifiable: Whether to read the Identifiable values they reference.
    @discardableResult
    mutating func load(_ type: TypeDescriptor, ids: Array<SQLiteValue>?, includingIdentifiable: Bool = true) throws -> Array<SQLiteValue> {
        var loaded = Array<SQLiteValue>()
        var queue = [(type: type, ids: ids)]

        while queue.isEmpty == false {
            let (type, ids) = queue.removeFirst()
            guard let table = schema.directTable(for: type.id) else { throw StoreError.typeNotPartOfSchema(type.rawType) }

            var newIDs = Array<SQLiteValue>()
            for values in try select(from: table, matching: "id", in: ids, orderBy: ["rowid"]) {
                guard let id = values["id"] else { continue }
                rows.records[StoredRows.Key(type: type.id, id: id)] = StoredRows.Record(columns: values)
                newIDs.append(id)
            }
            if loaded.isEmpty && ids == nil { loaded = newIDs }
            guard newIDs.isEmpty == false else { continue }

            // fetching everything already has every owner, so there's no need to name them
            let owners = ids == nil ? nil : newIDs
            var referenced = Dictionary<ObjectIdentifier, (type: TypeDescriptor, ids: Array<SQLiteValue>)>()

            for related in schema.multiValueTables(for: type.id) {
                guard case .multiValue(_, let fieldName) = related.kind else { continue }
                let ordered = related.columns.contains { $0.name == "order" }
                let target: TypeDescriptor? = related.columns.compactMap {
                    if case .foreignKey("value", let target, _) = $0 { return target }
                    return nil
                }.first

                for values in try select(from: related, matching: "owner", in: owners, orderBy: ordered ? ["owner", "order"] : []) {
                    guard let owner = values["owner"], let value = values["value"] else { continue }
                    let order: Int64? = if case .integer(let o)? = values["order"] { o } else { nil }
                    rows.records[StoredRows.Key(type: type.id, id: owner)]?.related[fieldName, default: []]
                        .append(StoredRows.JoinRow(key: values["key"], order: order, value: value))

                    if let target, includingIdentifiable || target.isIdentifiable == false, value != .null, rows.records[StoredRows.Key(type: target.id, id: value)] == nil {
                        referenced[target.id, default: (target, [])].ids.append(value)
                    }
                }
            }

            for (_, next) in referenced {
                // a value referenced from several places, or already queued, only needs reading once
                var seen = Set<SQLiteValue>()
                let unread = next.ids.filter { seen.insert($0).inserted && rows.records[StoredRows.Key(type: next.type.id, id: $0)] == nil }
                if unread.isEmpty == false { queue.append((next.type, unread)) }
            }
        }

        return loaded
    }

    /// Every row of `table`, or only those whose `column` is one of `values`, in batches the parameter limit allows.
    private func select(from table: StoredTable, matching column: Name<Column>, in values: Array<SQLiteValue>?,
                        orderBy: Array<Name<Column>>) throws -> Array<Dictionary<String, SQLiteValue>> {
        let layout = table.columns.map { (column: $0, names: $0.sqlNames) }
        let columns = layout.flatMap(\.names)
        let orderBy = orderBy.flatMap { table.sqlNames($0) }

        func query(where condition: Expression?, _ bindings: Array<SQLiteValue>) throws -> Array<Dictionary<String, SQLiteValue>> {
            try executor.query(try select(columns, from: table, where: condition, orderBy: orderBy), bindings).map { row in
                var values = Dictionary<String, SQLiteValue>(minimumCapacity: layout.count)
                var start = 0
                for (column, names) in layout {
                    values[column.name.value] = column.value(fromColumns: row[start ..< start + names.count])
                    start += names.count
                }
                return values
            }
        }

        guard let values else { return try query(where: nil, []) }

        var results = Array<Dictionary<String, SQLiteValue>>()
        let matching = table.sqlNames(column)
        let batchSize = max(1, executor.maximumParameterCount / matching.count)
        for start in stride(from: 0, to: values.count, by: batchSize) {
            let batch = values[start ..< min(start + batchSize, values.count)]
            results += try query(where: .columns(matching, areOneOf: batch.count), batch.flatMap(\.columns))
        }
        return results
    }

    private func select(_ columns: Array<Name<Column>>, from table: StoredTable, where condition: Expression?,
                        orderBy: Array<Name<Column>>) throws -> SQL {
        var select = Select.star(from: table.tableName)
        select.resultColumns = List(columns.map { ResultColumn.expression(expression: .columnName(nil, nil, $0)) })
        select.where = condition
        if orderBy.isEmpty == false {
            select.orderBy = OrderBy(terms: List(orderBy.map { OrderingTerm(expression: .columnName(nil, nil, $0)) }))
        }
        return try SQL(select)
    }
}
