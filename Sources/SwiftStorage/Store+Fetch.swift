//
//  Store+Fetch.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

extension Store {

    /// Every stored value of `type`, including ones only saved as part of another value.
    ///
    /// `type` must be one the schema stores directly: one of its types, or a type one of them refers to.
    /// Values come back in the order they were first saved, except an `Identifiable` type with an integer id,
    /// whose id is its row's position, comes back in id order.
    nonisolated public func fetchAll<T>(_ type: T.Type = T.self) async throws(StoreError) -> sending Array<T> {
        // freshly built structs whose fields are all value types (the schema rejects classes),
        // so nothing in them is shared with the store
        try await readOperations { try $0.fetchAll(type) }
    }
    
    /// Every stored value of `type`, sorted.
    ///
    /// ```swift
    /// try await store.fetchAll(Person.self) { $0.lastName.ascending(); $0.age.descending() }
    /// ```
    ///
    /// Ties are in the same order as `fetchAll(_:)`.
    nonisolated(nonsending) public func fetchAll<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>>) async throws(StoreError) -> sending Array<T> {
        try await fetch(Query(type, sort: sort))
    }

    /// As many of the stored values of `type` as asked for.
    ///
    /// ```swift
    /// try await store.fetch(Person.self, sort: { $0.lastName.ascending(); $0.age.descending() }, limit: 20, offset: 40)
    /// ```
    ///
    /// - Parameters:
    ///   - sort: What to sort by. Ties are in the same order as `fetchAll(_:)`.
    ///   - limit: The most values to fetch, which must be at least 1; nil for no limit.
    ///   - offset: How many values to skip first.
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int?, offset: Int = 0) async throws(StoreError) -> sending Array<T> {
        try await fetch(Query(type, sort: sort, limit: limit, offset: offset))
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
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int? = nil, offset: Int = 0,
                                                 where filter: (Projection<T, T>) -> Filter<T>) async throws(StoreError) -> sending Array<T> {
        try await fetch(Query(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` whose Bool property is true.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.isActive }
    /// ```
    nonisolated(nonsending) public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 limit: Int? = nil, offset: Int = 0,
                                                 where filter: (Projection<T, T>) -> Projection<T, Bool>) async throws(StoreError) -> sending Array<T> {
        try await fetch(Query(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` that `filter` matches.
    nonisolated public func fetch<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                         limit: Int? = nil, offset: Int = 0) async throws(StoreError) -> sending Array<T> {
        try await fetch(Query(type, matching: filter, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values that `query` asks for.
    ///
    /// ```swift
    /// let adults = Query(Person.self, sort: { $0.lastName.ascending() }) { $0.age >= 18 }
    /// try await store.fetch(adults)
    /// ```
    nonisolated public func fetch<T>(_ query: Query<T>) async throws(StoreError) -> sending Array<T> {
        try await readOperations { try $0.fetch(query) }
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

    // T isn't constrained, as for StoreOperations.delete
    nonisolated private func fetchValues<T>(ids: Array<SQLiteValue>) async throws(StoreError) -> sending Array<T> {
        try await readOperations { try $0.fetch(T.self, ids: ids) }
    }

    /// The first stored value of `type`, in the order given by `sort`.
    ///
    /// ```swift
    /// let newest = try await store.first(Post.self) { $0.created.descending() }
    /// ```
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] }) async throws(StoreError) -> sending T? {
        try await first(Query(type, sort: sort))
    }

    /// The first stored value of `type` that `filter` matches, in the order given by `sort`; nil if it doesn't match any.
    ///
    /// ```swift
    /// let newest = try await store.first(Post.self, sort: { $0.created.descending() }, where: { $0.author.id == person.id })
    /// ```
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 where filter: (Projection<T, T>) -> Filter<T>) async throws(StoreError) -> sending T? {
        try await first(Query(type, sort: sort, where: filter))
    }
    nonisolated(nonsending) public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                                 where filter: (Projection<T, T>) -> Projection<T, Bool>) async throws(StoreError) -> sending T? {
        try await first(Query(type, sort: sort, where: filter))
    }
    nonisolated public func first<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = []) async throws(StoreError) -> sending T? {
        try await first(Query(type, matching: filter, sort: sort))
    }

    /// The first of the stored values that `query` asks for; nil if there aren't any.
    nonisolated public func first<T>(_ query: Query<T>) async throws(StoreError) -> sending T? {
        try await readOperations { try $0.first(query) }
    }

    /// The number of stored values of `type` that `filter` matches, without fetching them.
    ///
    /// ```swift
    /// try await store.count(Person.self) { $0.age >= 18 }
    /// ```
    nonisolated(nonsending) public func count<T>(of type: T.Type = T.self, where filter: (Projection<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        try await count(of: type, matching: Filter(filter))
    }
    nonisolated(nonsending) public func count<T>(of type: T.Type = T.self, where filter: (Projection<T, T>) -> Projection<T, Bool>) async throws(StoreError) -> Int {
        try await count(of: type, matching: Filter<T> { Filter(filter($0)) })
    }

    /// The number of stored values of `type`, or of just the ones `filter` matches.
    nonisolated public func count<T>(of type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) async throws(StoreError) -> Int {
        try await readOperations { try $0.count(filter) }
    }

    /// The number of values that fetching `query` would return, without fetching them.
    nonisolated public func count<T>(_ query: Query<T>) async throws(StoreError) -> Int {
        try await readOperations { try $0.count(query) }
    }

    /// Whether `filter` matches any stored value of `type`.
    ///
    /// ```swift
    /// try await store.exists(Person.self) { $0.email == address }
    /// ```
    nonisolated(nonsending) public func exists<T>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Filter<T>) async throws(StoreError) -> Bool {
        try await exists(type, matching: Filter(filter))
    }
    nonisolated(nonsending) public func exists<T>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Projection<T, Bool>) async throws(StoreError) -> Bool {
        try await exists(type, matching: Filter<T> { Filter(filter($0)) })
    }

    /// Whether there's any stored value of `type`, or any that `filter` matches.
    nonisolated public func exists<T>(_ type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) async throws(StoreError) -> Bool {
        try await readOperations { try $0.exists(filter) }
    }

    /// Whether fetching `query` would return any values.
    nonisolated public func exists<T>(_ query: Query<T>) async throws(StoreError) -> Bool {
        try await readOperations { try $0.exists(query) }
    }

    /// Selects the ids of the values that `query` asks for.
    nonisolated internal func idSelect<T>(_ query: Query<T>) throws(StoreError) -> (sql: SQL, bindings: Array<SQLiteValue>) {
        try schema.idSelect(query)
    }

}
