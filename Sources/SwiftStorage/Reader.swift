//
//  Reader.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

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

    /// Fetches what each `Fetch` asks for, all from the same moment, and puts them together with `merge`.
    ///
    /// ```swift
    /// let feed = try await store.fetch(
    ///     Fetch(Post.self, sort: { $0.created.descending() }, limit: 20),
    ///     Fetch(Person.self) { $0.isFollowed }
    /// ) { posts, people in
    ///     Feed(posts: posts, following: people)
    /// }
    /// ```
    ///
    /// The fetches are done as part of one `read(_:)`. `merge` is called afterwards, on the caller's actor, so it can use
    /// what the caller can, and return it. An error it throws is thrown as a `StoreError`, in `StoreError.unknown` if it isn't one already.
    nonisolated(nonsending) public func fetch<each T, R>(_ fetches: repeat Fetch<each T>,
                                                         merge: (repeat Array<each T>) throws -> R) async throws(StoreError) -> R {
        let results = try await fetch(repeat each fetches)
        do {
            return try merge(repeat each results)
        } catch {
            throw .init(error)
        }
    }

    /// Fetches what each `Fetch` asks for, all from the same moment.
    ///
    /// ```swift
    /// let (posts, people) = try await store.fetch(Fetch(Post.self, limit: 20), Fetch(Person.self) { $0.isFollowed })
    /// ```
    nonisolated public func fetch<each T>(_ fetches: repeat Fetch<each T>) async throws(StoreError) -> sending (repeat Array<each T>) {
        try await read { reader in (repeat try reader.fetch(each fetches)) }
    }

    /// Fetches from a store as part of a read. It only exists until the end of the closure given to `Store.read(_:)`.
    ///
    /// It fetches as the store does, with the methods of `StoreReader`, but without waiting, and everything it fetches is from
    /// the same moment.
    public struct Reader: ~Copyable {

        internal let operations: StoreOperations

        internal init(operations: StoreOperations) {
            self.operations = operations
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

    public func fetch<T>(_ fetch: Fetch<T>) throws(StoreError) -> sending Array<T> {
        // see Store.fetchAll: freshly built values share nothing with the store
        nonisolated(unsafe) let fetched = try read { try $0.fetch(fetch) }
        return fetched
    }

    public func fetch<T: Identifiable>(_ type: T.Type = T.self, ids: some Sequence<T.ID>) throws(StoreError) -> sending Array<T> {
        nonisolated(unsafe) let fetched = try read { try $0.fetch(type, ids: $0.schema.storedIDs(ids, of: type)) }
        return fetched
    }

    public func first<T>(_ fetch: Fetch<T>) throws(StoreError) -> sending T? {
        nonisolated(unsafe) let first = try read { try $0.first(fetch) }
        return first
    }

    public func count<T>(_ fetch: Fetch<T>) throws(StoreError) -> Int {
        try read { try $0.count(fetch) }
    }

    public func exists<T>(_ fetch: Fetch<T>) throws(StoreError) -> Bool {
        try read { try $0.exists(fetch) }
    }

}
