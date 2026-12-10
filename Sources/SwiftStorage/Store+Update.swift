//
//  Store+Update.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

extension Store {

    /// Changes every stored value of `type` that `filter` matches, in a single transaction. Returns how many there were.
    ///
    /// ```swift
    /// try await store.update(Person.self, where: { $0.age >= 18 }) { $0.isAdult = true }
    /// ```
    ///
    /// Each value is changed and saved in turn, so it has any changes that were already made to the values it holds.
    /// Which values to change is decided before any of them are.
    /// If `change` throws, or changes a value's id, then nothing is changed.
    @discardableResult
    nonisolated(nonsending) public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Filter<T>,
                                                                _ change: sending (inout T) throws -> Void) async throws(StoreError) -> Int {
        try await updateValues(Query(type, where: filter), change)
    }
    @discardableResult
    nonisolated(nonsending) public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Projection<T, T>) -> Projection<T, Bool>,
                                                                _ change: sending (inout T) throws -> Void) async throws(StoreError) -> Int {
        try await updateValues(Query(type, where: filter), change)
    }
    @discardableResult
    nonisolated(nonsending) public func update<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>,
                                                                _ change: sending (inout T) throws -> Void) async throws(StoreError) -> Int {
        try await updateValues(Query(matching: filter), change)
    }

    // T isn't constrained, as for StoreOperations.delete
    private func updateValues<T>(_ query: Query<T>, _ change: sending (inout T) throws -> Void) throws(StoreError) -> Int {
        try write { try $0.update(query, change) }
    }

}
