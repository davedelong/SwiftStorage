//
//  Store+Delete.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

extension Store {

    /// Deletes each value's row, along with its collections and any non-Identifiable values it holds,
    /// in a single transaction. A value that isn't stored is ignored.
    ///
    /// Collections and optional relationships that held a deleted value simply lose it. Deleting a value
    /// that another stored value requires (a non-optional to-one relationship) throws, and nothing is deleted.
    public func delete<A: Identifiable, each T: Identifiable>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        try write { try $0.delete(values) }
    }
    
    /// Deletes every stored value of `type` that `filter` matches, as `delete(_:)` would each one. Returns how many there were.
    ///
    /// ```swift
    /// try await store.delete(Session.self) { $0.expires < .now }
    /// ```
    @discardableResult
    nonisolated(nonsending) public func delete<T: Identifiable>(_ type: T.Type, where filter: (Projection<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        try await deleteValues(Query(type, where: filter))
    }
    @discardableResult
    nonisolated(nonsending) public func delete<T: Identifiable>(_ type: T.Type, where filter: (Projection<T, T>) -> Projection<T, Bool>) async throws(StoreError) -> Int {
        try await deleteValues(Query(type, where: filter))
    }
    @discardableResult
    nonisolated(nonsending) public func delete<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>) async throws(StoreError) -> Int {
        try await deleteValues(Query(matching: filter))
    }

    /// Deletes every stored value of `type`, whether or not it's `Identifiable`. Returns how many there were.
    ///
    /// ```swift
    /// try await store.deleteAll(LogEntry.self)
    /// ```
    ///
    /// As with `delete(_:)`, collections and optional relationships that held a deleted value simply lose it, and deleting one that
    /// another stored value requires throws, with nothing deleted.
    @discardableResult
    public func deleteAll<T>(_ type: T.Type) throws(StoreError) -> Int {
        try deleteValues(Query(type))
    }

    /// Deletes every stored value of `type` that `filter` matches, whether or not it's `Identifiable`. Returns how many there were.
    ///
    /// ```swift
    /// try await store.deleteAll(LogEntry.self) { $0.date < cutoff }
    /// try await store.deleteAll(LogEntry.self) { $0 == entry }
    /// ```
    @discardableResult
    nonisolated(nonsending) public func deleteAll<T>(_ type: T.Type, where filter: (Projection<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        try await deleteValues(Query(type, where: filter))
    }
    @discardableResult
    nonisolated(nonsending) public func deleteAll<T>(_ type: T.Type, where filter: (Projection<T, T>) -> Projection<T, Bool>) async throws(StoreError) -> Int {
        try await deleteValues(Query(type, where: filter))
    }
    @discardableResult
    public func deleteAll<T>(_ type: T.Type = T.self, matching filter: Filter<T>) throws(StoreError) -> Int {
        try deleteValues(Query(matching: filter))
    }

    /// Deletes the values that `query` asks for, whether or not they're `Identifiable`. Returns how many there were.
    ///
    /// ```swift
    /// let oldest = Query(LogEntry.self, sort: { $0.date.ascending() }, limit: 100)
    /// try await store.deleteAll(oldest)
    /// ```
    @discardableResult
    public func deleteAll<T>(_ query: Query<T>) throws(StoreError) -> Int {
        try deleteValues(query)
    }

    private func deleteValues<T>(_ query: Query<T>) throws(StoreError) -> Int {
        try write { try $0.delete(query) }
    }

}
