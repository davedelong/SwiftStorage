//
//  Reader.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import SQLiteSyntax

extension Store {

    /// Fetches several things at once, all from the same moment, as nothing changes in between.
    ///
    /// ```swift
    /// let (author, posts) = try await store.read { reader in
    ///     (try reader.fetch(Person.self, id: id), try reader.fetch(Post.self) { $0.author.id == id })
    /// }
    /// ```
    ///
    /// It doesn't wait for whatever else the store is doing, such as a transaction, unless the store is in memory.
    /// Anything that's saved in the meantime isn't seen, even by fetches that come after it.
    ///
    /// An error that `body` throws is thrown as a `StoreError`: if it isn't one already, it's in `StoreError.unknown`.
    nonisolated public func read<R>(_ body: @Sendable (borrowing Reader) throws -> sending R) async throws(StoreError) -> sending R {
        try await readOperations { try body(Reader(operations: $0)) }
    }

    /// Runs `body` as `read(_:)` does, and finds the tables that what it fetched depends on, even if it fails.
    nonisolated internal func readRecordingTables<R>(_ body: @Sendable (borrowing Reader) throws -> sending R) async
        -> sending (result: Result<R, StoreError>, tables: Set<Name<Table>>) {
        let cache = tablesReadCache
        do {
            return try await readOperations { operations in
                let recorder = TableRecorder(cache: cache)
                let result: Result<R, StoreError>
                do {
                    result = .success(try body(Reader(operations: operations, recorder: recorder)))
                } catch {
                    result = .failure(StoreError(error))
                }
                // `body`'s result is `sending`, so it's not part of the store
                nonisolated(unsafe) let recorded = (result, recorder.tables)
                return recorded
            }
        } catch {
            return (.failure(error), [])
        }
    }

    /// Fetches what each `Query` asks for, all from the same moment, and puts them together with `merge`.
    ///
    /// ```swift
    /// let feed = try await store.fetch(
    ///     Query(Post.self, sort: { $0.created.descending() }, limit: 20),
    ///     Query(Person.self) { $0.isFollowed }
    /// ) { posts, people in
    ///     Feed(posts: posts, following: people)
    /// }
    /// ```
    ///
    /// The queries are fetched as part of one `read(_:)`. `merge` is called afterwards, on the caller's actor, so it can use
    /// what the caller can, and return it. An error it throws is thrown as a `StoreError`, in `StoreError.unknown` if it isn't one already.
    nonisolated(nonsending) public func fetch<each T, R>(_ queries: repeat Query<each T>,
                                                         merge: (repeat Array<each T>) throws -> R) async throws(StoreError) -> R {
        let results = try await fetch(repeat each queries)
        do {
            return try merge(repeat each results)
        } catch {
            throw .init(error)
        }
    }

    /// Fetches what each `Query` asks for, all from the same moment.
    ///
    /// ```swift
    /// let (posts, people) = try await store.fetch(Query(Post.self, limit: 20), Query(Person.self) { $0.isFollowed })
    /// ```
    nonisolated public func fetch<each T>(_ queries: repeat Query<each T>) async throws(StoreError) -> sending (repeat Array<each T>) {
        try await read { reader in (repeat try reader.fetch(each queries)) }
    }

    /// Fetches from a store as part of a read. It only exists until the end of the closure given to `Store.read(_:)`.
    ///
    /// It fetches as the store does, with the methods of `StoreReader`, but without waiting, and everything it fetches is from
    /// the same moment.
    public struct Reader: ~Copyable {

        internal let operations: StoreOperations
        /// Collects the tables that what it fetches depends on, when they're wanted.
        private let recorder: TableRecorder?

        internal init(operations: StoreOperations, recorder: TableRecorder? = nil) {
            self.operations = operations
            self.recorder = recorder
        }

        /// Fetches what `query` asks for, after recording what that reads if it's wanted.
        fileprivate func read<T, R>(_ query: Query<T>, values: Bool, _ body: (StoreOperations) throws -> R) throws(StoreError) -> R {
            // recorded first, so that a fetch that fails is tried again when something it depends on changes
            try recorder?.record(query, values: values, using: operations)
            return try read(body)
        }

        /// The rows that `query` finds, which can be compared with ones it found before.
        internal func rows<T>(_ query: Query<T>) throws(StoreError) -> FetchedRows<T> {
            try read(query, values: true) { operations in
                let (schema, executor) = (operations.schema, operations.executor)
                let select = try schema.idSelect(query)
                let type = TypeDescriptor.for(T.self)
                let ids = try executor.query(select.sql, select.bindings).map { type.id(fromColumns: $0) }
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                try fetcher.load(type, ids: ids)
                return FetchedRows(rows: LiveRows(type, schema: schema, ids: ids, rows: fetcher.rows))
            }
        }

        fileprivate func read<R>(_ body: (StoreOperations) throws -> R) throws(StoreError) -> R {
            do {
                return try body(operations)
            } catch {
                throw .init(error)
            }
        }
    }

}

extension Store.Reader: StoreReader {

    public func fetch<T>(_ query: Query<T>) throws(StoreError) -> sending Array<T> {
        // see Store.fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let fetched = try read(query, values: true) { try $0.fetch(query) }
        return fetched
    }

    public func fetch<T: Identifiable>(_ type: T.Type = T.self, ids: some Sequence<T.ID>) throws(StoreError) -> sending Array<T> {
        recorder?.record(valuesOf: type, in: operations.schema)
        nonisolated(unsafe) let fetched = try read { try $0.fetch(type, ids: $0.schema.storedIDs(ids, of: type)) }
        return fetched
    }

    public func first<T>(_ query: Query<T>) throws(StoreError) -> sending T? {
        nonisolated(unsafe) let first = try read(query, values: true) { try $0.first(query) }
        return first
    }

    public func count<T>(_ query: Query<T>) throws(StoreError) -> Int {
        try read(query, values: false) { try $0.count(query) }
    }

    public func exists<T>(_ query: Query<T>) throws(StoreError) -> Bool {
        try read(query, values: false) { try $0.exists(query) }
    }

}
