//
//  StoreWriter.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

/// Something that changes a store without waiting, as well as fetching from it: a `Store.Transaction`.
///
/// As with `StoreReader`, only the store's own types conform.
public protocol StoreWriter: StoreReader, ~Copyable {

    /// Saves every value in `values`, as `Store.save(contentsOf:)` does.
    ///
    /// ```swift
    /// try transaction.save(contentsOf: books)
    /// ```
    func save<S: Sequence>(contentsOf values: S) throws(StoreError)

    /// Deletes each value, as `Store.delete(_:_:)` does.
    func delete<A: Identifiable, each T: Identifiable>(_ first: A, _ others: repeat each T) throws(StoreError)

    /// Deletes the values that `query` asks for, whether or not they're `Identifiable`. Returns how many there were.
    ///
    /// ```swift
    /// let oldest = Query(LogEntry.self, sort: { $0.date.ascending() }, limit: 100)
    /// try transaction.deleteAll(oldest)
    /// ```
    @discardableResult
    func deleteAll<T>(_ query: Query<T>) throws(StoreError) -> Int

    /// Changes each of the values that `query` asks for, as `Store.update(_:where:_:)` does. Returns how many there were.
    ///
    /// ```swift
    /// let overdue = Query(Invoice.self) { $0.due < .now && $0.isPaid == false }
    /// try transaction.update(overdue) { $0.isOverdue = true }
    /// ```
    @discardableResult
    func update<T: Identifiable>(_ query: Query<T>, _ change: (inout T) throws -> Void) throws(StoreError) -> Int
}

// MARK: - Saving

extension StoreWriter where Self: ~Copyable {

    /// Saves each value, along with every value it references, as `Store.save(_:_:)` does.
    ///
    /// ```swift
    /// try transaction.save(account, Withdrawal(account: account.id, amount: amount))
    /// ```
    public func save<A, each T>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        try save(contentsOf: values)
    }

}

// MARK: - Updating

extension StoreWriter where Self: ~Copyable {

    /// Changes every stored value of `type` that `filter` matches, as `Store.update(_:where:_:)` does. Returns how many there were.
    ///
    /// ```swift
    /// try transaction.update(Person.self, where: { $0.age >= 18 }) { $0.isAdult = true }
    /// ```
    @discardableResult
    public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Filter<T>,
                                        _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try update(Query(type, where: filter), change)
    }
    @discardableResult
    public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Projection<T, Bool>,
                                        _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try update(Query(type, where: filter), change)
    }
    @discardableResult
    public func update<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>,
                                        _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try update(Query(type, matching: filter), change)
    }

}

// MARK: - Deleting

extension StoreWriter where Self: ~Copyable {

    /// Deletes every stored value of `type` that `filter` matches, as `delete(_:_:)` would each one. Returns how many there were.
    ///
    /// ```swift
    /// try transaction.delete(Session.self) { $0.expires < .now }
    /// ```
    @discardableResult
    public func delete<T: Identifiable>(_ type: T.Type, where filter: (Projection<T, T>) -> Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Query(type, where: filter))
    }
    @discardableResult
    public func delete<T: Identifiable>(_ type: T.Type, where filter: (Projection<T, T>) -> Projection<T, Bool>) throws(StoreError) -> Int {
        try deleteAll(Query(type, where: filter))
    }
    @discardableResult
    public func delete<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Query(type, matching: filter))
    }

    /// Deletes every stored value of `type`, whether or not it's `Identifiable`. Returns how many there were.
    @discardableResult
    public func deleteAll<T>(_ type: T.Type) throws(StoreError) -> Int {
        try deleteAll(Query(type))
    }

    /// Deletes every stored value of `type` that `filter` matches, whether or not it's `Identifiable`. Returns how many there were.
    ///
    /// ```swift
    /// try transaction.deleteAll(LogEntry.self) { $0.date < cutoff }
    /// ```
    @discardableResult
    public func deleteAll<T>(_ type: T.Type, where filter: (Projection<T, T>) -> Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Query(type, where: filter))
    }
    @discardableResult
    public func deleteAll<T>(_ type: T.Type, where filter: (Projection<T, T>) -> Projection<T, Bool>) throws(StoreError) -> Int {
        try deleteAll(Query(type, where: filter))
    }
    @discardableResult
    public func deleteAll<T>(_ type: T.Type = T.self, matching filter: Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Query(type, matching: filter))
    }

}
