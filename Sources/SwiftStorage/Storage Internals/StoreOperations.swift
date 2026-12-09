//
//  StoreOperations.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SQLiteSyntax

/// What a `Store` and a `Store.Transaction` can both do.
///
/// None of these start a transaction of their own. Ones that write need to be in one, since they don't undo what they've done if they throw.
internal struct StoreOperations {

    let schema: Schema
    let executor: any SQLExecutor

    // MARK: - Reading

    func fetchAll<T>(_ type: T.Type) throws -> Array<T> {
        let descriptor = TypeDescriptor.for(type)
        guard schema.directTable(for: descriptor.id) != nil else { throw StoreError.typeNotPartOfSchema(type) }
        var fetcher = ValueFetcher(schema: schema, executor: executor)
        return try fetcher.fetchAll(descriptor).map { $0 as! T }
    }

    func fetch<T>(_ fetch: Fetch<T>) throws -> Array<T> {
        let ids = try ids(fetch)
        var fetcher = ValueFetcher(schema: schema, executor: executor)
        return try fetcher.fetch(TypeDescriptor.for(T.self), ids: ids).map { $0 as! T }
    }

    /// The values with these ids, except for ids that aren't stored.
    func fetch<T>(_ type: T.Type, ids: Array<SQLiteValue>) throws -> Array<T> {
        var fetcher = ValueFetcher(schema: schema, executor: executor)
        return try fetcher.fetchExisting(TypeDescriptor.for(type), ids: ids).map { $0 as! T }
    }

    func first<T>(_ fetch: Fetch<T>) throws -> T? {
        var one = fetch
        one.limit = 1
        return try self.fetch(one).first
    }

    func count<T>(_ filter: Filter<T>) throws -> Int {
        let compiled = try FilterCompiler.compile(filter, schema: schema)
        let select = Select(selectCore: .select(resultColumns: [.expression(expression: .function("count", .star, nil, nil))],
                                                source: .from(from: compiled.from, where: compiled.condition)))
        guard case .integer(let count)? = try executor.query(try select.sql(), compiled.bindings).first?.first else { return 0 }
        return Int(count)
    }

    func count<T>(_ fetch: Fetch<T>) throws -> Int {
        let matching = try count(fetch.filter)
        return min(max(0, matching - fetch.offset), fetch.limit ?? .max)
    }

    func exists<T>(_ filter: Filter<T>) throws -> Bool {
        let compiled = try FilterCompiler.compile(filter, schema: schema)
        var select = Select(selectCore: .select(resultColumns: [.expression(expression: .literalValue(.integer(1)))],
                                                source: .from(from: compiled.from, where: compiled.condition)))
        select.limit = Limit(limit: .literalValue(.integer(1)))
        return try executor.query(try select.sql(), compiled.bindings).isEmpty == false
    }

    func exists<T>(_ fetch: Fetch<T>) throws -> Bool {
        // without an offset, there's no need to count them
        if fetch.offset == 0 { return try exists(fetch.filter) }
        return try count(fetch) > 0
    }

    private func ids<T>(_ fetch: Fetch<T>) throws -> Array<SQLiteValue> {
        let select = try schema.idSelect(fetch)
        let type = TypeDescriptor.for(T.self)
        return try executor.query(select.sql, select.bindings).map { type.id(fromColumns: $0) }
    }

    // MARK: - Writing

    func save(_ values: Array<Any>) throws {
        // check every value before writing any, so a bad one doesn't leave the others half-done
        var resolved = Array<(value: Any, type: TypeDescriptor)>()
        for value in values {
            guard let unwrapped = unwrap(value) else { throw StoreError.cannotSaveNilValue(type(of: value)) }

            let descriptor = TypeDescriptor.for(type(of: unwrapped))
            guard schema.directTable(for: descriptor.id) != nil else { throw StoreError.typeNotPartOfSchema(descriptor.rawType) }
            resolved.append((unwrapped, descriptor))
        }

        var inserter = ValueInserter(schema: schema, executor: executor)
        for (value, type) in resolved {
            try inserter.add(value, as: type)
        }
        try inserter.write()
    }

    func delete(_ values: Array<Any>) throws {
        var deleter = ValueDeleter(schema: schema)
        // find every row before deleting any, so a bad value doesn't leave the others half-done
        for value in values {
            try deleter.add(value, as: TypeDescriptor.for(type(of: value)))
        }
        try deleter.delete(using: executor)
    }

    /// Returns how many there were.
    // T isn't constrained, even for `delete`: an Identifiable conformance might be isolated to the caller's actor, which would
    // keep it from being used on the store's
    func delete<T>(_ fetch: Fetch<T>) throws -> Int {
        guard let table = schema.directTable(for: TypeDescriptor.for(T.self).id) else { throw StoreError.typeNotPartOfSchema(T.self) }
        let ids = try ids(fetch)
        var deleter = ValueDeleter(schema: schema)
        deleter.add(ids, from: table)
        try deleter.delete(using: executor)
        return ids.count
    }

    /// Returns how many there were.
    // T isn't constrained, as for `delete`
    func update<T>(_ fetch: Fetch<T>, _ change: (inout T) throws -> Void) throws -> Int {
        let type = TypeDescriptor.for(T.self)
        let ids = try ids(fetch)
        guard type.isIdentifiable else {
            throw StoreError.cannotUpdate(T.self, reason: "its id isn't stored, so its row can't be found")
        }
        // a value that's held by several others could be changed through any of them, so those have to see each other's changes
        let batchSize = schema.holdsIdentifiableValues(type) ? 1 : 500

        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let batch = Array(ids[start ..< min(start + batchSize, ids.count)])
            var fetcher = ValueFetcher(schema: schema, executor: executor)
            var inserter = ValueInserter(schema: schema, executor: executor)

            for (id, fetched) in zip(batch, try fetcher.fetch(type, ids: batch)) {
                var value = fetched as! T
                try change(&value)
                guard type.storedID(of: value) == id else {
                    throw StoreError.cannotUpdate(T.self, reason: "its id can't be changed")
                }
                try inserter.add(value, as: type)
            }
            try inserter.write()
        }
        return ids.count
    }
}

extension Schema {

    /// Selects the ids of the values that `fetch` asks for.
    internal func idSelect<T>(_ fetch: Fetch<T>) throws(StoreError) -> (sql: String, bindings: Array<SQLiteValue>) {
        guard let table = directTable(for: TypeDescriptor.for(T.self).id) else { throw .typeNotPartOfSchema(T.self) }
        let compiled = try FilterCompiler.compile(fetch.filter, sort: fetch.sort, schema: self)
        var bindings = compiled.bindings
        func bind(_ value: Int) -> SQLiteSyntax.Expression {
            bindings.append(.integer(Int64(value)))
            return .bindParameter(.nth(bindings.count))
        }

        let columns = table.sqlNames("id").map { ResultColumn.expression(expression: .columnName(nil, table.tableName, $0)) }
        var select = Select(selectCore: .select(resultColumns: List(columns),
                                                source: .from(from: compiled.from, where: compiled.condition)))
        select.orderBy = OrderBy(terms: List(compiled.orderBy + [OrderingTerm(expression: .columnName(nil, table.tableName, "rowid"))]))
        if fetch.limit != nil || fetch.offset > 0 {
            // there's no OFFSET without a LIMIT; a negative one is no limit
            select.limit = Limit(limit: bind(fetch.limit ?? -1), offset: fetch.offset > 0 ? .offset(bind(fetch.offset)) : nil)
        }
        do {
            return (try select.sql(), bindings)
        } catch {
            throw .init(error)
        }
    }

    /// How `ids` are stored, without repeats. Throws if values of `type` can't be found by id.
    internal func storedIDs<T: Identifiable>(_ ids: some Sequence<T.ID>, of type: T.Type) throws(StoreError) -> Array<SQLiteValue> {
        let descriptor = TypeDescriptor.for(type)
        guard directTable(for: descriptor.id) != nil else { throw .typeNotPartOfSchema(type) }
        // a computed id isn't stored, so it's no more use here than it is in a filter
        guard descriptor.isIdentifiable else { throw .unknownKeyPath(type, \T.id) }

        var stored = Array<SQLiteValue>()
        var seen = Set<SQLiteValue>()
        for id in ids {
            guard let value = SQLiteValue(id: id) else { throw .unsupportedValue(T.ID.self) }
            if seen.insert(value).inserted { stored.append(value) }
        }
        return stored
    }

    /// Whether values of `type` can hold values that are `Identifiable`, including in the values they hold.
    internal func holdsIdentifiableValues(_ type: TypeDescriptor) -> Bool {
        var seen = Set<TypeDescriptor.ID>()
        var queue = [type]

        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            for related in multiValueTables(for: next.id) {
                for case .foreignKey("value", let target, _) in related.columns {
                    if target.isIdentifiable { return true }
                    queue.append(target)
                }
            }
        }
        return false
    }

}
