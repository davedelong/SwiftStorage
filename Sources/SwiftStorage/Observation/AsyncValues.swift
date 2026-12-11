//
//  AsyncValues.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

/// Stored values that are fetched a few at a time, as they're iterated over.
///
/// ```swift
/// for try await book in store.values(Book.self) {
///     print(book.title)
/// }
/// ```
///
/// The store can be used in the meantime, even to change these same values. A value that isn't changed while this is being iterated
/// over is part of it exactly once. One that's saved or deleted might or might not be; and if what it's sorted by changes,
/// it can move past the values that have already been fetched, or back behind them.
///
/// If the task is cancelled, no more values are fetched, and iterating throws a `CancellationError` in a `StoreError.unknown`.
public struct AsyncValues<T>: AsyncSequence, Sendable {

    public typealias Element = T
    public typealias Failure = StoreError

    fileprivate let store: Store
    fileprivate let query: Query<T>
    /// How many are fetched at once.
    internal var pageSize = 100

    public func makeAsyncIterator() -> Iterator {
        Iterator(store: store, query: query, pageSize: pageSize)
    }

    public struct Iterator: AsyncIteratorProtocol {

        private let store: Store
        private let query: Query<T>
        private let pageSize: Int

        private var page = Array<T>().makeIterator()
        private var position: QueryPosition?
        /// How many more the query's limit allows.
        private var remaining: Int
        private var isFinished = false

        fileprivate init(store: Store, query: Query<T>, pageSize: Int) {
            self.store = store
            self.query = query
            self.pageSize = pageSize
            self.remaining = query.limit ?? .max
        }

        public mutating func next() async throws(StoreError) -> T? {
            try await next(isolation: #isolation)
        }

        public mutating func next(isolation actor: isolated (any Actor)?) async throws(StoreError) -> T? {
            if let value = page.next() { return value }
            guard isFinished == false else { return nil }

            // there's nothing after an error; the next page takes this back
            isFinished = true
            if Task.isCancelled { throw .unknown(CancellationError()) }
            let count = Swift.min(pageSize, remaining)
            let next = try await store.page(of: query, after: position, count: count)

            page = next.values.makeIterator()
            position = next.end
            remaining -= next.values.count
            isFinished = next.values.count < count || remaining == 0
            return page.next()
        }
    }
}

extension Store {

    /// The stored values of `type`, fetched a few at a time as they're iterated over.
    ///
    /// ```swift
    /// for try await book in store.values(Book.self, sort: { $0.title.ascending() }) {
    ///     print(book.title)
    /// }
    /// ```
    ///
    /// The arguments are the same as `fetchAll`'s, but what would make `fetchAll` throw is thrown when it's iterated over.
    public nonisolated func values<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                      limit: Int? = nil, offset: Int = 0) -> AsyncValues<T> {
        values(Query(type, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values of `type` that `filter` matches, fetched a few at a time as they're iterated over.
    ///
    /// ```swift
    /// for try await book in store.values(Book.self, where: { $0.tags.contains("swift") }) {
    ///     print(book.title)
    /// }
    /// ```
    public nonisolated func values<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                      limit: Int? = nil, offset: Int = 0, where filter: (Projection<T, T>) -> Filter<T>) -> AsyncValues<T> {
        values(Query(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` whose Bool property is true, fetched a few at a time as they're iterated over.
    public nonisolated func values<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                                      limit: Int? = nil, offset: Int = 0, where filter: (Projection<T, T>) -> Projection<T, Bool>) -> AsyncValues<T> {
        values(Query(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` that `filter` matches, fetched a few at a time as they're iterated over.
    public nonisolated func values<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                                      limit: Int? = nil, offset: Int = 0) -> AsyncValues<T> {
        values(Query(type, matching: filter, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values that `query` asks for, fetched a few at a time as they're iterated over.
    public nonisolated func values<T>(_ query: Query<T>) -> AsyncValues<T> {
        AsyncValues(store: self, query: query)
    }

    nonisolated fileprivate func page<T>(of query: Query<T>, after position: QueryPosition?, count: Int) async throws(StoreError) -> sending QueryPage<T> {
        try await readOperations { try $0.page(of: query, after: position, count: count) }
    }

}
