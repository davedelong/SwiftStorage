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
        let built = Fetch(type, sort: sort, limit: limit, offset: offset)
        return try await fetch(built)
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
    ///   - limit: The most values to fetch, which must be at least 1; nil for no limit.
    ///   - offset: How many values to skip first.
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int? = nil, offset: Int = 0,
                                                 where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> sending Array<T> {
        let built = Fetch(type, sort: sort, limit: limit, offset: offset, where: filter)
        return try await fetch(built)
    }

    /// The stored values of `type` whose Bool property is true.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.isActive }
    /// ```
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int? = nil, offset: Int = 0,
                                                 where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> sending Array<T> {
        let built = Fetch(type, sort: sort, limit: limit, offset: offset, where: filter)
        return try await fetch(built)
    }

    /// The stored values of `type` that `filter` matches.
    public func fetch<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                         limit: Int? = nil, offset: Int = 0) throws(StoreError) -> sending Array<T> {
        try fetch(Fetch(type, matching: filter, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values that `fetch` asks for.
    ///
    /// ```swift
    /// let adults = Fetch(Person.self, sort: { $0.lastName.ascending() }) { $0.age >= 18 }
    /// try await store.fetch(adults)
    /// ```
    public func fetch<T>(_ fetch: Fetch<T>) throws(StoreError) -> sending Array<T> {
        let descriptor = TypeDescriptor.for(T.self)
        let select = try idSelect(fetch)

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

    /// The stored value of `type` with this id; nil if there isn't one.
    ///
    /// ```swift
    /// let ada = try await store.fetch(Person.self, id: "ada")
    /// ```
    nonisolated(nonsending) public func fetch<T: Identifiable>(_ type: T.Type = T.self, id: T.ID) async throws(StoreError) -> sending T? {
        let values: Array<T> = try await fetchValues(ids: try schema.storedIDs(CollectionOfOne(id), of: type))
        nonisolated(unsafe) let first = values.first
        return first
    }

    /// The stored values of `type` with these ids, in the same order as the ids.
    ///
    /// ```swift
    /// let people = try await store.fetch(Person.self, ids: ["ada", "grace"])
    /// ```
    ///
    /// Ids that aren't stored are skipped, and a repeated id's value is only fetched once.
    nonisolated(nonsending) public func fetch<T: Identifiable>(_ type: T.Type = T.self, ids: some Sequence<T.ID>) async throws(StoreError) -> sending Array<T> {
        try await fetchValues(ids: try schema.storedIDs(ids, of: type))
    }

    // T isn't constrained, so that a conformance to Identifiable can be isolated to the caller's actor (see deleteValues)
    private func fetchValues<T>(ids: Array<SQLiteValue>) throws(StoreError) -> sending Array<T> {
        do {
            let values = try connection.transaction(deferred: true) { executor in
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                return try fetcher.fetchExisting(TypeDescriptor.for(T.self), ids: ids)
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
        let built = Fetch(type, sort: sort)
        return try await first(built)
    }

    /// The first stored value of `type` that `filter` matches, in the order given by `sort`; nil if it doesn't match any.
    ///
    /// ```swift
    /// let newest = try await store.first(Post.self, sort: { $0.created.descending() }, where: { $0.author.id == person.id })
    /// ```
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> sending T? {
        let built = Fetch(type, sort: sort, where: filter)
        return try await first(built)
    }
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> sending T? {
        let built = Fetch(type, sort: sort, where: filter)
        return try await first(built)
    }
    public func first<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = []) throws(StoreError) -> sending T? {
        try first(Fetch(type, matching: filter, sort: sort))
    }

    /// The first of the stored values that `fetch` asks for; nil if there aren't any.
    public func first<T>(_ fetch: Fetch<T>) throws(StoreError) -> sending T? {
        var one = fetch
        one.limit = 1
        nonisolated(unsafe) let first = try self.fetch(one).first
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

    /// The number of values that fetching `fetch` would return, without fetching them.
    public func count<T>(_ fetch: Fetch<T>) throws(StoreError) -> Int {
        let matching = try count(of: T.self, matching: fetch.filter)
        return min(max(0, matching - fetch.offset), fetch.limit ?? .max)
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

    /// Whether fetching `fetch` would return any values.
    public func exists<T>(_ fetch: Fetch<T>) throws(StoreError) -> Bool {
        // without an offset, there's no need to count them
        if fetch.offset == 0 { return try exists(T.self, matching: fetch.filter) }
        return try count(fetch) > 0
    }

    /// Selects the ids of the values that `fetch` asks for.
    internal func idSelect<T>(_ fetch: Fetch<T>) throws(StoreError) -> (sql: String, bindings: Array<SQLiteValue>) {
        guard let table = schema.directTable(for: TypeDescriptor.for(T.self).id) else { throw .typeNotPartOfSchema(T.self) }
        let compiled = try FilterCompiler.compile(fetch.filter, sort: fetch.sort, schema: schema)
        var bindings = compiled.bindings
        func bind(_ value: Int) -> SQLiteSyntax.Expression {
            bindings.append(.integer(Int64(value)))
            return .bindParameter(.nth(bindings.count))
        }

        var select = Select(selectCore: .select(resultColumns: [.expression(expression: .columnName(nil, table.tableName, "id"))],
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

}

extension Schema {

    /// How `ids` are stored, without repeats. Throws if values of `type` can't be found by id.
    internal func storedIDs<T: Identifiable>(_ ids: some Sequence<T.ID>, of type: T.Type) throws(StoreError) -> Array<SQLiteValue> {
        let descriptor = TypeDescriptor.for(type)
        guard directTable(for: descriptor.id) != nil else { throw .typeNotPartOfSchema(type) }
        // a computed id isn't stored, so it's no more use here than it is in a filter
        guard descriptor.isIdentifiable else { throw .unknownKeyPath(type, \T.id) }

        var stored = Array<SQLiteValue>()
        var seen = Set<SQLiteValue>()
        for id in ids {
            guard let value = SQLiteValue(primitive: id) else { throw .unsupportedValue(T.ID.self) }
            if seen.insert(value).inserted { stored.append(value) }
        }
        return stored
    }

}
