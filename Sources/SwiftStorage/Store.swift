//
//  Store.swift
//  ORM
//
//  Created by Dave DeLong on 11/25/26.
//

import Foundation
import SQLiteSyntax
import SQLite3

public actor Store {

    public enum Location: Sendable {
        /// A private, temporary database that is discarded when the store is deallocated.
        case memory
        /// A database file, which is created if it doesn't already exist.
        case file(URL)
    }

    public let schema: Schema
    public let location: Location

    private let tables: Array<StoredTable>
    private let connection: SQLExecutor
    private let migrator: any StoreMigrator
    
    internal var sqlTableNames: Set<Name<Table>> {
        get throws {
            let tables = try connection.tableDefinitions
            return Set(tables.keys)
        }
    }
    
    public init(storing first: any Any.Type, _ others: any Any.Type..., location: Location = .memory) throws(StoreError) {
        do {
            let types = [first] + others
            let schema = try Schema(types: types)
            try self.init(schema: schema, location: location)
        } catch {
            throw StoreError(error)
        }
    }

    /// Opens (or creates) the database at `location` and creates any of the schema's tables that don't exist yet.
    public init(schema: Schema, location: Location = .memory) throws(StoreError) {
        self.schema = schema
        self.location = location
        self.tables = schema.storedTables
        self.migrator = DefaultMigrator()

        do {
            let connection = try Connection(location: location)
            self.connection = connection
            
            let existingTables = try self.connection.tableDefinitions
            try migrator.migrate(existingTables: existingTables, schema: schema, using: connection)
        } catch {
            throw .init(error)
        }
        
    }

    /// Inserts each value, along with every value it references, in a single transaction.
    ///
    /// Each value's type must be part of the schema. An `Identifiable` value whose id is already stored
    /// updates that row and replaces its collections; one that appears more than once in a call is written once.
    /// If anything fails, nothing from the call is kept.
    public func save<A, each T>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var allValuesToSave: Array<Any> = [first]
        repeat allValuesToSave.append(each others)
        
        // check every value before writing any, so a bad one doesn't leave the others half-done
        var resolved = Array<(value: Any, type: TypeDescriptor)>()
        for value in allValuesToSave {
            guard let unwrapped = unwrap(value) else { throw .cannotSaveNilValue(type(of: value)) }
            
            let descriptor = TypeDescriptor.for(type(of: unwrapped))
            guard schema.directTable(for: descriptor.id) != nil else { throw .typeNotPartOfSchema(descriptor.rawType) }
            resolved.append((unwrapped, descriptor))
        }
        
        do {
            try connection.transaction { executor in
                var inserter = ValueInserter(schema: schema, executor: executor)
                for (value, type) in resolved {
                    try inserter.add(value, as: type)
                }
                try inserter.write()
            }
        } catch {
            throw .init(error)
        }
    }
    
    /// Every stored value of `type`, including ones only saved as part of another value.
    ///
    /// `type` must be one the schema stores directly: one of its types, or a type one of them refers to.
    /// Values come back in the order they were first saved, except an `Identifiable` type with an integer id,
    /// whose id is its row's position, comes back in id order.
    public func fetchAll<T>(_ type: T.Type = T.self) throws(StoreError) -> sending Array<T> {
        let descriptor = TypeDescriptor.for(type)
        guard schema.directTable(for: descriptor.id) != nil else { throw .typeNotPartOfSchema(type) }

        do {
            let values = try connection.transaction(deferred: true) { executor in
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                return try fetcher.fetchAll(descriptor)
            }
            // freshly built structs whose fields are all value types (the schema rejects classes),
            // so nothing in them is shared with the store
            nonisolated(unsafe) let fetched = values.map { $0 as! T }
            return fetched
        } catch {
            throw .init(error)
        }
    }
    
    /// The stored values of `type`, sorted, and as many of them as asked for.
    ///
    /// ```swift
    /// try await store.fetchAll(Person.self, sort: { $0.lastName.ascending(); $0.age.descending() }, limit: 20, offset: 40)
    /// ```
    ///
    /// Ties are in the same order as `fetchAll(_:)`.
    nonisolated(nonsending) public func fetchAll<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                    limit: Int? = nil, offset: Int = 0) async throws(StoreError) -> sending Array<T> {
        let sorts = Sort.sorts(sort)
        return try await fetch(type, matching: Filter(and: []), sort: sorts, limit: limit, offset: offset)
    }

    /// The stored values of `type` that `filter` matches, in the same order as `fetchAll(_:)` unless they're sorted.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.age >= 18 && $0.nickname == nil }
    /// try await store.fetch(Person.self, sort: { $0.age.descending() }, limit: 10) { $0.isActive }
    /// ```
    ///
    /// The filter may name stored primitive properties of `type`, follow its relationships to theirs, and search its
    /// collections with `contains`, `allSatisfy`, `count` and `isEmpty`; anything else throws.
    /// Comparisons follow Swift: `nil == nil` matches, `nil != 5` matches, a nil relationship's properties are nil,
    /// and string matching is case-sensitive.
    ///
    /// - Parameters:
    ///   - sort: What to sort by. Ties are in the same order as `fetchAll(_:)`.
    ///   - limit: The most values to fetch.
    ///   - offset: How many values to skip first.
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int? = nil, offset: Int = 0,
                                                 where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> sending Array<T> {
        let built = Filter(filter)
        let sorts = Sort.sorts(sort)
        return try await fetch(type, matching: built, sort: sorts, limit: limit, offset: offset)
    }

    /// The stored values of `type` whose Bool property is true.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.isActive }
    /// ```
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int? = nil, offset: Int = 0,
                                                 where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> sending Array<T> {
        let built = Filter<T> { Filter(filter($0)) }
        let sorts = Sort.sorts(sort)
        return try await fetch(type, matching: built, sort: sorts, limit: limit, offset: offset)
    }

    /// The stored values of `type` that `filter` matches.
    public func fetch<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                         limit: Int? = nil, offset: Int = 0) throws(StoreError) -> sending Array<T> {
        let descriptor = TypeDescriptor.for(type)
        let select = try idSelect(filter, sort: sort, limit: limit, offset: offset)

        do {
            let values = try connection.transaction(deferred: true) { executor in
                let ids = try executor.query(select.sql, select.bindings).compactMap(\.first)
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                return try fetcher.fetch(descriptor, ids: ids)
            }
            // see fetchAll: freshly built values share nothing with the store
            nonisolated(unsafe) let fetched = values.map { $0 as! T }
            return fetched
        } catch {
            throw .init(error)
        }
    }

    /// The first stored value of `type`, in the order given by `sort`.
    ///
    /// ```swift
    /// let newest = try await store.first(Post.self) { $0.created.descending() }
    /// ```
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] }) async throws(StoreError) -> sending T? {
        let sorts = Sort.sorts(sort)
        return try await first(type, matching: Filter(and: []), sort: sorts)
    }

    /// The first stored value of `type` that `filter` matches, in the order given by `sort`; nil if it doesn't match any.
    ///
    /// ```swift
    /// let newest = try await store.first(Post.self, sort: { $0.created.descending() }, where: { $0.author.id == person.id })
    /// ```
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> sending T? {
        let built = Filter(filter)
        let sorts = Sort.sorts(sort)
        return try await first(type, matching: built, sort: sorts)
    }
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> sending T? {
        let built = Filter<T> { Filter(filter($0)) }
        let sorts = Sort.sorts(sort)
        return try await first(type, matching: built, sort: sorts)
    }
    public func first<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = []) throws(StoreError) -> sending T? {
        nonisolated(unsafe) let first = try fetch(type, matching: filter, sort: sort, limit: 1).first
        return first
    }

    /// The number of stored values of `type` that `filter` matches, without fetching them.
    ///
    /// ```swift
    /// try await store.count(Person.self) { $0.age >= 18 }
    /// ```
    nonisolated(nonsending) public func count<T>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        let built = Filter(filter)
        return try await count(type, matching: built)
    }
    nonisolated(nonsending) public func count<T>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> Int {
        let built = Filter<T> { Filter(filter($0)) }
        return try await count(type, matching: built)
    }

    /// The number of stored values of `type`, or of just the ones `filter` matches.
    public func count<T>(_ type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Int {
        let compiled = try FilterCompiler.compile(filter, schema: schema)
        let select = Select(selectCore: .select(resultColumns: [.expression(expression: .function("count", .star, nil, nil))],
                                                source: .from(from: compiled.from, where: compiled.condition)))
        do {
            guard case .integer(let count)? = try connection.query(try select.sql(), compiled.bindings).first?.first else { return 0 }
            return Int(count)
        } catch {
            throw .init(error)
        }
    }

    /// Whether `filter` matches any stored value of `type`.
    ///
    /// ```swift
    /// try await store.exists(Person.self) { $0.email == address }
    /// ```
    nonisolated(nonsending) public func exists<T>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> Bool {
        let built = Filter(filter)
        return try await exists(type, matching: built)
    }
    nonisolated(nonsending) public func exists<T>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> Bool {
        let built = Filter<T> { Filter(filter($0)) }
        return try await exists(type, matching: built)
    }

    /// Whether there's any stored value of `type`, or any that `filter` matches.
    public func exists<T>(_ type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Bool {
        let compiled = try FilterCompiler.compile(filter, schema: schema)
        var select = Select(selectCore: .select(resultColumns: [.expression(expression: .literalValue(.integer(1)))],
                                                source: .from(from: compiled.from, where: compiled.condition)))
        select.limit = Limit(limit: .literalValue(.integer(1)))
        do {
            return try connection.query(try select.sql(), compiled.bindings).isEmpty == false
        } catch {
            throw .init(error)
        }
    }

    /// Selects the ids of the values `filter` matches.
    private func idSelect<T>(_ filter: Filter<T>, sort: Array<Sort<T>> = [], limit: Int? = nil, offset: Int = 0) throws(StoreError) -> (sql: String, bindings: Array<SQLiteValue>) {
        precondition(limit ?? 0 >= 0, "A limit can't be negative")
        precondition(offset >= 0, "An offset can't be negative")

        guard let table = schema.directTable(for: TypeDescriptor.for(T.self).id) else { throw .typeNotPartOfSchema(T.self) }
        let compiled = try FilterCompiler.compile(filter, sort: sort, schema: schema)
        var bindings = compiled.bindings
        func bind(_ value: Int) -> SQLiteSyntax.Expression {
            bindings.append(.integer(Int64(value)))
            return .bindParameter(.nth(bindings.count))
        }

        var select = Select(selectCore: .select(resultColumns: [.expression(expression: .columnName(nil, table.tableName, "id"))],
                                                source: .from(from: compiled.from, where: compiled.condition)))
        select.orderBy = OrderBy(terms: List(compiled.orderBy + [OrderingTerm(expression: .columnName(nil, table.tableName, "rowid"))]))
        if limit != nil || offset > 0 {
            // there's no OFFSET without a LIMIT; a negative one is no limit
            select.limit = Limit(limit: bind(limit ?? -1), offset: offset > 0 ? .offset(bind(offset)) : nil)
        }
        do {
            return (try select.sql(), bindings)
        } catch {
            throw .init(error)
        }
    }
    
    /// Deletes each value's row, along with its collections and any non-Identifiable values it holds,
    /// in a single transaction. A value that isn't stored is ignored.
    ///
    /// Collections and optional relationships that held a deleted value simply lose it. Deleting a value
    /// that another stored value requires (a non-optional to-one relationship) throws, and nothing is deleted.
    public func delete<A: Identifiable, each T: Identifiable>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        
        do {
            var deleter = ValueDeleter(schema: schema)
            // find every row before deleting any, so a bad value doesn't leave the others half-done
            for value in values {
                try deleter.add(value, as: TypeDescriptor.for(type(of: value)))
            }
            try connection.transaction { executor in
                try deleter.delete(using: executor)
            }
        } catch {
            throw .init(error)
        }
    }
    
    /// Deletes every stored value of `type` that `filter` matches, as `delete(_:)` would each one. Returns how many there were.
    ///
    /// ```swift
    /// try await store.delete(Session.self) { $0.expires < .now }
    /// ```
    @discardableResult
    nonisolated(nonsending) public func delete<T: Identifiable>(_ type: T.Type, where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        let built = Filter(filter)
        return try await deleteValues(matching: built)
    }
    @discardableResult
    nonisolated(nonsending) public func delete<T: Identifiable>(_ type: T.Type, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> Int {
        let built = Filter<T> { Filter(filter($0)) }
        return try await deleteValues(matching: built)
    }
    @discardableResult
    nonisolated(nonsending) public func delete<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>) async throws(StoreError) -> Int {
        try await deleteValues(matching: filter)
    }

    // T isn't constrained, though only Identifiable types get here: the conformance might be isolated to the caller's actor,
    // which would keep it from being used on this one
    private func deleteValues<T>(matching filter: Filter<T>) throws(StoreError) -> Int {
        guard let table = schema.directTable(for: TypeDescriptor.for(T.self).id) else { throw .typeNotPartOfSchema(T.self) }
        let select = try idSelect(filter)

        do {
            return try connection.transaction { executor in
                let ids = try executor.query(select.sql, select.bindings).compactMap(\.first)
                var deleter = ValueDeleter(schema: schema)
                deleter.add(ids, from: table)
                try deleter.delete(using: executor)
                return ids.count
            }
        } catch {
            throw .init(error)
        }
    }
    
    /// Every row `sql` produces. For tests and debugging.
    internal func rows(_ sql: String, _ bindings: Array<SQLiteValue> = []) throws(StoreError) -> Array<Array<SQLiteValue>> {
        do {
            return try connection.query(sql, bindings)
        } catch {
            throw .sqlite(error)
        }
    }
}
