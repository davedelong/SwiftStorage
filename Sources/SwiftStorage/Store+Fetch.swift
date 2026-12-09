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
    public func fetchAll<T>(_ type: T.Type = T.self) throws(StoreError) -> sending Array<T> {
        // freshly built structs whose fields are all value types (the schema rejects classes),
        // so nothing in them is shared with the store
        nonisolated(unsafe) let fetched = try read { try $0.fetchAll(type) }
        return fetched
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
        // see fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let fetched = try read { try $0.fetch(fetch) }
        return fetched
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
    private func fetchValues<T>(ids: Array<SQLiteValue>) throws(StoreError) -> sending Array<T> {
        // see fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let fetched = try read { try $0.fetch(T.self, ids: ids) }
        return fetched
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
        nonisolated(unsafe) let first = try read { try $0.first(fetch) }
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
        do {
            return try operations.count(filter)
        } catch {
            throw .init(error)
        }
    }

    /// The number of values that fetching `fetch` would return, without fetching them.
    public func count<T>(_ fetch: Fetch<T>) throws(StoreError) -> Int {
        do {
            return try operations.count(fetch)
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
        do {
            return try operations.exists(filter)
        } catch {
            throw .init(error)
        }
    }

    /// Whether fetching `fetch` would return any values.
    public func exists<T>(_ fetch: Fetch<T>) throws(StoreError) -> Bool {
        do {
            return try operations.exists(fetch)
        } catch {
            throw .init(error)
        }
    }

    /// Selects the ids of the values that `fetch` asks for.
    internal func idSelect<T>(_ fetch: Fetch<T>) throws(StoreError) -> (sql: String, bindings: Array<SQLiteValue>) {
        try schema.idSelect(fetch)
    }

}
