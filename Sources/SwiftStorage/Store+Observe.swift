//
//  Store+Observe.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLiteSyntax

extension Store {

    /// Every stored value of `type`, kept up to date as the store changes.
    ///
    /// ```swift
    /// let people = store.observeAll(Person.self) { $0.lastName.ascending() }
    /// ```
    ///
    /// The query belongs to the actor calling this.
    public func observeAll<T>(_ type: T.Type = T.self,
                              @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                              isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        observe(Query(type, sort: sort), isolation: isolation)
    }

    /// As many of the stored values of `type` as asked for, kept up to date as the store changes.
    ///
    /// ```swift
    /// let people = store.observe(Person.self, sort: { $0.lastName.ascending() }, limit: 50)
    /// ```
    ///
    /// The arguments are the same as `fetch`'s, but what would make `fetch` throw is in the query's `error` instead.
    /// The query belongs to the actor calling this.
    public func observe<T>(_ type: T.Type = T.self,
                           @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                           limit: Int?,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        observe(Query(type, sort: sort, limit: limit, offset: offset), isolation: isolation)
    }

    /// The stored values of `type` that `filter` matches, kept up to date as the store changes.
    ///
    /// ```swift
    /// let people = store.observe(Person.self, sort: { $0.lastName.ascending() }, limit: 50) { $0.age >= 18 }
    /// ```
    ///
    /// The arguments are the same as `fetch`'s, but what would make `fetch` throw is in the query's `error` instead.
    /// The query belongs to the actor calling this.
    public func observe<T>(_ type: T.Type = T.self,
                           @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                           limit: Int? = nil,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation,
                           where filter: (Projection<T, T>) -> Filter<T>) -> ObservedQuery<T> {
        observe(Query(type, sort: sort, limit: limit, offset: offset, where: filter), isolation: isolation)
    }

    /// The stored values of `type` whose Bool property is true, kept up to date as the store changes.
    ///
    /// ```swift
    /// let people = store.observe(Person.self) { $0.isActive }
    /// ```
    public func observe<T>(_ type: T.Type = T.self,
                           @SortBuilder<T> sort: (Projection<T, T>) -> Array<Sort<T>> = { _ in [] },
                           limit: Int? = nil,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation,
                           where filter: (Projection<T, T>) -> Projection<T, Bool>) -> ObservedQuery<T> {
        observe(Query(type, sort: sort, limit: limit, offset: offset, where: filter), isolation: isolation)
    }

    /// The stored values of `type` that `filter` matches, kept up to date as the store changes.
    public func observe<T>(_ type: T.Type = T.self,
                           matching filter: Filter<T>,
                           sort: Array<Sort<T>> = [],
                           limit: Int? = nil,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        observe(Query(type, matching: filter, sort: sort, limit: limit, offset: offset), isolation: isolation)
    }

    /// The stored values that `query` asks for, kept up to date as the store changes.
    ///
    /// ```swift
    /// let adults = Query(Person.self, sort: { $0.lastName.ascending() }) { $0.age >= 18 }
    /// let people = store.observe(adults)
    /// ```
    public func observe<T>(_ query: Query<T>, isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        ObservedQuery(query, in: self, owner: isolation)
    }

    // MARK: - Requests

    /// Something built from what's in the store, built again whenever the store changes in a way that could change it.
    ///
    /// ```swift
    /// let profile = store.observe { reader in
    ///     Profile(person: try reader.fetch(Person.self, id: id), posts: try reader.fetch(Post.self) { $0.author.id == id })
    /// }
    /// ```
    ///
    /// `request` is run as `read(_:)` runs its closure, and run again after any change to what it fetched. What would make it
    /// throw is in the request's `error` instead. The request belongs to the actor calling this.
    ///
    /// Everything `request` fetches is built each time, so a long list should use `observe(_:)` instead, which only builds
    /// the values that are used.
    public func observe<Value>(isolation: isolated any Actor = #isolation,
                               _ request: @escaping @Sendable (borrowing Reader) throws -> sending Value) -> ObservedRequest<Value> {
        let observed = ObservedRequest<Value>(self, owner: isolation, isEqual: nil)
        observed.setRequest(request)
        return observed
    }

    /// Something built from what's in the store, built again whenever the store changes in a way that could change it.
    ///
    /// A value that's equal to the one before it isn't published, so nothing observing the request is told about it.
    public func observe<Value: Equatable>(isolation: isolated any Actor = #isolation,
                                          _ request: @escaping @Sendable (borrowing Reader) throws -> sending Value) -> ObservedRequest<Value> {
        let observed = ObservedRequest<Value>(self, owner: isolation, isEqual: ==)
        observed.setRequest(request)
        return observed
    }

    /// Something built from what several queries find, built again whenever what any of them finds changes.
    ///
    /// ```swift
    /// let feed = store.observe(Query(Post.self, limit: 50), Query(Person.self) { $0.isFollowed }) { posts, people in
    ///     Feed(posts: posts, following: people)
    /// }
    /// ```
    ///
    /// The queries are fetched together, as `fetch(_:merge:)` does them. `merge` is called on the actor calling this, which the
    /// request belongs to, and only when what the queries find has changed.
    public func observe<each T, Value>(_ queries: repeat Query<each T>,
                                       isolation: isolated any Actor = #isolation,
                                       merge: @escaping (repeat Array<each T>) -> Value) -> ObservedRequest<Value> {
        let observed = ObservedRequest<Value>(self, owner: isolation, isEqual: nil)
        observed.setRequest(repeat each queries, merge: merge)
        return observed
    }

    // MARK: - Running

    fileprivate nonisolated func prepare<T>(_ query: Query<T>) async throws(StoreError) -> PreparedLiveQuery {
        let type = TypeDescriptor.for(T.self)
        let select = try idSelect(query)
        let tables = try await readOperations { [tablesReadCache] in try tablesReadCache.tables(readBy: select.sql, using: $0.executor) }.union(schema.tables(holding: type))
        return PreparedLiveQuery(type: type, sql: select.sql, bindings: select.bindings, tables: tables)
    }

    /// The query's results, and a version of the store they're at least as new as.
    fileprivate nonisolated func results(of query: PreparedLiveQuery) async -> (Result<LiveRows, StoreError>, version: Int) {
        let version = notifier.version
        do {
            return (.success(try await rows(of: query, since: version)), version)
        } catch {
            return (.failure(error), version)
        }
    }

    private nonisolated func rows(of query: PreparedLiveQuery, since version: Int) async throws(StoreError) -> LiveRows {
        if snapshots.areSupported {
            if let rows = try await rows(of: query, since: version, usingSnapshot: true) { return rows }
            await prepareToPin()
            if let rows = try await rows(of: query, since: version, usingSnapshot: true) { return rows }
        }
        return try await rows(of: query, since: version, usingSnapshot: false)!
    }

    private func prepareToPin() {
        try? snapshots.prepareToPin(connection)
    }

    /// `nil` if it needs a snapshot and can't get one.
    private nonisolated func rows(of query: PreparedLiveQuery, since version: Int, usingSnapshot: Bool) async throws(StoreError) -> LiveRows? {
        let (batchSize, delay) = (liveOptions.batchSize, liveOptions.oldResultsDelay)
        let snapshots = snapshots
        return try await readOperations { operations in
            let (schema, executor) = (operations.schema, operations.executor)
            let ids = try executor.query(query.sql, query.bindings).map { query.type.id(fromColumns: $0) }

            if usingSnapshot == false || ids.count <= batchSize {
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                try fetcher.load(query.type, ids: ids)
                return LiveRows(query.type, schema: schema, ids: ids, rows: fetcher.rows)
            }

            guard let snapshot = try? snapshots.pin(executor) else { return nil }
            let source = LiveSource(snapshot)
            snapshots.track(source, tables: query.tables, since: version)
            return LiveRows(query.type, schema: schema, ids: ids, batchSize: batchSize, source: source, delay: delay)
        }
    }
}

/// Runs an `ObservedQuery`'s live query, each time its observation asks.
// Unchecked because it's only used by its observation's task, which runs it once at a time.
internal final class LiveQueryRunner<T>: @unchecked Sendable {

    private let store: Store
    private let query: Query<T>
    private var prepared: PreparedLiveQuery?
    /// The query's results.
    private weak var latest: LiveRows?

    init(_ store: Store, query: Query<T>, latest: LiveRows?) {
        self.store = store
        self.query = query
        self.latest = latest
    }

    func run() async -> LiveStep<LiveRows> {
        let prepared: PreparedLiveQuery
        if let existing = self.prepared {
            prepared = existing
        } else {
            do {
                prepared = try await store.prepare(query)
                self.prepared = prepared
            } catch {
                // no change to the store would help
                return LiveStep(update: .failure(error), next: nil)
            }
        }

        let (result, version) = await store.results(of: prepared)
        var update = result.map { Optional($0) }
        if case .success(let rows) = result {
            if latest?.update(to: rows) == true {
                update = .success(nil)
            } else {
                latest = rows
            }
        }
        return LiveStep(update: update, next: (prepared.tables, version))
    }
}

/// A live query that's ready to run.
internal struct PreparedLiveQuery: Sendable {
    fileprivate let type: TypeDescriptor
    fileprivate let sql: SQL
    fileprivate let bindings: Array<SQLiteValue>
    /// The tables that affect its results.
    fileprivate let tables: Set<Name<Table>>
}
