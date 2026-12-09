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
    nonisolated(nonsending) public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>,
                                                                _ change: sending (inout T) throws -> Void) async throws(StoreError) -> Int {
        let built = Fetch(type, where: filter)
        return try await updateValues(built, change)
    }
    @discardableResult
    nonisolated(nonsending) public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>,
                                                                _ change: sending (inout T) throws -> Void) async throws(StoreError) -> Int {
        let built = Fetch(type, where: filter)
        return try await updateValues(built, change)
    }
    @discardableResult
    nonisolated(nonsending) public func update<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>,
                                                                _ change: sending (inout T) throws -> Void) async throws(StoreError) -> Int {
        try await updateValues(Fetch(matching: filter), change)
    }

    // T isn't constrained, so that a conformance to Identifiable can be isolated to the caller's actor (see deleteValues)
    private func updateValues<T>(_ fetch: Fetch<T>, _ change: sending (inout T) throws -> Void) throws(StoreError) -> Int {
        let type = TypeDescriptor.for(T.self)
        let select = try idSelect(fetch)
        guard let idField = type.idField else {
            throw .cannotUpdate(T.self, reason: "its id isn't stored, so its row can't be found")
        }

        do {
            return try connection.transaction { executor in
                let ids = try executor.query(select.sql, select.bindings).compactMap(\.first)
                // a value that's held by several others could be changed through any of them, so those have to see each other's changes
                let batchSize = schema.holdsIdentifiableValues(type) ? 1 : 500

                for start in stride(from: 0, to: ids.count, by: batchSize) {
                    let batch = Array(ids[start ..< min(start + batchSize, ids.count)])
                    var fetcher = ValueFetcher(schema: schema, executor: executor)
                    var inserter = ValueInserter(schema: schema, executor: executor)

                    for (id, fetched) in zip(batch, try fetcher.fetch(type, ids: batch)) {
                        var value = fetched as! T
                        try change(&value)
                        guard (value as Any)[keyPath: idField.keyPath].flatMap({ SQLiteValue(primitive: $0) }) == id else {
                            throw StoreError.cannotUpdate(T.self, reason: "its id can't be changed")
                        }
                        try inserter.add(value, as: type)
                    }
                    try inserter.write()
                }
                return ids.count
            }
        } catch {
            throw .init(error)
        }
    }

}

extension Schema {

    /// Whether values of `type` can hold values that are `Identifiable`, including in the values they hold.
    internal func holdsIdentifiableValues(_ type: TypeDescriptor) -> Bool {
        var seen = Set<TypeDescriptor.ID>()
        var queue = [type]

        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            for related in multiValueTables(for: next.id) {
                for case .foreignKey("value", let target, _) in related.columns {
                    if target.isIdentifiable { return true }
                    queue.append(target)
                }
            }
        }
        return false
    }

}
