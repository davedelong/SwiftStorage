//
//  Transaction.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

extension Store {

    /// Does several things as one: either all of them happen, or if `body` throws, none of them do.
    ///
    /// ```swift
    /// try await store.transaction { transaction in
    ///     guard var account = try transaction.fetch(Account.self, id: id) else { throw BankError.noAccount }
    ///     account.balance -= amount
    ///     try transaction.save(account, Withdrawal(account: id, amount: amount))
    /// }
    /// ```
    ///
    /// Nothing else can change the store in the meantime. Fetching from the transaction finds what it has saved so far;
    /// anything else that's fetching, such as observed queries, only finds out about it at the end.
    ///
    /// Catching an error from one of the transaction's methods undoes only what that method did, and the transaction continues.
    /// An error that `body` throws is thrown as a `StoreError`: if it isn't one already, it's in `StoreError.unknown`.
    @discardableResult
    public func transaction<R>(_ body: sending (borrowing Transaction) throws -> sending R) throws(StoreError) -> sending R {
        // the closure's result is `sending`, so it's not part of the store
        nonisolated(unsafe) let result = try write { try body(Transaction(operations: $0)) }
        return result
    }

    /// Uses a store as part of a transaction. It only exists until the end of the closure given to `Store.transaction(_:)`.
    public struct Transaction: ~Copyable {

        fileprivate let operations: StoreOperations

        fileprivate func read<R>(_ body: (StoreOperations) throws -> R) throws(StoreError) -> R {
            do {
                return try body(operations)
            } catch {
                throw .init(error)
            }
        }

        // each operation is all or nothing, in case its error is caught instead of ending the transaction
        fileprivate func write<R>(_ body: (StoreOperations) throws -> R) throws(StoreError) -> R {
            let operations = operations
            do {
                return try operations.executor.savepoint { try body(operations) }
            } catch {
                throw .init(error)
            }
        }
    }

}

// MARK: - Saving

extension Store.Transaction {

    /// Saves each value, along with every value it references, as `Store.save(_:_:)` does.
    public func save<A, each T>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        let all = values
        try write { try $0.save(all) }
    }

    /// Saves every value in `values`, as `Store.save(contentsOf:)` does.
    public func save<S: Sequence>(contentsOf values: S) throws(StoreError) {
        let all = values.map { $0 as Any }
        guard all.isEmpty == false else { return }
        try write { try $0.save(all) }
    }

    /// Changes every stored value of `type` that `filter` matches, as `Store.update(_:where:_:)` does. Returns how many there were.
    @discardableResult
    public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>,
                                        _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try update(Fetch(type, where: filter), change)
    }
    @discardableResult
    public func update<T: Identifiable>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>,
                                        _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try update(Fetch(type, where: filter), change)
    }
    @discardableResult
    public func update<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>,
                                        _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try update(Fetch(matching: filter), change)
    }

    private func update<T>(_ fetch: Fetch<T>, _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try write { try $0.update(fetch, change) }
    }

}

// MARK: - Deleting

extension Store.Transaction {

    /// Deletes each value, as `Store.delete(_:_:)` does.
    public func delete<A: Identifiable, each T: Identifiable>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        let all = values
        try write { try $0.delete(all) }
    }

    /// Deletes every stored value of `type` that `filter` matches, as `delete(_:)` would each one. Returns how many there were.
    @discardableResult
    public func delete<T: Identifiable>(_ type: T.Type, where filter: (Matcher<T, T>) -> Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Fetch(type, where: filter))
    }
    @discardableResult
    public func delete<T: Identifiable>(_ type: T.Type, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) throws(StoreError) -> Int {
        try deleteAll(Fetch(type, where: filter))
    }
    @discardableResult
    public func delete<T: Identifiable>(_ type: T.Type = T.self, matching filter: Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Fetch(matching: filter))
    }

    /// Deletes every stored value of `type`, whether or not it's `Identifiable`. Returns how many there were.
    @discardableResult
    public func deleteAll<T>(_ type: T.Type) throws(StoreError) -> Int {
        try deleteAll(Fetch(type))
    }

    /// Deletes every stored value of `type` that `filter` matches, whether or not it's `Identifiable`. Returns how many there were.
    @discardableResult
    public func deleteAll<T>(_ type: T.Type, where filter: (Matcher<T, T>) -> Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Fetch(type, where: filter))
    }
    @discardableResult
    public func deleteAll<T>(_ type: T.Type, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) throws(StoreError) -> Int {
        try deleteAll(Fetch(type, where: filter))
    }
    @discardableResult
    public func deleteAll<T>(_ type: T.Type = T.self, matching filter: Filter<T>) throws(StoreError) -> Int {
        try deleteAll(Fetch(matching: filter))
    }

    /// Deletes the values that `fetch` asks for, whether or not they're `Identifiable`. Returns how many there were.
    @discardableResult
    public func deleteAll<T>(_ fetch: Fetch<T>) throws(StoreError) -> Int {
        try write { try $0.delete(fetch) }
    }

}

// MARK: - Fetching

extension Store.Transaction {

    /// Every stored value of `type`, or as many as asked for, as `Store.fetchAll(_:sort:limit:offset:)` fetches them.
    public func fetchAll<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                            limit: Int? = nil, offset: Int = 0) throws(StoreError) -> sending Array<T> {
        try fetch(Fetch(type, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values of `type` that `filter` matches, as `Store.fetch(_:sort:limit:offset:where:)` fetches them.
    public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                         limit: Int? = nil, offset: Int = 0,
                         where filter: (Matcher<T, T>) -> Filter<T>) throws(StoreError) -> sending Array<T> {
        try fetch(Fetch(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` whose Bool property is true.
    public func fetch<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                         limit: Int? = nil, offset: Int = 0,
                         where filter: (Matcher<T, T>) -> Matcher<T, Bool>) throws(StoreError) -> sending Array<T> {
        try fetch(Fetch(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` that `filter` matches.
    public func fetch<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                         limit: Int? = nil, offset: Int = 0) throws(StoreError) -> sending Array<T> {
        try fetch(Fetch(type, matching: filter, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values that `fetch` asks for.
    public func fetch<T>(_ fetch: Fetch<T>) throws(StoreError) -> sending Array<T> {
        // see Store.fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let fetched = try read { try $0.fetch(fetch) }
        return fetched
    }

    /// The stored value of `type` with this id; nil if there isn't one.
    public func fetch<T: Identifiable>(_ type: T.Type = T.self, id: T.ID) throws(StoreError) -> sending T? {
        nonisolated(unsafe) let first = try read { try $0.fetch(type, ids: $0.schema.storedIDs(CollectionOfOne(id), of: type)).first }
        return first
    }

    /// The stored values of `type` with these ids, in the same order as the ids.
    ///
    /// Ids that aren't stored are skipped, and a repeated id's value is only fetched once.
    public func fetch<T: Identifiable>(_ type: T.Type = T.self, ids: some Sequence<T.ID>) throws(StoreError) -> sending Array<T> {
        nonisolated(unsafe) let fetched = try read { try $0.fetch(type, ids: $0.schema.storedIDs(ids, of: type)) }
        return fetched
    }

    /// The first stored value of `type`, in the order given by `sort`.
    public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] }) throws(StoreError) -> sending T? {
        try first(Fetch(type, sort: sort))
    }

    /// The first stored value of `type` that `filter` matches, in the order given by `sort`; nil if it doesn't match any.
    public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                         where filter: (Matcher<T, T>) -> Filter<T>) throws(StoreError) -> sending T? {
        try first(Fetch(type, sort: sort, where: filter))
    }
    public func first<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                         where filter: (Matcher<T, T>) -> Matcher<T, Bool>) throws(StoreError) -> sending T? {
        try first(Fetch(type, sort: sort, where: filter))
    }
    public func first<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = []) throws(StoreError) -> sending T? {
        try first(Fetch(type, matching: filter, sort: sort))
    }

    /// The first of the stored values that `fetch` asks for; nil if there aren't any.
    public func first<T>(_ fetch: Fetch<T>) throws(StoreError) -> sending T? {
        nonisolated(unsafe) let first = try read { try $0.first(fetch) }
        return first
    }

}

// MARK: - Counting

extension Store.Transaction {

    /// The number of stored values of `type` that `filter` matches, without fetching them.
    public func count<T>(of type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>) throws(StoreError) -> Int {
        try count(of: type, matching: Filter(filter))
    }
    public func count<T>(of type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) throws(StoreError) -> Int {
        try count(of: type, matching: Filter { Filter(filter($0)) })
    }

    /// The number of stored values of `type`, or of just the ones `filter` matches.
    public func count<T>(of type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Int {
        try read { try $0.count(filter) }
    }

    /// The number of values that fetching `fetch` would return, without fetching them.
    public func count<T>(_ fetch: Fetch<T>) throws(StoreError) -> Int {
        try read { try $0.count(fetch) }
    }

    /// Whether `filter` matches any stored value of `type`.
    public func exists<T>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Filter<T>) throws(StoreError) -> Bool {
        try exists(type, matching: Filter(filter))
    }
    public func exists<T>(_ type: T.Type = T.self, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) throws(StoreError) -> Bool {
        try exists(type, matching: Filter { Filter(filter($0)) })
    }

    /// Whether there's any stored value of `type`, or any that `filter` matches.
    public func exists<T>(_ type: T.Type = T.self, matching filter: Filter<T> = Filter(and: [])) throws(StoreError) -> Bool {
        try read { try $0.exists(filter) }
    }

    /// Whether fetching `fetch` would return any values.
    public func exists<T>(_ fetch: Fetch<T>) throws(StoreError) -> Bool {
        try read { try $0.exists(fetch) }
    }

}
