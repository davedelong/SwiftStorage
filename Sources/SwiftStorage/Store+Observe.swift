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

    /// Runs a live query, and again after each change that could affect it, until its task is cancelled or it's gone.
    internal nonisolated func run<T>(_ fetch: Fetch<T>, for subscriber: ObservedQuerySubscriber<T>) async {
        // it's easy to change several things at once, when only the last change matters
        guard Task.isCancelled == false else { return }

        let query: PreparedLiveQuery
        do {
            query = try await prepare(fetch)
        } catch {
            // no change to the store would help
            _ = await subscriber.deliver(.failure(error))
            return
        }

        while Task.isCancelled == false {
            guard let version = await update(subscriber, from: query) else { return }
            await changes.waitForChange(to: query.tables, after: version)
        }
    }

    /// Returns the version of the store that the results are from, or nil if they're not wanted.
    // separate from `run`, so that it doesn't hold onto the results while it waits
    private nonisolated func update<T>(_ subscriber: ObservedQuerySubscriber<T>, from query: PreparedLiveQuery) async -> Int? {
        let (result, version) = await results(of: query)
        return await subscriber.deliver(result) ? version : nil
    }

    private nonisolated func prepare<T>(_ fetch: Fetch<T>) async throws(StoreError) -> PreparedLiveQuery {
        let type = TypeDescriptor.for(T.self)
        let select = try idSelect(fetch)
        let tables = try await readOperations { [tablesReadCache] in try tablesReadCache.tables(readBy: select.sql, using: $0.executor) }.union(schema.tables(holding: type))
        return PreparedLiveQuery(type: type, sql: select.sql, bindings: select.bindings, tables: tables)
    }

    /// The query's results, and a version of the store they're at least as new as.
    private nonisolated func results(of query: PreparedLiveQuery) async -> (Result<LiveRows, StoreError>, version: Int) {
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

/// A live query that's ready to run.
internal struct PreparedLiveQuery: Sendable {
    let type: TypeDescriptor
    let sql: String
    let bindings: Array<SQLiteValue>
    /// The tables that affect its results.
    let tables: Set<Name<Table>>
}
