//
//  Query.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

/// Which stored values of `T` to fetch, and in what order.
///
/// ```swift
/// var adults = Query(Person.self, sort: { $0.lastName.ascending() }, limit: 20) { $0.age >= 18 }
/// let firstPage = try await store.fetch(adults)
/// adults.offset = 20
/// let secondPage = try await store.fetch(adults)
/// ```
public struct Query<T>: Sendable {

    /// Which values to fetch.
    public var filter: Filter<T>

    /// What to sort the values by. Ties are in the same order as `Store.fetchAll(_:)`.
    public var sort: Array<Sort<T>>

    /// The most values to fetch, which must be at least 1; nil for no limit.
    public var limit: Int? {
        didSet { checkBounds() }
    }

    /// How many values to skip first.
    public var offset: Int {
        didSet { checkBounds() }
    }

    /// Fetches the values that `filter` matches.
    public init(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [], limit: Int? = nil, offset: Int = 0) {
        self.filter = filter
        self.sort = sort
        self.limit = limit
        self.offset = offset
        checkBounds()
    }

    /// Fetches every value, or as many as asked for.
    public init(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                limit: Int? = nil, offset: Int = 0) {
        self.init(type, matching: Filter(and: []), sort: Sort.sorts(sort), limit: limit, offset: offset)
    }

    /// Fetches the values that `filter` matches.
    public init(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                limit: Int? = nil, offset: Int = 0, where filter: (Projection<T, T>) -> Filter<T>) {
        self.init(type, matching: Filter(filter), sort: Sort.sorts(sort), limit: limit, offset: offset)
    }

    /// Fetches the values whose Bool property is true.
    public init(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                limit: Int? = nil, offset: Int = 0, where filter: (Projection<T, T>) -> Projection<T, Bool>) {
        self.init(type, matching: Filter { Filter(filter($0)) }, sort: Sort.sorts(sort), limit: limit, offset: offset)
    }

    /// Fetches different values.
    ///
    /// ```swift
    /// adults.setFilter { $0.age >= 21 }
    /// ```
    public mutating func setFilter(_ filter: (Projection<T, T>) -> Filter<T>) {
        self.filter = Filter(filter)
    }

    /// Fetches the values whose Bool property is true.
    public mutating func setFilter(_ filter: (Projection<T, T>) -> Projection<T, Bool>) {
        self.filter = Filter { Filter(filter($0)) }
    }

    /// Sorts the values differently.
    ///
    /// ```swift
    /// adults.setSort { $0.lastName.ascending(); $0.age.descending() }
    /// ```
    public mutating func setSort(@SortBuilder<T> _ sort: (Projection<T, T>) -> Array<Sort<T>>) {
        self.sort = Sort.sorts(sort)
    }

    private func checkBounds() {
        precondition(limit ?? 1 >= 1, "A limit must be at least 1, or nil")
        precondition(offset >= 0, "An offset can't be negative")
    }
}
