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
            await waitForChange(to: query.tables, after: version)
        }
    }

    /// Returns the version of the store that the results are from, or nil if they're not wanted.
    // separate from `run`, so that it doesn't hold onto the results while it waits
    private nonisolated func update<T>(_ subscriber: ObservedQuerySubscriber<T>, from query: PreparedLiveQuery) async -> Int? {
        let (result, version) = await results(of: query)
        return await subscriber.deliver(result) ? version : nil
    }

    private func prepare<T>(_ fetch: Fetch<T>) throws(StoreError) -> PreparedLiveQuery {
        let type = TypeDescriptor.for(T.self)
        let select = try idSelect(fetch)
        do {
            let tables = try connection.tablesRead(by: select.sql).union(schema.tables(holding: type))
            return PreparedLiveQuery(type: type, sql: select.sql, bindings: select.bindings, tables: tables)
        } catch {
            throw .sqlite(error)
        }
    }

    /// The query's results, and the version of the store they're from.
    private func results(of query: PreparedLiveQuery) -> (Result<LiveRows, StoreError>, version: Int) {
        do {
            return (.success(try rows(of: query)), changes.version)
        } catch {
            return (.failure(StoreError(error)), changes.version)
        }
    }

    private func rows(of query: PreparedLiveQuery) throws -> LiveRows {
        if snapshots.areSupported {
            if let rows = try rows(of: query, usingSnapshot: true) { return rows }
            try? snapshots.prepareToPin()
            if let rows = try rows(of: query, usingSnapshot: true) { return rows }
        }
        return try rows(of: query, usingSnapshot: false)!
    }

    /// `nil` if it needs a snapshot and can't get one.
    private func rows(of query: PreparedLiveQuery, usingSnapshot: Bool) throws -> LiveRows? {
        try connection.transaction(deferred: true) { executor in
            let ids = try executor.query(query.sql, query.bindings).compactMap(\.first)

            if usingSnapshot == false || ids.count <= liveBatchSize {
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                try fetcher.load(query.type, ids: ids)
                return LiveRows(query.type, schema: schema, ids: ids, rows: fetcher.rows)
            }

            guard let snapshot = try? snapshots.pin(executor) else { return nil }
            let source = LiveSource(snapshot.pin)
            snapshots.track(source, tables: query.tables, from: snapshot)
            return LiveRows(query.type, schema: schema, ids: ids, batchSize: liveBatchSize, source: source, delay: oldResultsDelay)
        }
    }

    /// Returns once there's been a commit after `version` that changed any of `tables`, or the task is cancelled.
    internal func waitForChange(to tables: Set<Name<Table>>, after version: Int) async {
        guard changes.version(of: tables) <= version else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    changes.wait(id, for: tables, continuation)
                }
            }
        } onCancel: {
            Task { await stopWaiting(id) }
        }
    }

    private func stopWaiting(_ id: UUID) {
        changes.stopWaiting(id)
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
