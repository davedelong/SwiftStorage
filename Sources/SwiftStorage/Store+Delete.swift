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
        try deleteValues(matching: Filter<T>(and: []))
    }

    /// Deletes every stored value of `type` that `filter` matches, whether or not it's `Identifiable`. Returns how many there were.
    ///
    /// ```swift
    /// try await store.deleteAll(LogEntry.self) { $0.date < cutoff }
    /// try await store.deleteAll(LogEntry.self) { $0 == entry }
    /// ```
    @discardableResult
    nonisolated(nonsending) public func deleteAll<T>(_ type: T.Type, where filter: (Matcher<T, T>) -> Filter<T>) async throws(StoreError) -> Int {
        let built = Filter(filter)
        return try await deleteValues(matching: built)
    }
    @discardableResult
    nonisolated(nonsending) public func deleteAll<T>(_ type: T.Type, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) async throws(StoreError) -> Int {
        let built = Filter<T> { Filter(filter($0)) }
        return try await deleteValues(matching: built)
    }
    @discardableResult
    public func deleteAll<T>(_ type: T.Type = T.self, matching filter: Filter<T>) throws(StoreError) -> Int {
        try deleteValues(matching: filter)
    }

    // T isn't constrained, even for `delete`: an Identifiable conformance might be isolated to the caller's actor, which would
    // keep it from being used on this one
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

}
