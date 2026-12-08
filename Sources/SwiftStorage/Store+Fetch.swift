//
//  Store+Fetch.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SQLiteSyntax

extension Store {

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
    nonisolated(nonsending) public func count<T>(of type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        let built = Filter(filter)
        return try await count(of: type, matching: built)
    }
    nonisolated(nonsending) public func count<T>(of type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> Int {
        let built = Filter<T> { Filter(filter($0)) }
        return try await count(of: type, matching: built)
    }

    /// The number of stored values of `type`, or of just the ones `filter` matches.
    public func count<T>(of type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Int {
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
    internal nonisolated func idSelect<T>(_ filter: Filter<T>, sort: Array<Sort<T>> = [], limit: Int? = nil, offset: Int = 0) throws(StoreError) -> (sql: String, bindings: Array<SQLiteValue>) {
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

}
