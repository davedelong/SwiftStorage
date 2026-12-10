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
    /// The arguments are the same as `fetchAll`'s. The query belongs to the actor calling this.
    public func observeAll<T>(_ type: T.Type = T.self,
                              @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                              limit: Int? = nil,
                              offset: Int = 0,
                              isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        observe(Fetch(type, sort: sort, limit: limit, offset: offset), isolation: isolation)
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
                           @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                           limit: Int? = nil,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation,
                           where filter: (Matcher<T, T>) -> Filter<T>) -> ObservedQuery<T> {
        observe(Fetch(type, sort: sort, limit: limit, offset: offset, where: filter), isolation: isolation)
    }

    /// The stored values of `type` whose Bool property is true, kept up to date as the store changes.
    ///
    /// ```swift
    /// let people = store.observe(Person.self) { $0.isActive }
    /// ```
    public func observe<T>(_ type: T.Type = T.self,
                           @SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] },
                           limit: Int? = nil,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation,
                           where filter: (Matcher<T, T>) -> Matcher<T, Bool>) -> ObservedQuery<T> {
        observe(Fetch(type, sort: sort, limit: limit, offset: offset, where: filter), isolation: isolation)
    }

    /// The stored values of `type` that `filter` matches, kept up to date as the store changes.
    public func observe<T>(_ type: T.Type = T.self,
                           matching filter: Filter<T>,
                           sort: Array<Sort<T>> = [],
                           limit: Int? = nil,
                           offset: Int = 0,
                           isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        observe(Fetch(type, matching: filter, sort: sort, limit: limit, offset: offset), isolation: isolation)
    }

    /// The stored values that `fetch` asks for, kept up to date as the store changes.
    ///
    /// ```swift
    /// let adults = Fetch(Person.self, sort: { $0.lastName.ascending() }) { $0.age >= 18 }
    /// let people = store.observe(adults)
    /// ```
    public func observe<T>(_ fetch: Fetch<T>, isolation: isolated any Actor = #isolation) -> ObservedQuery<T> {
        ObservedQuery(fetch, in: self, owner: isolation)
    }

    // MARK: - Running

    fileprivate nonisolated func prepare<T>(_ fetch: Fetch<T>) async throws(StoreError) -> PreparedLiveQuery {
        let type = TypeDescriptor.for(T.self)
        let select = try idSelect(fetch)
        let tables = try await readOperations { [tablesReadCache] in try tablesReadCache.tables(readBy: select.sql, using: $0.executor) }.union(schema.tables(holding: type))
        return PreparedLiveQuery(type: type, sql: select.sql, bindings: select.bindings, tables: tables)
    }

    /// The query's results, and a version of the store they're at least as new as.
    fileprivate nonisolated func results(of query: PreparedLiveQuery) async -> (Result<LiveRows, StoreError>, version: Int) {
        let version = changes.version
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
        let (batchSize, delay) = liveOptions.withLock { ($0.batchSize, $0.oldResultsDelay) }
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
    private let fetch: Fetch<T>
    private var query: PreparedLiveQuery?
    /// The query's results.
    private weak var latest: LiveRows?

    init(_ store: Store, fetch: Fetch<T>, latest: LiveRows?) {
        self.store = store
        self.fetch = fetch
        self.latest = latest
    }

    func run() async -> LiveStep<LiveRows> {
        let query: PreparedLiveQuery
        if let prepared = self.query {
            query = prepared
        } else {
            do {
                query = try await store.prepare(fetch)
                self.query = query
            } catch {
                // no change to the store would help
                return LiveStep(update: .failure(error), next: nil)
            }
        }

        let (result, version) = await store.results(of: query)
        var update = result.map { Optional($0) }
        if case .success(let rows) = result {
            if latest?.update(to: rows) == true {
                update = .success(nil)
            } else {
                latest = rows
            }
        }
        return LiveStep(update: update, next: (query.tables, version))
    }
}

/// A live query that's ready to run.
internal struct PreparedLiveQuery: Sendable {
    let type: TypeDescriptor
    let sql: String
    let bindings: Array<SQLiteValue>
    /// The tables that affect its results.
    let tables: Set<Name<Table>>
}
