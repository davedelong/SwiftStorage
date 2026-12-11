//
//  StoreReader.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

/// Something that fetches from a store without waiting: a `Store.Reader` or a `Store.Transaction`.
///
/// Code that only fetches can take either one, so it can be used both in a read and as part of a transaction:
///
/// ```swift
/// func unread(_ reader: borrowing some StoreReader & ~Copyable, in folder: Folder.ID) throws(StoreError) -> Array<Message> {
///     try reader.fetch(Message.self) { $0.folder.id == folder && $0.isRead == false }
/// }
/// ```
///
/// Readers can't be copied, since they only work until the end of the closure they're given to, so code that takes one says
/// `~Copyable` as well.
///
/// Only the store's own types conform: it's how they share their methods, not something for other types to adopt.
public protocol StoreReader: ~Copyable {

    /// The stored values that `query` asks for.
    ///
    /// ```swift
    /// let adults = Query(Person.self, sort: { $0.lastName.ascending() }) { $0.age >= 18 }
    /// try reader.fetch(adults)
    /// ```
    func fetch<T>(_ query: Query<T>) throws(StoreError) -> sending Array<T>

    /// The stored values of `type` with these ids, in the same order as the ids.
    ///
    /// ```swift
    /// let people = try reader.fetch(Person.self, ids: ["ada", "grace"])
    /// ```
    ///
    /// Ids that aren't stored are skipped, and a repeated id's value is only fetched once.
    func fetch<T: Identifiable>(_ type: T.Type, ids: some Sequence<T.ID>) throws(StoreError) -> sending Array<T>

    /// The first of the stored values that `query` asks for; nil if there aren't any.
    func first<T>(_ query: Query<T>) throws(StoreError) -> sending T?

    /// The number of values that fetching `query` would return, without fetching them.
    func count<T>(_ query: Query<T>) throws(StoreError) -> Int

    /// Whether fetching `query` would return any values.
    func exists<T>(_ query: Query<T>) throws(StoreError) -> Bool
}

// MARK: - Fetching

extension StoreReader where Self: ~Copyable {

    /// Every stored value of `type`, as `Store.fetchAll(_:sort:)` fetches them.
    ///
    /// ```swift
    /// try reader.fetchAll(Person.self) { $0.lastName.ascending() }
    /// ```
    public func fetchAll<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] }) throws(StoreError) -> sending Array<T> {
        try fetch(Query(type, sort: sort))
    }

    /// As many of the stored values of `type` as asked for, as `Store.fetch(_:sort:limit:offset:)` fetches them.
    ///
    /// ```swift
    /// try reader.fetch(Person.self, sort: { $0.lastName.ascending() }, limit: 20)
    /// ```
    public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                         limit: Int?, offset: Int = 0) throws(StoreError) -> sending Array<T> {
        try fetch(Query(type, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values of `type` that `filter` matches, as `Store.fetch(_:sort:limit:offset:where:)` fetches them.
    ///
    /// ```swift
    /// try reader.fetch(Person.self, sort: { $0.age.descending() }) { $0.age >= 18 }
    /// ```
    public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                         limit: Int? = nil, offset: Int = 0,
                         where filter: (Projection<T, T>) -> Filter<T>) throws(StoreError) -> sending Array<T> {
        try fetch(Query(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` whose Bool property is true.
    ///
    /// ```swift
    /// try reader.fetch(Person.self) { $0.isActive }
    /// ```
    public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                         limit: Int? = nil, offset: Int = 0,
                         where filter: (Projection<T, T>) -> Projection<T, Bool>) throws(StoreError) -> sending Array<T> {
        try fetch(Query(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` that `filter` matches.
    public func fetch<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                         limit: Int? = nil, offset: Int = 0) throws(StoreError) -> sending Array<T> {
        try fetch(Query(type, matching: filter, sort: sort, limit: limit, offset: offset))
    }

    /// The stored value of `type` with this id; nil if there isn't one.
    ///
    /// ```swift
    /// let ada = try reader.fetch(Person.self, id: "ada")
    /// ```
    public func fetch<T: Identifiable>(_ type: T.Type = T.self, id: T.ID) throws(StoreError) -> sending T? {
        try fetch(type, ids: CollectionOfOne(id)).first
    }

    /// The first stored value of `type`, in the order given by `sort`.
    ///
    /// ```swift
    /// let newest = try reader.first(Post.self) { $0.created.descending() }
    /// ```
    public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] }) throws(StoreError) -> sending T? {
        try first(Query(type, sort: sort))
    }

    /// The first stored value of `type` that `filter` matches, in the order given by `sort`; nil if it doesn't match any.
    ///
    /// ```swift
    /// let newest = try reader.first(Post.self, sort: { $0.created.descending() }, where: { $0.author.id == person.id })
    /// ```
    public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                         where filter: (Projection<T, T>) -> Filter<T>) throws(StoreError) -> sending T? {
        try first(Query(type, sort: sort, where: filter))
    }
    public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                         where filter: (Projection<T, T>) -> Projection<T, Bool>) throws(StoreError) -> sending T? {
        try first(Query(type, sort: sort, where: filter))
    }
    public func first<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = []) throws(StoreError) -> sending T? {
        try first(Query(type, matching: filter, sort: sort))
    }

}

// MARK: - Counting

extension StoreReader where Self: ~Copyable {

    /// The number of stored values of `type` that `filter` matches, without fetching them.
    ///
    /// ```swift
    /// try reader.count(of: Person.self) { $0.age >= 18 }
    /// ```
    public func count<T>(of type: T.Type = T.self, where filter: (Projection<T, T>) -> Filter<T>) throws(StoreError) -> Int {
        try count(of: type, matching: Filter(filter))
    }
    public func count<T>(of type: T.Type = T.self, where filter: (Projection<T, T>) -> Projection<T, Bool>) throws(StoreError) -> Int {
        try count(of: type, matching: Filter { Filter(filter($0)) })
    }

    /// The number of stored values of `type`, or of just the ones `filter` matches.
    public func count<T>(of type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Int {
        try count(Query(type, matching: filter))
    }

    /// Whether `filter` matches any stored value of `type`.
    ///
    /// ```swift
    /// try reader.exists(Person.self) { $0.email == address }
    /// ```
    public func exists<T>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Filter<T>) throws(StoreError) -> Bool {
        try exists(type, matching: Filter(filter))
    }
    public func exists<T>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Projection<T, Bool>) throws(StoreError) -> Bool {
        try exists(type, matching: Filter { Filter(filter($0)) })
    }

    /// Whether there's any stored value of `type`, or any that `filter` matches.
    public func exists<T>(_ type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Bool {
        try exists(Query(type, matching: filter))
    }

}
