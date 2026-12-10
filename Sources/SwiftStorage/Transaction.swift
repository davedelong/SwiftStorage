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
    ///
    /// It fetches, saves, updates and deletes as the store does, with the methods of `StoreWriter`, but without waiting.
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

// MARK: - StoreWriter

extension Store.Transaction: StoreWriter {

    public func fetch<T>(_ query: Query<T>) throws(StoreError) -> sending Array<T> {
        // see Store.fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let fetched = try read { try $0.fetch(query) }
        return fetched
    }

    public func fetch<T: Identifiable>(_ type: T.Type = T.self, ids: some Sequence<T.ID>) throws(StoreError) -> sending Array<T> {
        nonisolated(unsafe) let fetched = try read { try $0.fetch(type, ids: $0.schema.storedIDs(ids, of: type)) }
        return fetched
    }

    public func first<T>(_ query: Query<T>) throws(StoreError) -> sending T? {
        nonisolated(unsafe) let first = try read { try $0.first(query) }
        return first
    }

    public func count<T>(_ query: Query<T>) throws(StoreError) -> Int {
        try read { try $0.count(query) }
    }

    public func exists<T>(_ query: Query<T>) throws(StoreError) -> Bool {
        try read { try $0.exists(query) }
    }

    public func save<S: Sequence>(contentsOf values: S) throws(StoreError) {
        let all = values.map { $0 as Any }
        guard all.isEmpty == false else { return }
        try write { try $0.save(all) }
    }

    public func delete<A: Identifiable, each T: Identifiable>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        let all = values
        try write { try $0.delete(all) }
    }

    @discardableResult
    public func deleteAll<T>(_ query: Query<T>) throws(StoreError) -> Int {
        try write { try $0.delete(query) }
    }

    @discardableResult
    public func update<T: Identifiable>(_ query: Query<T>, _ change: (inout T) throws -> Void) throws(StoreError) -> Int {
        try write { try $0.update(query, change) }
    }

}
