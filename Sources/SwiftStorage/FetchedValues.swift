//
//  FetchedValues.swift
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
public struct FetchedValues<T>: AsyncSequence, Sendable {

    public typealias Element = T
    public typealias Failure = StoreError

    internal let store: Store
    internal let fetch: Fetch<T>
    /// How many are fetched at once.
    internal var pageSize = 100

    public func makeAsyncIterator() -> Iterator {
        Iterator(store: store, fetch: fetch, pageSize: pageSize)
    }

    public struct Iterator: AsyncIteratorProtocol {

        private let store: Store
        private let fetch: Fetch<T>
        private let pageSize: Int

        private var page = Array<T>().makeIterator()
        private var position: FetchPosition?
        /// How many more the fetch's limit allows.
        private var remaining: Int
        private var isFinished = false

        fileprivate init(store: Store, fetch: Fetch<T>, pageSize: Int) {
            self.store = store
            self.fetch = fetch
            self.pageSize = pageSize
            self.remaining = fetch.limit ?? .max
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
            let next = try await store.page(of: fetch, after: position, count: count)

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
    public nonisolated func values<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                      limit: Int? = nil, offset: Int = 0) -> FetchedValues<T> {
        values(Fetch(type, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values of `type` that `filter` matches, fetched a few at a time as they're iterated over.
    ///
    /// ```swift
    /// for try await book in store.values(Book.self, where: { $0.tags.contains("swift") }) {
    ///     print(book.title)
    /// }
    /// ```
    public nonisolated func values<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                      limit: Int? = nil, offset: Int = 0, where filter: (Matcher<T, T>) -> Filter<T>) -> FetchedValues<T> {
        values(Fetch(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` whose Bool property is true, fetched a few at a time as they're iterated over.
    public nonisolated func values<T>(_ type: T.Type = T.self, @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                                      limit: Int? = nil, offset: Int = 0, where filter: (Matcher<T, T>) -> Matcher<T, Bool>) -> FetchedValues<T> {
        values(Fetch(type, sort: sort, limit: limit, offset: offset, where: filter))
    }

    /// The stored values of `type` that `filter` matches, fetched a few at a time as they're iterated over.
    public nonisolated func values<T>(_ type: T.Type = T.self, matching filter: Filter<T>, sort: Array<Sort<T>> = [],
                                      limit: Int? = nil, offset: Int = 0) -> FetchedValues<T> {
        values(Fetch(type, matching: filter, sort: sort, limit: limit, offset: offset))
    }

    /// The stored values that `fetch` asks for, fetched a few at a time as they're iterated over.
    public nonisolated func values<T>(_ fetch: Fetch<T>) -> FetchedValues<T> {
        FetchedValues(store: self, fetch: fetch)
    }

    fileprivate func page<T>(of fetch: Fetch<T>, after position: FetchPosition?, count: Int) throws(StoreError) -> sending FetchPage<T> {
        // see fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let page = try read { try $0.page(of: fetch, after: position, count: count) }
        return page
    }

}
